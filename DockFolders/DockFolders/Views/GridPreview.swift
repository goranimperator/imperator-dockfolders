// The same file in Imperator MenuBarFolders and Imperator DockFolders. Change it in one and copy
// it to the other unchanged.
import SwiftUI

/// The page shape at a glance: filled cells are the slots one page holds, clear ones the rest of
/// the last row. The filled cells are the window's tile grey, never brand red (brandbook 7.5).
struct GridPreview: View {
    let columns: Int
    let itemsPerPage: Int

    var body: some View {
        VStack(spacing: 1.5) {
            ForEach(0..<(itemsPerPage + columns - 1) / columns, id: \.self) { row in
                HStack(spacing: 1.5) {
                    ForEach(0..<columns, id: \.self) { column in
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(row * columns + column < itemsPerPage ? AppColors.tileFill : Color.clear)
                            .frame(width: 8, height: 8)
                    }
                }
            }
        }
        .padding(4)
        .background {
            RoundedRectangle(cornerRadius: 4)
                .stroke(Color.secondary.opacity(0.3), lineWidth: 1)
        }
        .help("\(itemsPerPage) apps per page, \(columns) per row")
        // The menus beside it say the same two numbers.
        .accessibilityHidden(true)
    }
}
