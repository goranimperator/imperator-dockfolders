import SwiftUI
import AppKit

nonisolated struct PopupShape: Shape {
    /// macOS 27 gives every window the same corner radius. Macworld reports it as
    /// 20pt; drawn with SwiftUI's `.continuous` style, the window corner profile
    /// (measured on Claude, Finder and TextEdit windows, which match exactly)
    /// fits 17 best (squared error 4, against 8 for 18 and 49 for 20), so 17 is
    /// the value that looks the same. BrandBook 6.3 and 13 say 18; this app
    /// follows the system by Goran's call. The menu bar panels use 18.25 with a
    /// circular curve; that value is for `MenuBarPanel` only.
    static let brandCornerRadius: CGFloat = 17

    let cornerRadius: CGFloat
    let arrowX: CGFloat

    func path(in rect: CGRect) -> Path {
        // Match macOS dock tooltip arrow style
        let arrowH: CGFloat = 5
        let arrowW: CGFloat = 12
        let body = CGRect(x: 0, y: 0, width: rect.width, height: rect.height - arrowH)
        // A continuous corner bends in further than its radius, so the arrow
        // is kept that much further from the ends of the bottom edge.
        let inset = cornerRadius * 1.3 + arrowW / 2
        let tipX = min(max(arrowX, inset), rect.width - inset)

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
}

@MainActor
class FolderPopupController {
    static let shared = FolderPopupController()

    private var panel: PopupPanel?
    private var cachedPanel: PopupPanel?
    private var mouseMoveMonitor: Any?
    private var keyMonitor: Any?
    private var localKeyMonitor: Any?
    private var dismissTimer: Timer?
    private var currentFolderName: String?
    private var lastDismissedFolder: String?
    private var lastDismissTime: Date?
    private var lastShowTime: Date?
    private var currentPanelWidth: CGFloat = 0
    /// The screen the popup opened on: the one holding the Dock icon that was
    /// clicked. Never `NSScreen.main`, which is the screen with the key window
    /// and has nothing to do with where the Dock is.
    private var currentScreen: NSScreen?
    /// Set when a click-and-drag swipe starts in the popup. A swipe can end with
    /// the pointer past the panel's side; the popup then stays open until the
    /// pointer has been back inside, instead of closing mid page turn.
    private var swipeKeepsOpen = false

    private static func screen(containing point: NSPoint?) -> NSScreen? {
        guard let point else { return nil }
        return NSScreen.screens.first { $0.frame.contains(point) }
    }

    /// Dismissal for clicks outside the popup. Fed mouse-downs by the app-wide
    /// event tap in AppDelegate (an NSEvent global monitor cannot see clicks in
    /// the app's own windows nor synthetic events; the tap sees everything, so
    /// clicks inside the panel are filtered here by frame).
    func handleGlobalMouseDown(screenPoint: NSPoint) {
        guard let panel, panel.isVisible else { return }
        if !panel.frame.insetBy(dx: -1, dy: -1).contains(screenPoint) {
            dismiss()
        }
    }

    /// Warm the machinery the first popup would otherwise pay for: the panel,
    /// one SwiftUI layout pass (fittingSize) and the glass background. The
    /// panel is parked in cachedPanel and its content discarded, so nothing is
    /// shown. Called once at app launch; measured ~30ms saved on the first
    /// click after login.
    func prewarm(folder: DockFolder) {
        guard panel == nil, cachedPanel == nil else { return }

        let p = PopupPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.level = PopupPanel.level
        p.backgroundColor = .clear
        p.isOpaque = false
        // No window shadow: it follows what is drawn into the window, the glass is
        // not, so the shadow came out as a square-cornered rectangle around the
        // rounded panel.
        p.hasShadow = false
        p.animationBehavior = .none
        p.acceptsMouseMovedEvents = true

        let hostingView = NSHostingView(rootView: FolderPopupView(
            folder: folder,
            onDismiss: {},
            arrowX: 0
        ))
        _ = hostingView.fittingSize
        p.contentView = hostingView
        p.contentView = nil
        cachedPanel = p
    }

    /// `iconCenter` is the AX dock-icon position the caller already looked up;
    /// passing it avoids a second Accessibility round-trip here. `.some(nil)`
    /// means "caller checked, AX unavailable"; omitting it falls back to a
    /// local lookup for any future call sites that have not done one.
    func show(folder: DockFolder, mousePosition: NSPoint, iconCenter: NSPoint?? = nil) {
        // Toggle: if same folder was just dismissed (dock icon clicked again),
        // don't reopen. One physical click can echo here twice -- the in-app
        // click monitor at mouse-up and the launcher's Darwin notification
        // ~100-200ms later -- so the guard is a time window, never consumed by
        // the first echo. 0.35s outlasts both echoes but not a deliberate
        // re-click.
        if let lastFolder = lastDismissedFolder,
           let lastTime = lastDismissTime,
           lastFolder == folder.name,
           Date().timeIntervalSince(lastTime) < 0.35 {
            return
        }

        // Dedup: a Dock click reaches us twice when the in-app click monitor is
        // active -- once from the monitor (fast path) and ~100ms later from the
        // launcher's Darwin notification. If the popup for this folder is
        // already up and fresh, the second request is that echo; ignore it.
        if let shownAt = lastShowTime,
           currentFolderName == folder.name,
           panel?.isVisible == true,
           Date().timeIntervalSince(shownAt) < 1.0 {
            return
        }

        closePanel()

        let panel: PopupPanel
        if let cached = cachedPanel {
            panel = cached
            cachedPanel = nil
        } else {
            let p = PopupPanel(
                contentRect: .zero,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.isFloatingPanel = true
            p.level = PopupPanel.level
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = false
            p.animationBehavior = .none
            p.acceptsMouseMovedEvents = true
            panel = p
        }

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

        // Create view with temporary arrowX, measure, then set correct arrowX
        let popupView = FolderPopupView(
            folder: folder,
            onDismiss: { self.dismiss() },
            arrowX: 0
        )
        let hostingView = NSHostingView(rootView: popupView)
        let fittingSize = hostingView.fittingSize
        let panelWidth = ceil(fittingSize.width)
        let panelHeight = ceil(fittingSize.height)

        // Arrow always centered — update view with correct arrowX and locked height
        let arrowRelativeX = panelWidth / 2
        hostingView.rootView = FolderPopupView(
            folder: folder,
            onDismiss: { self.dismiss() },
            arrowX: arrowRelativeX,
            fixedHeight: panelHeight,
            onSwipeStart: { self.swipeKeepsOpen = true }
        )
        panel.contentView = hostingView

        // Liquid Glass draws a faint shadow of its own that fills the whole
        // window rectangle, square corners and all. A layer mask cuts everything,
        // glass included, to the popup's own outline.
        let outline = PopupShape(cornerRadius: PopupShape.brandCornerRadius, arrowX: arrowRelativeX)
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
            case -1: NotificationCenter.default.post(name: .popupPrevPage, object: nil)
            case 1: NotificationCenter.default.post(name: .popupNextPage, object: nil)
            default: break
            }
        }

        currentFolderName = folder.name
        currentPanelWidth = panelWidth
        lastShowTime = Date()
        self.panel = panel

        // Track mouse movement to follow dock icon position
        mouseMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            self?.updatePanelPosition()
        }

        // Timer-based dismiss: check mouse position every 200ms (reliable even when Dock captures events)
        dismissTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkMouseDismiss()
            }
        }
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.dismiss() }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.dismiss() }
            return event
        }
    }

    private func updatePanelPosition() {
        guard let panel = panel,
              let folderName = currentFolderName,
              let iconCenter = DockIconLocator.shared.iconCenter(forLauncherNamed: folderName)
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

        // Mouse is above the panel or far to the sides — dismiss
        dismiss()
    }

    func dismiss() {
        guard let p = panel else { return }

        lastDismissedFolder = currentFolderName
        lastDismissTime = Date()

        p.orderOut(nil)
        // Tearing the content down lets every cell's onDisappear run, which
        // pops a pointing-hand cursor pushed by a cell the pointer was still on.
        // show() builds a fresh hosting view each time anyway.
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
        removeMonitors()
    }

    private func removeMonitors() {
        if let m = mouseMoveMonitor { NSEvent.removeMonitor(m); mouseMoveMonitor = nil }
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
        if let m = localKeyMonitor { NSEvent.removeMonitor(m); localKeyMonitor = nil }
        dismissTimer?.invalidate(); dismissTimer = nil
    }
}

extension Notification.Name {
    static let popupNextPage = Notification.Name("dockfolders.nextPage")
    static let popupPrevPage = Notification.Name("dockfolders.prevPage")
}

struct FolderPopupView: View {
    let folder: DockFolder
    let onDismiss: () -> Void
    let arrowX: CGFloat
    var fixedHeight: CGFloat = 0
    var onSwipeStart: () -> Void = {}
    /// Read once per popup. As a computed property it was decoded from disk
    /// for every cell on every render, and a drag renders once per event.
    private let labels: [String: String]

    init(folder: DockFolder, onDismiss: @escaping () -> Void, arrowX: CGFloat,
         fixedHeight: CGFloat = 0, onSwipeStart: @escaping () -> Void = {}) {
        self.folder = folder
        self.onDismiss = onDismiss
        self.arrowX = arrowX
        self.fixedHeight = fixedHeight
        self.onSwipeStart = onSwipeStart
        self.labels = DockFoldersPath.loadLabels(in: folder.url)
    }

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
    @State private var currentPage = 0
    @State private var hoveredApp: String?
    /// True while a page animation is in flight. Hover is ignored during that
    /// window: cells slide under a stationary pointer, so onHover fires
    /// repeatedly mid-animation and its 0.12s curve then competes with the
    /// 0.25s page animation for the same cell's position -- which slid a label
    /// away from its own icon.
    @State private var isPaging = false
    /// Horizontal follow while a click-and-drag swipe is in progress.
    @State private var pageDragOffset: CGFloat = 0
    @State private var isSwiping = false
    /// Bumped by every page turn, so only the latest turn's timer clears
    /// isPaging. A plain timer from an earlier turn cleared it mid-way through
    /// a later one.
    @State private var pagingGeneration = 0

    private static let space = "popupPages"
    /// The grid area is this much wider and taller than the cells need, split
    /// evenly around them: the cells keep their size and spacing.
    private static let gridExtra: CGFloat = 4
    /// Space between two cells in a row. `pageWidth` counts it too.
    private static let columnSpacing: CGFloat = 4
    /// How far a press travels before it stops being a click.
    private static let swipeSlop: CGFloat = 6
    private static let pageTurn = Animation.interactiveSpring(response: 0.35, dampingFraction: 0.86)

    private var pages: [[AppEntry]] {
        guard !folder.apps.isEmpty else { return [] }
        let perPage = folder.gridConfig.itemsPerPage
        return stride(from: 0, to: folder.apps.count, by: perPage).map { start in
            Array(folder.apps[start..<min(start + perPage, folder.apps.count)])
        }
    }

    /// Every cell is a fixed width (see appCell) and every page is padded out
    /// to itemsPerPage, so a page's width is known without measuring. The
    /// carousel needs it to offset by exactly one page.
    private var pageWidth: CGFloat {
        let cols = CGFloat(max(folder.gridConfig.columns, 1))
        return cols * iconSize.cellWidth + (cols - 1) * Self.columnSpacing + Self.gridExtra
    }

    /// Guards against a stale page index after apps are removed from the folder,
    /// which would index past the end of `pages`.
    private var safePage: Int {
        min(max(currentPage, 0), max(pages.count - 1, 0))
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(folder.name)
                .font(.system(size: iconSize.headerFont, weight: .regular))
                .foregroundStyle(.white.opacity(0.85))
                .padding(.bottom, iconSize.headerGap)

            if pages.isEmpty {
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
                        .gesture(swipeGesture())

                    HStack(alignment: .top, spacing: 0) {
                        ForEach(0..<pages.count, id: \.self) { index in
                            gridPage(pages[index])
                                .frame(width: pageWidth, alignment: .top)
                        }
                    }
                    .offset(x: -CGFloat(safePage) * pageWidth + pageDragOffset)
                }
                // Swipe translations are measured here, in a space that does
                // not move. Measured in a cell's own space they came back less
                // the offset the swipe itself had applied, so a drag started on
                // an icon followed at half speed and snapped back.
                .coordinateSpace(name: Self.space)
                .frame(width: pageWidth, alignment: .leading)
                .clipped()
                // .clipped() clips drawing, not hit testing: without this the
                // neighbouring page's cells under the side padding launched.
                .contentShape(Rectangle())
                .padding(.vertical, Self.gridExtra / 2)

                if pages.count > 1 {
                    Spacer().frame(height: 20)
                }
            }
        }
        .padding(16)
        .frame(height: fixedHeight > 0 ? fixedHeight : nil, alignment: .top)
        .overlay(alignment: .bottom) {
            if pages.count > 1 {
                HStack(spacing: 9) {
                    ForEach(0..<pages.count, id: \.self) { index in
                        Circle()
                            .fill(index == safePage ? Color.white.opacity(0.9) : Color.white.opacity(0.25))
                            .frame(width: 7, height: 7)
                            .contentShape(Rectangle())
                            .cursor(.pointingHand)
                            .onTapGesture { goToPage(index) }
                    }
                }
                .padding(.bottom, 18)
            }
        }
        .background {
            let shape = PopupShape(cornerRadius: PopupShape.brandCornerRadius, arrowX: arrowX)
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
        .onReceive(NotificationCenter.default.publisher(for: .popupNextPage)) { _ in
            if safePage < pages.count - 1 { goToPage(safePage + 1) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .popupPrevPage)) { _ in
            if safePage > 0 { goToPage(safePage - 1) }
        }
    }

    /// Click and drag sideways, the way the pages move under a finger on a
    /// phone. Ported from Imperator MenuBarFolders.
    private func swipeGesture() -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { value in followSwipe(value) }
            .onEnded { value in
                if isSwiping { endSwipe(value) }
            }
    }

    private func followSwipe(_ value: DragGesture.Value) {
        if !isSwiping && abs(value.translation.width) > Self.swipeSlop {
            isSwiping = true
            hoveredApp = nil
            onSwipeStart()
        }
        guard isSwiping else { return }
        pageDragOffset = PageSwipe.follow(value.translation.width, page: safePage, pageCount: pages.count)
    }

    private func endSwipe(_ value: DragGesture.Value) {
        isSwiping = false
        turnPage(to: PageSwipe.target(from: safePage, pageCount: pages.count, release: value, width: pageWidth))
    }

    private func goToPage(_ index: Int) {
        // Drop hover state: the pointer can sit still while the cell under it
        // slides away, so onHover never fires and the highlight would stay stuck
        // on an app that is no longer on screen.
        hoveredApp = nil
        turnPage(to: index)
    }

    /// Every page turn, from a swipe, the wheel or a dot, uses the one spring
    /// and holds hover off until that turn, and only that turn, has settled.
    private func turnPage(to index: Int) {
        isPaging = true
        pagingGeneration += 1
        let generation = pagingGeneration
        withAnimation(Self.pageTurn) {
            currentPage = min(max(index, 0), max(pages.count - 1, 0))
            pageDragOffset = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            if pagingGeneration == generation { isPaging = false }
        }
    }

    private func gridPage(_ apps: [AppEntry]) -> some View {
        let cols = folder.gridConfig.columns
        let rows = Int(ceil(Double(folder.gridConfig.itemsPerPage) / Double(cols)))

        return VStack(spacing: 0) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(alignment: .top, spacing: Self.columnSpacing) {
                    ForEach(0..<cols, id: \.self) { col in
                        let index = row * cols + col
                        if index < apps.count {
                            // Identity must follow the app, not the grid slot.
                            // With only positional identity SwiftUI reuses a cell
                            // for a different app mid-animation and drags the old
                            // text layer along, which is what rendered labels as
                            // overlapping glyph soup during a fast swipe.
                            appCell(apps[index])
                                .id(apps[index].id)
                        } else {
                            Color.clear.frame(width: iconSize.cellWidth).frame(maxHeight: .infinity)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func appCell(_ app: AppEntry) -> some View {
        let isHovered = hoveredApp == app.id
        let customLabel = labels[app.localURL.lastPathComponent]
        let displayName = customLabel ?? app.name
        // Cell width is always uniform. Only the line count changes:
        // cut mode + auto name → 1 line truncated; otherwise 2 lines.
        let textLines = (cutAppNames && customLabel == nil) ? 1 : 2

        return VStack(spacing: 0) {
            Image(nsImage: app.icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: iconSize.icon, height: iconSize.icon)
                .shadow(color: .black.opacity(0.25), radius: 3, y: 1.5)
                .scaleEffect(isHovered ? 1.06 : 1.0)
                .animation(.easeOut(duration: 0.12), value: isHovered)

            Text(displayName)
                .font(.system(size: iconSize.labelFont))
                .lineLimit(textLines)
                .truncationMode(.tail)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(isHovered ? 1.0 : 0.9))
                .animation(.easeOut(duration: 0.12), value: isHovered)
                .frame(maxWidth: iconSize.labelWidth)
        }
        .padding(.vertical, 6)
        .frame(width: iconSize.cellWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .contentShape(Rectangle())
        .onHover { hovering in
            guard !isPaging, !isSwiping else { return }
            hoveredApp = hovering ? app.id : nil
        }
        .cursor(.pointingHand)
        // Not a tap gesture: the same press decides whether it was a click or
        // a swipe. A press that never travels launches the app; one that
        // travels turns the page, and releasing it never launches the app it
        // started on.
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                .onChanged { value in followSwipe(value) }
                .onEnded { value in
                    if isSwiping {
                        endSwipe(value)
                    } else if abs(value.translation.width) <= Self.swipeSlop,
                              abs(value.translation.height) <= Self.swipeSlop {
                        NSWorkspace.shared.open(app.url)
                        onDismiss()
                    }
                }
        )
    }
}
