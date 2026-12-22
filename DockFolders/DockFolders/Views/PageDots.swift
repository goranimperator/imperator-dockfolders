// The same file in Imperator MenuBarFolders and Imperator DockFolders. Change it in one and copy
// it to the other unchanged.
import SwiftUI

/// The dots under a paged grid, one for each page. A click goes to that page.
///
/// VoiceOver gets them as one stepper through the pages. Circles that only take a tap are not in
/// its tree at all.
struct PageDots: View {
    let count: Int
    let current: Int
    var spacing: CGFloat = 6
    var currentColor: Color = .primary
    var otherColor: Color = .secondary.opacity(0.4)
    let onSelect: (Int) -> Void

    static let size: CGFloat = 7

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(0..<count, id: \.self) { index in
                Circle()
                    .fill(index == current ? currentColor : otherColor)
                    .frame(width: Self.size, height: Self.size)
                    .contentShape(Rectangle())
                    .onTapGesture { onSelect(index) }
            }
        }
        .accessibilityRepresentation {
            Stepper(value: Binding(get: { current + 1 }, set: { onSelect($0 - 1) }), in: 1...max(count, 1)) {
                Text("Page")
            }
            .accessibilityValue("\(current + 1) of \(count)")
        }
    }
}
