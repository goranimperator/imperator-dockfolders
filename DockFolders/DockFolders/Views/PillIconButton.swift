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
