import SwiftUI

/// Shared brand color tokens for all Imperator apps. See section 2.6 of
/// the Imperator BrandBook for the full token set and usage rules. Only the
/// ones this app uses are here.
enum AppColors {
    static let brand = Color(red: 0xa0/255.0, green: 0x18/255.0, blue: 0x18/255.0)
    static let error = Color(red: 0.9, green: 0.3, blue: 0.3)
    /// Brandbook 7.5: one quiet grey for a tile in the window, here the filled cells
    /// of the page-shape preview.
    static let tileFill = Color.primary.opacity(0.05)
}
