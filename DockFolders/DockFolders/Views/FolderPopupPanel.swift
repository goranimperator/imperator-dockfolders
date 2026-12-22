import SwiftUI
import AppKit

nonisolated struct PopupShape: Shape {
    /// 16pt with a continuous curve: the window corner radius of macOS 27, which
    /// gives every window the same one (BrandBook 13). Passed as 16, not 16.75:
    /// the popup is clipped by exact paths (the layer mask and `glassEffect(in:)`),
    /// and 16.75 is for an `NSVisualEffectView` layer corner. The menu bar panels
    /// use 18.25 with a circular curve; that value is for `MenuBarPanel` only.
    static let brandCornerRadius: CGFloat = 16

    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        // Match macOS dock tooltip arrow style
        let arrowH: CGFloat = 5
        let arrowW: CGFloat = 12
        let body = CGRect(x: 0, y: 0, width: rect.width, height: rect.height - arrowH)
        // The arrow is always at the centre: a panel clamped against a screen
        // edge points beside its tile. A continuous corner bends in further
        // than its radius, so the arrow is kept that much further from the
        // ends of the bottom edge.
        let inset = cornerRadius * 1.3 + arrowW / 2
        let tipX = min(max(rect.width / 2, inset), rect.width - inset)

        // Starts a point inside the body so the union leaves no seam, and is
        // widened by the same slope there, so the arrow still measures arrowW
        // where it leaves the body.
        let overlap: CGFloat = 1
        let halfBase = arrowW / 2 * (arrowH + overlap) / arrowH
        var arrow = Path()
        arrow.move(to: CGPoint(x: tipX - halfBase, y: body.maxY - overlap))
        arrow.addLine(to: CGPoint(x: tipX, y: rect.height))
        arrow.addLine(to: CGPoint(x: tipX + halfBase, y: body.maxY - overlap))
        arrow.closeSubpath()

        return RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .path(in: body)
            .union(arrow)
    }
}

/// What the folder panel is made of. Stored as the raw value under
/// `popupBackground`. Dark frost is the default.
enum PopupBackground: String, CaseIterable, Identifiable {
    case glass, frost, darkFrost

    static let storageKey = "popupBackground"
    static let `default` = PopupBackground.darkFrost

    var id: String { rawValue }

    var title: String {
        switch self {
        case .glass: "Glass"
        case .frost: "Frost"
        case .darkFrost: "Dark frost"
        }
    }
}

/// Icon size in the folder panel. S is the default. (M is the size the popup had
/// before sizes existed.) The
/// cell width follows the icon so names keep the same room under it, and the
/// panel grows or shrinks with it. Stored as the raw value under `popupIconSize`.
enum PopupIconSize: String, CaseIterable, Identifiable {
    case xs, s, m, l, xl

    static let storageKey = "popupIconSize"
    static let `default` = PopupIconSize.s

    /// The size chosen in Settings, for code outside a view.
    static var current: PopupIconSize {
        UserDefaults.standard.string(forKey: storageKey).flatMap(PopupIconSize.init(rawValue:)) ?? .default
    }

    var id: String { rawValue }

    var title: String { rawValue.uppercased() }

    var icon: CGFloat {
        switch self {
        case .xs: 40
        case .s: 52
        case .m: 64
        case .l: 76
        case .xl: 88
        }
    }

    var labelFont: CGFloat {
        switch self {
        case .xs: 9
        case .s: 10
        case .m: 11
        case .l: 12
        case .xl: 13
        }
    }

    /// The folder name at the top. Only the two smallest sizes shrink it: a 20pt
    /// title over a 224pt-wide panel crowds the icons.
    var headerFont: CGFloat {
        switch self {
        case .xs: 16
        case .s: 18
        case .m, .l, .xl: 20
        }
    }

    /// Space between the folder name and the first row. Not constant, because
    /// the icon art sits inside its frame with a margin that grows with the
    /// icon: this is measured per size so the name looks centred between the
    /// top edge of the panel and the first row of icons. It goes below zero for
    /// the large sizes, where the margin on its own is more than the gap.
    var headerGap: CGFloat {
        switch self {
        case .xs: 3
        case .s: 2
        case .m: 0
        case .l: -1
        case .xl: -2
        }
    }

    /// The width of one cell, and of the empty placeholder that keeps a short
    /// page aligned.
    var cellWidth: CGFloat {
        switch self {
        case .xs: 60
        case .s: 72
        case .m: 88
        case .l: 104
        case .xl: 120
        }
    }

    /// Names stay 4pt inside the cell on both sides.
    var labelWidth: CGFloat { cellWidth - 4 }
}

class PopupPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// One notch above pop-up menus, so the Dock's own label for the clicked
    /// tile sits under the panel. Shared by every place a panel is made.
    static let level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)

    var onScrollEvent: ((NSEvent) -> Void)?

    /// Liquid Glass only looks like glass in a window AppKit calls active, and
    /// this panel never is: the app is not frontmost and the panel is
    /// nonactivating. Answering yes to these two private questions keeps the
    /// lens look. If a later macOS stops asking, the glass falls back to
    /// frosted and nothing breaks.
    @objc(_hasActiveAppearance) func popupHasActiveAppearance() -> Bool { true }
    @objc(_hasActiveAppearanceIgnoringKeyFocus) func popupHasActiveAppearanceIgnoringKeyFocus() -> Bool { true }

    override func scrollWheel(with event: NSEvent) {
        onScrollEvent?(event)
    }

    /// The popup's panel, made the same way by `prewarm(folder:)` and `show`.
    static func make() -> PopupPanel {
        let p = PopupPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.level = level
        p.backgroundColor = .clear
        p.isOpaque = false
        // No window shadow: it follows what is drawn into the window, the glass is
        // not, so the shadow came out as a square-cornered rectangle around the
        // rounded panel.
        p.hasShadow = false
        p.animationBehavior = .none
        p.acceptsMouseMovedEvents = true
        return p
    }
}

@MainActor
class FolderPopupController {
    static let shared = FolderPopupController()

    private var panel: PopupPanel?
    private var cachedPanel: PopupPanel?
    private var mouseMoveMonitor: Any?
    private var keyMonitor: Any?
    private var dismissTimer: Timer?
    private var currentFolderName: String?
    private var lastDismissedFolder: String?
    private var lastDismissTime: ContinuousClock.Instant?
    /// The last dismiss came from a mouse-down whose button is still held.
    private var dismissedByHeldPress = false
    private var lastShowTime: ContinuousClock.Instant?
    /// The same moment on the clock of `CGEvent.timestamp`.
    private var shownAt: UInt64 = 0
    private var currentPanelWidth: CGFloat = 0
    /// The screen the popup opened on: the one holding the Dock icon that was
    /// clicked. Never `NSScreen.main`, which is the screen with the key window
    /// and has nothing to do with where the Dock is.
    private var currentScreen: NSScreen?
    /// Set when a click-and-drag swipe starts in the popup. A swipe can end with
    /// the pointer past the panel's side; the popup then stays open until the
    /// pointer has been back inside, instead of closing mid page turn.
    private var swipeKeepsOpen = false
    /// The clicked folder's Dock tile, found once in show(). While the popup is
    /// open only its frame is read, to follow it as the Dock magnifies.
    private var trackedTile: AXUIElement?
    private var lastTileRead: ContinuousClock.Instant?
    /// When the tracked tile was last looked up again, by `findTileAgain()`.
    private var lastTileLookup: ContinuousClock.Instant?
    private var trailingTileRead: Task<Void, Never>?

    private static func screen(containing point: NSPoint?) -> NSScreen? {
        guard let point else { return nil }
        return NSScreen.screens.first { $0.frame.contains(point) }
    }

    /// Dismissal for clicks outside the popup. Fed mouse-downs by
    /// `DockClickListener` (an NSEvent global monitor cannot see clicks in
    /// the app's own windows nor synthetic events; an event tap sees everything,
    /// so clicks inside the panel are filtered here by frame). `time` is
    /// `CGEvent.timestamp`.
    func handleMouseDown(screenPoint: NSPoint, at time: UInt64) {
        guard let panel, panel.isVisible else { return }
        // Nothing waits for this, so when the app is busy the launcher's notice can overtake the press
        // of the same click. That press must not close the popup it opened. Five seconds, so that a
        // clock that differs could not make the popup deaf.
        if time < shownAt, shownAt - time < 5_000_000_000 { return }
        if !panel.frame.insetBy(dx: -1, dy: -1).contains(screenPoint) {
            dismiss()
            dismissedByHeldPress = true
        }
    }

    /// The button came up. A popup the same press closed on its way down counts
    /// as closed now, so the toggle window starts at the release: timed from the
    /// press, a click held longer than the window reopened the popup it closed.
    func pressEnded() {
        guard dismissedByHeldPress else { return }
        dismissedByHeldPress = false
        lastDismissTime = .now
    }

    /// Warm the machinery the first popup would otherwise pay for: the panel,
    /// one SwiftUI layout pass (fittingSize) and the glass background. The
    /// panel is parked in cachedPanel and its content discarded, so nothing is
    /// shown. Called once at app launch; measured ~30ms saved on the first
    /// click after login.
    func prewarm(folder: DockFolder) {
        guard panel == nil, cachedPanel == nil else { return }

        let p = PopupPanel.make()
        let pages = FolderPopupView.pages(of: folder)
        let hostingView = NSHostingView(rootView: FolderPopupView(
            folder: folder,
            pages: pages,
            labels: DockFoldersPath.loadLabels(in: folder.url),
            scale: NSScreen.screens.first?.backingScaleFactor ?? 2,
            pager: PopupPager(pageCount: pages.count)
        ))
        _ = hostingView.fittingSize
        p.contentView = hostingView
        p.contentView = nil
        cachedPanel = p
    }

    /// Whether a request to open `folderName` is an echo of the click that just
    /// opened or closed it. One Dock click reaches the app twice when the event
    /// tap is active: from the tap at mouse-up (fast path) and ~100-200ms later
    /// from the launcher's Darwin notification. Asked before anything looks the
    /// folder or its Dock tile up, so an echo costs nothing.
    func isEcho(folderName: String) -> Bool {
        let now = ContinuousClock.now
        // Toggle: the same folder was just dismissed (its Dock icon clicked
        // again). A time window, never consumed by the first echo: 0.35s
        // outlasts both echoes but not a deliberate re-click.
        if lastDismissedFolder == folderName,
           let dismissed = lastDismissTime, now - dismissed < .milliseconds(350) {
            return true
        }
        // Dedup: the popup for this folder is already up and fresh.
        if currentFolderName == folderName, panel?.isVisible == true,
           let shown = lastShowTime, now - shown < .seconds(1) {
            return true
        }
        return false
    }

    /// `iconCenter` is the AX dock-icon position the caller already looked up;
    /// passing it avoids a second Accessibility round-trip here. `.some(nil)`
    /// means "caller checked, AX unavailable"; omitting it falls back to a
    /// local lookup for any future call sites that have not done one.
    func show(folder: DockFolder, mousePosition: NSPoint, iconCenter: NSPoint?? = nil) {
        guard !isEcho(folderName: folder.name) else { return }

        closePanel()

        let panel = cachedPanel ?? PopupPanel.make()
        cachedPanel = nil

        // Use AX icon position for initial placement (same as tracking)
        let resolvedIconCenter = iconCenter ?? DockIconLocator.shared.iconCenter(forLauncherNamed: folder.name)
        let initialX: CGFloat
        let iconCenterY: CGFloat?
        if let iconCenter = resolvedIconCenter {
            initialX = iconCenter.x
            iconCenterY = iconCenter.y
        } else {
            initialX = mousePosition.x
            iconCenterY = nil
        }

        // The icon says which screen the Dock is on; the click position is the
        // fallback when Accessibility is not granted.
        let screen = Self.screen(containing: resolvedIconCenter)
            ?? Self.screen(containing: mousePosition)
            ?? NSScreen.screens[0]
        currentScreen = screen

        // One view per show, measured once. The arrow is drawn at the centre
        // by PopupShape, so nothing in the view waits for the measured width.
        let pages = FolderPopupView.pages(of: folder)
        let pager = PopupPager(pageCount: pages.count)
        pager.onSwipeStart = { [weak self] in self?.swipeKeepsOpen = true }
        pager.onOpen = { [weak self] app in
            NSWorkspace.shared.open(app.url)
            self?.dismiss()
        }
        let iconSize = PopupIconSize.current
        let hostingView = NSHostingView(rootView: FolderPopupView(
            folder: folder,
            pages: pages,
            labels: DockFoldersPath.loadLabels(in: folder.url),
            scale: screen.backingScaleFactor,
            pager: pager
        ))
        let fittingSize = hostingView.fittingSize
        let panelWidth = ceil(fittingSize.width)
        let panelHeight = ceil(fittingSize.height)
        panel.contentView = hostingView

        // Liquid Glass draws a faint shadow of its own that fills the whole
        // window rectangle, square corners and all. A layer mask cuts everything,
        // glass included, to the popup's own outline.
        let outline = PopupShape(cornerRadius: PopupShape.brandCornerRadius)
            .path(in: CGRect(x: 0, y: 0, width: panelWidth, height: panelHeight))
        let mask = CAShapeLayer()
        mask.path = outline.cgPath
        hostingView.wantsLayer = true
        hostingView.layer?.mask = mask

        // Position: arrow tip just above the dock icon top edge.
        // AX iconCenter.y is the icon's vertical center. Icons are ~48px tall.
        // Arrow tip = iconCenter.y + 26 (half icon + 2px gap)
        let arrowTipY: CGFloat
        if let iconY = iconCenterY {
            arrowTipY = iconY + 25
        } else {
            arrowTipY = screen.frame.origin.y + 60
        }
        var origin = NSPoint(
            x: initialX - panelWidth / 2 + 1,
            y: arrowTipY
        )

        origin.x = max(screen.frame.origin.x + 4, min(origin.x, screen.frame.maxX - panelWidth - 4))
        origin.y = max(screen.frame.origin.y + 4, min(origin.y, screen.frame.maxY - panelHeight - 4))

        panel.setFrame(NSRect(origin: origin, size: NSSize(width: panelWidth, height: panelHeight)), display: true)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        panel.makeKey()

        // One page per gesture, from a trackpad or a plain mouse wheel.
        var swipe = PageSwipeAccumulator()
        panel.onScrollEvent = { event in
            switch swipe.direction(for: event) {
            case -1: pager.step(-1)
            case 1: pager.step(1)
            default: break
            }
        }

        currentFolderName = folder.name
        currentPanelWidth = panelWidth
        lastShowTime = .now
        shownAt = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        self.panel = panel

        // Bitmaps for the icons this popup could not draw from one yet: a new
        // app, another size or another display. The next open draws them.
        AppEntry.warmPopupIcons(for: folder.apps, points: iconSize.icon, scale: screen.backingScaleFactor)

        // Track mouse movement to follow dock icon position. Only a tile that
        // was found can be followed.
        if resolvedIconCenter != nil {
            trackedTile = DockIconLocator.shared.tile(forFolderNamed: folder.name)
        }
        if trackedTile != nil {
            mouseMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
                self?.pointerMoved()
            }
        }

        // Timer-based dismiss: check mouse position every 200ms (reliable even when Dock captures events).
        // A run-loop timer in the default mode, on the main run loop, so it fires on the main thread.
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkMouseDismiss() }
        }
        RunLoop.main.add(timer, forMode: .default)
        dismissTimer = timer
        // Sees keys typed in the app's own windows only. `makeKey()` above is what brings Escape
        // here: the panel has the keyboard also while another app is in front.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.dismiss() }
            return event
        }
    }

    /// Mouse moves come far faster than the screen redraws, so the tile is read
    /// at most once a frame, and once more after the last move so the popup
    /// ends where the tile does.
    private func pointerMoved() {
        let interval = Duration.seconds(currentScreen?.minimumRefreshInterval ?? 1.0 / 60)
        let now = ContinuousClock.now
        guard let last = lastTileRead, now - last < interval else {
            updatePanelPosition()
            return
        }
        guard trailingTileRead == nil else { return }
        trailingTileRead = Task { [weak self] in
            try? await Task.sleep(for: last + interval - now)
            guard !Task.isCancelled, let self else { return }
            trailingTileRead = nil
            updatePanelPosition()
        }
    }

    private func updatePanelPosition() {
        lastTileRead = .now
        guard let panel = panel,
              let tile = trackedTile,
              let iconCenter = DockIconLocator.shared.center(of: tile) ?? findTileAgain()
        else { return }

        // Looked up per move, not cached: the Dock moves to whichever display
        // it is summoned on.
        let screen = Self.screen(containing: iconCenter) ?? currentScreen ?? NSScreen.screens[0]
        var newX = iconCenter.x - currentPanelWidth / 2
        newX = max(screen.frame.origin.x + 4, min(newX, screen.frame.maxX - currentPanelWidth - 4))

        var frame = panel.frame
        frame.origin.x = newX
        panel.setFrame(frame, display: false)
    }

    /// The tracked tile stopped answering: the Dock restarted while the popup
    /// was open. Looks the folder's tile up again, at most once a second, since
    /// a lookup can walk the whole Dock.
    private func findTileAgain() -> NSPoint? {
        guard let name = currentFolderName else { return nil }
        if let last = lastTileLookup, ContinuousClock.now - last < .seconds(1) { return nil }
        lastTileLookup = .now
        guard let tile = DockIconLocator.shared.tile(forFolderNamed: name) else { return nil }
        trackedTile = tile
        return DockIconLocator.shared.center(of: tile)
    }

    private func checkMouseDismiss() {
        guard let panel = panel else { return }
        // A click-and-drag page swipe can carry the pointer past the panel's
        // side. Wait for the button to come up before deciding.
        if NSEvent.pressedMouseButtons & 1 != 0 { return }
        let mouse = NSEvent.mouseLocation
        let panelFrame = panel.frame

        // Keep open if mouse is inside the popup panel (with small margin)
        let expandedPanel = panelFrame.insetBy(dx: -8, dy: -8)
        if expandedPanel.contains(mouse) {
            swipeKeepsOpen = false
            return
        }
        if swipeKeepsOpen { return }

        // Keep open if mouse is in the dock area (below the panel)
        if mouse.y < panelFrame.minY {
            let screen = currentScreen ?? panel.screen ?? NSScreen.screens[0]
            if mouse.y >= screen.frame.origin.y { return }
        }

        // Mouse is above the panel or far to the sides: dismiss
        dismiss()
    }

    func dismiss() {
        guard let p = panel else { return }

        lastDismissedFolder = currentFolderName
        lastDismissTime = .now

        p.orderOut(nil)
        // Drops the view tree while the panel waits hidden, with the folder's
        // icons and its pager. show() builds a fresh hosting view each time.
        p.contentView = nil

        cachedPanel = p
        panel = nil
        currentFolderName = nil
        swipeKeepsOpen = false
        removeMonitors()
    }

    private func closePanel() {
        if let p = panel {
            p.orderOut(nil)
            cachedPanel = p
        }
        panel = nil
        currentFolderName = nil
        // Or the next popup would ignore the pointer leaving it, as after a swipe.
        swipeKeepsOpen = false
        removeMonitors()
    }

    private func removeMonitors() {
        if let m = mouseMoveMonitor { NSEvent.removeMonitor(m); mouseMoveMonitor = nil }
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
        dismissTimer?.invalidate(); dismissTimer = nil
        trailingTileRead?.cancel(); trailingTileRead = nil
        trackedTile = nil
        lastTileRead = nil
        lastTileLookup = nil
    }
}

/// The popup's paging, kept out of the views that only draw. A drag event
/// re-runs the page strip alone, the one view that reads `dragOffset`; a page
/// turn re-runs the strip, the dots and, when it reaches a page not drawn yet,
/// the pages, but no cell; a hover re-runs its own cell. With the hover and the
/// offset on the popup's root, every hover change and every drag event rebuilt
/// the whole popup: header, glass and every cell on every page.
@Observable
final class PopupPager {
    let pageCount: Int
    private(set) var currentPage = 0
    /// Horizontal follow while a click-and-drag swipe is in progress.
    private(set) var dragOffset: CGFloat = 0
    /// The pages drawn so far: the first and the next, then every page a turn
    /// reaches or passes, with its neighbours. The rest are laid out, so the
    /// grid keeps the height of its tallest page, but not drawn. A jump by the
    /// dots draws the pages it slides past, so they never pass by empty.
    private(set) var drawnPages: ClosedRange<Int>

    /// Set once a press has travelled far enough to be a swipe rather than a
    /// click, so releasing it turns the page instead of launching an app.
    @ObservationIgnored private(set) var isSwiping = false
    /// True while a page animation is in flight. Hover is ignored during that
    /// window: cells slide under a stationary pointer, so onHover fires
    /// repeatedly mid-animation and its 0.12s curve then competes with the
    /// 0.25s page animation for the same cell's position -- which slid a label
    /// away from its own icon.
    @ObservationIgnored private(set) var isPaging = false
    /// Bumped by every page turn, so only the latest turn's timer clears
    /// isPaging. A plain timer from an earlier turn cleared it mid-way through
    /// a later one.
    @ObservationIgnored private var pagingGeneration = 0
    /// Clears the hover of the cell the pointer is on. A page turn or a swipe
    /// calls it: the pointer can sit still while the cell under it slides away,
    /// so onHover never fires and the highlight would stay stuck on an app that
    /// is no longer on screen.
    @ObservationIgnored var endHover: (() -> Void)?
    @ObservationIgnored var onSwipeStart: () -> Void = {}
    @ObservationIgnored var onOpen: (AppEntry) -> Void = { _ in }

    /// How far a press travels before it stops being a click.
    static let swipeSlop: CGFloat = 6
    static let pageTurn = Animation.interactiveSpring(response: 0.35, dampingFraction: 0.86)

    init(pageCount: Int) {
        self.pageCount = pageCount
        drawnPages = 0...min(1, max(pageCount - 1, 0))
    }

    /// One page back or forward, from the wheel or a trackpad swipe.
    func step(_ delta: Int) {
        let target = currentPage + delta
        guard target >= 0, target < pageCount else { return }
        turn(to: target)
    }

    /// Click and drag sideways, the way the pages move under a finger on a
    /// phone. Ported from Imperator MenuBarFolders.
    func dragChanged(_ value: DragGesture.Value) {
        if !isSwiping && abs(value.translation.width) > Self.swipeSlop {
            isSwiping = true
            clearHover()
            onSwipeStart()
        }
        guard isSwiping else { return }
        dragOffset = PageSwipe.follow(value.translation.width, page: currentPage, pageCount: pageCount)
    }

    /// Ends a swipe and turns the page if it went far or fast enough. Returns
    /// false when the press never became a swipe, so a cell can take it as a
    /// click.
    @discardableResult
    func dragEnded(_ value: DragGesture.Value, pageWidth: CGFloat) -> Bool {
        guard isSwiping else { return false }
        isSwiping = false
        turn(to: PageSwipe.target(from: currentPage, pageCount: pageCount, release: value, width: pageWidth))
        return true
    }

    /// Every page turn, from a swipe, the wheel or a dot, uses the one spring
    /// and holds hover off until that turn, and only that turn, has settled.
    func turn(to index: Int) {
        let target = min(max(index, 0), max(pageCount - 1, 0))
        clearHover()
        // Drawn before the turn starts and outside its animation, so the pages
        // it slides past appear at once instead of fading in.
        let low = max(min(drawnPages.lowerBound, target - 1), 0)
        let high = min(max(drawnPages.upperBound, target + 1), max(pageCount - 1, 0))
        if low != drawnPages.lowerBound || high != drawnPages.upperBound {
            drawnPages = low...high
        }
        isPaging = true
        pagingGeneration += 1
        let generation = pagingGeneration
        withAnimation(Self.pageTurn) {
            currentPage = target
            dragOffset = 0
        }
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            if pagingGeneration == generation { isPaging = false }
        }
    }

    private func clearHover() {
        endHover?()
        endHover = nil
    }
}

struct FolderPopupView: View {
    let folder: DockFolder
    /// The folder's apps cut into pages, once per popup.
    let pages: [[AppEntry]]
    /// Read once per popup. As a computed property it was decoded from disk
    /// for every cell on every render, and a drag renders once per event.
    let labels: [String: String]
    /// The backing scale of the display the popup opens on, which picks the
    /// icon bitmaps.
    let scale: CGFloat
    let pager: PopupPager

    @AppStorage("cutAppNames") private var cutAppNames: Bool = false
    @AppStorage(PopupBackground.storageKey) private var backgroundRaw: String = PopupBackground.default.rawValue

    /// System Settings → Appearance → Liquid Glass slider, 0 (clear) to 1
    /// (tinted). Glass reads it live, so it moves with the slider.
    @AppStorage("NSGlassTintAmount") private var systemGlassAmount: Double = 0

    /// Glass: the clear lens, tinted darker as the system slider moves toward
    /// tinted. At clear it keeps the light 15% tint it always had.
    private var glassTint: Double { 0.15 + 0.45 * min(max(systemGlassAmount, 0), 1) }

    private var background: PopupBackground { PopupBackground(rawValue: backgroundRaw) ?? .default }
    @AppStorage(PopupIconSize.storageKey) private var iconSizeRaw: String = PopupIconSize.default.rawValue

    private var iconSize: PopupIconSize { PopupIconSize(rawValue: iconSizeRaw) ?? .default }

    static let space = "popupPages"
    /// The grid area is this much wider and taller than the cells need, split
    /// evenly around them: the cells keep their size and spacing.
    private static let gridExtra: CGFloat = 4
    /// Space between two cells in a row. `pageWidth` counts it too.
    static let columnSpacing: CGFloat = 4

    static func pages(of folder: DockFolder) -> [[AppEntry]] {
        guard !folder.apps.isEmpty else { return [] }
        let perPage = folder.gridConfig.itemsPerPage
        return stride(from: 0, to: folder.apps.count, by: perPage).map { start in
            Array(folder.apps[start..<min(start + perPage, folder.apps.count)])
        }
    }

    /// Every cell is a fixed width (see PopupAppCell) and every page is padded
    /// out to itemsPerPage, so a page's width is known without measuring. The
    /// carousel needs it to offset by exactly one page.
    private var pageWidth: CGFloat {
        let cols = CGFloat(max(folder.gridConfig.columns, 1))
        return cols * iconSize.cellWidth + (cols - 1) * Self.columnSpacing + Self.gridExtra
    }

    /// What each cell shows. Cell width is always uniform. Only the line count
    /// changes: cut mode + auto name → 1 line truncated; otherwise 2 lines.
    private var cellPages: [[PopupCell]] {
        pages.map { apps in
            apps.map { app in
                let customLabel = labels[app.localURL.lastPathComponent]
                return PopupCell(app: app, name: customLabel ?? app.name,
                                 lineLimit: (cutAppNames && customLabel == nil) ? 1 : 2)
            }
        }
    }

    var body: some View {
        let cells = cellPages
        let size = iconSize
        let width = pageWidth
        let columns = max(folder.gridConfig.columns, 1)
        let rows = rowCount(items: folder.gridConfig.itemsPerPage, columns: columns)

        VStack(spacing: 0) {
            Text(folder.name)
                .font(.system(size: size.headerFont, weight: .regular))
                .foregroundStyle(.white.opacity(0.85))
                .padding(.bottom, size.headerGap)

            if cells.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "app.dashed")
                        .font(.system(size: 32))
                        .foregroundStyle(.white.opacity(0.3))
                    Text("No apps")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.4))
                }
                .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                // Carousel, not an insertion/removal transition. Every page stays
                // in the hierarchy and paging animates one offset, so two pages
                // can never occupy the same layout slot. The old
                // .id(currentPage) + .move transition drew the outgoing and
                // incoming page on top of each other, and a fast swipe back and
                // forth interrupted the removal so several pages stacked --
                // labels rendered as overlapping glyph soup.
                //
                // Both alignments are load-bearing:
                //  - .top here, because a last page with fewer filled rows is
                //    shorter than a full page and the default .center pushed its
                //    icons to a different height than the other pages.
                //  - .leading on the frame below, because the HStack is
                //    pages.count * pageWidth wide and a narrower .frame CENTERS
                //    its content by default, which showed half of page 1 next to
                //    half of page 2 at rest.
                ZStack(alignment: .topLeading) {
                    // Empty space swipes too, not only the icons.
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                                .onChanged { pager.dragChanged($0) }
                                .onEnded { pager.dragEnded($0, pageWidth: width) }
                        )

                    PageStrip(pager: pager, pageWidth: width) {
                        HStack(alignment: .top, spacing: 0) {
                            ForEach(cells.indices, id: \.self) { index in
                                PopupPage(pageIndex: index, cells: cells[index], columns: columns, rows: rows,
                                          size: size, scale: scale, pageWidth: width, pager: pager)
                                    .frame(width: width, alignment: .top)
                            }
                        }
                    }
                }
                // Swipe translations are measured here, in a space that does
                // not move. Measured in a cell's own space they came back less
                // the offset the swipe itself had applied, so a drag started on
                // an icon followed at half speed and snapped back.
                .coordinateSpace(.named(Self.space))
                .frame(width: width, alignment: .leading)
                .clipped()
                // .clipped() clips drawing, not hit testing: without this the
                // neighbouring page's cells under the side padding launched.
                .contentShape(Rectangle())
                .padding(.vertical, Self.gridExtra / 2)

                if cells.count > 1 {
                    Spacer().frame(height: 20)
                }
            }
        }
        .padding(16)
        // Fills the panel, which is sized to this view as measured, from the
        // top, so the dots stay at the bottom edge.
        .frame(maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .bottom) {
            if cells.count > 1 {
                PopupPageDots(pager: pager)
                    .padding(.bottom, 18)
            }
        }
        .background {
            let shape = PopupShape(cornerRadius: PopupShape.brandCornerRadius)
            // Glass is the clear lens, tinted by the system's Liquid Glass slider, Frost the regular
            // (frosted) glass, Dark frost Frost over a dark fill. The fill is
            // drawn by SwiftUI inside the shape; a glass `.tint` is not used for
            // it, see CLAUDE.md.
            shape.fill(Color.black.opacity(background == .darkFrost ? 0.5 : 0))
                .glassEffect(
                    background == .glass ? .clear.tint(Color.black.opacity(glassTint)) : .regular,
                    in: shape
                )
                .overlay {
                    shape.stroke(
                        LinearGradient(
                            colors: [.white.opacity(0.38), .white.opacity(0.06), .white.opacity(0.16)],
                            startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.75)
                    .allowsHitTesting(false)
                }
        }
        .clipped()
    }
}

/// What one cell shows: the app, and the name and line count worked out from
/// the folder's labels and the Cut app names setting.
private struct PopupCell {
    let app: AppEntry
    let name: String
    let lineLimit: Int
}

/// Every page side by side, slid sideways to the current one. The only view
/// that reads the page and the drag offset, so a drag event redraws the strip's
/// position and nothing inside it.
private struct PageStrip<Content: View>: View {
    let pager: PopupPager
    let pageWidth: CGFloat
    let content: Content

    init(pager: PopupPager, pageWidth: CGFloat, @ViewBuilder content: () -> Content) {
        self.pager = pager
        self.pageWidth = pageWidth
        self.content = content()
    }

    var body: some View {
        content
            .offset(x: -CGFloat(pager.currentPage) * pageWidth + pager.dragOffset)
    }
}

/// One page of the grid. A page the pager has not drawn yet keeps its layout
/// but is not drawn and takes no clicks.
private struct PopupPage: View {
    let pageIndex: Int
    let cells: [PopupCell]
    let columns: Int
    let rows: Int
    let size: PopupIconSize
    let scale: CGFloat
    let pageWidth: CGFloat
    let pager: PopupPager

    var body: some View {
        let isDrawn = pager.drawnPages.contains(pageIndex)
        VStack(spacing: 0) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(alignment: .top, spacing: FolderPopupView.columnSpacing) {
                    ForEach(0..<columns, id: \.self) { col in
                        let index = row * columns + col
                        if index < cells.count {
                            // Identity must follow the app, not the grid slot.
                            // With only positional identity SwiftUI reuses a cell
                            // for a different app mid-animation and drags the old
                            // text layer along, which is what rendered labels as
                            // overlapping glyph soup during a fast swipe.
                            PopupAppCell(cell: cells[index], size: size, scale: scale,
                                         pageWidth: pageWidth, pager: pager)
                                .id(cells[index].app.id)
                        } else {
                            Color.clear.frame(width: size.cellWidth).frame(maxHeight: .infinity)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .opacity(isDrawn ? 1 : 0)
        .allowsHitTesting(isDrawn)
    }
}

/// One app in the popup. Its hover is its own state, so the pointer entering or
/// leaving it redraws this cell alone.
private struct PopupAppCell: View {
    let cell: PopupCell
    let size: PopupIconSize
    let scale: CGFloat
    let pageWidth: CGFloat
    let pager: PopupPager

    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 0) {
            // The bitmap made for this size and display once it is ready, the
            // workspace icon until then: the same picture either way.
            Image(nsImage: AppEntry.popupIcon(for: cell.app, points: size.icon, scale: scale)
                  ?? cell.app.icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size.icon, height: size.icon)
                .shadow(color: .black.opacity(0.25), radius: 3, y: 1.5)
                .scaleEffect(isHovered ? 1.06 : 1.0)
                .animation(.easeOut(duration: 0.12), value: isHovered)

            Text(cell.name)
                .font(.system(size: size.labelFont))
                .lineLimit(cell.lineLimit)
                .truncationMode(.tail)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(isHovered ? 1.0 : 0.9))
                .animation(.easeOut(duration: 0.12), value: isHovered)
                .frame(maxWidth: size.labelWidth)
        }
        .padding(.vertical, 6)
        .frame(width: size.cellWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .contentShape(Rectangle())
        .onHover { hovering in
            // Read here, not in body, so a turn or a swipe redraws no cell.
            guard !pager.isPaging, !pager.isSwiping else { return }
            isHovered = hovering
            // The binding, not the cell: a closure over the cell would hold the
            // pager the cell holds, and the pair would outlive the popup.
            if hovering {
                let hover = $isHovered
                pager.endHover = { hover.wrappedValue = false }
            }
        }
        // Not a tap gesture: the same press decides whether it was a click or
        // a swipe. A press that never travels launches the app; one that
        // travels turns the page, and releasing it never launches the app it
        // started on.
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named(FolderPopupView.space))
                .onChanged { pager.dragChanged($0) }
                .onEnded { value in
                    if pager.dragEnded(value, pageWidth: pageWidth) { return }
                    if abs(value.translation.width) <= PopupPager.swipeSlop,
                       abs(value.translation.height) <= PopupPager.swipeSlop {
                        pager.onOpen(cell.app)
                    }
                }
        )
    }
}

/// The page dots under the grid. Reads the current page, so a turn redraws the
/// dots and not the popup around them.
private struct PopupPageDots: View {
    let pager: PopupPager

    var body: some View {
        PageDots(count: pager.pageCount, current: pager.currentPage, spacing: 9,
                 currentColor: .white.opacity(0.9), otherColor: .white.opacity(0.25)) { page in
            pager.turn(to: page)
        }
    }
}
