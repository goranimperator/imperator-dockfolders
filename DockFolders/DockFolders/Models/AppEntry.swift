import SwiftUI
import AppKit

struct AppEntry: Identifiable, Hashable {
    let id: String
    let url: URL
    let localURL: URL
    let icon: NSImage

    /// The name the Finder shows. Read when it is first asked for: the names of all apps would make
    /// the first popup after login wait.
    var name: String {
        if let name = Self.names[id] { return name }
        let name = AppScan.appName(at: url.resolvingSymlinksInPath())
        Self.names[id] = name
        return name
    }

    private static var names: [String: String] = [:]
    private static var iconCache: [String: (stamp: Date?, icon: NSImage)] = [:]

    /// When the app's `Info.plist` last changed. An update rewrites it, so a
    /// cached icon whose stamp differs is from before the update and is drawn
    /// again. A few file system questions per app, no file read.
    nonisolated static func iconStamp(of path: String) -> Date? {
        let plist = URL(filePath: path, directoryHint: .isDirectory).resolvingSymlinksInPath()
            .appending(path: "Contents/Info.plist", directoryHint: .notDirectory)
        return try? plist.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    static func clearIconCache() {
        iconCache.removeAll()
        names.removeAll()
        popupIcons.removeAll()
        popupIconsInFlight.removeAll()
        popupIconGeneration += 1
    }

    private static func cachedIcon(forFile path: String) -> NSImage {
        let stamp = iconStamp(of: path)
        if let cached = iconCache[path], cached.stamp == stamp { return cached.icon }
        // BrandBook 22.2: resolve symlinks before reading the icon so Cryptex-
        // mounted apps return the correct appearance-aware artwork.
        let resolved = URL(filePath: path, directoryHint: .checkFileSystem).resolvingSymlinksInPath().fileSystemPath
        let icon = NSWorkspace.shared.icon(forFile: resolved)
        iconCache[path] = (stamp, icon)
        names[path] = nil   // an update can change it too
        return icon
    }

    init(localURL: URL, resolvedURL: URL) {
        self.localURL = localURL
        self.url = resolvedURL
        self.id = resolvedURL.fileSystemPath
        self.icon = Self.cachedIcon(forFile: resolvedURL.fileSystemPath)
    }

    /// Where the app is on disk, which is what its id is made of.
    var path: String { id }

    /// What the alert says when the app did not open.
    var notOpenedMessage: String {
        FileManager.default.fileExists(atPath: path)
            ? "macOS could not open the app at \(path)."
            : "It is not at \(path). If you moved it, pick it again in Add Apps. If it is on a drive, connect the drive."
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    /// The icon counts: with the id alone, a reload after an app's update gave an equal list,
    /// and the window kept the old icon.
    static func == (lhs: AppEntry, rhs: AppEntry) -> Bool {
        lhs.id == rhs.id && lhs.icon === rhs.icon
    }
}

/// One popup icon: an app at a popup icon size on a display scale.
nonisolated struct PopupIconKey: Hashable, Sendable {
    let path: String
    /// `AppEntry.iconStamp(of:)`, so an updated app draws its new icon.
    let stamp: Date?
    let points: CGFloat
    let scale: CGFloat
}

/// The Dock popup draws each icon from one bitmap made at the cell's pixel
/// size, kept for the next open. The workspace icon carries every
/// representation, and the popup's view is new on each open, so drawing it
/// rasterized every icon on every page each time.
extension AppEntry {
    private static var popupIcons: [PopupIconKey: NSImage] = [:]
    private static var popupIconsInFlight: Set<PopupIconKey> = []
    /// Bumped by `clearIconCache()`, so bitmaps drawn before it are dropped.
    private static var popupIconGeneration = 0

    /// The bitmap for `app`, or nil until `warmPopupIcons` has drawn it. The
    /// popup draws the workspace icon meanwhile. Keyed by the app's id, which
    /// is its path.
    static func popupIcon(for app: AppEntry, points: CGFloat, scale: CGFloat) -> NSImage? {
        popupIcons[PopupIconKey(path: app.id, stamp: iconStamp(of: app.id), points: points, scale: scale)]
    }

    /// Draws the bitmaps of `apps` not drawn yet, off the main thread.
    static func warmPopupIcons(for apps: [AppEntry], points: CGFloat, scale: CGFloat) {
        let wanted = Set(apps.map { PopupIconKey(path: $0.id, stamp: iconStamp(of: $0.id), points: points, scale: scale) })
            .subtracting(popupIcons.keys)
            .subtracting(popupIconsInFlight)
        guard !wanted.isEmpty else { return }
        popupIconsInFlight.formUnion(wanted)
        let generation = popupIconGeneration
        Task {
            let drawn = await drawPopupIcons(Array(wanted))
            guard generation == popupIconGeneration else { return }
            popupIconsInFlight.subtract(wanted)
            for (key, bitmap) in drawn where popupIcons[key] == nil {
                // The app's icon from before an update is not wanted again.
                popupIcons = popupIcons.filter {
                    !($0.key.path == key.path && $0.key.points == key.points && $0.key.scale == key.scale)
                }
                popupIcons[key] = NSImage(cgImage: bitmap, size: NSSize(width: key.points, height: key.points))
            }
        }
    }

    @concurrent
    nonisolated private static func drawPopupIcons(_ keys: [PopupIconKey]) async -> [PopupIconKey: CGImage] {
        var drawn: [PopupIconKey: CGImage] = [:]
        // An app that is not on disk keeps the workspace's blank icon, drawn
        // live, so its own shows once its drive is back.
        for key in keys where FileManager.default.fileExists(atPath: key.path) {
            // BrandBook 22.2, as in cachedIcon(forFile:).
            let resolved = URL(filePath: key.path, directoryHint: .checkFileSystem).resolvingSymlinksInPath().fileSystemPath
            drawn[key] = drawPopupIcon(NSWorkspace.shared.icon(forFile: resolved),
                                       points: key.points, scale: key.scale)
        }
        return drawn
    }

    /// The icon at `points` for a `scale` display, as the popup drew it from
    /// the workspace icon: in the dark appearance the app always has, and
    /// drawn in points on a scaled context, so the icon picks the
    /// representation a window at that scale picks. Within 0.2-0.7/255 on
    /// average of what a hosting view draws, from XS to XL; drawn in pixels
    /// instead it was 1.3-2.4 at XL.
    nonisolated private static func drawPopupIcon(_ image: NSImage, points: CGFloat, scale: CGFloat) -> CGImage? {
        let side = Int((points * scale).rounded())
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGBitmapInfo(alpha: .premultipliedLast))
        else { return nil }
        context.interpolationQuality = .high
        context.scaleBy(x: scale, y: scale)
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            image.draw(in: NSRect(x: 0, y: 0, width: points, height: points),
                       from: .zero, operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
        }
        return context.makeImage()
    }
}
