import SwiftUI
import AppKit

/// Compact pill-shaped icon button used in the sidebar option rows, as wide as the
/// switch on the row above. No hover state: it dims only while pressed (7.1).
struct PillIconButton: View {
    let image: Image
    let backgroundColor: Color
    let iconColor: Color
    var rotation: Double = 0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Capsule()
                    .fill(backgroundColor)
                image
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 9, height: 9)
                    .fontWeight(.bold)
                    .foregroundStyle(iconColor)
                    .rotationEffect(.degrees(rotation))
            }
            .frame(width: 29, height: 14)
        }
        .buttonStyle(PressedButtonStyle())
    }
}

/// The house reset icon (brandbook 7.21): a circle running 315 degrees, a short tail
/// along its tangent, and a right-angle arrowhead whose arms flank the tail.
///
/// Drawn rather than an SF Symbol: `arrow.counterclockwise` sets its arrowhead on the
/// circle, and the book draws its own (brandbook 7.21, D-88).
enum ResetIcon {
    static let image = make()

    /// `nonisolated`, so the drawing handler is too: AppKit calls it on whatever
    /// thread draws the image (brandbook 7.21).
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
        image.isTemplate = true   // takes the colour of the text beside it
        return image
    }
}
