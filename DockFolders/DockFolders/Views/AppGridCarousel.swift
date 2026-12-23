// The same file in Imperator MenuBarFolders and Imperator DockFolders. Change it in one and copy
// it to the other unchanged.
import AppKit
import SwiftUI

/// Where each app's icon and name sit in the grid's strip, by app id. A class, so
/// recording a frame redraws nothing.
final class ItemFrames {
    var icon: [String: CGRect] = [:]
    var label: [String: CGRect] = [:]
}

/// Delivers trackpad scrolls over the grid, wherever the pointer is on it.
///
/// It used to override `scrollWheel(with:)` from behind the grid, which only
/// ever saw a scroll in the gaps between icons: over an icon, SwiftUI's own
/// view takes the event and an unused scroll travels up the superview chain,
/// never sideways to this view. So a two-finger swipe started over an app did
/// nothing. A local monitor sees every scroll in the window first, and this
/// view only decides whether the pointer is over its own bounds. It returns nil
/// from hit testing, so it never takes a click.
final class ScrollWheelNSView: NSView {
    var onScrollEvent: ((NSEvent) -> Void)?
    private var monitor: Any?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, let window = self.window, event.window === window,
                  !GridPressNSView.isBlocked(window) else { return event }
            if self.bounds.contains(self.convert(event.locationInWindow, from: nil)) {
                self.onScrollEvent?(event)
            }
            return event
        }
    }
}

struct ScrollWheelOverlay: NSViewRepresentable {
    let onScrollEvent: (NSEvent) -> Void

    func makeNSView(context: Context) -> ScrollWheelNSView {
        let view = ScrollWheelNSView()
        view.onScrollEvent = onScrollEvent
        return view
    }

    func updateNSView(_ nsView: ScrollWheelNSView, context: Context) {
        nsView.onScrollEvent = onScrollEvent
    }
}

/// Sees each press on the grid before SwiftUI does, through a local monitor, and
/// never takes it: SwiftUI's own views still get every click.
///
/// A SwiftUI gesture on an icon cannot do this job. Measured on macOS 27.3: while a
/// gesture on the icon holds the press, Apple's drag to reorder never starts in that
/// press, not even once the gesture is masked off, so a hold that started arranging had
/// to be let go before the app could be dragged. A monitor holds nothing, so the same
/// press goes straight on into Apple's drag. The handler keeps a drag event from SwiftUI
/// by returning true: before a hold has started arranging, a drag on an icon turns the
/// page and must not reach the reorder.
final class GridPressNSView: NSView {
    enum Phase { case down, dragged, up }

    var onPointer: ((Phase, CGPoint, TimeInterval) -> Bool)?
    /// What Rename does for an app at a point, or nil where there is none.
    var renameAt: ((CGPoint) -> (() -> Void)?)?
    /// The same, for the menu that is open.
    private var rename: (() -> Void)?
    private var monitor: Any?

    /// Whether a sheet or a modal window keeps clicks from the window's content.
    static func isBlocked(_ window: NSWindow) -> Bool {
        window.attachedSheet != nil || NSApp.modalWindow != nil
    }
    /// Whether the press under way started on this view.
    private var tracking = false

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        tracking = false
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown]) { [weak self] event in
            guard let self, let window = self.window, event.window === window else { return event }
            let point = self.convert(event.locationInWindow, from: nil)
            // A local monitor sees a click before the window turns it away, so a
            // sheet or alert in front of the grid has to be checked here. A press
            // under way ends, which cancels a hold that has not started arranging.
            guard !Self.isBlocked(window) else {
                if self.tracking { _ = self.onPointer?(.up, point, event.timestamp) }
                self.tracking = false
                return event
            }
            switch event.type {
            // With Control held, a click is a right-click.
            case .rightMouseDown,
                 .leftMouseDown where event.modifierFlags.contains(.control):
                self.tracking = false
                guard self.bounds.contains(point), let rename = self.renameAt?(point) else { break }
                self.rename = rename
                // The menu takes the click, so `ClickAwayEndsEditing` on an open name field may not see it.
                window.makeFirstResponder(nil)
                let menu = NSMenu()
                menu.addItem(withTitle: "Rename", action: #selector(self.renameChosen), keyEquivalent: "").target = self
                NSMenu.popUpContextMenu(menu, with: event, for: self)
                return nil
            case .leftMouseDown:
                self.tracking = self.bounds.contains(point)
                if self.tracking { _ = self.onPointer?(.down, point, event.timestamp) }
            case .leftMouseDragged:
                if self.tracking, self.onPointer?(.dragged, point, event.timestamp) == true { return nil }
            case .leftMouseUp:
                if self.tracking { _ = self.onPointer?(.up, point, event.timestamp) }
                self.tracking = false
            default:
                break
            }
            return event
        }
    }

    @objc private func renameChosen() {
        window?.comeForwardForTyping()
        rename?()
    }
}

extension NSWindow {
    /// Before a name field opens from a context menu: a right-click leaves another app in front, and
    /// what is typed would go there.
    func comeForwardForTyping() {
        makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}

/// A weak reference to an AppKit view, for a SwiftUI view that needs the window it is in.
final class ViewAnchor {
    weak var view: NSView?
}

struct GridPressOverlay: NSViewRepresentable {
    /// Gets the view, which spans the grid on screen, for turning grid points into
    /// window coordinates.
    let anchor: ViewAnchor
    let renameAt: (CGPoint) -> (() -> Void)?
    let onPointer: (GridPressNSView.Phase, CGPoint, TimeInterval) -> Bool

    func makeNSView(context: Context) -> GridPressNSView {
        let view = GridPressNSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ nsView: GridPressNSView, context: Context) {
        nsView.renameAt = renameAt
        nsView.onPointer = onPointer
    }
}

/// How far a swipe has pulled the pages. Read by `StripOffset` only: as state of the
/// grid, every step of a drag built every app's cell again.
@Observable
final class PagePull {
    var offset: CGFloat = 0
    @ObservationIgnored private var start: (point: CGPoint, isGap: Bool)?

    /// Whether the drag that began at `point` began between the icons. Asked once per
    /// drag: after a page turn the same point lies over another page.
    func beganInGap(at point: CGPoint, ask: (CGPoint) -> Bool) -> Bool {
        if let start, start.point == point { return start.isGap }
        let isGap = ask(point)
        start = (point, isGap)
        return isGap
    }

    func dragEnded() { start = nil }
}

/// Moves the strip to the page on screen, and with the swipe under way.
private struct StripOffset: ViewModifier {
    let pull: PagePull
    let page: CGFloat

    func body(content: Content) -> some View {
        content.offset(x: page + pull.offset)
    }
}

/// The folder's apps as a paged grid, arranged the way an iPhone home screen is
/// (brandbook 7.18, arranging mode).
///
/// Hold an app or press Arrange and the grid starts arranging: every icon wiggles and
/// shows its remove badge. While arranging, the icons reorder with Apple's own drag to
/// reorder, `.reorderable()` on the icons and `.reorderContainer(for:)` on the grid:
/// the icon you drag lifts, the others slide out of its way, and SwiftUI hands over
/// the move once, on the drop. The hold that starts arranging goes straight on into
/// that drag, without letting go (`GridPressNSView`). A drag held within 36pt of a
/// side edge turns the page after 550ms and keeps turning while it stays there, so an
/// app can go to another page. Done, Escape or a click on empty space stops arranging.
///
/// Every page sits side by side in one `PagedGridLayout`, so the whole folder is one
/// list to SwiftUI, and a move to another page is an ordinary move.
struct AppGridCarousel: View {
    let apps: [AppEntry]
    let columns: Int
    let itemsPerPage: Int
    /// The names given to apps here, by the app's id.
    let customNames: [AppEntry.ID: String]
    /// What the remove badge takes an app out of: "folder".
    let removeFrom: String
    @Binding var isArranging: Bool
    let onRemove: (AppEntry) -> Void
    let onReorder: ([AppEntry]) -> Void
    let onSetLabel: (AppEntry, String?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var currentPage = 0
    @State private var pull = PagePull()
    @State private var editingAppId: String?
    /// Where each app's icon and name sit in the strip, for the hit test.
    @State private var itemFrames = ItemFrames()
    /// The strip's own space: every page side by side, the tap's and the frames' space.
    /// Nonisolated: `onGeometryChange` reads it in a Sendable closure.
    nonisolated private static let stripSpace = "gridStrip"
    /// The page on screen, which stays put while the strip moves: a swipe is measured
    /// here. Measured in the strip, which it moves, it came out at about half.
    nonisolated private static let pageSpace = "gridPage"

    @State private var editingText = ""
    @FocusState private var isLabelFieldFocused: Bool
    @State private var hand = Hand()
    @State private var holdTask: Task<Void, Never>?
    @State private var edgeTask: Task<Void, Never>?
    @State private var edgeDirection = 0
    @State private var keyMonitor: Any?
    @State private var anchor = ViewAnchor()

    /// Icons settling into slots: quick, with a little give at the end.
    private static let settle = Animation.spring(response: 0.32, dampingFraction: 0.78)
    /// Every page turn, in the popup too.
    static let pageTurn = Animation.interactiveSpring(response: 0.35, dampingFraction: 0.86)
    /// Long enough that a click or a swipe never starts arranging by accident.
    private static let holdToArrange: Duration = .milliseconds(380)
    /// How long a drag has to rest at a side edge before the page turns.
    private static let edgeDwell: Duration = .milliseconds(550)
    private static let edgeWidth: CGFloat = 36
    /// How far ahead a flick's speed carries a page swipe, so a quick flick turns the
    /// page even if it did not travel far.
    private static let flickProjection: CGFloat = 0.25

    /// One press on an icon while not arranging, from mouse-down until it is let go or
    /// starts arranging: held, it starts arranging; moved, it turns the page.
    private struct Press {
        let id: String
        let start: CGPoint
        var isSwiping = false
        var lastX: CGFloat
        var lastTime: TimeInterval
        /// Points per second along x, for the flick.
        var velocity: CGFloat = 0
    }

    /// The press and the swipe under way. A class, so a step of either redraws nothing: as
    /// state, each step built every cell again when `isArranging` was not bound to `@State`.
    private final class Hand {
        var press: Press?
        var swipe = PageSwipeAccumulator()
    }

    private var press: Press? {
        get { hand.press }
        nonmutating set { hand.press = newValue }
    }

    private var totalPages: Int {
        pageCount(appCount: apps.count, itemsPerPage: itemsPerPage)
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                let metrics = GridMetrics(size: geo.size, columns: columns, itemsPerPage: itemsPerPage)
                let pageOf = Dictionary(apps.enumerated().map { ($1.id, $0 / max(1, metrics.itemsPerPage)) },
                                        uniquingKeysWith: { first, _ in first })
                PagedGridLayout(metrics: metrics) {
                    ForEach(apps) { app in
                        // Only the page on screen and its neighbours wiggle: the rest
                        // are clipped away, and an edge turn shows a neighbour at once.
                        appCell(app, metrics: metrics, isNearby: abs((pageOf[app.id] ?? 0) - currentPage) <= 1)
                    }
                    .reorderable()
                }
                // Off while a label is being renamed, so a drag in its text field selects text.
                .reorderContainer(for: AppEntry.self, isEnabled: isArranging && editingAppId == nil) { difference in
                    stopEdgeTurn()
                    var next = apps
                    difference.apply(to: &next)
                    keepOnPage(difference.sources.first, in: &next, page: currentPage,
                               itemsPerPage: metrics.itemsPerPage)
                    // Also for a drop back into its own slot: the icon glides there.
                    DropLanding.target = landingPoint(of: difference.sources.first, in: next, metrics: metrics,
                                                      origin: geo.frame(in: .global).origin)
                    guard next.map(\.id) != apps.map(\.id) else { return }
                    onReorder(next)
                }
                // Where the drag is: held at a side edge, it turns the page. Entering the
                // grid, it readies the drop's landing (`DropLanding`).
                .onDropSessionUpdated { session in
                    switch session.phase {
                    case .entering:
                        DropLanding.prepare()
                    case .ended, .dataTransferCompleted:
                        DropLanding.target = nil
                    default:
                        break
                    }
                    updateEdgeTurn(session, metrics: metrics)
                }
                // The gaps between the icons behave like the wallpaper on an iPhone:
                // a click there stops arranging, a drag turns the page. They are
                // handled here because the reorder container covers the whole grid,
                // so a view behind it never hears them. On an icon both are left to
                // the icon and to Apple's reorder.
                .contentShape(Rectangle())
                .coordinateSpace(.named(Self.stripSpace))
                .onTapGesture(coordinateSpace: .named(Self.stripSpace)) { location in
                    if isArranging, !isOnIcon(location) { endArranging() }
                }
                .gesture(
                    DragGesture(minimumDistance: 6, coordinateSpace: .named(Self.pageSpace))
                        .onChanged { value in
                            guard beganInGap(value, width: geo.size.width) else { return }
                            pull.offset = PageSwipe.follow(value.translation.width, page: currentPage,
                                                           pageCount: totalPages)
                        }
                        .onEnded { value in
                            defer { pull.dragEnded() }
                            guard beganInGap(value, width: geo.size.width) else { return }
                            finishPageSwipe(translation: value.translation.width,
                                            predicted: value.predictedEndTranslation.width,
                                            width: geo.size.width)
                        }
                )
                .modifier(StripOffset(pull: pull, page: -CGFloat(currentPage) * metrics.size.width))
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .coordinateSpace(.named(Self.pageSpace))
                .clipped()
                .background {
                    ScrollWheelOverlay { event in
                        // A held icon owns paging: it either starts arranging or
                        // swipes the pages itself.
                        guard press == nil else { return }
                        let step = hand.swipe.direction(for: event)
                        guard step != 0 else { return }
                        // Clamped rather than range-checked, so a page left past the
                        // end by a smaller Per page still steps back.
                        let target = min(max(currentPage + step, 0), totalPages - 1)
                        guard target != currentPage else { return }
                        withAnimation(Self.pageTurn) { currentPage = target }
                    }
                }
                .background {
                    GridPressOverlay(anchor: anchor, renameAt: { rename(at: $0, metrics: metrics) }) { phase, point, time in
                        pointer(phase, at: point, time: time, metrics: metrics)
                    }
                }
            }

            if totalPages > 1 {
                PageDots(count: totalPages, current: currentPage) { page in
                    withAnimation(Self.pageTurn) { currentPage = page }
                }
                .padding(.vertical, 12)
            }
        }
        .onChange(of: apps.count) { _, _ in
            currentPage = min(currentPage, totalPages - 1)
        }
        // Which apps are missing is checked in the background, never per redraw.
        .task(id: apps.map(\.path)) {
            await AppPresence.shared.check(apps.map(\.path))
        }
        .onChange(of: itemsPerPage) { _, _ in
            // The carousel keeps its state when only Per page changes, so a
            // page past the new end has to be pulled back.
            currentPage = min(currentPage, totalPages - 1)
        }
        .onChange(of: isArranging) { _, arranging in
            if arranging {
                installKeyMonitor()
                // The hold that started arranging is over: the next drag is Apple's.
                stopInteraction()
            } else {
                // A label field open when arranging ends would otherwise stay
                // rendered on the icon. Commit first, so pressing Done keeps what
                // was typed.
                endRename()
                stopInteraction()
                removeKeyMonitor()
            }
        }
        .onDisappear {
            stopInteraction()
            removeKeyMonitor()
        }
        .onChange(of: isLabelFieldFocused) { _, focused in
            if !focused { endRename() }
        }
    }

    // MARK: - Cells

    private func appCell(_ app: AppEntry, metrics: GridMetrics, isNearby: Bool) -> some View {
        cellContent(app, metrics: metrics)
            .modifier(Wiggle(active: isArranging && !reduceMotion && isNearby, seed: app.id))
            .frame(width: metrics.cellWidth, height: metrics.cellHeight)
            // No hit shape over the whole cell: only the icon and its name are the app.
            // The rest of the cell answers like the gap between cells, so a click beside
            // an icon stops arranging and a drag there turns the page (Goran, 2026-12-20).
            // No gesture of its own: a hold and a page swipe on an icon come from
            // `GridPressNSView`, because a gesture here would hold the press and keep
            // Apple's drag from starting in it.
            .accessibilityAction(named: "Move Left") { move(app, by: -1) }
            .accessibilityAction(named: "Move Right") { move(app, by: 1) }
            // A turn later: inside VoiceOver's own call the name field got no focus (macOS 27.3).
            .accessibilityAction(named: "Rename") { Task { startRename(app) } }
            .transition(.scale(scale: 0.4).combined(with: .opacity))
    }

    private func cellContent(_ app: AppEntry, metrics: GridMetrics) -> some View {
        let iconSize = min(metrics.cellWidth * 0.55, metrics.cellHeight * 0.55)
        let customName = customNames[app.id]
        let displayName = customName ?? app.name

        return VStack(spacing: 4) {
            Image(nsImage: app.icon)
                .resizable()
                .interpolation(.high)
                // The name below says it: with one here too, VoiceOver read each app twice.
                .accessibilityHidden(true)
                .frame(width: iconSize, height: iconSize)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.stripSpace)) } action: {
                    itemFrames.icon[app.id] = $0
                }
                // Top left, overlapping the icon's corner, where iOS and iPadOS
                // put it.
                .overlay(alignment: .topLeading) {
                    if isArranging {
                        DeleteBadge(name: displayName, from: removeFrom) { remove(app) }
                            .offset(x: -6, y: -6)
                            .transition(.scale(scale: 0.2).combined(with: .opacity))
                    }
                }

            if editingAppId == app.id {
                TextField("Label", text: $editingText)
                    .onSubmit {
                        commitLabel(for: app)
                        editingAppId = nil
                    }
                    .textFieldStyle(.bordered)
                    .textInputBorderShape(.roundedRectangle)
                    .font(.caption)
                    .frame(maxWidth: metrics.cellWidth - 4)
                    .focused($isLabelFieldFocused)
                    // Focused once the field is in the window (brandbook 19).
                    .onAppear { isLabelFieldFocused = true }
                    // Escape keeps the old name, a click anywhere else saves the new one.
                    .onExitCommand { editingAppId = nil }
                    .clickAwayEndsEditing()
            } else {
                HStack(spacing: 10) {
                    Text(displayName)
                        .font(.caption)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { startRename(app) }

                    if customName != nil {
                        RevertLabelButton(name: app.name) { onSetLabel(app, nil) }
                    }
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.stripSpace)) } action: {
                    itemFrames.label[app.id] = $0
                }
                .frame(maxWidth: metrics.cellWidth - 4)
            }

            if AppPresence.shared.missing.contains(app.path) {
                // The book's error colour: brand red text is too dark to read here.
                Text("Missing")
                    .font(.caption)
                    .foregroundStyle(AppColors.error)
            }
        }
    }

    private func startRename(_ app: AppEntry) {
        editingText = customNames[app.id] ?? app.name
        editingAppId = app.id
    }

    /// Saves the name being edited, if there is one, and closes its field.
    private func endRename() {
        if let app = apps.first(where: { $0.id == editingAppId }) { commitLabel(for: app) }
        editingAppId = nil
    }

    private func commitLabel(for app: AppEntry) {
        let trimmed = editingText.trimmingCharacters(in: .whitespacesAndNewlines)
        onSetLabel(app, trimmed.isEmpty || trimmed == app.name ? nil : trimmed)
    }

    /// Whether a point in the strip's space, every page side by side, falls on an app's
    /// icon or name.
    private func isOnIcon(_ point: CGPoint) -> Bool {
        hitApp(at: point) != nil
    }

    /// Whether a drag, measured on the page on screen, began between the icons.
    private func beganInGap(_ drag: DragGesture.Value, width: CGFloat) -> Bool {
        pull.beganInGap(at: drag.startLocation) { point in
            !isOnIcon(CGPoint(x: point.x + CGFloat(currentPage) * width, y: point.y))
        }
    }

    /// Where an app moving to its place in `order` lands, as its cell's centre in SwiftUI's
    /// global space, when that slot is on the page on screen (`DropLanding`). `origin` is the
    /// grid's visible frame's.
    private func landingPoint(of id: String?, in order: [AppEntry], metrics: GridMetrics,
                              origin: CGPoint) -> CGPoint? {
        guard let id, let index = order.firstIndex(where: { $0.id == id }),
              index / metrics.itemsPerPage == currentPage else { return nil }
        let slot = metrics.center(ofSlot: index % metrics.itemsPerPage)
        return CGPoint(x: origin.x + slot.x + pull.offset, y: origin.y + slot.y)
    }

    /// The app whose icon or name is under a point in the strip's space, if any. Only
    /// these count; the rest of a cell is the same as the gap between cells. The icon
    /// takes 6pt more on every side, for the remove badge on its corner.
    private func hitApp(at point: CGPoint) -> AppEntry? {
        apps.first { app in
            if let icon = itemFrames.icon[app.id], icon.insetBy(dx: -6, dy: -6).contains(point) { return true }
            if let label = itemFrames.label[app.id], label.insetBy(dx: -2, dy: -2).contains(point) { return true }
            return false
        }
    }

    /// A point in the visible grid, in the strip of pages.
    private func inStrip(_ point: CGPoint, metrics: GridMetrics) -> CGPoint {
        CGPoint(x: point.x + CGFloat(currentPage) * metrics.size.width - pull.offset, y: point.y)
    }

    /// Rename for the app under a right-click, if there is one. The menu is the grid's own: from
    /// SwiftUI's `.contextMenu` on the app, the grid's gestures took the first right-click (macOS 27.3).
    private func rename(at point: CGPoint, metrics: GridMetrics) -> (() -> Void)? {
        // The name being renamed keeps the menu of its text field.
        guard let app = hitApp(at: inStrip(point, metrics: metrics)), app.id != editingAppId else { return nil }
        cancelHold()
        press = nil
        endRename()
        return { startRename(app) }
    }

    // MARK: - Pointer, while not arranging

    /// A press on the grid, from `GridPressNSView`, in the visible grid's space. Returns
    /// true to keep a drag from SwiftUI: until a hold has started arranging, a drag on
    /// an icon turns the page and must not reach Apple's reorder. Once arranging starts
    /// the press is over here, and the rest of it is Apple's drag.
    private func pointer(_ phase: GridPressNSView.Phase, at point: CGPoint, time: TimeInterval,
                         metrics: GridMetrics) -> Bool {
        switch phase {
        case .down:
            // The name being renamed keeps its drags, so text can be selected in it.
            guard !isArranging, let app = hitApp(at: inStrip(point, metrics: metrics)), app.id != editingAppId else {
                cancelHold()
                press = nil
                return false
            }
            press = Press(id: app.id, start: point, lastX: point.x, lastTime: time)
            scheduleArranging(for: app.id)
            return false
        case .dragged:
            guard var current = press else { return false }
            let translation = CGSize(width: point.x - current.start.x, height: point.y - current.start.y)
            if !current.isSwiping, hypot(translation.width, translation.height) > 6 {
                cancelHold()
                current.isSwiping = true
            }
            if time > current.lastTime {
                let instant = (point.x - current.lastX) / CGFloat(time - current.lastTime)
                current.velocity = current.velocity * 0.5 + instant * 0.5
            }
            current.lastX = point.x
            current.lastTime = time
            if current.isSwiping {
                pull.offset = PageSwipe.follow(translation.width, page: currentPage, pageCount: totalPages)
            }
            press = current
            return true
        case .up:
            cancelHold()
            defer { press = nil }
            guard let current = press, current.isSwiping else { return false }
            let translation = point.x - current.start.x
            // A pointer that came to rest before it was let go has no flick left.
            let velocity = time - current.lastTime > 0.05 ? 0 : current.velocity
            finishPageSwipe(translation: translation,
                            predicted: translation + velocity * Self.flickProjection,
                            width: metrics.size.width)
            return false
        }
    }

    /// Holding an app without moving starts arranging (brandbook 7.18), and the same
    /// press goes on as Apple's drag: ending the press here lets its next drag event
    /// through to the reorder.
    private func scheduleArranging(for id: String) {
        cancelHold()
        holdTask = Task {
            try? await Task.sleep(for: Self.holdToArrange)
            guard !Task.isCancelled, let current = press, current.id == id, !current.isSwiping else { return }
            haptic(.levelChange)
            press = nil
            withAnimation(.easeOut(duration: 0.2)) { isArranging = true }
        }
    }

    private func cancelHold() {
        holdTask?.cancel()
        holdTask = nil
    }

    // MARK: - Page turn during a drag

    /// A drag held within `edgeWidth` of a side edge turns the page after `edgeDwell`,
    /// and keeps turning while it stays there. The session's location is in the grid's
    /// own space, which runs across every page; the page on screen starts at
    /// `currentPage` widths.
    private func updateEdgeTurn(_ session: DropSession, metrics: GridMetrics) {
        switch session.phase {
        case .entering, .active:
            let x = session.location.x - CGFloat(currentPage) * metrics.size.width
            if x < Self.edgeWidth {
                setEdgeTurn(-1)
            } else if x > metrics.size.width - Self.edgeWidth {
                setEdgeTurn(1)
            } else {
                setEdgeTurn(0)
            }
        default:
            stopEdgeTurn()
        }
    }

    private func setEdgeTurn(_ direction: Int) {
        guard direction != 0, (0..<totalPages).contains(currentPage + direction) else {
            stopEdgeTurn()
            return
        }
        if edgeTask != nil && edgeDirection == direction { return }
        edgeTask?.cancel()
        edgeDirection = direction
        edgeTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.edgeDwell)
                guard !Task.isCancelled, (0..<totalPages).contains(currentPage + direction) else { return }
                withAnimation(Self.pageTurn) { currentPage += direction }
                haptic(.generic)
            }
        }
    }

    private func stopEdgeTurn() {
        edgeTask?.cancel()
        edgeTask = nil
        edgeDirection = 0
    }

    private func remove(_ app: AppEntry) {
        haptic(.generic)
        withAnimation(Self.settle) { onRemove(app) }
    }

    /// Keyboard and VoiceOver path, since the pointer is the only other way in. It
    /// enters arranging first, as a hold does, so what an app does once at Done, a Dock
    /// restart say, is not done per step, and the grid follows the app to its page.
    private func move(_ app: AppEntry, by step: Int) {
        guard let next = apps.moving(app.id, by: step),
              let place = next.firstIndex(where: { $0.id == app.id }) else { return }
        if !isArranging {
            withAnimation(.easeOut(duration: 0.2)) { isArranging = true }
        }
        withAnimation(Self.settle) { onReorder(next) }
        withAnimation(Self.pageTurn) { currentPage = place / max(1, itemsPerPage) }
    }

    /// Ends whatever the pointer is doing.
    private func stopInteraction() {
        cancelHold()
        press = nil
        stopEdgeTurn()
    }

    private func endArranging() {
        stopInteraction()
        withAnimation(.easeOut(duration: 0.2)) { isArranging = false }
    }

    // MARK: - Paging

    private func finishPageSwipe(translation: CGFloat, predicted: CGFloat, width: CGFloat) {
        let target = PageSwipe.target(from: currentPage, pageCount: totalPages, translation: translation,
                                      predicted: predicted, width: width)
        withAnimation(Self.pageTurn) {
            currentPage = target
            pull.offset = 0
        }
    }

    private func haptic(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    // MARK: - Monitors

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Escape in a text field being edited, a grid label, the folder name or a
            // sidebar row, cancels that rename, not the arranging (brandbook 19), and an
            // Escape meant for the popup is the popup's.
            guard event.keyCode == 53, !(event.window?.firstResponder is NSText),
                  event.window === anchor.view?.window else { return event }
            endArranging()
            return nil
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }
}

/// Every page of the grid side by side: item i goes on page i / itemsPerPage, in the
/// slot `GridMetrics` gives it there. One layout for every page keeps the folder one
/// list to SwiftUI's reorder, so moving an app to another page is an ordinary move.
private nonisolated struct PagedGridLayout: Layout {
    let metrics: GridMetrics

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let pages = pageCount(appCount: subviews.count, itemsPerPage: metrics.itemsPerPage)
        return CGSize(width: CGFloat(pages) * metrics.size.width, height: metrics.size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let cell = ProposedViewSize(width: metrics.cellWidth, height: metrics.cellHeight)
        for (index, subview) in subviews.enumerated() {
            let page = index / metrics.itemsPerPage
            let slot = metrics.center(ofSlot: index % metrics.itemsPerPage)
            subview.place(
                at: CGPoint(x: bounds.minX + CGFloat(page) * metrics.size.width + slot.x, y: bounds.minY + slot.y),
                anchor: .center,
                proposal: cell
            )
        }
    }
}

/// The arranging wiggle. Driven by a timeline rather than a repeating animation:
/// a `repeatForever` animation leaks into every other change made in the same
/// transaction, and would have set the icons' slide into slots wobbling too.
/// Paused, the timeline costs nothing, and keeping the same view structure in
/// both states lets the remove badges animate in. It runs at 30 frames a second:
/// display rate took 30.5% of a core while arranging 11 icons, 30 frames 21.7%, and
/// the wiggle still looks right (brandbook 7.18).
private struct Wiggle: ViewModifier {
    let active: Bool
    /// The icon's place in the wiggle, from its id, so neighbours move out of step.
    /// Worked out once here rather than hashed again on every frame.
    private let phase: Double

    init(active: Bool, seed: String) {
        self.active = active
        self.phase = Double(abs(seed.hashValue) % 628) / 100
    }

    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !active)) { context in
            content
                .rotationEffect(.degrees(active ? angle(at: context.date) : 0))
                .animation(.easeOut(duration: 0.15), value: active)
        }
    }

    /// About two degrees each way, a little under four times a second, each icon
    /// out of step with its neighbours.
    private func angle(at date: Date) -> Double {
        sin(date.timeIntervalSinceReferenceDate * 2 * .pi / 0.28 + phase) * 1.8
    }
}

private struct DeleteBadge: View {
    let name: String
    let from: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // The iOS / iPadOS remove badge: a dark minus on a light grey disc.
            // Not the brand red: the badge marks an option, not an alarm, and a
            // red mark on every icon made the arranging grid read as errors.
            // Hierarchical foregroundStyle takes the mark first, the fill second.
            Image(systemName: "minus.circle.fill")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(Color.black.opacity(0.8), Color(white: 0.78))
        }
        .buttonStyle(PressedButtonStyle())
        .help("Remove from \(from)")
        .accessibilityLabel("Remove \(name) from \(from)")
    }
}

private struct RevertLabelButton: View {
    /// The app's own name, which the button brings back.
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // The house reset icon (7.21); no hover, it dims only while pressed (7.1).
            Image(nsImage: ResetIcon.image)
                .resizable()
                .scaledToFit()
                .frame(width: 10, height: 10)
                .foregroundStyle(.white)
        }
        .buttonStyle(PressedButtonStyle())
        .help("Use the app's own name")
        .accessibilityLabel("Use the app's own name, \(name)")
    }
}
