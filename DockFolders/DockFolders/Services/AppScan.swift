// The same file in Imperator MenuBarFolders and Imperator DockFolders. Change it in one and copy
// it to the other unchanged.
import Foundation

/// Finds the app bundles on this Mac, and the drives they can be looked for on.
///
/// `nonisolated`: every call reads the disk, and a drive that sleeps or a server that stopped
/// answering holds it for as long as it takes. Call it off the main thread.
nonisolated enum AppScan {
    /// Where every Mac keeps its apps, and the ones Xcode carries inside itself. They are small
    /// and known, so they are searched however deep they go.
    static let standardFolders = [
        "/Applications",
        "/System/Applications",
        NSHomeDirectory() + "/Applications",
        "/Applications/Xcode.app/Contents/Applications",
    ]

    /// A drive is a whole file system, so it is searched three levels down:
    ///
    ///     /Volumes/SSD/Game.app              found
    ///     /Volumes/SSD/Games/Game.app        found
    ///     /Volumes/SSD/Games/Steam/Game.app  found
    ///     /Volumes/SSD/a/b/c/Game.app        not found, use the file dialog
    private static let driveLevels = 3

    /// A Time Machine store holds every app of every Mac backed up to it.
    private static let skippedFolders: Set<String> = ["Backups.backupdb"]

    /// Every app in `folders` and on `drives`, each app once. Returns what it has when the task
    /// around it is cancelled.
    static func apps(in folders: [String] = standardFolders, on drives: [URL] = []) -> [URL] {
        var walk = Walk()
        for folder in folders { walk.enter(folder, levels: .max) }
        for drive in drives { walk.enter(drive.fileSystemPath, levels: driveLevels) }
        return walk.apps
    }

    private struct Walk {
        private(set) var apps: [URL] = []
        /// The real path of each app found, so a link to it does not list it again.
        private var found: Set<String> = []
        /// How many levels were left the last time each folder was searched, by its real path.
        /// Links are followed, so a folder of apps linked into another is found, and one that
        /// leads back up ends here. A folder is searched again only with more levels left than
        /// before: reached first through a link far down, it would otherwise hide what lies deeper.
        private var searched: [String: Int] = [:]

        mutating func enter(_ folder: String, levels: Int) {
            let real = URL(filePath: folder, directoryHint: .isDirectory).resolvingSymlinksInPath().fileSystemPath
            if let before = searched[real], before >= levels { return }
            searched[real] = levels

            // By path, not by URL: the apps macOS keeps in a Cryptex are links, and the URL-based
            // listing leaves them out (brandbook 22.1).
            guard let entries = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return }
            for entry in entries where !entry.hasPrefix(".") {
                if Task.isCancelled { return }
                let path = (folder as NSString).appendingPathComponent(entry)
                if entry.hasSuffix(".app") {
                    let app = URL(filePath: path, directoryHint: .checkFileSystem)
                    if found.insert(app.resolvingSymlinksInPath().fileSystemPath).inserted { apps.append(app) }
                    continue
                }
                guard levels > 1, !skippedFolders.contains(entry) else { continue }
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
                enter(path, levels: levels == .max ? .max : levels - 1)
            }
        }
    }

    /// The name Finder shows, without the `.app` it adds when it shows all extensions.
    static func appName(at url: URL) -> String {
        let name = FileManager.default.displayName(atPath: url.fileSystemPath)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    /// Every mounted drive the settings offer a switch for.
    ///
    /// - the startup disk: `standardFolders` covers it.
    /// - not browsable: Recovery and its like are not disks anyone mounted to use.
    /// - not local: a network share answers when its server does.
    /// - internal: the setting says external. The file dialog reaches a second internal disk.
    static func externalVolumes() -> [URL] {
        let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeIsInternalKey, .volumeIsBrowsableKey,
                                         .volumeIsLocalKey, .volumeIsRootFileSystemKey]
        let mounted = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys),
                                                            options: [.skipHiddenVolumes]) ?? []
        return mounted.filter { url in
            guard let values = try? url.resourceValues(forKeys: keys) else { return false }
            return values.volumeIsRootFileSystem != true
                && values.volumeIsBrowsable == true
                && values.volumeIsLocal == true
                && values.volumeIsInternal != true
                && values.volumeName != nil
        }
    }

    static func volumeName(for volume: URL) -> String {
        (try? volume.resourceValues(forKeys: [.volumeNameKey]))?.volumeName ?? volume.lastPathComponent
    }
}
