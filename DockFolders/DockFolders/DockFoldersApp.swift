import SwiftUI
import AppKit

/// A left button press seen by the Dock click tap, in its top-left coordinates.
struct DockPress {
    let location: CGPoint
    /// `CGEvent.timestamp`, nanoseconds.
    let time: UInt64
    /// Command or Control was held.
    let modified: Bool
}

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let store = FolderStore()
    private var mainWindow: NSWindow?

    // AppKit calls these on the main actor. The launch methods do their work
    // before they return, so the will-finish work is done before the
    // did-finish work.

    func applicationWillFinishLaunching(_ notification: Notification) {
        // BrandBook 14.1 / 14.2 / 15.2: force dark mode, override system accent,
        // and set the process name before any window appears.
        NSApp.appearance = NSAppearance(named: .darkAqua)
        UserDefaults.standard.set(0, forKey: "AppleAccentColor")
        ProcessInfo.processInfo.processName = "Imperator DockFolders"
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupDarwinListener()
        consumePendingHandoff()
        UpdateChecker.shared.start()
        // Warm SwiftUI layout, panel and material once so the first real
        // popup skips its one-time setup cost. Largest folder = worst-case
        // layout warmed.
        if let folder = store.folders.max(by: { $0.apps.count < $1.apps.count }) {
            FolderPopupController.shared.prewarm(folder: folder)
        }
        // Every popup icon's bitmap, off the main thread, for each display's
        // scale, so even the first popup draws no workspace icon.
        let apps = store.folders.flatMap(\.apps)
        for scale in Set(NSScreen.screens.map(\.backingScaleFactor)) {
            AppEntry.warmPopupIcons(for: apps, points: PopupIconSize.current.icon, scale: scale)
        }
        setupWakeListener()
        DockIconLocator.shared.requestAccessIfNeeded()
        setupDockClickMonitor()
        // Only bundles whose helper is stale get rewritten; a Dock restart
        // re-harvests their tile icons (regeneration invalidates the Dock's icon
        // cache, which otherwise shows a white tile).
        DockController.shared.maintainLaunchers()
        let showWindow = UserDefaults.standard.object(forKey: "showMainWindow") as? Bool ?? true
        if showWindow && !CommandLine.arguments.contains("--background") {
            showMainWindow()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // After AppKit's own reopen handling, the order this has always had:
        // AppKit can restore a minimized window there, and showMainWindow()
        // gives a window that is not visible a new hosting view.
        Task { showMainWindow() }
        return true
    }

    /// A Dock change still in the queue finishes before the app quits: quit
    /// halfway through a rename and the Dock kept a dead tile. Ten seconds at
    /// most, so a Dock that never answers cannot hold the quit for good.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // A folder arranged since its Dock icon was last drawn is drawn now: its
        // view settles it when arranging ends, and a quit ends nothing.
        store.settleDockIcons()
        guard !DockController.shared.isIdle else { return .terminateNow }
        Task {
            let deadline = ContinuousClock.now + .seconds(10)
            while !DockController.shared.isIdle, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(100))
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func windowWillClose(_ notification: Notification) {
        mainWindow = nil
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            guard url.scheme == "dockfolders", url.host(percentEncoded: false) == "open" else { continue }
            // `pathComponents` is already decoded: decoding again turned a name
            // holding a literal "%41" into "A".
            let name = url.pathComponents.dropFirst().joined(separator: "/")
            guard !name.isEmpty else { continue }
            openFolderPopup(named: name)
        }
    }

    func showMainWindow() {
        if let w = mainWindow, w.isVisible {
            w.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }

        let contentView = ContentView()
            .environment(store)

        let window = mainWindow ?? {
            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 800, height: 500),
                styleMask: [.titled, .closable, .resizable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            w.isReleasedWhenClosed = false
            w.delegate = self
            return w
        }()
        window.contentView = NSHostingView(rootView: contentView)
        window.title = "Imperator DockFolders"
        // The window never gets smaller than ContentView's own minimum, so the sidebar
        // and the detail pane cannot be squeezed and clipped. Set on the window, and
        // applied to a frame restored from an earlier, smaller session too.
        let minimum = ContentView.minimumSize
        window.contentMinSize = minimum
        // Where it was left, or centred the first time: a saved frame is read
        // before the autosave name is set, which would otherwise save the default.
        if mainWindow == nil, !window.setFrameUsingName("MainWindow") { window.center() }
        window.setFrameAutosaveName("MainWindow")
        let current = window.contentLayoutRect.size
        if current.width < minimum.width || current.height < minimum.height {
            window.setContentSize(NSSize(width: max(current.width, minimum.width),
                                         height: max(current.height, minimum.height)))
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        mainWindow = window
    }

    private func setupDarwinListener() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()

        CFNotificationCenterAddObserver(
            center,
            observer,
            { _, observer, _, _, _ in
                guard let ptr = observer else { return }
                let delegate = Unmanaged<AppDelegate>.fromOpaque(ptr).takeUnretainedValue()
                // The Darwin center calls back on the main thread, whichever
                // thread or process posted.
                MainActor.assumeIsolated { delegate.handleDarwinNotification() }
            },
            "com.dockfolders.open" as CFString,
            nil,
            .deliverImmediately
        )
    }

    private var clickTap: CFMachPort?
    /// The folder tile a Command-click went down on, taken from the Dock until
    /// the button comes up.
    var commandClickedTile: (name: String, center: NSPoint)?

    /// Fast path for Dock clicks. The Dock tile click still makes LaunchServices
    /// spawn the launcher (~100ms to popup); this listen-only CGEvent tap sees
    /// the same mouse-up directly, AX-hit-tests the Dock tile and opens the
    /// popup in ~15-25ms. The launcher's Darwin notification arrives later and
    /// is deduped in show(). The tap needs Accessibility; without the grant
    /// tapCreate returns nil and the launcher path serves every click, exactly
    /// as before.
    private func setupDockClickMonitor() {
        let mask = CGEventMask(
            (1 << CGEventType.leftMouseUp.rawValue) |
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.leftMouseDragged.rawValue) |
            (1 << CGEventType.rightMouseDown.rawValue)
        )
        // The tap's run loop source is on the main run loop (below), so the
        // callback runs on the main thread.
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            if let refcon {
                let delegate = Unmanaged<AppDelegate>.fromOpaque(refcon).takeUnretainedValue()
                switch type {
                case .leftMouseUp:
                    let location = event.location
                    let time = event.timestamp
                    let taken = MainActor.assumeIsolated { () -> Bool in
                        FolderPopupController.shared.pressEnded()
                        if let tile = delegate.commandClickedTile {
                            delegate.commandClickedTile = nil
                            delegate.openFolderPopup(named: tile.name, knownIconCenter: tile.center)
                            return true
                        }
                        delegate.handleDockClick(topLeft: location, at: time)
                        return false
                    }
                    if taken { return nil }
                case .leftMouseDragged:
                    if MainActor.assumeIsolated({ delegate.commandClickedTile != nil }) { return nil }
                case .leftMouseDown, .rightMouseDown:
                    let location = event.location
                    let isLeft = type == .leftMouseDown
                    let command = event.flags.contains(.maskCommand) && !event.flags.contains(.maskControl)
                    let press = DockPress(location: location, time: event.timestamp,
                                          modified: !event.flags.intersection([.maskCommand, .maskControl]).isEmpty)
                    let taken = MainActor.assumeIsolated { () -> Bool in
                        if isLeft { delegate.lastLeftMouseDown = press }
                        let screenH = NSScreen.screens.first?.frame.height ?? 0
                        let point = NSPoint(x: location.x, y: screenH - location.y)
                        FolderPopupController.shared.handleGlobalMouseDown(screenPoint: point)
                        // Command-click on a folder's tile: the Dock would show the
                        // launcher in the Finder. The press is kept from the Dock and
                        // opens the popup on release, as a plain click does (Goran,
                        // 2026-12-21). Every other press goes on untouched.
                        guard isLeft, command else { return false }
                        let names = Set(delegate.store.folders.map(\.name))
                        guard let tile = DockIconLocator.shared.folderTile(at: point, matching: names) else { return false }
                        delegate.commandClickedTile = tile
                        return true
                    }
                    if taken { return nil }
                case .tapDisabledByTimeout, .tapDisabledByUserInput:
                    // A press taken from the Dock may have lost its release.
                    MainActor.assumeIsolated {
                        delegate.commandClickedTile = nil
                        delegate.reenableClickTap()
                    }
                default:
                    break
                }
            }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .tailAppendEventTap,
            // Not listen-only: a Command-click on a folder's tile is taken from the
            // Dock (above). Every other event is passed on as it came.
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return }
        clickTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func reenableClickTap() {
        if let tap = clickTap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    /// The last left button press. A mouse-up only counts as a Dock click if
    /// it came up near it, soon, with no modifier key held.
    var lastLeftMouseDown: DockPress?

    /// Held this long, a press on a Dock tile opens the Dock's own menu.
    private static let longPress: UInt64 = 400_000_000

    private func handleDockClick(topLeft: CGPoint, at time: UInt64) {
        // A click presses and releases in one place. A drag that started
        // somewhere else and ended over a tile, such as a page swipe in the
        // popup or a Dock item being rearranged, is not a click on that tile.
        // Nor is a press the Dock takes for itself: Cmd shows the launcher in
        // the Finder, Control and a long press show the Dock's menu. None of
        // them runs the launcher, so the popup
        // stays shut, as it does when the launcher path is the only one.
        guard let down = lastLeftMouseDown, !down.modified,
              time >= down.time, time - down.time < Self.longPress,
              hypot(down.location.x - topLeft.x, down.location.y - topLeft.y) < 12 else { return }
        let screenH = NSScreen.screens.first?.frame.height ?? 0
        let point = NSPoint(x: topLeft.x, y: screenH - topLeft.y)
        let names = Set(store.folders.map(\.name))
        guard let tile = DockIconLocator.shared.folderTile(at: point, matching: names) else { return }
        openFolderPopup(named: tile.name, knownIconCenter: tile.center)
    }

    /// Holds the wake observer for the app's lifetime: an observation ends
    /// when its token is released.
    private var wakeObservation: NotificationCenter.ObservationToken?

    private func setupWakeListener() {
        wakeObservation = NSWorkspace.shared.notificationCenter.addObserver(
            of: NSWorkspace.self, for: .didWake
        ) { [weak self] _ in
            self?.store.reload()
        }
    }

    /// Consume a handoff the launcher wrote while we were still starting up.
    /// Darwin notifications are not queued: a launcher that starts the app and
    /// posts immediately loses the notification if it lands before
    /// setupDarwinListener() has run, which left the first Dock click after
    /// login without a popup. The launcher script therefore no longer waits and
    /// notifies on a cold start -- it writes the handoff file, starts the app,
    /// and this reads it as soon as the listener is in place.
    private func consumePendingHandoff() {
        let path = "/tmp/dockfolders_open"
        guard let mtime = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date else { return }
        // Only act on a fresh click; a stale file from an old crashed click
        // must not pop a folder when the app is launched manually later.
        if Date().timeIntervalSince(mtime) < 10 {
            handleDarwinNotification()
        } else {
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    private func handleDarwinNotification() {
        let path = "/tmp/dockfolders_open"
        guard let content = try? String(contentsOf: URL(filePath: path), encoding: .utf8) else { return }
        try? FileManager.default.removeItem(atPath: path)

        let parts = content.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: "\n")
        guard let folderName = parts.first, !folderName.isEmpty else { return }

        var mousePos: NSPoint?
        if parts.count >= 3,
           let mx = Double(parts[1]),
           let my = Double(parts[2]) {
            // CGEvent coordinates flip against the primary screen, as in the
            // two paths above; NSScreen.main is the key window's screen.
            let screenH = NSScreen.screens.first?.frame.height ?? 0
            mousePos = NSPoint(x: mx, y: screenH - my)
        }

        openFolderPopup(named: folderName, mousePosition: mousePos)
    }

    private func openFolderPopup(named folderName: String, mousePosition: NSPoint? = nil,
                                 knownIconCenter: NSPoint? = nil) {
        // The launcher's notification after the event tap already opened this
        // popup, or after the click that closed it: nothing to look up.
        guard !FolderPopupController.shared.isEcho(folderName: folderName) else { return }
        guard let folder = store.folders.first(where: { $0.name == folderName })
                ?? store.loadFolder(named: folderName) else { return }

        // Exact dock icon position: already known from the click monitor's AX
        // hit-test, otherwise one Accessibility lookup. Passed through to show()
        // so it never repeats the AX round-trip.
        let iconCenter = knownIconCenter
            ?? DockIconLocator.shared.iconCenter(forLauncherNamed: folderName)
        let position = iconCenter ?? mousePosition ?? NSEvent.mouseLocation

        FolderPopupController.shared.show(
            folder: folder,
            mousePosition: position,
            iconCenter: iconCenter
        )
    }
}

@main
struct DockFoldersApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        // The app shows no menu bar icon, and its windows are built in
        // AppDelegate rather than by a scene, which leaves SwiftUI nothing to
        // hang the main menu on: with only a Settings scene the app gets no
        // menu bar at all, so there is no Settings… item, no Cmd-comma, and
        // NSApp.activate stops bringing the app forward. This scene exists for
        // that menu alone. isInserted is a constant false, so nothing is ever
        // put in the menu bar.
        MenuBarExtra("Imperator DockFolders", systemImage: "square.grid.2x2", isInserted: .constant(false)) {
            EmptyView()
        }

        Settings {
            SettingsView()
                .environment(appDelegate.store)
        }
        .windowResizability(.contentSize)
    }
}
