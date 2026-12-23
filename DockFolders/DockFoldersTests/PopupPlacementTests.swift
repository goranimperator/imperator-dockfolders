import CoreGraphics
import Testing

/// In AppKit's coordinates, where y grows upwards.
struct PopupPlacementTests {
    private static let screen = CGRect(x: 0, y: 0, width: 1680, height: 1050)
    private static let popup = CGSize(width: 336, height: 380)

    /// The tile the Dock gives for an icon: 2 points wider and 14 higher, read from the Dock for icons of
    /// 32 and 48 points. That the icon is 2 points under the top of it is taken for granted here, and so is
    /// all of it for a Dock on the side.
    private func tile(of icon: CGRect, sideDock: Bool = false) -> CGRect {
        sideDock ? CGRect(x: icon.minX - 12, y: icon.minY - 1, width: icon.width + 14, height: icon.height + 2)
            : CGRect(x: icon.minX - 1, y: icon.minY - 12, width: icon.width + 2, height: icon.height + 14)
    }

    /// How far the arrow's tip is over what one sees of the icon. An icon has 100 of 1024 parts of air around it.
    private func gap(over icon: CGRect, sideDock: Bool = false) -> CGFloat {
        let origin = PopupPlacement.origin(of: Self.popup, over: tile(of: icon, sideDock: sideDock), pointer: .zero, on: Self.screen)
        return origin.y - (icon.maxY - icon.height * 100 / 1024)
    }

    /// The distance was a fixed number, right for icons of 48 points only.
    @Test(arguments: [16, 32, 48, 64, 128] as [CGFloat])
    func theArrowMeetsTheIcon(size: CGFloat) {
        #expect(abs(gap(over: CGRect(x: 800, y: 17, width: size, height: size))) < 1)
    }

    /// With the Dock on the left or right side the popup opens over the icon too, not beside it.
    @Test(arguments: [32, 48, 128] as [CGFloat])
    func theArrowMeetsTheIconInADockOnTheSide(size: CGFloat) {
        #expect(abs(gap(over: CGRect(x: 17, y: 300, width: size, height: size), sideDock: true)) < 1)
    }

    /// The place of the popup over an icon of 48 points, tuned by eye before there was a rule.
    @Test func overAnIconOf48PointsItOpensWhereItAlwaysHas() {
        let origin = PopupPlacement.origin(of: Self.popup, over: CGRect(x: 800, y: 5, width: 50, height: 62), pointer: .zero, on: Self.screen)
        #expect(origin == CGPoint(x: 825 - 168, y: 61))
    }

    @Test(arguments: [(20, 4), (1660, 1340)] as [(CGFloat, CGFloat)])
    func thePopupStaysOnTheScreen(iconX: CGFloat, x: CGFloat) {
        let icon = CGRect(x: iconX - 24, y: 10, width: 48, height: 48)
        #expect(PopupPlacement.origin(of: Self.popup, over: tile(of: icon), pointer: .zero, on: Self.screen).x == x)
    }

    /// The screen with the Dock need not be the one that starts at zero.
    @Test func anotherScreenHasEdgesOfItsOwn() {
        let left = CGRect(x: -1920, y: -200, width: 1920, height: 1080)
        let icon = CGRect(x: -1910, y: -190, width: 48, height: 48)
        let origin = PopupPlacement.origin(of: Self.popup, over: tile(of: icon), pointer: .zero, on: left)
        #expect(origin == CGPoint(x: -1916, y: -146))
    }

    /// Without Accessibility nobody knows where the icon is.
    @Test func withoutAnIconItOpensOverThePointer() {
        let origin = PopupPlacement.origin(of: Self.popup, over: nil, pointer: CGPoint(x: 600, y: 20), on: Self.screen)
        #expect(origin == CGPoint(x: 432, y: 60))
    }

    @Test func aTallPopupKeepsItsTopOnTheScreen() {
        let origin = PopupPlacement.origin(of: CGSize(width: 336, height: 1020), over: nil, pointer: CGPoint(x: 600, y: 20), on: Self.screen)
        #expect(origin.y == 26)
    }
}

struct PointerLeavingTests {
    private static let screen = CGRect(x: 0, y: 0, width: 1680, height: 1050)
    private static let popup = CGRect(x: 600, y: 60, width: 336, height: 380)
    private static let onTheTile = CGPoint(x: 768, y: 30), inThePopup = CGPoint(x: 700, y: 200)
    private static let farAway = CGPoint(x: 200, y: 900)

    /// Asks as the popup does, once for each place the pointer is found at.
    private func closes(openedAt start: CGPoint, afterSwipe: Bool = false, then places: [CGPoint]) -> [Bool] {
        var leaving = PointerLeaving(popup: Self.popup, pointer: start, screen: Self.screen)
        if afterSwipe { leaving.waitsForPointer = true }
        return places.map { leaving.closes(Self.popup, pointer: $0, screen: Self.screen) }
    }

    @Test func itClosesWhenThePointerHasLeftItAndTheDock() {
        #expect(closes(openedAt: Self.onTheTile, then: [Self.onTheTile, Self.inThePopup, Self.farAway]) == [false, false, true])
        #expect(closes(openedAt: Self.onTheTile, then: [Self.farAway]) == [true])
    }

    /// VoiceOver and the keyboard press a tile without the pointer. The popup was gone within 0.2 s.
    @Test func openedWithoutThePointerItStaysUntilThePointerHasBeenThere() {
        #expect(closes(openedAt: Self.farAway, then: [Self.farAway, Self.farAway, Self.inThePopup, Self.farAway]) == [false, false, false, true])
    }

    /// A swipe can end past the popup's side.
    @Test func afterASwipeItWaitsForThePointerToComeBack() {
        #expect(closes(openedAt: Self.onTheTile, afterSwipe: true, then: [Self.farAway, Self.inThePopup, Self.farAway]) == [false, false, true])
    }

    /// The popup leaves room for its edge, and for the Dock under it all the way across the screen.
    @Test(arguments: [(CGPoint(x: 593, y: 200), false), (CGPoint(x: 591, y: 200), true), (CGPoint(x: 10, y: 59), false),
                      (CGPoint(x: 10, y: 61), true), (CGPoint(x: 768, y: -1), true)])
    func theEdges(place: CGPoint, closes expected: Bool) {
        #expect(closes(openedAt: Self.onTheTile, then: [place]) == [expected])
    }
}
