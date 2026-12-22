import Foundation
import AppKit
import Observation

/// File paths and JSON shapes. Read off the main actor (icon and launcher
/// generation), so it opts out of the module's default main-actor isolation.
nonisolated enum DockFoldersPath {
    static let baseURL = SystemAccess.applicationSupport.appending(path: "DockFolders", directoryHint: .checkFileSystem)

    /// The app's own files: three in each folder, and the sidebar's order beside the folders.
    enum File: String {
        case labels = ".labels", grid = ".gridconfig", order = ".apporder", folderOrder = ".folderorder"

        func url(in folderURL: URL) -> URL { folderURL.appending(path: rawValue, directoryHint: .checkFileSystem) }
    }

    static func loadLabels(in folderURL: URL) -> [String: String] {
        read(.labels, in: folderURL) ?? [:]
    }

    static func loadGridConfig(in folderURL: URL) -> GridConfig {
        guard let config: GridConfig = read(.grid, in: folderURL) else { return .default }
        // A hand-edited 0 would trap every grid and icon drawing at launch.
        return GridConfig(columns: max(config.columns, 1), itemsPerPage: max(config.itemsPerPage, 1))
    }

    /// The link names in `.apporder`. Empty when the folder was never arranged.
    static func loadOrder(in folderURL: URL) -> [String] {
        read(.order, in: folderURL) ?? []
    }

    static func loadFolderOrder() -> [String] {
        read(.folderOrder, in: baseURL) ?? []
    }

    /// Nil for a file that is missing or damaged.
    private static func read<Value: Decodable>(_ file: File, in folderURL: URL) -> Value? {
        (try? Data(contentsOf: file.url(in: folderURL))).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    /// Writes the whole file or leaves the old one as it was: on a full disk a plain write left it
    /// empty. Refuses a file it may not write, which `.atomic` would replace.
    static func save(_ value: some Encodable, as file: File, in folderURL: URL) throws {
        let url = file.url(in: folderURL), path = url.fileSystemPath
        if FileManager.default.fileExists(atPath: path), !FileManager.default.isWritableFile(atPath: path) {
            throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: path])
        }
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }

    /// Removes a file or a link. One that is gone already is no error.
    static func remove(_ url: URL) throws {
        do { try FileManager.default.removeItem(at: url) } catch CocoaError.fileNoSuchFile {}
    }

    /// The folder's links with the apps they stand for, in the one order the list, the popup and
    /// the Dock icon show: as arranged and then as the disk lists them, or by name if never arranged.
    /// Without aliases that lead nowhere and links to an app already listed; a symlink to an app that
    /// is gone stays. Nil for an unreadable folder.
    static func apps(in folderURL: URL) -> [(link: URL, app: URL)]? {
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.isAliasFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        var apps = contents.filter { $0.pathExtension == "app" }.compactMap { link in
            (try? URL(resolvingAliasFileAt: link, options: [.withoutUI, .withoutMounting])).map { (link: link, app: $0) }
        }
        let order = loadOrder(in: folderURL)
        if order.isEmpty {
            apps = apps.map { (name: $0.app.deletingPathExtension().lastPathComponent, app: $0) }
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                .map(\.app)
        } else {
            let arranged = order.compactMap { name in apps.first { $0.link.lastPathComponent == name } }
            apps = arranged + apps.filter { !order.contains($0.link.lastPathComponent) }
        }
        var shown: Set<String> = []
        return apps.filter { shown.insert($0.app.fileSystemPath).inserted }
    }
}

extension URL {
    /// The path as the deprecated `path` property gives it: percent decoded,
    /// with no trailing slash. `path(percentEncoded:)` keeps the slash a
    /// directory URL ends with (`directoryHint: .checkFileSystem` adds one for
    /// a directory on disk), and folder ids, the Dock URL variants and the
    /// path compares are built without it. The two differ only for an encoded
    /// slash or NUL (`%2F`, `%00`), which no file path produces.
    nonisolated var fileSystemPath: String {
        var path = path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }
}

/// Observation rather than ObservableObject: a view now re-renders only when a
/// property it actually read changes, not on every published change.
@MainActor
@Observable
final class FolderStore {
    static var baseURL: URL { DockFoldersPath.baseURL }

    var folders: [DockFolder] = []

    /// Bumped whenever a `.labels` file changes. Labels live on disk and are not
    /// part of `DockFolder`, so a new one changes nothing in `folders` and needs no
    /// reload. What shows or counts labels reads this to be told.
    private(set) var labelsRevision = 0

    /// The last change that did not work, for the alert in the main window.
    var failure: Failure?

    struct Failure {
        let title: String
        let message: String

        init(_ title: String, _ error: any Error) {
            self.title = title
            message = error.localizedDescription
        }
    }

    /// Makes a change on disk. False when it did not work, and then the alert says why.
    @discardableResult
    private func attempt(_ title: String, _ change: () throws -> Void) -> Bool {
        do {
            try change()
            return true
        } catch {
            failure = Failure(title, error)
            return false
        }
    }

    @ObservationIgnored private let fm = FileManager.default

    init() {
        ensureBaseDirectory()
        migrateAliasesToSymlinks()
        reload()
    }

    private func ensureBaseDirectory() {
        if !fm.fileExists(atPath: Self.baseURL.fileSystemPath) {
            try? fm.createDirectory(at: Self.baseURL, withIntermediateDirectories: true)
        }
    }

    private func migrateAliasesToSymlinks() {
        guard let folders = try? fm.contentsOfDirectory(
            at: Self.baseURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        for folderURL in folders {
            guard (try? folderURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            guard let items = try? fm.contentsOfDirectory(
                at: folderURL,
                includingPropertiesForKeys: [.isAliasFileKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for item in items where item.pathExtension == "app" {
                let vals = try? item.resourceValues(forKeys: [.isAliasFileKey, .isSymbolicLinkKey])
                let isAlias = vals?.isAliasFile == true
                let isSymlink = vals?.isSymbolicLink == true

                if isAlias && !isSymlink {
                    guard let resolved = try? URL(resolvingAliasFileAt: item, options: [.withoutUI, .withoutMounting]) else { continue }
                    try? fm.removeItem(at: item)
                    try? fm.createSymbolicLink(at: item, withDestinationURL: resolved)
                }
            }
        }
    }

    /// The folder with this name on disk, for a popup whose folder is not in the list. The name comes
    /// from the launcher's file, so one that leads out of the app's directory is refused.
    func loadFolder(named name: String) -> DockFolder? {
        guard (try? FolderNameError.check(name)) != nil else { return nil }
        let folderURL = Self.baseURL.appending(path: name, directoryHint: .checkFileSystem)
        guard fm.fileExists(atPath: folderURL.fileSystemPath) else { return nil }
        let apps = loadApps(in: folderURL)
        let isInDock = DockController.shared.isFolderInDock(folderURL)
        let gridConfig = DockFoldersPath.loadGridConfig(in: folderURL)
        return DockFolder(id: folderURL.fileSystemPath, name: name, apps: apps, isInDock: isInDock, gridConfig: gridConfig)
    }

    func refreshAll() {
        AppEntry.clearIconCache()
        reload()
        DockController.shared.regenerateAllIcons()
    }

    /// Reloads again once a Dock job has ended, so `isInDock` comes from the
    /// Dock's own list rather than from the change that was asked for.
    private func reload(after job: Task<Void, Never>) {
        Task {
            await job.value
            reload()
        }
    }

    func reload() {
        DockController.shared.invalidateDockCache()
        guard let contents = try? fm.contentsOfDirectory(
            at: Self.baseURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            folders = []
            return
        }

        let allFolders = contents
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map { folderURL in
                let name = folderURL.lastPathComponent
                let apps = loadApps(in: folderURL)
                let isInDock = DockController.shared.isFolderInDock(folderURL)
                let gridConfig = DockFoldersPath.loadGridConfig(in: folderURL)
                return DockFolder(id: folderURL.fileSystemPath, name: name, apps: apps, isInDock: isInDock, gridConfig: gridConfig)
            }

        let savedOrder = DockFoldersPath.loadFolderOrder()
        if savedOrder.isEmpty {
            folders = allFolders.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        } else {
            var ordered: [DockFolder] = []
            var remaining = allFolders
            for name in savedOrder {
                if let idx = remaining.firstIndex(where: { $0.name == name }) {
                    ordered.append(remaining.remove(at: idx))
                }
            }
            ordered.append(contentsOf: remaining.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending })
            folders = ordered
        }
    }

    private func loadApps(in folderURL: URL) -> [AppEntry] {
        (DockFoldersPath.apps(in: folderURL) ?? []).map { AppEntry(localURL: $0.link, resolvedURL: $0.app) }
    }

    @discardableResult
    private func saveOrder(_ links: [String], in folderURL: URL) -> Bool {
        attempt("Could not save the order of the apps") { try DockFoldersPath.save(links, as: .order, in: folderURL) }
    }

    func saveLabel(for folder: DockFolder, appFilename: String, label: String?) {
        attempt("Could not save the app name") { try writeLabel(in: folder.url, appFilename: appFilename, label: label) }
    }

    /// Sets or clears one app's typed name in the folder's `.labels`.
    private func writeLabel(in folderURL: URL, appFilename: String, label: String?) throws {
        var labels = DockFoldersPath.loadLabels(in: folderURL)
        if let label = label, !label.isEmpty {
            labels[appFilename] = label
        } else {
            labels.removeValue(forKey: appFilename)
        }
        if labels.isEmpty {
            try DockFoldersPath.remove(DockFoldersPath.File.labels.url(in: folderURL))
        } else {
            try DockFoldersPath.save(labels, as: .labels, in: folderURL)
        }
        labelsRevision += 1
    }

    func resetAllLabels(for folder: DockFolder) {
        resetLabels(in: [folder])
    }

    func resetAllLabelsAcrossFolders() {
        resetLabels(in: folders)
    }

    /// Goes on past a folder that refuses.
    private func resetLabels(in folders: [DockFolder]) {
        for folder in folders {
            attempt("Could not reset the app names") {
                try DockFoldersPath.remove(DockFoldersPath.File.labels.url(in: folder.url))
            }
        }
        labelsRevision += 1
    }

    func hasAnyCustomLabels() -> Bool {
        _ = labelsRevision
        return folders.contains { !DockFoldersPath.loadLabels(in: $0.url).isEmpty }
    }

    func saveGridConfig(for folder: DockFolder, config: GridConfig) {
        let saved = attempt("Could not save the grid size") { try DockFoldersPath.save(config, as: .grid, in: folder.url) }

        if saved && folder.isInDock {
            DockController.shared.refreshIcon(forFolderAt: folder.url)
        }

        reload()
    }

    func reorderFolders(to newOrder: [DockFolder]) {
        if saveFolderOrder(newOrder.map(\.name)) { folders = newOrder }
    }

    @discardableResult
    private func saveFolderOrder(_ names: [String]) -> Bool {
        attempt("Could not save the order of the DockFolders") {
            try DockFoldersPath.save(names, as: .folderOrder, in: Self.baseURL)
        }
    }

    /// `refreshDock: false` writes the order and leaves the Dock alone. The
    /// folder editor passes it while arranging, because refreshing restarts the
    /// whole Dock, and doing that on every drop made the Dock flash once per
    /// moved icon. The editor calls `refreshDockIcon(forFolderAt:)` once when
    /// arranging ends instead.
    func reorderApps(in folder: DockFolder, to newOrder: [AppEntry], refreshDock: Bool = true) {
        if saveOrder(newOrder.map(\.localURL.lastPathComponent), in: folder.url) {
            appsChanged(in: folder, refreshDock: refreshDock)
        }

        reload()
    }

    private func appsChanged(in folder: DockFolder, refreshDock: Bool) {
        if !refreshDock {
            unsettledFolders.insert(folder.url)
        } else if folder.isInDock {
            DockController.shared.refreshIcon(forFolderAt: folder.url)
        }
    }

    /// Regenerates a folder's icon and refreshes the Dock, if the folder is in
    /// it. Looked up by URL so a caller can still settle a folder the user has
    /// navigated away from. Returns at once: the Dock work runs in
    /// DockController's queue.
    func refreshDockIcon(forFolderAt url: URL) {
        guard let folder = folders.first(where: { $0.url == url }), folder.isInDock else { return }
        DockController.shared.refreshIcon(forFolderAt: folder.url)
    }

    func createFolder(name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try FolderNameError.check(trimmed)
        let url = Self.baseURL.appending(path: trimmed, directoryHint: .checkFileSystem)
        try fm.createDirectory(at: url, withIntermediateDirectories: false)
        reload()
    }

    /// The folder goes first: when that fails, the default and the Dock tile stay.
    func deleteFolder(_ folder: DockFolder) throws {
        let wasInDock = DockController.shared.isFolderInDock(folder.url)
        try fm.removeItem(at: folder.url)
        if UserDefaults.standard.string(forKey: DefaultFolder.key) == folder.name {
            UserDefaults.standard.removeObject(forKey: DefaultFolder.key)
        }
        if wasInDock {
            reload(after: DockController.shared.removeFromDock(folder.url))
        }
        reload()
    }

    func renameFolder(_ folder: DockFolder, to newName: String) throws {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != folder.name else { return }
        try FolderNameError.check(trimmed)

        // Read now, not from the snapshot: a sidebar field can commit through a
        // folder value from before the last reload.
        let wasInDock = DockController.shared.isFolderInDock(folder.url)

        // The move goes first: when it fails, the folder keeps its Dock tile.
        let newURL = Self.baseURL.appending(path: trimmed, directoryHint: .checkFileSystem)
        try fm.moveItem(at: folder.url, to: newURL)
        // The sidebar order is kept by name: the new name takes the old one's place,
        // or the reload below would list the folder as new, at the bottom. Written from
        // the order on screen, so a list that was still alphabetical keeps its place too.
        saveFolderOrder(folders.map { $0.name == folder.name ? trimmed : $0.name })
        // The default folder is kept by name, so it follows the rename.
        if UserDefaults.standard.string(forKey: DefaultFolder.key) == folder.name {
            UserDefaults.standard.set(trimmed, forKey: DefaultFolder.key)
        }

        if wasInDock {
            reload(after: DockController.shared.moveInDock(from: folder.url, to: newURL))
        }

        reload()
    }

    /// Adds the apps, then draws the folder's Dock icon and reloads once, however many there are.
    /// Returns the ones left out.
    func addApps(to folder: DockFolder, appURLs: [URL]) -> [AppNotAdded] {
        // Read before the first link: `.apporder` can still name an app that was removed.
        let shown = (DockFoldersPath.apps(in: folder.url) ?? []).map(\.link.lastPathComponent)
        var leftOut: [AppNotAdded] = []
        var added: [String] = []
        for appURL in appURLs {
            do {
                if try link(appURL, in: folder.url) { added.append(appURL.lastPathComponent) }
            } catch {
                leftOut.append(AppNotAdded(url: appURL, error: error))
            }
        }

        // In a folder arranged by hand the new ones go last, in the order given. A moved one has its place.
        let new = added.filter { !shown.contains($0) }
        if !new.isEmpty, !DockFoldersPath.loadOrder(in: folder.url).isEmpty {
            saveOrder(shown + new, in: folder.url)
        }

        if !added.isEmpty && folder.isInDock {
            DockController.shared.refreshIcon(forFolderAt: folder.url)
        }

        reload()
        return leftOut
    }

    /// Answers false when the folder has that app already. A link to an app that is gone, as after
    /// a move, gives way: order and typed names are kept by file name, so the new link has both.
    private func link(_ appURL: URL, in folderURL: URL) throws -> Bool {
        let linkURL = folderURL.appending(path: appURL.lastPathComponent, directoryHint: .checkFileSystem)
        let path = linkURL.fileSystemPath
        // Follows the link, so what it does not find is either nothing or a link to a missing app.
        if fm.fileExists(atPath: path) {
            guard AppDiscovery.identityPath(of: linkURL) == AppDiscovery.identityPath(of: appURL) else {
                throw FileNameTakenError()
            }
            return false
        }
        if (try? fm.destinationOfSymbolicLink(atPath: path)) != nil {
            try fm.removeItem(atPath: path)
        }
        try fm.createSymbolicLink(at: linkURL, withDestinationURL: appURL)
        return true
    }

    /// `refreshDock: false` as for `reorderApps(in:to:refreshDock:)`.
    func removeApp(from folder: DockFolder, app: AppEntry, refreshDock: Bool = true) {
        if attempt("Could not remove \(app.name)", { try DockFoldersPath.remove(app.localURL) }) {
            // Its typed name goes with it, or the app added back later would get it again.
            if DockFoldersPath.loadLabels(in: folder.url)[app.localURL.lastPathComponent] != nil {
                try? writeLabel(in: folder.url, appFilename: app.localURL.lastPathComponent, label: nil)
            }
            appsChanged(in: folder, refreshDock: refreshDock)
        }

        reload()
    }

    /// Folders changed while arranging whose Dock icon has not been drawn again.
    /// Kept here, not in the editor, so a quit settles them too.
    @ObservationIgnored private var unsettledFolders: Set<URL> = []

    /// Draws the Dock icon of every folder changed while arranging: when arranging
    /// ends, when the editor moves to another folder or goes, and before a quit.
    func settleDockIcons() {
        let urls = unsettledFolders
        unsettledFolders = []
        for url in urls { refreshDockIcon(forFolderAt: url) }
    }

    /// Returns at once. The reload here already shows the folder in or out of
    /// the Dock (DockController answers with the change asked for); the one
    /// after the job reads the Dock's own list.
    func toggleDock(for folder: DockFolder) {
        if folder.isInDock {
            reload(after: DockController.shared.removeFromDock(folder.url))
        } else {
            reload(after: DockController.shared.addToDock(folder.url))
        }
        reload()
    }
}

/// A name that would not stay a visible folder of its own: a leading dot hides it
/// from the list, and a slash puts it inside another folder or outside the app's.
enum FolderNameError: LocalizedError {
    case invalid

    static func check(_ name: String) throws {
        if name.hasPrefix(".") || name.contains("/") { throw FolderNameError.invalid }
    }

    var errorDescription: String? {
        "A DockFolder name cannot start with a dot or contain a slash."
    }
}

/// An app `addApps(to:appURLs:)` left out, and why.
struct AppNotAdded {
    let url: URL
    let error: any Error

    var name: String { url.deletingPathExtension().lastPathComponent }
}

/// Another app in the folder has the file name, which is what a folder keeps its apps by.
struct FileNameTakenError: Error {}

extension [AppNotAdded] {
    var alertTitle: String {
        count == 1 ? "Could not add \(self[0].name)" : "Could not add \(count) apps"
    }

    /// Two sentences and a list of names at most: an alert does not scroll, and one that grew
    /// with each app put its button below the screen.
    var alertMessage: String {
        let taken = filter { $0.error is FileNameTakenError }
        var parts: [String] = []
        if taken.count == 1 {
            parts.append("Another app in this DockFolder has the same file name. Remove that one first to add \(taken[0].url.fileSystemPath).")
        } else if !taken.isEmpty {
            parts.append("Other apps in this DockFolder have the same file names. Remove those first to add: \(taken.map(\.name).joined(separator: ", ")).")
        }
        // A folder that refuses one app refuses them all, so the first answer is enough.
        if let refused = first(where: { !($0.error is FileNameTakenError) }) {
            parts.append(refused.error.localizedDescription)
        }
        return parts.joined(separator: "\n\n")
    }
}

/// The folder the main window opens on, chosen in Settings. Kept by name, since a
/// folder's id is its path and changes when it is renamed; empty means none.
enum DefaultFolder {
    static let key = "defaultFolder"
}
