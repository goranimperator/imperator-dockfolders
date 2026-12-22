// The same file in Imperator MenuBarFolders and Imperator DockFolders, as
// ReorderDifference+Apply.swift is.
import Testing
#if canImport(MenuBarFolders)
@testable import MenuBarFolders   // the DockFolders tests are built together with the code
#endif

struct ReorderTests {
    private struct Item: Identifiable { let id: Int }
    private let items = [1, 2, 3, 4].map(Item.init)

    @Test(arguments: [(2, 1, [1, 3, 2, 4]), (2, -1, [2, 1, 3, 4]), (3, 1, [1, 2, 4, 3])])
    func anItemMovesOneStep(id: Int, step: Int, order: [Int]) {
        #expect(items.moving(id, by: step)?.map(\.id) == order)
    }

    /// Nothing is saved for a move that goes nowhere.
    @Test(arguments: [(1, -1), (4, 1), (9, 1)])
    func anItemAtTheEndOrNotInTheListStays(id: Int, step: Int) {
        #expect(items.moving(id, by: step)?.map(\.id) == nil)
    }
}
