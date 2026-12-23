import Foundation

nonisolated struct GridConfig: Codable, Hashable {
    var columns: Int
    var itemsPerPage: Int

    static let `default` = GridConfig(columns: 3, itemsPerPage: 9)

    static let columnOptions = [2, 3, 4, 5]
}

struct DockFolder: Identifiable, Hashable {
    let id: String
    /// The folder's number on disk. It stays when the folder gets a new name, and `id`, its path, does not.
    let diskID: String
    var name: String
    var apps: [AppEntry]
    var isInDock: Bool
    var gridConfig: GridConfig

    var url: URL {
        DockFoldersPath.baseURL.appending(path: name, directoryHint: .checkFileSystem)
    }

    var appCountText: String { apps.count == 1 ? "1 app" : "\(apps.count) apps" }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: DockFolder, rhs: DockFolder) -> Bool {
        lhs.id == rhs.id
            && lhs.diskID == rhs.diskID
            && lhs.name == rhs.name
            && lhs.isInDock == rhs.isInDock
            && lhs.apps == rhs.apps
            && lhs.gridConfig == rhs.gridConfig
    }
}
