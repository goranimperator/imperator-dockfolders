// The same file in Imperator MenuBarFolders and Imperator DockFolders. Change it in one and copy
// it to the other unchanged.
import SwiftUI

/// A number to choose from a menu, with its name to the left, for the bar over the grid.
struct LabelledPicker: View {
    let title: String
    let help: String
    let options: [Int]
    let width: CGFloat
    @Binding var selection: Int

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                // Without this the label wrapped to one character per line when
                // the window sat at its minimum width.
                .fixedSize()
            Picker(title, selection: $selection) {
                ForEach(options, id: \.self) { n in
                    Text("\(n)").tag(n)
                }
            }
            .labelsHidden()
            .frame(width: width)
            // The forced accent would make the number brand red.
            .tint(.primary)
        }
        .help(help)
    }
}
