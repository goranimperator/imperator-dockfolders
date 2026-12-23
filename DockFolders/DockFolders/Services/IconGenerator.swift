import AppKit

/// A folder's icon: a grid of its first apps on a plain square. Drawn once into
/// a bitmap, which then serves the folder in Finder and every size of its Dock
/// launcher's icon. All of it is file and drawing work, so none of it needs the
/// main actor.
nonisolated enum IconGenerator {
    /// Side of the drawing, in pixels.
    private static let canvas = 1024

    /// The first page of the folder as a 1024 by 1024 sRGB bitmap. Nil when the folder cannot be read.
    static func renderIcon(for folderURL: URL) -> CGImage? {
        guard let apps = DockFoldersPath.apps(in: folderURL) else { return nil }
        let grid = DockFoldersPath.loadGridConfig(in: folderURL)
        let icons = apps.prefix(grid.itemsPerPage).map { AppDiscovery.icon(forFile: $0.app.fileSystemPath) }
        return drawIcon(appIcons: icons, columns: grid.columns)
    }

    /// Draws the folder's icon once and puts it on the folder in Finder and, with
    /// `makeLauncher`, into its Dock launcher, which is built whether there was one
    /// or not. Runs off the main actor. A cancelled task stops before it writes
    /// anything, because a newer request draws again. True when the launcher was
    /// replaced, so the Dock has to restart to show it.
    @concurrent static func generateIcon(for folderURL: URL, makeLauncher: Bool) async -> Bool {
        guard let icon = renderIcon(for: folderURL), !Task.isCancelled else { return false }
        if let sizes = tenSizes(of: icon) {
            // Every size, not the large one alone: macOS then made the others itself, three times as
            // slowly, with ten faults in the system's log.
            let picture = NSImage(size: NSSize(width: canvas / 2, height: canvas / 2))
            for size in sizes { picture.addRepresentation(NSBitmapImageRep(cgImage: size.image)) }
            NSWorkspace.shared.setIcon(picture, forFile: folderURL.fileSystemPath, options: [])
        }
        guard makeLauncher else { return false }
        return LauncherGenerator.generateLauncher(for: folderURL, icon: icon)
    }

    /// Draws every folder's icon, one after another, off the main actor, and
    /// builds the launcher of each folder that `inDock` names. True when a
    /// launcher was replaced, so the Dock has to restart to show it.
    @concurrent static func regenerateAllIcons(inDock: Set<String>) async -> Bool {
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
                if await generateIcon(for: url, makeLauncher: inDock.contains(url.lastPathComponent)) { launcherRebuilt = true }
            }
        }
        return launcherRebuilt
    }

    /// The drawing itself, into a bitmap rather than an `NSImage` drawing handler:
    /// a handler runs again every time the image is drawn, and the launcher's icon
    /// draws it at ten sizes.
    private static func drawIcon(appIcons: [NSImage], columns: Int) -> CGImage? {
        let size = CGFloat(canvas)
        return bitmap(side: canvas) { context in
            drawDark(into: context) {
                // Fill entire canvas: macOS applies its own squircle mask to .app icons.
                // Always the dark fill: the app is always dark (BrandBook 14.1).
                NSColor(red: 30/255, green: 30/255, blue: 30/255, alpha: 1.0).setFill()
                NSBezierPath(rect: NSRect(x: 0, y: 0, width: size, height: size)).fill()

                if !appIcons.isEmpty {
                    let rows = rowCount(items: appIcons.count, columns: columns)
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
            }
        }
    }

    /// `icon` in the sizes an icon file holds: 16, 32, 128, 256 and 512 points at 1x and 2x, each a
    /// bitmap of exactly its pixels. Nil when one could not be drawn.
    static func tenSizes(of icon: CGImage) -> [(scale: Int, image: CGImage)]? {
        var sizes: [(scale: Int, image: CGImage)] = []
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let side = points * scale
                guard let image = side == icon.width ? icon : scaled(icon, to: side) else { return nil }
                sizes.append((scale, image))
            }
        }
        return sizes
    }

    /// `icon` drawn into a bitmap of `side` by `side` pixels, its own color space.
    private static func scaled(_ icon: CGImage, to side: Int) -> CGImage? {
        bitmap(side: side, space: icon.colorSpace) { context in
            context.interpolationQuality = .high
            context.draw(icon, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
    }

    /// A square bitmap with what `draw` puts in it.
    static func bitmap(side: Int, space: CGColorSpace? = CGColorSpace(name: CGColorSpace.sRGB),
                       _ draw: (CGContext) -> Void) -> CGImage? {
        guard let space, let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGBitmapInfo(alpha: .premultipliedLast)
        ) else { return nil }
        draw(context)
        return context.makeImage()
    }

    /// Lets AppKit draw into `context` as the app looks, always dark (BrandBook 14.1). Apple documents
    /// no drawing appearance off the main thread, where this runs. `NSImage.draw` picks the app icon's
    /// representation for the size it is drawn at.
    static func drawDark(into context: CGContext, _ draw: () -> Void) {
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            draw()
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}
