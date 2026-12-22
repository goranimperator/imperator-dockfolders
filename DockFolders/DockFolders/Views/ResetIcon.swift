// The same file in Imperator MenuBarFolders and Imperator DockFolders. Change it in one and copy
// it to the other unchanged.
import AppKit

/// Imperator EQ's reset icon, drawn the same way (Goran, 2026-12-20; brandbook 7.21): a
/// circle that runs counter-clockwise from 9 o'clock almost all the way round, a short
/// straight tail along its tangent, and a right-angle arrowhead whose two arms flank
/// that tail, so neither arm touches the circle. Strokes on a 24-unit grid with round
/// caps and joins, as a template image, so it takes the colour of the text next to it.
///
/// Drawn rather than an SF Symbol: `arrow.counterclockwise` sets its arrowhead on the
/// circle, and the book draws its own (brandbook 7.21, D-88).
enum ResetIcon {
    static let image = make()

    /// `nonisolated`, so the drawing handler is too: AppKit calls an image's drawing handler on whatever thread draws the image (NSImage.h), and a handler formed in main actor code traps off the main thread.
    nonisolated private static func make() -> NSImage {
        let image = NSImage(size: NSSize(width: 24, height: 24), flipped: false) { _ in
            let path = NSBezierPath()
            let centre = NSPoint(x: 12, y: 12)
            let radius: CGFloat = 9
            // From 9 o'clock counter-clockwise round to half past ten: 315 degrees.
            path.appendArc(withCenter: centre, radius: radius, startAngle: 180, endAngle: 135, clockwise: false)
            // On to the tip along the tangent at half past ten, which heads down-left.
            let end = path.currentPoint
            let step: CGFloat = 4 / CGFloat(2).squareRoot()
            let tip = NSPoint(x: end.x - step, y: end.y - step)
            path.line(to: tip)
            path.move(to: NSPoint(x: tip.x, y: tip.y + 5))
            path.line(to: tip)
            path.line(to: NSPoint(x: tip.x + 5, y: tip.y))
            path.lineWidth = 2.2
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            NSColor.black.setStroke()
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}
