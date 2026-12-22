// The same file in Imperator MenuBarFolders and Imperator DockFolders. Change it in one and copy
// it to the other unchanged.
import SwiftUI

/// Two columns of three dots, drawn in code, at the left of a reorderable row
/// (brandbook 7.18).
///
/// The sizes are half-points, not fractions like 3.33pt and 1.67pt. A fraction
/// falls between device pixels, and each dot rounds by where it happens to land,
/// so they come out visibly unequal. Half-points are exact at 2x.
///
/// Carries no colour of its own: the caller sets `foregroundStyle`, `.secondary`
/// (brandbook 7.18).
struct DragGrip: View {
    private static let dot: CGFloat = 3.5
    private static let columnGap: CGFloat = 1.5
    private static let rowGap: CGFloat = 2.5

    /// Three dot rows plus the two gaps between them: 15.5pt. Exposed so the
    /// glyph beside the grip can match its height exactly.
    static let height: CGFloat = dot * 3 + rowGap * 2

    var body: some View {
        VStack(spacing: Self.rowGap) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: Self.columnGap) {
                    Circle().frame(width: Self.dot, height: Self.dot)
                    Circle().frame(width: Self.dot, height: Self.dot)
                }
            }
        }
    }
}
