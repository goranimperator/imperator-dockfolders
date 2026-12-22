// The same file in Imperator MenuBarFolders and Imperator DockFolders. Change it in one and copy
// it to the other unchanged.
import AppKit
import SwiftUI

/// The two decisions a click-and-drag page swipe makes, shared by the main
/// grid and the popup so they feel the same.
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
/// never turn a page.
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

/// Where each slot of a page sits.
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
        rows = rowCount(items: itemsPerPage, columns: columns)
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

/// How many rows `items` fill at `columns` a row, at least one.
nonisolated func rowCount(items: Int, columns: Int) -> Int {
    max(1, Int(ceil(Double(max(items, 0)) / Double(max(1, columns)))))
}

/// How many pages a given number of apps needs.
nonisolated func pageCount(appCount: Int, itemsPerPage: Int) -> Int {
    rowCount(items: appCount, columns: itemsPerPage)
}

/// The page sizes on offer at each width. Every one is whole rows: a page that
/// ends part way through a row leaves empty slots inside the grid (4 per row and
/// 9 per page left three). 2 to 5 per row are Goran's table (2026-12-21).
nonisolated enum PageSizes {
    static let table: [Int: [Int]] = [
        2: [4, 6, 8],
        3: [6, 9, 12],
        4: [4, 8, 12, 16, 20],
        5: [5, 10, 15, 20, 25],
        6: [6, 12, 18, 24],
    ]

    /// The sizes to offer at `columns` a row. A folder saved with another size keeps
    /// it in the list until it is changed, so the picker still shows it.
    static func options(columns: Int, current: Int) -> [Int] {
        let sizes = table[columns] ?? []
        return sizes.contains(current) ? sizes : (sizes + [current]).sorted()
    }

    /// The size on offer nearest to `size`, the smaller on a tie, for a new width.
    static func nearest(to size: Int, columns: Int) -> Int {
        table[columns]?.min { abs($0 - size) < abs($1 - size) } ?? size
    }
}
