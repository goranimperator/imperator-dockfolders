import AppKit
import Testing

/// What counts as a click on a folder in the Dock, and when the app listens. The taps themselves need
/// Accessibility and a program to hear, so no test here makes one.
struct DockClickTests {
    private static let second: UInt64 = 1_000_000_000

    @Test(arguments: [
        ("a click", 0.1, 3.0, false, true),
        ("a long press, which opens the Dock's menu", 0.4, 0, false, false),
        ("a drag that ends over a tile", 0.1, 12, false, false),
        ("Command or Control held", 0.1, 0, true, false),
    ])
    func onlyAPlainClickRunsTheLauncher(what: String, held: Double, moved: Double, modified: Bool, isClick: Bool) {
        let press = DockPress(location: CGPoint(x: 100, y: 1000), time: 5 * Self.second, modified: modified)
        let released = press.time + UInt64(held * Double(Self.second))
        #expect(press.isClick(releasedAt: CGPoint(x: 100 + moved, y: 1000), time: released) == isClick)
    }

    /// Two events can carry times out of order, and the difference must not trap.
    @Test func aReleaseFromBeforeThePressIsNoClick() {
        let press = DockPress(location: .zero, time: Self.second, modified: false)
        #expect(!press.isClick(releasedAt: .zero, time: Self.second - 1))
    }

    @Test func aTakenPressTakesItsReleaseAndNoOther() {
        var click = TakenClick<String>()
        let elsewhere = (taken: click.press(on: nil), release: click.release())
        #expect(!elsewhere.taken)
        #expect(elsewhere.release == nil)

        let onTile = (taken: click.press(on: "Dev"), drag: click.isTaken, release: click.release(), next: click.release())
        #expect(onTile.taken)
        #expect(onTile.drag)
        #expect(onTile.release == "Dev")
        #expect(onTile.next == nil)
    }

    /// The release of a taken press can get lost. Taken from the next click instead, it left the
    /// button stuck in whatever app that click was in.
    @Test func aLostReleaseHarmsNoLaterClick() {
        var click = TakenClick<String>()
        _ = click.press(on: "Dev")
        let next = (taken: click.press(on: nil), release: click.release())
        #expect(!next.taken)
        #expect(next.release == nil)

        _ = click.press(on: "Dev")
        click.drop()
        let afterDrop = click.release()
        #expect(afterDrop == nil)
    }

    /// In a mouse event's coordinates, where y grows downwards, and in AppKit's.
    @Test(arguments: [(500.0, 1040.0, true), (10, 500, true), (1670, 500, true), (840, 500, false), (840, 10, false)])
    func theDockSitsAtTheBottomOrASide(x: Double, y: Double, near: Bool) {
        let display = CGRect(x: 0, y: 0, width: 1680, height: 1050)
        #expect(DockEdge.isNear(CGPoint(x: x, y: y), of: display, bottom: display.maxY) == near)
        #expect(DockEdge.isNear(CGPoint(x: x, y: 1050 - y), of: display, bottom: display.minY) == near)
    }

    /// A rectangle is known by its upper corner in an event, and by its lower one in AppKit.
    @Test func aPlaceFromTheTopLeftIsTurnedOver() {
        #expect(NSPoint(fromTopLeft: CGPoint(x: 10, y: 20), screenHeight: 1000) == NSPoint(x: 10, y: 980))
        #expect(NSRect(fromTopLeft: CGRect(x: 10, y: 20, width: 30, height: 40), screenHeight: 1000)
                == NSRect(x: 10, y: 940, width: 30, height: 40))
        #expect(NSPoint(fromTopLeft: .zero).y == NSScreen.screens.first?.frame.height ?? 0)
    }

    /// A grant given while the app ran counted only after a restart.
    @Test func theAppListensOnceItIsAllowed() {
        SystemAccess.hasAccessibility = false
        SystemAccess.tapsAskedFor = 0
        let listener = DockClickListener(tileAt: { _ in nil }, pressed: { _, _ in }, released: {}, clicked: { _ in })
        listener.startIfAllowed()
        #expect(SystemAccess.tapsAskedFor == 0)

        SystemAccess.hasAccessibility = true
        listener.startIfAllowed()
        #expect(SystemAccess.tapsAskedFor == 1)
        // The system said no, so the next time it tries again.
        listener.startIfAllowed()
        #expect(SystemAccess.tapsAskedFor == 2)
    }
}
