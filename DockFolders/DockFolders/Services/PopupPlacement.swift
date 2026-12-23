import CoreGraphics

/// Where the popup opens. In AppKit's coordinates, as the rest of this file.
enum PopupPlacement {
    /// The popup's lower left corner. Its arrow points down from the middle of its bottom edge, to the top
    /// of the icon on `tile`, or without Accessibility, where nobody knows the tile, to the pointer.
    static func origin(of size: CGSize, over tile: CGRect?, pointer: CGPoint, on screen: CGRect) -> CGPoint {
        // An icon has a tenth of its side of air around what one sees of it. Across the Dock a tile is hardly
        // wider than its icon, so its short side says how large the icon is, also in a Dock on the side.
        let tip = tile.map { CGPoint(x: $0.midX, y: $0.maxY - 1 - min($0.width, $0.height) / 10) }
            ?? CGPoint(x: pointer.x, y: screen.minY + 60)
        let room = screen.insetBy(dx: 4, dy: 4)
        return CGPoint(
            x: max(room.minX, min(tip.x - size.width / 2, room.maxX - size.width)),
            y: max(room.minY, min(tip.y, room.maxY - size.height))
        )
    }
}

/// Closes an open popup when the pointer has left it and the Dock. Each popup has one of its own.
struct PointerLeaving {
    /// The popup stays until the pointer has been in it: a swipe can end past its side, and VoiceOver and
    /// the keyboard open it with the pointer anywhere.
    var waitsForPointer = false

    init(popup: CGRect, pointer: CGPoint, screen: CGRect) {
        waitsForPointer = closes(popup, pointer: pointer, screen: screen)
    }

    /// Whether the popup closes now, with the pointer here. The Dock is somewhere below it.
    mutating func closes(_ popup: CGRect, pointer: CGPoint, screen: CGRect) -> Bool {
        if popup.insetBy(dx: -8, dy: -8).contains(pointer) {
            waitsForPointer = false
            return false
        }
        let isBelow = pointer.y < popup.minY && pointer.y >= screen.minY
        return !waitsForPointer && !isBelow
    }
}
