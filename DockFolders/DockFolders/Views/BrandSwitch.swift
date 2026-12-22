// The same file in Imperator MenuBarFolders and Imperator DockFolders. Change it in one and copy
// it to the other unchanged.
import SwiftUI

/// The stock macOS switch at the size and tint the sidebar rows use (brandbook 7.2).
///
/// It is the last thing in its row, so it is scaled from the side that faces the row's
/// margin: `scaleEffect(0.55, anchor: .trailing)` puts the drawn edge on the margin. The
/// macOS 27 switch keeps a 54x24pt layout box whatever it draws, so the row that holds
/// it is held to 16pt with `.frame(height: 16)`, and the switch carries no frame.
///
/// No cursor modifier: the pointer stays the system arrow, the same as every
/// other switch on the system.
struct BrandSwitch: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(title, isOn: $isOn)
            .toggleStyle(.switch)
            .scaleEffect(0.55, anchor: .trailing)
            .tint(AppColors.brand)
            .labelsHidden()
    }
}
