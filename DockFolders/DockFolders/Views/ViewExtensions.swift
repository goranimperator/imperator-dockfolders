import SwiftUI
import AppKit

/// Tap-target helper shared across the app.
extension View {
    /// Make the entire bounding rect tappable, not just opaque subviews.
    func expandTapTarget() -> some View {
        contentShape(Rectangle())
    }
}

/// Full opacity at rest, 0.7 while pressed, no hover state (brandbook 7.1).
struct PressedButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary)
            .opacity(configuration.isPressed ? 0.7 : 1.0)
    }
}
