import AppKit

/// A folder's icon: a grid of its first apps on a plain square. Drawn once into
/// a bitmap, which then serves the folder in Finder and every size of its Dock
/// launcher's icon. All of it is file and drawing work, so none of it needs the
/// main actor.
nonisolated enum IconGenerator {
    /// Side of the drawing, in pixels.
    private static let canvas = 1024

    /// The folder's icon as a 1024 by 1024 sRGB bitmap, its apps in the order of
    /// `.apporder`. Nil when the folder cannot be read.
    static func renderIcon(for folderURL: URL) -> CGImage? {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return nil }

        let gridConfig = DockFoldersPath.loadGridConfig(in: folderURL)
        let columns = gridConfig.columns
        let itemsPerPage = gridConfig.itemsPerPage

        var appURLs = contents.filter { $0.pathExtension == "app" }

        let orderFile = folderURL.appending(path: ".apporder", directoryHint: .checkFileSystem)
        if let data = try? Data(contentsOf: orderFile),
           let order = try? JSONDecoder().decode([String].self, from: data) {
            appURLs.sort { a, b in
                let ai = order.firstIndex(of: a.lastPathComponent) ?? Int.max
                let bi = order.firstIndex(of: b.lastPathComponent) ?? Int.max
                return ai < bi
            }
        }

        let appIcons = appURLs.prefix(itemsPerPage).map { url -> NSImage in
            if let resolved = try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting]) {
                return NSWorkspace.shared.icon(forFile: resolved.fileSystemPath)
            }
            return NSWorkspace.shared.icon(forFile: url.resolvingSymlinksInPath().fileSystemPath)
        }

        return drawIcon(appIcons: Array(appIcons), columns: columns)
    }

    /// Draws the folder's icon once and puts it on the folder in Finder and into
    /// its Dock launcher: rebuilt when the launcher exists, built when
    /// `makeLauncher` asks for one. Runs off the main actor. A cancelled task
    /// stops before it writes anything, because a newer request draws again.
    @concurrent static func generateIcon(for folderURL: URL, makeLauncher: Bool = false) async {
        guard let icon = renderIcon(for: folderURL), !Task.isCancelled else { return }
        NSWorkspace.shared.setIcon(NSImage(cgImage: icon, size: .zero), forFile: folderURL.fileSystemPath, options: [])

        let launcherURL = LauncherGenerator.launcherURL(for: folderURL)
        if makeLauncher || FileManager.default.fileExists(atPath: launcherURL.fileSystemPath) {
            LauncherGenerator.generateLauncher(for: folderURL, icon: icon)
        }
    }

    /// `generateIcon(for:)` for every folder, one after another, off the main actor.
    /// True when a folder in the Dock had its launcher rebuilt, so the Dock has
    /// to restart to show the new icon.
    @concurrent static func regenerateAllIcons() async -> Bool {
        let fm = FileManager.default
        let baseURL = DockFoldersPath.baseURL
        guard let contents = try? fm.contentsOfDirectory(
            at: baseURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return false }

        var launcherRebuilt = false
        for url in contents {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                let launcher = LauncherGenerator.launcherURL(for: url).fileSystemPath
                if fm.fileExists(atPath: launcher) { launcherRebuilt = true }
                await generateIcon(for: url)
            }
        }
        return launcherRebuilt
    }

    /// The drawing itself, into a bitmap rather than an `NSImage` drawing handler:
    /// a handler runs again every time the image is drawn, and the launcher's icon
    /// draws it at ten sizes.
    private static func drawIcon(appIcons: [NSImage], columns: Int) -> CGImage? {
        let size = CGFloat(canvas)
        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: canvas, height: canvas, bitsPerComponent: 8, bytesPerRow: 0,
                  space: sRGB, bitmapInfo: CGBitmapInfo(alpha: .premultipliedLast)
              ) else { return nil }

        // Drawn as the app looks, always dark (BrandBook 14.1). This runs off the
        // main thread, and Apple documents no drawing appearance there, so it is
        // set here, as the popup sets it for its own icons.
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
            // AppKit draws into the bitmap too: `NSImage.draw` picks the app icon's
            // representation for the size it is drawn at.
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)

            // Fill entire canvas: macOS applies its own squircle mask to .app icons.
            // Always the dark fill: the app is always dark (BrandBook 14.1).
            NSColor(red: 30/255, green: 30/255, blue: 30/255, alpha: 1.0).setFill()
            NSBezierPath(rect: NSRect(x: 0, y: 0, width: size, height: size)).fill()

            if !appIcons.isEmpty {
                let rows = Int(ceil(Double(appIcons.count) / Double(columns)))
                // The grid area is 8 Dock pixels wider and taller than size * 0.14
                // of padding gave it: the Dock draws this 1024 canvas at about 128px,
                // so 8px there is 64 here, 32 off the padding on each side.
                let padding: CGFloat = size * 0.14 - 32
                let iconScale: CGFloat = 1.02
                // An app icon's artwork already carries a transparent margin of
                // about 10%, so that margin is most of the gap between two icons;
                // this adds 2 Dock pixels (the Dock draws this canvas at about
                // 128px, so 16 here). The grid's outer edge is set by `padding`
                // and stays put: the cells shrink to make room.
                let spacing: CGFloat = 16
                let available = size - padding * 2 - spacing * CGFloat(max(columns, rows) - 1)
                let cellSize = available / CGFloat(max(columns, rows))

                let totalGridWidth = CGFloat(columns) * cellSize + CGFloat(columns - 1) * spacing
                let totalGridHeight = CGFloat(rows) * cellSize + CGFloat(rows - 1) * spacing
                let offsetX = (size - totalGridWidth) / 2
                let offsetY = (size - totalGridHeight) / 2

                for (index, icon) in appIcons.enumerated() {
                    let col = index % columns
                    let row = rows - 1 - index / columns
                    let x = offsetX + CGFloat(col) * (cellSize + spacing)
                    let y = offsetY + CGFloat(row) * (cellSize + spacing)
                    // Drawn a little larger than its cell, about the cell's centre,
                    // so the artwork fills more of it and the gap between icons
                    // shrinks without moving the grid's outer edge.
                    let grow = cellSize * (iconScale - 1) / 2
                    let iconRect = NSRect(x: x - grow, y: y - grow,
                                          width: cellSize * iconScale, height: cellSize * iconScale)
                    icon.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1.0)
                }
            }

            NSGraphicsContext.restoreGraphicsState()
        }

        return context.makeImage()
    }
}
