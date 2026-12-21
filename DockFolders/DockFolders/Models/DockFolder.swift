import Foundation

nonisolated struct GridConfig: Codable, Hashable {
    var columns: Int
    var itemsPerPage: Int

    static let `default` = GridConfig(columns: 3, itemsPerPage: 9)

    static let columnOptions = [2, 3, 4, 5]

    /// The page sizes on offer at each width, Goran's table (2026-12-21). Every
    /// one is whole rows: a page that ends part way through a row leaves empty
    /// slots inside the grid (4 per row and 9 per page left three).
    static let pageSizes: [Int: [Int]] = [
        2: [4, 6, 8],
        3: [6, 9, 12],
        4: [4, 8, 12, 16, 20],
        5: [5, 10, 15, 20, 25],
    ]

    /// The page sizes on offer at this width. A folder saved before the table
    /// keeps its own size in the list until it is changed, so the picker still
    /// shows it.
    func pageOptions() -> [Int] {
        let sizes = Self.pageSizes[columns] ?? [itemsPerPage]
        return sizes.contains(itemsPerPage) ? sizes : (sizes + [itemsPerPage]).sorted()
    }

    /// The config with a new width, its page size moved to the nearest one on
    /// offer there (the smaller on a tie).
    func with(columns newColumns: Int) -> GridConfig {
        let sizes = Self.pageSizes[newColumns] ?? [itemsPerPage]
        let size = sizes.min { abs($0 - itemsPerPage) < abs($1 - itemsPerPage) } ?? itemsPerPage
        return GridConfig(columns: newColumns, itemsPerPage: size)
    }
}

struct DockFolder: Identifiable, Hashable {
    let id: String
    var name: String
    var apps: [AppEntry]
    var isInDock: Bool
    var gridConfig: GridConfig

    var url: URL {
        DockFoldersPath.baseURL.appending(path: name, directoryHint: .checkFileSystem)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: DockFolder, rhs: DockFolder) -> Bool {
        lhs.id == rhs.id
            && lhs.name == rhs.name
            && lhs.isInDock == rhs.isInDock
            && lhs.apps == rhs.apps
            && lhs.gridConfig == rhs.gridConfig
    }
}
