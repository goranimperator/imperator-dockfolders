// The same file in Imperator MenuBarFolders and Imperator DockFolders, as GridPaging.swift is.
import AppKit
import Testing
#if canImport(MenuBarFolders)
@testable import MenuBarFolders   // the DockFolders tests are built together with the code
#endif

struct PageSwipeTests {
    @Test func thePagesFollowThePointerStepForStep() {
        #expect(PageSwipe.follow(80, page: 1, pageCount: 3) == 80)
        #expect(PageSwipe.follow(-80, page: 1, pageCount: 3) == -80)
    }

    @Test func pastTheFirstAndTheLastPageTheyFollowAThirdOfTheWay() {
        #expect(PageSwipe.follow(90, page: 0, pageCount: 3) == 30)
        #expect(PageSwipe.follow(-90, page: 0, pageCount: 3) == -90)
        #expect(PageSwipe.follow(-90, page: 2, pageCount: 3) == -30)
        #expect(PageSwipe.follow(90, page: 2, pageCount: 3) == 90)
    }

    @Test func aFifthOfAPageTurnsIt() {
        func target(_ translation: CGFloat) -> Int {
            PageSwipe.target(from: 1, pageCount: 3, translation: translation, predicted: translation, width: 500)
        }
        #expect(target(-101) == 2)
        #expect(target(101) == 0)
        #expect(target(-99) == 1)
        #expect(target(99) == 1)
    }

    @Test func aQuickFlickTurnsThePageBeforeAFifth() {
        #expect(PageSwipe.target(from: 1, pageCount: 3, translation: -30, predicted: -200, width: 500) == 2)
        #expect(PageSwipe.target(from: 1, pageCount: 3, translation: 30, predicted: 200, width: 500) == 0)
    }

    @Test func aSwipeNeverLeavesThePagesThereAre() {
        #expect(PageSwipe.target(from: 0, pageCount: 3, translation: 400, predicted: 400, width: 500) == 0)
        #expect(PageSwipe.target(from: 2, pageCount: 3, translation: -400, predicted: -400, width: 500) == 2)
    }
}

/// The events are made here and never posted, so nothing on the Mac scrolls.
struct PageSwipeAccumulatorTests {
    private enum Phase: Int64 { case began = 1, changed = 2, ended = 4, cancelled = 8 }

    private func trackpad(_ phase: Phase, dx: Int32, dy: Int32 = 0, at time: Double = 1) throws -> NSEvent {
        try event(units: .pixel, dx: dx, dy: dy, at: time) {
            $0.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase.rawValue)
        }
    }

    private func momentum(dx: Int32, at time: Double = 1) throws -> NSEvent {
        try event(units: .pixel, dx: dx, dy: 0, at: time) {
            $0.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 2)
        }
    }

    private func wheel(dx: Int32 = 0, dy: Int32 = 0, at time: Double) throws -> NSEvent {
        try event(units: .line, dx: dx, dy: dy, at: time) { _ in }
    }

    private func event(units: CGScrollEventUnit, dx: Int32, dy: Int32, at time: Double,
                       change: (CGEvent) -> Void) throws -> NSEvent {
        let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: units, wheelCount: 2,
                                         wheel1: dy, wheel2: dx, wheel3: 0))
        event.timestamp = CGEventTimestamp(time * 1_000_000_000)
        change(event)
        return try #require(NSEvent(cgEvent: event))
    }

    @Test func oneDetentOfAWheelTurnsAPage() throws {
        var swipe = PageSwipeAccumulator()
        #expect(swipe.direction(for: try wheel(dy: -1, at: 1)) == 1)
        #expect(swipe.direction(for: try wheel(dy: 1, at: 2)) == -1)
    }

    @Test func aTiltWheelTurnsAPageSideways() throws {
        var swipe = PageSwipeAccumulator()
        #expect(swipe.direction(for: try wheel(dx: -1, at: 1)) == 1)
        #expect(swipe.direction(for: try wheel(dx: 1, at: 2)) == -1)
    }

    /// With the default scroll acceleration a slow notch reports about a tenth of a line.
    @Test func aSlowDetentCountsAsAWholeOne() throws {
        var swipe = PageSwipeAccumulator()
        let slow = try event(units: .line, dx: 0, dy: 0, at: 1) {
            $0.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: -0.1)
        }
        #expect(swipe.direction(for: slow) == 1)
    }

    @Test func aFastSpinTurnsOnePageAndAPauseStartsANewOne() throws {
        var swipe = PageSwipeAccumulator()
        let spin = try (0..<6).map { swipe.direction(for: try wheel(dy: -3, at: 1 + Double($0) * 0.05)) }
        #expect(spin == [1, 0, 0, 0, 0, 0])
        #expect(swipe.direction(for: try wheel(dy: -1, at: 1.45)) == 0, "0.2 s after the last one is the same spin")
        #expect(swipe.direction(for: try wheel(dy: -1, at: 1.75)) == 1, "0.3 s after the last one is a new spin")
    }

    /// What Mos and remote desktops send: precise deltas without a phase.
    @Test func aSmoothedWheelTurnsAPageEachTime() throws {
        var swipe = PageSwipeAccumulator()
        func smooth(at time: Double) throws -> NSEvent { try event(units: .pixel, dx: 0, dy: -4, at: time) { _ in } }
        #expect(try smooth(at: 1).hasPreciseScrollingDeltas)
        #expect(swipe.direction(for: try smooth(at: 1)) == 1)
        #expect(swipe.direction(for: try smooth(at: 1.1)) == 0)
        #expect(swipe.direction(for: try smooth(at: 2)) == 1)
    }

    @Test func aTrackpadSwipeTurnsOnePageOnceItHasGoneFarEnough() throws {
        var swipe = PageSwipeAccumulator()
        #expect(swipe.direction(for: try trackpad(.began, dx: -6)) == 0)
        #expect(swipe.direction(for: try trackpad(.changed, dx: -6)) == 1)
        #expect(swipe.direction(for: try trackpad(.changed, dx: -40)) == 0)
        #expect(swipe.direction(for: try trackpad(.ended, dx: 0)) == 0)
        #expect(swipe.direction(for: try momentum(dx: -40)) == 0, "the tail of a swipe is not a new one")
        #expect(swipe.direction(for: try trackpad(.began, dx: 12)) == -1)
    }

    @Test func aCancelledSwipeLeavesNothingBehind() throws {
        var swipe = PageSwipeAccumulator()
        #expect(swipe.direction(for: try trackpad(.began, dx: -8)) == 0)
        #expect(swipe.direction(for: try trackpad(.cancelled, dx: 0)) == 0)
        #expect(swipe.direction(for: try trackpad(.changed, dx: -8)) == 0)
    }

    @Test func aNewSwipeStartsOverWhenTheLastOneNeverEnded() throws {
        var swipe = PageSwipeAccumulator()
        #expect(swipe.direction(for: try trackpad(.began, dx: -12)) == 1)
        #expect(swipe.direction(for: try trackpad(.began, dx: -12)) == 1)
    }

    @Test func scrollingUpAndDownOnATrackpadTurnsNoPage() throws {
        var swipe = PageSwipeAccumulator()
        #expect(swipe.direction(for: try trackpad(.began, dx: -12, dy: 20)) == 0)
        #expect(swipe.direction(for: try trackpad(.changed, dx: -12, dy: 20)) == 0)
    }
}

struct GridMetricsTests {
    @Test func thePageHoldsWholeRowsInTheMiddle() {
        let metrics = GridMetrics(size: CGSize(width: 600, height: 500), columns: 3, itemsPerPage: 9)
        #expect(metrics.rows == 3)
        let first = metrics.center(ofSlot: 0), last = metrics.center(ofSlot: 8)
        #expect(abs((first.x + last.x) / 2 - 300) < 0.001)
        #expect(abs((first.y + last.y) / 2 - 250) < 0.001)
        #expect(first.x - metrics.cellWidth / 2 == GridMetrics.horizontalPadding)
    }

    @Test func slotsGoLeftToRightAndThenDown() {
        let metrics = GridMetrics(size: CGSize(width: 600, height: 500), columns: 3, itemsPerPage: 9)
        let step = metrics.cellWidth + GridMetrics.spacing
        #expect(abs(metrics.center(ofSlot: 1).x - metrics.center(ofSlot: 0).x - step) < 0.001)
        #expect(metrics.center(ofSlot: 1).y == metrics.center(ofSlot: 0).y)
        #expect(metrics.center(ofSlot: 3).x == metrics.center(ofSlot: 0).x)
        #expect(metrics.center(ofSlot: 3).y > metrics.center(ofSlot: 0).y)
    }

    @Test func aTallPageDoesNotStretchItsCells() {
        let metrics = GridMetrics(size: CGSize(width: 600, height: 2000), columns: 3, itemsPerPage: 9)
        #expect(abs(metrics.cellHeight - metrics.cellWidth * 1.2) < 0.001)
    }

    /// A pane drawn before it has a size, and a hand-edited file.
    @Test func nothingIsDividedByZero() {
        let metrics = GridMetrics(size: .zero, columns: 0, itemsPerPage: 0)
        #expect(metrics.columns == 1 && metrics.itemsPerPage == 1 && metrics.rows == 1)
        #expect(metrics.cellWidth >= 1 && metrics.cellHeight >= 1)
    }
}

struct RowAndPageCountTests {
    @Test(arguments: [(1, 3, 1), (3, 3, 1), (4, 3, 2), (9, 3, 3), (20, 5, 4), (21, 5, 5)])
    func aRowThatIsStartedCounts(items: Int, columns: Int, rows: Int) {
        #expect(rowCount(items: items, columns: columns) == rows)
    }

    @Test func thereIsAlwaysOneRow() {
        #expect(rowCount(items: 0, columns: 3) == 1)
        #expect(rowCount(items: -4, columns: 3) == 1)
        #expect(rowCount(items: 4, columns: 0) == 4)
    }

    /// Whole numbers would overflow on a size like this from a hand-edited file.
    @Test func aHugePageSizeIsOnePage() {
        #expect(pageCount(appCount: 26, itemsPerPage: .max) == 1)
    }

    @Test(arguments: [(0, 9, 1), (9, 9, 1), (10, 9, 2), (26, 9, 3), (27, 9, 3), (5, 0, 5)])
    func aPageThatIsStartedCounts(apps: Int, perPage: Int, pages: Int) {
        #expect(pageCount(appCount: apps, itemsPerPage: perPage) == pages)
    }
}

struct KeepOnPageTests {
    private struct App: Identifiable { let id: Int }

    private func moved(_ id: Int?, in order: [Int], page: Int, itemsPerPage: Int) -> [Int] {
        var apps = order.map(App.init)
        keepOnPage(id, in: &apps, page: page, itemsPerPage: itemsPerPage)
        return apps.map(\.id)
    }

    /// 1 was dropped after 3, the last app of page 0, and landed first on page 1.
    @Test func aDropAfterThePagesLastAppStaysOnThePage() {
        #expect(moved(1, in: [2, 3, 4, 1, 5, 6], page: 0, itemsPerPage: 3) == [2, 3, 1, 4, 5, 6])
    }

    /// 1 came from page 0 and was dropped before page 1's first app, which its removal moved back.
    @Test func aDropBeforeThePagesFirstAppStaysOnThePage() {
        #expect(moved(1, in: [2, 3, 1, 4, 5, 6], page: 1, itemsPerPage: 3) == [2, 3, 4, 1, 5, 6])
    }

    @Test func aDropOnThePageIsLeftAlone() {
        #expect(moved(5, in: [1, 2, 3, 5, 4, 6], page: 1, itemsPerPage: 3) == [1, 2, 3, 5, 4, 6])
    }

    @Test func aLastPageThatIsNotFullKeepsItsApp() {
        #expect(moved(1, in: [2, 3, 1, 4], page: 1, itemsPerPage: 3) == [2, 3, 4, 1])
    }

    @Test func noAppAndAPageThatIsGoneChangeNothing() {
        #expect(moved(nil, in: [1, 2, 3], page: 0, itemsPerPage: 3) == [1, 2, 3])
        #expect(moved(9, in: [1, 2, 3], page: 0, itemsPerPage: 3) == [1, 2, 3])
        #expect(moved(1, in: [1, 2, 3], page: 4, itemsPerPage: 3) == [1, 2, 3])
    }
}

struct PageSizesTests {
    @Test func everySizeOnOfferFillsWholeRows() {
        #expect(PageSizes.table.keys.sorted() == [2, 3, 4, 5, 6])
        for (columns, sizes) in PageSizes.table {
            #expect(!sizes.isEmpty && sizes == sizes.sorted())
            #expect(sizes.allSatisfy { $0.isMultiple(of: columns) }, "\(columns) per row")
        }
    }

    @Test func aSavedSizeTheTableDoesNotHaveStaysInTheMenu() {
        #expect(PageSizes.options(columns: 4, current: 9) == [4, 8, 9, 12, 16, 20])
        #expect(PageSizes.options(columns: 4, current: 12) == [4, 8, 12, 16, 20])
    }

    @Test func aNewWidthTakesTheNearestSize() {
        #expect(PageSizes.nearest(to: 9, columns: 5) == 10)
        #expect(PageSizes.nearest(to: 25, columns: 2) == 8)
        #expect(PageSizes.nearest(to: 16, columns: 6) == 18)
    }

    @Test func theSmallerSizeWinsATie() {
        #expect(PageSizes.nearest(to: 6, columns: 4) == 4)
        #expect(PageSizes.nearest(to: 9, columns: 6) == 6)
    }

    /// A width from a hand-edited file.
    @Test func aWidthTheTableDoesNotHaveKeepsTheSize() {
        #expect(PageSizes.options(columns: 7, current: 14) == [14])
        #expect(PageSizes.nearest(to: 14, columns: 7) == 14)
    }
}
