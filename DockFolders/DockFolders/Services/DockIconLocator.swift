import AppKit
import ApplicationServices

/// Locates dock icon positions via the Accessibility API.
/// Requires Accessibility permission (non-sandboxed app).
///
/// All of it runs on the main thread, most of it in the click path, so nothing
/// here may wait on the Dock for long or ask it more than it must:
/// - The folder tiles are found in one walk of the Dock and kept. The walk asks
///   every tile for its file and took 40-55ms on a Dock of 27 tiles; a kept
///   tile's frame is one question, about 35µs. The walk runs again when the
///   Dock has restarted (adding, removing or renaming a folder in the Dock
///   restarts it), when a kept tile has gone, and when a folder is looked up by
///   name and is not among the kept tiles.
/// - Every element asked carries a 0.25s messaging timeout instead of the 6s
///   default, and a lookup stops at the first question that runs out of time,
///   so a busy or restarting Dock holds the main thread for 0.25s at most. A
///   timeout set on an element covers that element only (AXUIElement.h), which
///   is why each element gets its own.
final class DockIconLocator {
    static let shared = DockIconLocator()

    private static let dockBundleIdentifier = "com.apple.dock"

    /// How far from a screen's bottom, left or right edge a click can be and
    /// still be on the Dock: its largest tiles, magnified, with room to spare.
    private static let dockReach: CGFloat = 300

    /// The running Dock and its list of tiles. Whether that Dock has quit
    /// (`isTerminated`) is checked at each use, so a restart is caught whether
    /// or not the workspace posts a notification for the Dock, which is an
    /// agent app (`LSUIElement`).
    private var dock: (app: NSRunningApplication, list: AXUIElement)?

    /// Every folder launcher's tile in the Dock and the folder it opens, from
    /// the last walk, whatever folders exist now: callers filter by name.
    private var tiles: [(element: AXUIElement, name: String)] = []
    private var tilesWalkedAt: ContinuousClock.Instant?

    /// The Dock's frame (AppKit coordinates), the cheap gate that keeps a click
    /// anywhere else to one rect test. Dropped when the Dock restarts or the
    /// displays change, and read again on a miss near a screen edge (see
    /// `isOverDock(_:)`).
    private var dockFrame: NSRect?
    /// Why the last `frame(of:)` gave nil, or `.success`.
    private var lastFrameError: AXError = .success
    private var dockFrameReadAt: ContinuousClock.Instant?

    private var screenObservation: NotificationCenter.ObservationToken?

    private init() {
        screenObservation = NotificationCenter.default.addObserver(
            of: NSApplication.self, for: .didChangeScreenParameters
        ) { [weak self] _ in
            self?.dockFrame = nil
            self?.dockFrameReadAt = nil
        }
    }

    /// Returns the screen-space center point of the Dock tile for the folder
    /// with this name. Nil if Accessibility is unavailable or the folder is not
    /// in the Dock; callers then fall back to the mouse position.
    ///
    /// Tiles are matched on the file they stand for (`AXURL`), never on their
    /// title. A folder named after an app in the same Dock, say "Safari", has
    /// the same title as that app's tile, and matching on the title anchored
    /// the folder's popup over Safari and let a click on Safari open the folder.
    /// See `LauncherGenerator.folderName(forDockURL:)`.
    func iconCenter(forLauncherNamed name: String) -> NSPoint? {
        tile(forFolderNamed: name).flatMap(center(of:))
    }

    /// The Dock tile of the folder with this name, for a caller that follows
    /// it: from then on it reads only the tile's frame (`center(of:)`). A name
    /// not among the kept tiles walks the Dock again, unless the last walk is
    /// under a second old, so a folder that is not in the Dock costs one walk
    /// at most.
    func tile(forFolderNamed name: String) -> AXUIElement? {
        guard AXIsProcessTrusted() else { return nil }
        if dockIsCurrent {
            if let tile = tiles.first(where: { $0.name == name }) { return tile.element }
            if let walked = tilesWalkedAt, ContinuousClock.now - walked < .seconds(1) { return nil }
        }
        walkTiles()
        return tiles.first { $0.name == name }?.element
    }

    /// The center of a tile, in AppKit coordinates. One question to the Dock.
    func center(of tile: AXUIElement) -> NSPoint? {
        guard let frame = frame(of: tile) else { return nil }
        return NSPoint(x: frame.midX, y: frame.midY)
    }

    /// Request Accessibility permission if not yet granted.
    func requestAccessIfNeeded() {
        // The value of kAXTrustedCheckOptionPrompt. Swift 6 rejects reading that
        // imported C global as shared mutable state, so the key is spelled out.
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
    }

    /// If `point` (AppKit bottom-left coordinates) is on the Dock tile of one of
    /// the folders in `names`, return that folder's name and the tile's center.
    /// Pure math when the point is outside the Dock; inside it, one frame
    /// question per folder tile. Tiles are matched on the file they stand for,
    /// never their title (see `iconCenter(forLauncherNamed:)`).
    func folderTile(at point: NSPoint, matching names: Set<String>) -> (name: String, center: NSPoint)? {
        guard AXIsProcessTrusted(), !names.isEmpty, isOverDock(point) else { return nil }

        // Kept tiles matched on frame. A systemwide
        // AXUIElementCopyElementAtPosition hit-test does not resolve Dock tiles
        // reliably, so this reads the frames of the tiles the walk found.
        if !dockIsCurrent || tilesWalkedAt == nil { walkTiles() }
        for tile in tiles where names.contains(tile.name) {
            // A tile that has gone is passed over, and made the next lookup walk
            // again. A Dock that did not answer in time stops the lookup, so a
            // busy Dock costs one 0.25s timeout, not one per folder; the
            // launcher's own notification opens the popup anyway.
            guard let itemFrame = frame(of: tile.element) else {
                if lastFrameError == .invalidUIElement { continue }
                return nil
            }
            if itemFrame.insetBy(dx: -2, dy: -2).contains(point) {
                return (tile.name, NSPoint(x: itemFrame.midX, y: itemFrame.midY))
            }
        }
        return nil
    }

    // MARK: - Private

    private var dockIsCurrent: Bool {
        dock.map { !$0.app.isTerminated } ?? false
    }

    /// Whether a click at `point` can be on the Dock: one rect test against the
    /// kept frame. A miss reads the frame again, at most once a second and only
    /// near a screen's bottom or side edge, where a Dock sits: the frame changes
    /// without a restart when the Dock moves to another display, grows or
    /// shrinks, or comes out of hiding.
    private func isOverDock(_ point: NSPoint) -> Bool {
        if dock != nil && !dockIsCurrent { forgetDock() }
        if let frame = dockFrame, frame.insetBy(dx: -8, dy: -8).contains(point) { return true }
        let due = dockFrameReadAt.map { ContinuousClock.now - $0 >= .seconds(1) } ?? true
        guard due, dockFrame == nil || Self.isNearDockEdge(point) else { return false }
        let list = dockList()
        dockFrameReadAt = .now
        dockFrame = list.flatMap(frame(of:))
        return dockFrame?.insetBy(dx: -8, dy: -8).contains(point) ?? false
    }

    private static func isNearDockEdge(_ point: NSPoint) -> Bool {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else { return false }
        let edges = screen.frame
        return point.y - edges.minY < dockReach
            || point.x - edges.minX < dockReach
            || edges.maxX - point.x < dockReach
    }

    /// The running Dock's list of tiles, found again once that Dock has quit.
    private func dockList() -> AXUIElement? {
        if let dock, !dock.app.isTerminated { return dock.list }
        forgetDock()
        guard let app = NSRunningApplication.runningApplications(
            withBundleIdentifier: Self.dockBundleIdentifier
        ).first,
              let list = children(of: Self.timed(AXUIElementCreateApplication(app.processIdentifier)))?.first
        else { return nil }
        let timedList = Self.timed(list)
        dock = (app, timedList)
        return timedList
    }

    /// `forgetDock()` for an element of the kept Dock only. A tile of a Dock that
    /// has since restarted is gone too, but what is kept is already the new
    /// Dock's, and forgetting it would walk the Dock again on every question.
    private func forgetDock(ifItOwns element: AXUIElement) {
        var pid: pid_t = 0
        guard let dock, AXUIElementGetPid(element, &pid) == .success,
              pid == dock.app.processIdentifier else { return }
        forgetDock()
    }

    private func forgetDock() {
        dock = nil
        tiles = []
        tilesWalkedAt = nil
        dockFrame = nil
        dockFrameReadAt = nil
    }

    /// Reads every tile's file and keeps the folder launchers. Keeps nothing
    /// if the Dock stops answering part way. A tile the Dock could not answer
    /// for is skipped, and the walk is not stamped, so the next lookup walks
    /// again: a Dock just restarted fills its list in while it is read.
    private func walkTiles() {
        tiles = []
        tilesWalkedAt = nil
        guard let list = dockList(), let items = children(of: list) else { return }
        var found: [(element: AXUIElement, name: String)] = []
        var complete = true
        for item in items {
            let item = Self.timed(item)
            var value: CFTypeRef?
            switch AXUIElementCopyAttributeValue(item, kAXURLAttribute as CFString, &value) {
            case .success:
                // The file the tile stands for: an app, a folder, or one of
                // our launcher bundles.
                if let url = value as? URL, let name = LauncherGenerator.folderName(forDockURL: url) {
                    found.append((item, name))
                }
            case .cannotComplete:
                return
            case .failure, .invalidUIElement:
                // The Dock could not answer for this tile: it is filling its list in.
                complete = false
            default:
                // Separators and the Trash stand for no file: `.noValue`, measured on
                // macOS 27.3 (2026-12-21).
                continue
            }
        }
        tiles = found
        tilesWalkedAt = complete ? .now : nil
    }

    /// An element's frame in AppKit bottom-left coordinates, position and size
    /// asked in one question. Nil when the Dock does not answer in time or the
    /// element has gone; one of the kept Dock's that has gone drops everything
    /// kept, so the next lookup finds the Dock and its tiles again.
    private func frame(of element: AXUIElement) -> NSRect? {
        var values: CFArray?
        let error = AXUIElementCopyMultipleAttributeValues(
            element, [kAXPositionAttribute, kAXSizeAttribute] as CFArray, .stopOnError, &values
        )
        lastFrameError = error
        if error == .invalidUIElement { forgetDock(ifItOwns: element) }
        guard error == .success, let pair = values as? [AnyObject], pair.count == 2,
              CFGetTypeID(pair[0]) == AXValueGetTypeID(), CFGetTypeID(pair[1]) == AXValueGetTypeID()
        else { return nil }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(pair[0] as! AXValue, .cgPoint, &position),
              AXValueGetValue(pair[1] as! AXValue, .cgSize, &size) else { return nil }
        // AX flips against the PRIMARY screen (the menu bar one), never
        // NSScreen.main: that is the key window's screen, and with two displays
        // of different heights it put every Dock tile off by the difference.
        let screenH = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: position.x, y: screenH - position.y - size.height,
                      width: size.width, height: size.height)
    }

    private func children(of element: AXUIElement) -> [AXUIElement]? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value)
        if error == .invalidUIElement { forgetDock(ifItOwns: element) }
        guard error == .success, let children = value as? [AXUIElement] else { return nil }
        return children
    }

    /// The element, with the 0.25s messaging timeout set on it.
    private static func timed(_ element: AXUIElement) -> AXUIElement {
        AXUIElementSetMessagingTimeout(element, 0.25)
        return element
    }
}
