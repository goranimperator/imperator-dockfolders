// The same file in Imperator MenuBarFolders and Imperator DockFolders. Change it in one and copy
// it to the other unchanged.

extension Array {
    /// The app picker's list with `others` added to it, in order: an app chosen in the file dialog
    /// while the search still ran is in the list when the search is done. Each app is there once,
    /// and this list's own row is the one that stays. `identity` says which rows are the same app.
    func merging<ID: Hashable>(_ others: [Element], identity: (Element) -> ID,
                               by areInIncreasingOrder: (Element, Element) -> Bool) -> [Element] {
        var seen: Set<ID> = []
        return (self + others).filter { seen.insert(identity($0)).inserted }.sorted(by: areInIncreasingOrder)
    }
}
