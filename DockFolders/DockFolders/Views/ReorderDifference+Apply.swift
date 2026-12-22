// The same file in Imperator MenuBarFolders and Imperator DockFolders. Change it in one and copy
// it to the other unchanged.
import SwiftUI

/// The move SwiftUI hands over when a dragged item is dropped, applied to the list.
/// Apple's own example for a single collection (SwiftUI, reorderable containers;
/// brandbook 7.18): the moved items come out in their order and go back in before
/// `destination`, or at the end.
extension ReorderDifference where CollectionID == ReorderableSingleCollectionIdentifier {
    func apply<C>(to collection: inout C)
        where C: RangeReplaceableCollection,
              C.Element: Identifiable,
              C.Element.ID == ItemID
    {
        let moving = Set(sources)
        guard !moving.isEmpty else { return }

        // One in-place pass: drop the moved items and capture them in order.
        var moved: [C.Element] = []
        moved.reserveCapacity(moving.count)
        collection.removeAll { element in
            guard moving.contains(element.id) else { return false }
            moved.append(element)
            return true
        }

        switch destination.position {
        case .before(let id):
            let index = collection.firstIndex { $0.id == id } ?? collection.endIndex
            collection.insert(contentsOf: moved, at: index)
        case .end:
            collection.append(contentsOf: moved)
        }
    }
}

extension Array where Element: Identifiable {
    /// The list with one item moved `step` places, the path for the keyboard and VoiceOver. Nil when
    /// the item already stands at that end, so nothing is saved for a move that goes nowhere.
    func moving(_ id: Element.ID, by step: Int) -> [Element]? {
        guard let from = firstIndex(where: { $0.id == id }) else { return nil }
        let to = Swift.min(Swift.max(from + step, 0), count - 1)
        guard to != from else { return nil }
        var moved = self
        moved.insert(moved.remove(at: from), at: to)
        return moved
    }
}
