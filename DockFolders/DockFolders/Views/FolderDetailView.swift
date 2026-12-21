import SwiftUI
import UniformTypeIdentifiers

struct FolderDetailView: View {
    let folder: DockFolder
    @Binding var selectedFolder: DockFolder?
    @Environment(FolderStore.self) private var store
    @State private var isEditing = false
    @State private var editedName: String = ""
    /// Why the last rename failed, shown in an alert.
    @State private var renameError: String?
    @State private var showAppPicker = false
    @State private var clickOutsideMonitor: Any?
    @FocusState private var isNameFieldFocused: Bool
    @State private var isArranging = false
    /// The folder whose order or contents changed while arranging. Its Dock icon
    /// is regenerated once, when arranging ends, rather than on every change:
    /// refreshing restarts the whole Dock.
    @State private var unsettledFolderURL: URL?

    private var labels: [String: String] {
        _ = store.labelsRevision
        return DockFoldersPath.loadLabels(in: folder.url)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding()

            Divider()

            GridSettingsBar(folder: folder)
            Divider()

            if folder.apps.isEmpty {
                emptyState
            } else {
                AppGridCarousel(
                    apps: folder.apps,
                    columns: folder.gridConfig.columns,
                    itemsPerPage: folder.gridConfig.itemsPerPage,
                    labels: labels,
                    isArranging: $isArranging,
                    onRemove: { app in
                        try? store.removeApp(from: folder, app: app, refreshDock: !isArranging)
                        if isArranging { unsettledFolderURL = folder.url }
                    },
                    onReorder: { newOrder in
                        store.reorderApps(in: folder, to: newOrder, refreshDock: !isArranging)
                        if isArranging { unsettledFolderURL = folder.url }
                    },
                    onSetLabel: { app, label in
                        store.saveLabel(for: folder, appFilename: app.localURL.lastPathComponent, label: label)
                    }
                )
                // One carousel per folder, so switching folders starts on page one
                // instead of animating the last folder's icons into this one's.
                .id(folder.url)
            }
        }
        .onChange(of: isArranging) { _, arranging in
            if !arranging { settleDockIcon() }
        }
        .onChange(of: folder.url) { _, _ in
            isArranging = false
            settleDockIcon()
        }
        .onChange(of: folder.apps.isEmpty) { _, empty in
            if empty { isArranging = false }
        }
        .onDisappear {
            settleDockIcon()
            removeClickOutsideMonitor()
        }
        .onChange(of: isNameFieldFocused) { _, focused in
            if !focused && isEditing { commitRename() }
        }
        .onChange(of: isEditing) { _, editing in
            if editing {
                installClickOutsideMonitor()
            } else {
                removeClickOutsideMonitor()
            }
        }
        .sheet(isPresented: $showAppPicker) {
            AppPickerView(folder: folder)
        }
        .alert("Could not rename the folder", isPresented: Binding(
            get: { renameError != nil },
            set: { if !$0 { renameError = nil } }
        )) {
            Button("OK") { renameError = nil }
        } message: {
            Text(renameError ?? "")
        }
    }

    private func installClickOutsideMonitor() {
        removeClickOutsideMonitor()
        clickOutsideMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            guard let window = event.window else { return event }
            let locationInWindow = event.locationInWindow
            if let responder = window.firstResponder as? NSView {
                let frameInWindow = responder.convert(responder.bounds, to: nil)
                if frameInWindow.contains(locationInWindow) {
                    return event
                }
            }
            window.makeFirstResponder(nil)
            return event
        }
    }

    private func removeClickOutsideMonitor() {
        if let m = clickOutsideMonitor {
            NSEvent.removeMonitor(m)
            clickOutsideMonitor = nil
        }
    }

    private var header: some View {
        HStack {
            if isEditing {
                TextField("Folder name", text: $editedName)
                    .onSubmit(commitRename)
                    .textFieldStyle(.bordered)
                    .textInputBorderShape(.roundedRectangle)
                    .frame(maxWidth: 250)
                    .focused($isNameFieldFocused)
                    // Focused once the field is in the window (brandbook 19).
                    .onAppear { isNameFieldFocused = true }
                    // Escape keeps the old name (brandbook 19).
                    .onExitCommand { isEditing = false }
            } else {
                Text(folder.name)
                    .font(.title2)
                    .fontWeight(.bold)
                    // Only the name gives way at the window's minimum width; the
                    // buttons keep their full labels.
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .onTapGesture(count: 2) {
                        editedName = folder.name
                        isEditing = true
                    }
            }

            Spacer()

            if !folder.apps.isEmpty {
                if isArranging {
                    // The one red control on screen while arranging, so the way
                    // out is never in doubt.
                    Button(action: { withAnimation(.easeOut(duration: 0.2)) { isArranging = false } }) {
                        Text("Done")
                            .fontWeight(.semibold)
                            .frame(minWidth: 52)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppColors.brand)
                    .fixedSize()
                    .help("Stop arranging (Esc)")
                } else {
                    Button(action: { withAnimation(.easeOut(duration: 0.2)) { isArranging = true } }) {
                        Label("Arrange", systemImage: "square.grid.3x3")
                    }
                    // The forced accent would make this one brand red; an explicit
                    // tint puts it back on the neutral the rest of the header uses.
                    .tint(.primary)
                    .fixedSize()
                    .help("Move and remove apps. You can also hold an app to start.")
                }
            }

            Button(action: { showAppPicker = true }) {
                Label("Add Apps", systemImage: "plus.app")
            }
            .tint(.primary)
            .fixedSize()

            Button(action: { store.toggleDock(for: folder) }) {
                Label(
                    folder.isInDock ? "Remove from Dock" : "Add to Dock",
                    systemImage: folder.isInDock ? "minus.circle" : "dock.rectangle"
                )
            }
            .tint(.primary)
            .fixedSize()
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "app.dashed")
                .font(.system(size: 48))
                .foregroundStyle(.tertiary)
            Text("No apps yet")
                .font(.title3)
                .foregroundStyle(.secondary)
            Button("Add Apps") { showAppPicker = true }
                .buttonStyle(.bordered)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private func commitRename() {
        let trimmed = editedName.trimmingCharacters(in: .whitespacesAndNewlines)
        isEditing = false
        guard !trimmed.isEmpty, trimmed != folder.name else { return }
        do {
            try store.renameFolder(folder, to: trimmed)
            selectedFolder = store.folders.first { $0.name == trimmed }
        } catch {
            // The selection stays on the folder, under its old name.
            renameError = error.localizedDescription
        }
    }

    private func settleDockIcon() {
        guard let url = unsettledFolderURL else { return }
        unsettledFolderURL = nil
        store.refreshDockIcon(forFolderAt: url)
    }
}

struct GridSettingsBar: View {
    let folder: DockFolder
    @Environment(FolderStore.self) private var store

    /// The whole bar has to fit the pane at its narrowest, so it tries the roomy spacing first and
    /// falls back to a tighter one instead of clipping. The pickers sit left with one gap between
    /// them, and the preview sits at the right edge, never closer than that same gap.
    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(gap: 20, pickerWidth: 60)
            row(gap: 12, pickerWidth: 56)
            row(gap: 8, pickerWidth: 52)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
    }

    private func row(gap: CGFloat, pickerWidth: CGFloat) -> some View {
        HStack(spacing: gap) {
            labelledPicker(
                "Per row",
                help: "How many apps the grid and the Dock popup show per row",
                options: GridConfig.columnOptions,
                width: pickerWidth,
                selection: Binding(
                    get: { folder.gridConfig.columns },
                    set: { newVal in
                        store.saveGridConfig(for: folder, config: folder.gridConfig.with(columns: newVal))
                    }
                )
            )

            labelledPicker(
                "Per page",
                help: "How many apps one page holds before the grid swipes sideways",
                // Only sizes that fill whole rows at this width.
                options: folder.gridConfig.pageOptions(),
                width: pickerWidth,
                selection: Binding(
                    get: { folder.gridConfig.itemsPerPage },
                    set: { newVal in
                        var config = folder.gridConfig
                        config.itemsPerPage = newVal
                        store.saveGridConfig(for: folder, config: config)
                    }
                )
            )

            Spacer(minLength: gap)

            if hasCustomLabels {
                Button(action: {
                    store.resetAllLabels(for: folder)
                }) {
                    // The house reset icon (7.21); no hover, it dims only while pressed (7.1).
                    HStack(spacing: 4) {
                        Image(nsImage: ResetIcon.image)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 11, height: 11)
                        Text("Reset labels")
                            .font(.caption)
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(PressedButtonStyle())
                .fixedSize()
            }

            gridPreview
        }
    }

    private func labelledPicker(_ title: String, help: String, options: [Int], width: CGFloat,
                                selection: Binding<Int>) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                // Without this the label wrapped to one character per line when
                // the window sat at its minimum width.
                .fixedSize()
            Picker(title, selection: selection) {
                ForEach(options, id: \.self) { n in
                    Text("\(n)").tag(n)
                }
            }
            .labelsHidden()
            .frame(width: width)
            // The forced accent would make the number brand red.
            .tint(.primary)
        }
        .help(help)
    }

    private var hasCustomLabels: Bool {
        _ = store.labelsRevision
        return !DockFoldersPath.loadLabels(in: folder.url).isEmpty
    }

    /// The page shape at a glance: filled cells are the slots one page holds,
    /// empty ones the rest of the last row. The filled cells are the window's tile grey,
    /// the empty ones left clear, never brand red (brandbook 7.5).
    private var gridPreview: some View {
        let cols = folder.gridConfig.columns
        let rows = Int(ceil(Double(folder.gridConfig.itemsPerPage) / Double(cols)))
        return VStack(spacing: 1.5) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: 1.5) {
                    ForEach(0..<cols, id: \.self) { col in
                        let index = row * cols + col
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(index < folder.gridConfig.itemsPerPage
                                  ? AppColors.tileFill
                                  : Color.clear)
                            .frame(width: 8, height: 8)
                    }
                }
            }
        }
        .padding(4)
        .background {
            RoundedRectangle(cornerRadius: 4)
                .stroke(Color.secondary.opacity(0.3), lineWidth: 1)
        }
        .help("\(folder.gridConfig.itemsPerPage) apps per page, \(folder.gridConfig.columns) per row")
    }
}

/// The two decisions a click-and-drag page swipe makes, shared by the main
/// grid and the Dock popup so they feel the same.
enum PageSwipe {
    /// How far the pages follow the pointer. Past the first or last page they
    /// follow at a third of the distance, so they give without pretending
    /// there is more.
    static func follow(_ translation: CGFloat, page: Int, pageCount: Int) -> CGFloat {
        let pastStart = page == 0 && translation > 0
        let pastEnd = page >= pageCount - 1 && translation < 0
        return pastStart || pastEnd ? translation / 3 : translation
    }

    /// The page a released swipe settles on: a fifth of a page's width turns
    /// it, and a quick flick turns it even if it did not travel that far.
    static func target(from page: Int, pageCount: Int, release value: DragGesture.Value, width: CGFloat) -> Int {
        target(from: page, pageCount: pageCount, translation: value.translation.width,
               predicted: value.predictedEndTranslation.width, width: width)
    }

    /// The same decision from a raw translation and where its speed would carry it,
    /// for a swipe read from mouse events rather than a gesture.
    static func target(from page: Int, pageCount: Int, translation: CGFloat, predicted: CGFloat,
                       width: CGFloat) -> Int {
        let threshold = width * 0.2
        let travel = abs(predicted) > abs(translation) ? predicted : translation
        if travel < -threshold && page < pageCount - 1 { return page + 1 }
        if travel > threshold && page > 0 { return page - 1 }
        return page
    }
}

/// Turns a scroll into one page change per gesture, from a trackpad or a mouse.
///
/// The two differ enough to need separate rules. A trackpad reports a gesture:
/// `.began` starts it, a momentum tail follows it, and both axes carry precise
/// deltas, so a page turn is a horizontal swipe and vertical scrolling is left
/// alone. A plain mouse wheel reports none of that: no phase, no momentum, and
/// on most mice no horizontal axis at all. Held to the trackpad rules it could
/// never turn a page. Ported from Imperator MenuBarFolders.
struct PageSwipeAccumulator {
    /// Far enough that a diagonal two-finger scroll never turns a page.
    private static let trackpadThreshold: CGFloat = 10
    /// One detent. Each wheel event counts as at least one (see `detents`), and
    /// the latch below keeps a fast spin to one page.
    private static let wheelThreshold: CGFloat = 1
    /// A wheel gesture has no end, so a pause ends it instead. Below this,
    /// spinning the wheel keeps adding to the same gesture and turns one page.
    private static let wheelGap: TimeInterval = 0.25

    private var x: CGFloat = 0
    private var y: CGFloat = 0
    private var triggered = false
    private var lastWheelTime: TimeInterval = -1

    /// Returns -1 for a page back, 1 for a page forward, 0 for nothing yet.
    mutating func direction(for event: NSEvent) -> Int {
        // Only a real gesture has phases. Precise deltas alone are not enough:
        // wheel smoothers (Mos, remote desktops) send precise deltas with no
        // phase, and under the trackpad rules nothing ever reset them.
        if event.phase != [] || event.momentumPhase != [] {
            return trackpadDirection(for: event)
        }
        return wheelDirection(for: event)
    }

    /// A wheel event as whole detents, never less than one. With the default
    /// scroll acceleration a slow notch reports about 0.1, so raw deltas never
    /// reached a threshold notch by notch.
    private static func detents(_ value: CGFloat) -> CGFloat {
        if value == 0 { return 0 }
        return value > 0 ? max(1, value) : min(-1, value)
    }

    private mutating func trackpadDirection(for event: NSEvent) -> Int {
        if event.phase == .began { reset() }
        if event.phase == .cancelled || event.phase == .ended {
            reset()
            return 0
        }
        // The momentum tail is one gesture's leftovers, not a new swipe.
        if event.momentumPhase != [] { return 0 }
        guard !triggered else { return 0 }
        x += event.scrollingDeltaX
        y += event.scrollingDeltaY
        guard abs(x) > abs(y), abs(x) > Self.trackpadThreshold else { return 0 }
        triggered = true
        return x > 0 ? -1 : 1
    }

    private mutating func wheelDirection(for event: NSEvent) -> Int {
        if lastWheelTime < 0 || event.timestamp - lastWheelTime > Self.wheelGap { reset() }
        lastWheelTime = event.timestamp
        guard !triggered else { return 0 }
        x += Self.detents(event.scrollingDeltaX)
        y += Self.detents(event.scrollingDeltaY)
        // Whichever axis the wheel actually moves: a plain wheel only has Y.
        let delta = abs(x) >= abs(y) ? x : y
        guard abs(delta) >= Self.wheelThreshold else { return 0 }
        triggered = true
        // Up or left goes back, the same way a swipe of that sign does.
        // NSEvent has already applied the natural-scrolling preference.
        return delta > 0 ? -1 : 1
    }

    mutating func reset() {
        x = 0
        y = 0
        triggered = false
    }
}

/// Where each slot of a page sits. Ported from Imperator MenuBarFolders.
nonisolated struct GridMetrics {
    static let spacing: CGFloat = 12
    static let horizontalPadding: CGFloat = 24
    /// Breathing room above and below the grid inside its page.
    static let verticalPadding: CGFloat = 24

    let size: CGSize
    let columns: Int
    let itemsPerPage: Int
    let rows: Int
    let cellWidth: CGFloat
    let cellHeight: CGFloat
    let top: CGFloat

    init(size: CGSize, columns: Int, itemsPerPage: Int) {
        self.size = size
        self.columns = max(1, columns)
        self.itemsPerPage = max(1, itemsPerPage)
        rows = max(1, Int(ceil(Double(itemsPerPage) / Double(max(1, columns)))))
        let availableWidth = size.width - Self.horizontalPadding * 2 - Self.spacing * CGFloat(self.columns - 1)
        let availableHeight = size.height - Self.verticalPadding - Self.spacing * CGFloat(rows - 1)
        cellWidth = max(1, availableWidth / CGFloat(self.columns))
        cellHeight = max(1, min(availableHeight / CGFloat(rows), cellWidth * 1.2))
        // Centred vertically, as the stacked grid this replaces was.
        let gridHeight = cellHeight * CGFloat(rows) + Self.spacing * CGFloat(rows - 1)
        top = (size.height - gridHeight) / 2
    }

    func center(ofSlot slot: Int) -> CGPoint {
        let col = slot % columns
        let row = slot / columns
        return CGPoint(
            x: Self.horizontalPadding + CGFloat(col) * (cellWidth + Self.spacing) + cellWidth / 2,
            y: top + CGFloat(row) * (cellHeight + Self.spacing) + cellHeight / 2
        )
    }
}

/// How many pages a given number of apps needs.
/// Where each app's icon and name sit in the grid's strip, by app id. A class, so
/// recording a frame redraws nothing.
final class ItemFrames {
    var icon: [String: CGRect] = [:]
    var label: [String: CGRect] = [:]
}

/// Puts a dropped app on the page on screen, where it was dropped. The reorder
/// works on one flat list, so two drops land on a neighbouring page: one in an
/// empty slot after a page's last app (4 per row and 9 per page leave three),
/// which can read as before the next page's first app, and one from an earlier
/// page before this page's first app, which the removal shifts back a page.
/// The app takes the nearest slot of this page instead, as on an iPhone.
nonisolated func keepOnPage<ID: Equatable, T: Identifiable>(_ id: ID?, in order: inout [T], page: Int,
                                                         itemsPerPage: Int) where T.ID == ID {
    let perPage = max(1, itemsPerPage)
    let first = page * perPage
    let last = min(first + perPage, order.count) - 1
    guard let id, first <= last, let index = order.firstIndex(where: { $0.id == id }) else { return }
    let target = min(max(index, first), last)
    guard target != index else { return }
    order.insert(order.remove(at: index), at: target)
}

nonisolated func pageCount(appCount: Int, itemsPerPage: Int) -> Int {
    max(1, Int(ceil(Double(max(appCount, 0)) / Double(max(1, itemsPerPage)))))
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
/// A SwiftUI gesture on an icon cannot do this job. Measured on macOS 27.3 in
/// Imperator MenuBarFolders: while a gesture on the icon holds the press, Apple's
/// drag to reorder never starts in that press, not even once the gesture is masked
/// off, so a hold that started arranging had to be let go before the app could be
/// dragged. A monitor holds nothing, so the same press goes straight on into
/// Apple's drag. The handler keeps a drag event from SwiftUI by returning true:
/// before a hold has started arranging, a drag on an icon turns the page and must
/// not reach the reorder.
final class GridPressNSView: NSView {
    enum Phase { case down, dragged, up }

    var onPointer: ((Phase, CGPoint, TimeInterval) -> Bool)?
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
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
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
}

/// A weak reference to an AppKit view, for a SwiftUI view that needs the window it is in.
final class ViewAnchor {
    weak var view: NSView?
}

struct GridPressOverlay: NSViewRepresentable {
    /// Gets the view, which spans the grid on screen, for turning grid points into
    /// window coordinates.
    let anchor: ViewAnchor
    let onPointer: (GridPressNSView.Phase, CGPoint, TimeInterval) -> Bool

    func makeNSView(context: Context) -> GridPressNSView {
        let view = GridPressNSView()
        view.onPointer = onPointer
        anchor.view = view
        return view
    }

    func updateNSView(_ nsView: GridPressNSView, context: Context) {
        nsView.onPointer = onPointer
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
    /// Custom names, keyed by the app's file name in the folder.
    let labels: [String: String]
    @Binding var isArranging: Bool
    let onRemove: (AppEntry) -> Void
    let onReorder: ([AppEntry]) -> Void
    let onSetLabel: (AppEntry, String?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var currentPage = 0
    @State private var pageDragOffset: CGFloat = 0
    @State private var editingAppId: String?
    /// Where each app's icon and name sit in the strip, for the hit test.
    @State private var itemFrames = ItemFrames()
    /// The strip's own space: every page side by side, the tap's and the frames' space.
    /// Nonisolated: `onGeometryChange` reads it in a Sendable closure.
    nonisolated private static let stripSpace = "gridStrip"

    private func checkMissing() {
        missing = Set(apps.filter { !$0.exists }.map(\.id))
    }
    @State private var editingText = ""
    @State private var clickOutsideMonitor: Any?
    @FocusState private var isLabelFieldFocused: Bool
    @State private var swipe = PageSwipeAccumulator()
    @State private var press: Press?
    @State private var holdTask: Task<Void, Never>?
    @State private var edgeTask: Task<Void, Never>?
    @State private var edgeDirection = 0
    @State private var keyMonitor: Any?
    @State private var anchor = ViewAnchor()
    /// Ids of the apps whose file is gone. Checked when the list changes, never per
    /// redraw: the page follows the pointer on every drag event.
    @State private var missing: Set<String> = []

    /// Icons settling into slots: quick, with a little give at the end.
    private static let settle = Animation.spring(response: 0.32, dampingFraction: 0.78)
    private static let pageTurn = Animation.interactiveSpring(response: 0.35, dampingFraction: 0.86)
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
                    DragGesture(minimumDistance: 6, coordinateSpace: .named(Self.stripSpace))
                        .onChanged { value in
                            guard !isOnIcon(value.startLocation) else { return }
                            pageDragOffset = PageSwipe.follow(value.translation.width, page: currentPage,
                                                              pageCount: totalPages)
                        }
                        .onEnded { value in
                            guard !isOnIcon(value.startLocation) else { return }
                            finishPageSwipe(translation: value.translation.width,
                                            predicted: value.predictedEndTranslation.width,
                                            width: geo.size.width)
                        }
                )
                .offset(x: pageDragOffset - CGFloat(currentPage) * metrics.size.width)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .clipped()
                .background {
                    ScrollWheelOverlay { event in
                        // A held icon owns paging: it either starts arranging or
                        // swipes the pages itself.
                        guard press == nil else { return }
                        let step = swipe.direction(for: event)
                        guard step != 0 else { return }
                        // Clamped rather than range-checked, so a page left past the
                        // end by a smaller Per page still steps back.
                        let target = min(max(currentPage + step, 0), totalPages - 1)
                        guard target != currentPage else { return }
                        withAnimation(Self.pageTurn) { currentPage = target }
                    }
                }
                .background {
                    GridPressOverlay(anchor: anchor) { phase, point, time in
                        pointer(phase, at: point, time: time, metrics: metrics)
                    }
                }
            }

            if totalPages > 1 {
                pageIndicator
                    .padding(.vertical, 12)
            }
        }
        .onChange(of: apps.count) { _, _ in
            currentPage = min(currentPage, totalPages - 1)
        }
        // Which apps are missing is checked when the list changes, never per redraw.
        // Checked when the list changes and again whenever the app comes back to the
        // front: an app deleted in the Finder meanwhile keeps its id, so the list alone
        // would never show it missing.
        .task(id: apps.map(\.id)) { checkMissing() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            checkMissing()
        }
        // And when a drive comes or goes, or the Mac wakes, with the app in front:
        // an app on an external drive goes missing and comes back with its id.
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
            checkMissing()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
            checkMissing()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
            checkMissing()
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
                if let id = editingAppId, let app = apps.first(where: { $0.id == id }) {
                    commitLabel(for: app)
                }
                editingAppId = nil
                stopInteraction()
                removeKeyMonitor()
            }
        }
        .onDisappear {
            stopInteraction()
            removeKeyMonitor()
            removeClickOutsideMonitor()
        }
        .onChange(of: isLabelFieldFocused) { _, focused in
            if !focused, let appId = editingAppId {
                if let app = apps.first(where: { $0.id == appId }) { commitLabel(for: app) }
                editingAppId = nil
            }
        }
        .onChange(of: editingAppId) { _, appId in
            if appId != nil {
                installClickOutsideMonitor()
            } else {
                removeClickOutsideMonitor()
            }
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
            .transition(.scale(scale: 0.4).combined(with: .opacity))
    }

    private func cellContent(_ app: AppEntry, metrics: GridMetrics) -> some View {
        let iconSize = min(metrics.cellWidth * 0.55, metrics.cellHeight * 0.55)
        let customLabel = labels[app.localURL.lastPathComponent]
        let displayName = customLabel ?? app.name

        return VStack(spacing: 4) {
            Image(nsImage: app.icon)
                .resizable()
                .interpolation(.high)
                .frame(width: iconSize, height: iconSize)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.stripSpace)) } action: {
                    itemFrames.icon[app.id] = $0
                }
                // Top left, overlapping the icon's corner, where iOS and iPadOS
                // put it.
                .overlay(alignment: .topLeading) {
                    if isArranging {
                        DeleteBadge { remove(app) }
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
                    // Focused once the field is in the window, as the folder name is.
                    .onAppear { isLabelFieldFocused = true }
                    .onExitCommand { editingAppId = nil }
            } else {
                HStack(spacing: 10) {
                    Text(displayName)
                        .font(.caption)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            editingText = displayName
                            editingAppId = app.id
                        }

                    if customLabel != nil {
                        RevertLabelButton { onSetLabel(app, nil) }
                    }
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.stripSpace)) } action: {
                    itemFrames.label[app.id] = $0
                }
                .frame(maxWidth: metrics.cellWidth - 4)
            }

            if missing.contains(app.id) {
                // The book's error colour: brand red text is too dark to read here.
                Text("Missing")
                    .font(.caption)
                    .foregroundStyle(AppColors.error)
            }
        }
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

    /// Where an app moving to its place in `order` lands, as its cell's centre in SwiftUI's
    /// global space, when that slot is on the page on screen (`DropLanding`). `origin` is the
    /// grid's visible frame's.
    private func landingPoint(of id: String?, in order: [AppEntry], metrics: GridMetrics,
                              origin: CGPoint) -> CGPoint? {
        guard let id, let index = order.firstIndex(where: { $0.id == id }),
              index / metrics.itemsPerPage == currentPage else { return nil }
        let slot = metrics.center(ofSlot: index % metrics.itemsPerPage)
        return CGPoint(x: origin.x + slot.x + pageDragOffset, y: origin.y + slot.y)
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

    // MARK: - Pointer, while not arranging

    /// A press on the grid, from `GridPressNSView`, in the visible grid's space. Returns
    /// true to keep a drag from SwiftUI: until a hold has started arranging, a drag on
    /// an icon turns the page and must not reach Apple's reorder. Once arranging starts
    /// the press is over here, and the rest of it is Apple's drag.
    private func pointer(_ phase: GridPressNSView.Phase, at point: CGPoint, time: TimeInterval,
                         metrics: GridMetrics) -> Bool {
        switch phase {
        case .down:
            let inGrid = CGPoint(x: point.x + CGFloat(currentPage) * metrics.size.width - pageDragOffset, y: point.y)
            // The name being renamed keeps its drags, so text can be selected in it.
            guard !isArranging, let app = hitApp(at: inGrid), app.id != editingAppId else {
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
                pageDragOffset = PageSwipe.follow(translation.width, page: currentPage, pageCount: totalPages)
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
    /// enters arranging first, as a hold does, so the Dock icon is redrawn once at
    /// Done rather than with a Dock restart per step, and the grid follows the app
    /// to its page.
    private func move(_ app: AppEntry, by step: Int) {
        var next = apps
        guard let from = next.firstIndex(where: { $0.id == app.id }) else { return }
        let to = min(max(from + step, 0), next.count - 1)
        guard to != from else { return }
        if !isArranging {
            withAnimation(.easeOut(duration: 0.2)) { isArranging = true }
        }
        next.insert(next.remove(at: from), at: to)
        withAnimation(Self.settle) { onReorder(next) }
        withAnimation(Self.pageTurn) { currentPage = to / max(1, itemsPerPage) }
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
            pageDragOffset = 0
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
            // Escape meant for the Dock popup is the popup's.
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

    /// A click anywhere but the label field being renamed ends the rename, which
    /// commits it.
    private func installClickOutsideMonitor() {
        removeClickOutsideMonitor()
        clickOutsideMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            guard let window = event.window else { return event }
            let locationInWindow = event.locationInWindow
            if let responder = window.firstResponder as? NSView {
                let frameInWindow = responder.convert(responder.bounds, to: nil)
                if frameInWindow.contains(locationInWindow) {
                    return event
                }
            }
            window.makeFirstResponder(nil)
            return event
        }
    }

    private func removeClickOutsideMonitor() {
        if let clickOutsideMonitor {
            NSEvent.removeMonitor(clickOutsideMonitor)
            self.clickOutsideMonitor = nil
        }
    }

    private var pageIndicator: some View {
        HStack(spacing: 6) {
            ForEach(0..<totalPages, id: \.self) { index in
                Circle()
                    .fill(index == currentPage ? Color.primary : Color.secondary.opacity(0.4))
                    .frame(width: 7, height: 7)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(Self.pageTurn) { currentPage = index }
                    }
            }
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
/// display rate took 30.5% of a core while arranging 11 icons in Imperator
/// MenuBarFolders, 30 frames 21.7%, and the wiggle still looks right (brandbook 7.18).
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

struct DeleteBadge: View {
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
        .help("Remove from folder")
        .accessibilityLabel("Remove from folder")
    }
}

struct RevertLabelButton: View {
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
        .accessibilityLabel("Use the app's own name")
    }
}
