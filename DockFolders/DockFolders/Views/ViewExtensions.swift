import SwiftUI
import AppKit

/// Tap-target helper shared across the app.
extension View {
    /// Make the entire bounding rect tappable, not just opaque subviews.
    func expandTapTarget() -> some View {
        contentShape(Rectangle())
    }
}
