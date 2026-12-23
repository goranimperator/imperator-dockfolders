import AppKit

/// A folder's tile in the Dock, by the folder's name, and its frame in AppKit's coordinates.
struct FolderTile {
    let name: String
    let frame: NSRect
}

/// Hears the clicks on the folders in the Dock, so a popup opens at once and not first when macOS has
/// started the launcher. Needs Accessibility. Without it the launcher serves every click.
///
/// What it hears comes from `ClickTaps`, in order, after the event has gone on to its app. Nothing
/// waits for what is done here, with one exception: `tile(at:)` for a Command-press near the Dock.
final class DockClickListener {
    private let tileAt: (NSPoint) -> FolderTile?
    private let pressed: (_ point: NSPoint, _ time: UInt64) -> Void
    private let released: () -> Void
    private let clicked: (FolderTile) -> Void

    private var taps: ClickTaps?
    private var lastPress: DockPress?

    /// `pressed` gets every press, with `CGEvent.timestamp`, `released` every release of the left
    /// button, and `clicked` the tile of a click that is over.
    init(tileAt: @escaping (NSPoint) -> FolderTile?, pressed: @escaping (NSPoint, UInt64) -> Void,
         released: @escaping () -> Void, clicked: @escaping (FolderTile) -> Void) {
        self.tileAt = tileAt
        self.pressed = pressed
        self.released = released
        self.clicked = clicked
    }

    /// Starts listening if the app is allowed to and does not already. Cheap, so it is asked again
    /// whenever the grant can have come: macOS does not tell.
    func startIfAllowed() {
        guard SystemAccess.hasAccessibility, taps?.areOn != true else { return }
        taps?.stop()
        taps = ClickTaps(for: self)
    }

    fileprivate func heardPress(_ press: DockPress, ofLeft isLeft: Bool) {
        if isLeft { lastPress = press }
        pressed(NSPoint(fromTopLeft: press.location), press.time)
    }

    /// `taken` is the tile of a Command-click that was kept from the Dock.
    fileprivate func heardRelease(_ release: DockPress, taken: FolderTile?) {
        released()
        if let taken {
            clicked(taken)
        } else if let lastPress, lastPress.isClick(releasedAt: release.location, time: release.time),
                  let tile = tile(at: release.location) {
            clicked(tile)
        }
    }

    fileprivate func tile(at point: CGPoint) -> FolderTile? {
        tileAt(NSPoint(fromTopLeft: point))
    }

    /// The system switched the listener off: it waited for an answer, or the grant is gone.
    fileprivate func heardThatItIsOff() {
        if SystemAccess.hasAccessibility {
            taps?.switchOn()
        } else {
            taps?.stop()
            taps = nil
        }
    }
}

// Mouse events and Accessibility count from the top left of the primary screen, AppKit from its bottom
// left. The primary screen is `screens.first`, never `NSScreen.main`, the key window's: with two displays
// of different heights that put every Dock tile off by the difference.

extension NSPoint {
    init(fromTopLeft point: CGPoint, screenHeight: CGFloat = NSScreen.screens.first?.frame.height ?? 0) {
        self.init(x: point.x, y: screenHeight - point.y)
    }
}

extension NSRect {
    init(fromTopLeft rect: CGRect, screenHeight: CGFloat = NSScreen.screens.first?.frame.height ?? 0) {
        self.init(x: rect.minX, y: screenHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

/// The two event taps, on a thread of their own.
///
/// They can keep an event, which is how a Command-click on a folder's tile is kept from the Dock: it
/// would show the launcher in the Finder, and the app opens the popup instead (Goran, 2026-12-21).
/// Every app waits for the answer of such a tap. So the thread answers without the main thread, which
/// can be busy, but in one case: a press with Command held, where a Dock can be. That one waits 0.3 s
/// at most. Drags are heard only while a press is taken.
private nonisolated final class ClickTaps: @unchecked Sendable {
    private weak let listener: DockClickListener?
    // Set in the initializer, and not after.
    private var clicks: CFMachPort!
    private var drags: CFMachPort!
    private var loop: CFRunLoop!
    /// Only the thread touches it, so only the thread decides that a press is taken.
    private var click = TakenClick<FolderTile>()

    /// Nil when the system refuses a tap.
    @MainActor
    init?(for listener: DockClickListener) {
        self.listener = listener
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let drags = SystemAccess.mouseTap(for: [.leftMouseDragged], Self.hearDrag, me) else { return nil }
        // A tap is on from the start.
        CGEvent.tapEnable(tap: drags, enable: false)
        guard let clicks = SystemAccess.mouseTap(for: [.leftMouseDown, .leftMouseUp, .rightMouseDown], Self.hearClick, me) else {
            CFMachPortInvalidate(drags)
            return nil
        }
        self.drags = drags
        self.clicks = clicks

        // Clicks wait from here until the thread runs, well under a millisecond.
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            loop = CFRunLoopGetCurrent()
            for tap in [self.clicks!, self.drags!] {
                CFRunLoopAddSource(loop, CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
            }
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "Clicks in the Dock"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
    }

    var areOn: Bool { CGEvent.tapIsEnabled(tap: clicks) }

    func switchOn() { CGEvent.tapEnable(tap: clicks, enable: true) }

    func stop() {
        CFMachPortInvalidate(clicks)
        CFMachPortInvalidate(drags)
        CFRunLoopStop(loop)
    }

    // Not written where they are used: a closure in the initializer would belong to the main actor,
    // and trap on the thread that calls it.
    private static let hearClick: CGEventTapCallBack = { _, type, event, me in
        let taps = Unmanaged<ClickTaps>.fromOpaque(me!).takeUnretainedValue()
        return taps.keeps(type, event) ? nil : Unmanaged.passUnretained(event)
    }
    private static let hearDrag: CGEventTapCallBack = { _, type, event, me in
        let taps = Unmanaged<ClickTaps>.fromOpaque(me!).takeUnretainedValue()
        return type == .leftMouseDragged && taps.click.isTaken ? nil : Unmanaged.passUnretained(event)
    }

    /// Tells the listener of the event, and answers whether to keep it from its app.
    private func keeps(_ type: CGEventType, _ event: CGEvent) -> Bool {
        let wasTaken = click.isTaken
        defer { if click.isTaken != wasTaken { CGEvent.tapEnable(tap: drags, enable: click.isTaken) } }
        switch type {
        case .leftMouseDown, .rightMouseDown:
            let press = DockPress(event), isLeft = type == .leftMouseDown
            DispatchQueue.main.async { [listener] in listener?.heardPress(press, ofLeft: isLeft) }
            guard isLeft else { return false }
            let asks = event.flags.contains(.maskCommand) && !event.flags.contains(.maskControl)
                && DockEdge.isNear(eventAt: press.location)
            return click.press(on: asks ? tile(at: press.location) : nil)
        case .leftMouseUp:
            let release = DockPress(event), taken = click.release()
            DispatchQueue.main.async { [listener] in listener?.heardRelease(release, taken: taken) }
            return taken != nil
        default:
            // The system switched the tap off, and there is no event. The release of a taken press can
            // be missed.
            click.drop()
            DispatchQueue.main.async { [listener] in listener?.heardThatItIsOff() }
            return false
        }
    }

    /// The main thread's answer, or nil when it takes longer than a click may be held. A late one
    /// is thrown away.
    private func tile(at point: CGPoint) -> FolderTile? {
        final class Answer: @unchecked Sendable {
            let given = DispatchSemaphore(value: 0)
            var tile: FolderTile?
        }
        let answer = Answer()
        DispatchQueue.main.async { [listener] in
            answer.tile = listener?.tile(at: point)
            answer.given.signal()
        }
        return answer.given.wait(timeout: .now() + .milliseconds(300)) == .success ? answer.tile : nil
    }
}

// MARK: - Rules

/// A press or release of a mouse button, in the events' own coordinates: from the top left.
nonisolated struct DockPress {
    let location: CGPoint
    /// `CGEvent.timestamp`: nanoseconds since the Mac started.
    let time: UInt64
    /// Command or Control was held.
    let modified: Bool

    /// Held this long, a press on a Dock tile opens the Dock's own menu.
    private static let longPress: UInt64 = 400_000_000

    /// Whether a release makes this press a click that has the Dock run the launcher. A click
    /// presses and releases in one place: a drag that ends over a tile, such as a page swipe in the
    /// popup or a Dock item being rearranged, is none. Nor is a press the Dock takes for itself:
    /// Command shows the launcher in the Finder, Control and a long press show the Dock's menu.
    func isClick(releasedAt point: CGPoint, time released: UInt64) -> Bool {
        !modified && released >= time && released - time < Self.longPress
            && hypot(location.x - point.x, location.y - point.y) < 12
    }
}

nonisolated extension DockPress {
    init(_ event: CGEvent) {
        self.init(location: event.location, time: event.timestamp,
                  modified: !event.flags.intersection([.maskCommand, .maskControl]).isEmpty)
    }
}

/// A click taken from the Dock, from its press to its release.
nonisolated struct TakenClick<Tile> {
    private var tile: Tile?

    var isTaken: Bool { tile != nil }

    /// A press, on a tile to take or on nothing of the app's. True when it is taken. Either way an
    /// earlier one is over, so that a lost release never costs another click its own.
    mutating func press(on tile: Tile?) -> Bool {
        self.tile = tile
        return isTaken
    }

    /// The release: the tile when it belongs to a press that was taken, and then it is taken too.
    mutating func release() -> Tile? {
        defer { tile = nil }
        return tile
    }

    mutating func drop() { tile = nil }
}

/// Where a Dock can be: near the bottom or a side of a display.
nonisolated enum DockEdge {
    /// Its largest tiles, magnified, with room to spare.
    private static let reach: CGFloat = 300

    /// `bottom` is the display's lower edge, `maxY` where y grows downwards and `minY` where not.
    static func isNear(_ point: CGPoint, of display: CGRect, bottom: CGFloat) -> Bool {
        abs(point.y - bottom) < reach || point.x - display.minX < reach || display.maxX - point.x < reach
    }

    /// For a mouse event's point, on the display that holds it.
    static func isNear(eventAt point: CGPoint) -> Bool {
        var display = CGDirectDisplayID(), count: UInt32 = 0
        guard CGGetDisplaysWithPoint(point, 1, &display, &count) == .success, count == 1 else { return false }
        let bounds = CGDisplayBounds(display)
        return isNear(point, of: bounds, bottom: bounds.maxY)
    }
}
