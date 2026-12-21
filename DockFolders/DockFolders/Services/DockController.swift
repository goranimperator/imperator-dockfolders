import Foundation

@MainActor
class DockController {
    static let shared = DockController()

    private func dockURLVariants(for path: String) -> [String] {
        let withSpaces = "file://" + path
        let encoded = "file://" + path.replacingOccurrences(of: " ", with: "%20")
        // macOS stores dock URLs with and without trailing slash
        return [withSpaces, encoded, withSpaces + "/", encoded + "/"]
    }

    /// Whether a Dock entry's URL string is this folder's tile. Parsed and
    /// matched by path through `LauncherGenerator.folderName(forDockURL:)`, the
    /// same rule DockIconLocator uses. The raw string variants stay as a second
    /// check for entries written before the URL was properly encoded: a name
    /// with `#` in it was stored unescaped and does not parse back to its path.
    private func matchesFolder(_ urlString: String, folderURL: URL) -> Bool {
        if let url = URL(string: urlString),
           LauncherGenerator.folderName(forDockURL: url) == folderURL.lastPathComponent {
            return true
        }
        let launcherPath = LauncherGenerator.launcherURL(for: folderURL).fileSystemPath
        let folderPath = folderURL.fileSystemPath + "/"
        let allVariants = dockURLVariants(for: launcherPath) + dockURLVariants(for: folderPath)
        return allVariants.contains(urlString)
    }

    private var cachedDockURLs: Set<String>?

    /// Read all dock URLs once per batch of isFolderInDock calls.
    /// Call invalidateDockCache() after modifying the dock.
    private func dockURLSet() -> Set<String> {
        if let cached = cachedDockURLs { return cached }
        let apps = readDockSection("persistent-apps")
        let others = readDockSection("persistent-others")
        var urls = Set<String>()
        for entry in apps + others {
            if let tileData = entry["tile-data"] as? [String: Any],
               let fileData = tileData["file-data"] as? [String: Any],
               let urlString = fileData["_CFURLString"] as? String {
                urls.insert(urlString)
            }
        }
        cachedDockURLs = urls
        return urls
    }

    func invalidateDockCache() {
        cachedDockURLs = nil
    }

    /// Whether the folder is in the Dock, counting a change still queued for it:
    /// a folder asked into the Dock answers true while its job runs, so the
    /// window shows the change when it is asked for.
    func isFolderInDock(_ folderURL: URL) -> Bool {
        requested[folderURL.lastPathComponent]?.inDock ?? isListedInDock(folderURL)
    }

    /// Whether the Dock's own list holds the folder now.
    private func isListedInDock(_ folderURL: URL) -> Bool {
        dockURLSet().contains { matchesFolder($0, folderURL: folderURL) }
    }

    // MARK: - Dock work

    // Everything that changes the Dock or a launcher runs as one job in a queue,
    // off the main thread where it is slow. Jobs run one at a time, in the order
    // they were asked for: two builds of a launcher never overlap, and a removal
    // cannot be undone by a build that ends after it. The Dock restarts once,
    // after the last job, however many changed it.
    //
    // Folders are keyed by name, never by `URL` equality: a folder URL built
    // with `directoryHint: .checkFileSystem` carries a trailing slash, one
    // built otherwise may not, and the two do not compare equal.

    private var lastJob: Task<Void, Never>?
    /// Jobs queued or running, the Dock restart after the last one included.
    private var openJobs = 0
    /// Whether a finished job changed what the Dock shows, so the Dock restarts
    /// when the queue empties.
    private var restartDue = false
    /// Launchers whose tiles a finished job took out of the Dock's list, by path.
    /// Deleted just before the restart: until then the Dock still shows the
    /// tile, and a click on it would find no launcher and show a question mark.
    private var launchersToDelete: Set<String> = []
    /// Numbers jobs, so a later request for a folder can tell its job from an
    /// earlier one.
    private var jobCount = 0
    /// The newest icon job for each folder, so a newer request can cancel it.
    private var iconJobs: [String: (number: Int, task: Task<Void, Never>)] = [:]
    /// Dock changes asked for whose job has not finished, by folder name: true
    /// for into the Dock.
    private var requested: [String: (inDock: Bool, number: Int)] = [:]

    /// Whether no job is queued or running. The app waits for this before it
    /// quits, so a change is never left half done.
    var isIdle: Bool { openJobs == 0 }

    /// Queues `work` behind every job already queued. `work` hands anything slow
    /// to a `@concurrent` function and returns true when the Dock has to restart
    /// to show what it changed. `restartFirst` runs a restart still due before
    /// the work starts, for long work that does not change the Dock's list.
    @discardableResult
    private func enqueue(restartFirst: Bool = false, _ work: @escaping @MainActor () async -> Bool) -> Task<Void, Never> {
        let previous = lastJob
        openJobs += 1
        let job = Task {
            await previous?.value
            if restartFirst { await restartIfDue() }
            if await work() { restartDue = true }
            if openJobs == 1 { await restartIfDue() }
            openJobs -= 1
        }
        lastJob = job
        return job
    }

    private func restartIfDue() async {
        guard restartDue else { return }
        restartDue = false
        for path in launchersToDelete {
            try? FileManager.default.removeItem(atPath: path)
        }
        launchersToDelete = []
        await Self.run("/usr/bin/killall", ["Dock"])
    }

    /// Redraws the folder's icon and rebuilds its launcher, then restarts the
    /// Dock. Returns at once; the work runs in the queue. A newer request for
    /// the folder cancels this one whether it is queued or running, so a burst
    /// of changes draws once, from what is on disk when the last job starts.
    func refreshIcon(forFolderAt folderURL: URL) {
        let name = folderURL.lastPathComponent
        iconJobs[name]?.task.cancel()
        jobCount += 1
        let number = jobCount
        let task = enqueue {
            defer { if self.iconJobs[name]?.number == number { self.iconJobs[name] = nil } }
            self.invalidateDockCache()
            guard !Task.isCancelled, self.isListedInDock(folderURL) else { return false }
            await IconGenerator.generateIcon(for: folderURL)
            return !Task.isCancelled
        }
        iconJobs[name] = (number, task)
    }

    /// Redraws every folder's icon in the queue, so it cannot race a change to
    /// one folder. It takes seconds with many folders, so a restart still due
    /// from an earlier change runs before it rather than after. The Dock
    /// restarts after it when a folder in the Dock got a new launcher icon:
    /// the Dock keeps showing the old one until then.
    func regenerateAllIcons() {
        enqueue(restartFirst: true) {
            await IconGenerator.regenerateAllIcons()
        }
    }

    /// The launch upkeep (`LauncherGenerator.maintainLaunchers()`), in the queue
    /// like every other launcher build, so it cannot race a change the user makes
    /// right after launch. Restarts the Dock when a launcher was rebuilt.
    func maintainLaunchers() {
        enqueue {
            self.removeUnusedLaunchers()
            return await LauncherGenerator.maintainLaunchers()
        }
    }

    /// Deletes the launcher of every folder that has no tile in the Dock. A
    /// removal that failed part way left one behind, and the upkeep rebuilt it
    /// with every new helper. Skipped when the Dock's list reads empty: a
    /// preference that could not be read must not take every launcher with it.
    private func removeUnusedLaunchers() {
        invalidateDockCache()
        guard !dockURLSet().isEmpty else { return }
        let fm = FileManager.default
        guard let bundles = try? fm.contentsOfDirectory(
            at: LauncherGenerator.launchersURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else { return }
        for bundle in bundles where bundle.pathExtension == "app" {
            let folderURL = DockFoldersPath.baseURL.appending(
                path: bundle.deletingPathExtension().lastPathComponent, directoryHint: .checkFileSystem)
            if !isListedInDock(folderURL) { try? fm.removeItem(at: bundle) }
        }
    }

    /// Restarts the Dock, after any work already queued and once for all of it.
    func refreshDock() async {
        await enqueue { true }.value
    }

    /// Adds the folder's launcher to the Dock: draws the folder's icon once,
    /// builds the launcher with it, writes the Dock entry and restarts the
    /// Dock. Returns the job, for a caller that waits until the Dock's own list
    /// holds the folder.
    @discardableResult
    func addToDock(_ folderURL: URL) -> Task<Void, Never> {
        let name = folderURL.lastPathComponent
        let number = request(name, inDock: true)
        return enqueue {
            defer { self.settle(name, number) }
            return await self.addTile(for: folderURL)
        }
    }

    /// Takes the folder's tiles out of the Dock and deletes its launcher at the
    /// restart. Cancels an icon job still queued for the folder.
    @discardableResult
    func removeFromDock(_ folderURL: URL) -> Task<Void, Never> {
        let name = folderURL.lastPathComponent
        iconJobs[name]?.task.cancel()
        let number = request(name, inDock: false)
        return enqueue {
            defer { self.settle(name, number) }
            return await self.removeTiles(for: folderURL)
        }
    }

    /// A folder in the Dock was renamed on disk: its old tile goes and a tile for
    /// the new name is added, in one job, so a quit cannot fall between the two.
    @discardableResult
    func moveInDock(from oldURL: URL, to newURL: URL) -> Task<Void, Never> {
        let oldName = oldURL.lastPathComponent
        let newName = newURL.lastPathComponent
        iconJobs[oldName]?.task.cancel()
        let oldNumber = request(oldName, inDock: false)
        let newNumber = request(newName, inDock: true)
        return enqueue {
            defer {
                self.settle(oldName, oldNumber)
                self.settle(newName, newNumber)
            }
            // The new tile takes the old one's place, not the end of the Dock.
            let slot = self.readDockSection("persistent-apps").firstIndex { self.isTile($0, of: oldURL) }
            let removed = await self.removeTiles(for: oldURL)
            let added = await self.addTile(for: newURL, at: slot)
            return removed || added
        }
    }

    /// Builds the launcher and writes its Dock entry. True when the Dock's list
    /// changed. Writes nothing unless the folder and its launcher both exist: an
    /// entry for a launcher that was never built shows as a question mark.
    /// `index` puts it at that place in the Dock's apps; nil adds it at the end.
    private func addTile(for folderURL: URL, at index: Int? = nil) async -> Bool {
        invalidateDockCache()
        guard !isListedInDock(folderURL) else { return false }
        let fm = FileManager.default
        guard fm.fileExists(atPath: folderURL.fileSystemPath) else { return false }

        let launcherPath = LauncherGenerator.launcherURL(for: folderURL).fileSystemPath
        // Built again below, so a restart still due must not delete it.
        launchersToDelete.remove(launcherPath)
        await IconGenerator.generateIcon(for: folderURL, makeLauncher: true)
        guard fm.fileExists(atPath: launcherPath) else { return false }

        // A real file URL, so every reserved character is encoded. Escaping only
        // spaces left `#`, `?` and `%` raw, and a name like "Dev #1" was stored
        // as a URL whose path stops at "Dev ".
        let urlString = URL(filePath: launcherPath, directoryHint: .checkFileSystem).absoluteString
        // The plist below is XML: a folder named "Tools & Utils" made it invalid
        // and `defaults` then silently added nothing.
        let xmlURLString = urlString
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")

        let plistXML = """
        <dict>
            <key>tile-data</key>
            <dict>
                <key>file-data</key>
                <dict>
                    <key>_CFURLString</key><string>\(xmlURLString)</string>
                    <key>_CFURLStringType</key><integer>15</integer>
                </dict>
            </dict>
            <key>tile-type</key><string>file-tile</string>
        </dict>
        """

        if let index {
            var apps = readDockSection("persistent-apps")
            let entry: [String: Any] = [
                "tile-data": ["file-data": ["_CFURLString": urlString, "_CFURLStringType": 15]],
                "tile-type": "file-tile",
            ]
            apps.insert(entry, at: min(index, apps.count))
            return await writeDockSection("persistent-apps", entries: apps)
        }
        let status = await Self.run("/usr/bin/defaults", ["write", "com.apple.dock", "persistent-apps", "-array-add", plistXML])
        return status == 0
    }

    /// Takes the folder's tiles out of both Dock sections. True when the Dock's
    /// list changed. The launcher is deleted at the restart, and only when every
    /// write worked: a tile left in the list must keep its launcher.
    private func removeTiles(for folderURL: URL) async -> Bool {
        let apps = await removeFromSection("persistent-apps", folderURL: folderURL)
        let others = await removeFromSection("persistent-others", folderURL: folderURL)
        let launcherPath = LauncherGenerator.launcherURL(for: folderURL).fileSystemPath
        if apps == .unchanged, others == .unchanged {
            // No tile shows it, so nothing waits for a restart.
            try? FileManager.default.removeItem(atPath: launcherPath)
            return false
        }
        if apps != .failed, others != .failed {
            launchersToDelete.insert(launcherPath)
        }
        return apps == .written || others == .written
    }

    private func request(_ name: String, inDock: Bool) -> Int {
        jobCount += 1
        requested[name] = (inDock, jobCount)
        return jobCount
    }

    /// A Dock change's job has ended: the Dock's own list answers for the folder
    /// again, unless a later change for it is still queued.
    private func settle(_ name: String, _ number: Int) {
        if requested[name]?.number == number { requested[name] = nil }
        invalidateDockCache()
    }

    /// Whether a Dock entry is this folder's tile.
    private func isTile(_ entry: [String: Any], of folderURL: URL) -> Bool {
        guard let tileData = entry["tile-data"] as? [String: Any],
              let fileData = tileData["file-data"] as? [String: Any],
              let urlString = fileData["_CFURLString"] as? String else { return false }
        return matchesFolder(urlString, folderURL: folderURL)
    }

    private enum SectionChange { case unchanged, written, failed }

    private func removeFromSection(_ section: String, folderURL: URL) async -> SectionChange {
        var plist = readDockSection(section)
        let before = plist.count

        plist.removeAll { isTile($0, of: folderURL) }

        guard plist.count < before else { return .unchanged }
        return await writeDockSection(section, entries: plist) ? .written : .failed
    }

    private func readDockSection(_ section: String) -> [[String: Any]] {
        // The Dock and `defaults` write the list from other processes; without a
        // synchronize this process can read its own older copy.
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        guard let value = CFPreferencesCopyAppValue(
            section as CFString,
            "com.apple.dock" as CFString
        ) else { return [] }
        return value as? [[String: Any]] ?? []
    }

    private func writeDockSection(_ section: String, entries: [[String: Any]]) async -> Bool {
        guard let data = try? PropertyListSerialization.data(fromPropertyList: entries, format: .xml, options: 0),
              let xmlString = String(data: data, encoding: .utf8) else { return false }
        return await Self.run("/usr/bin/defaults", ["write", "com.apple.dock", section, xmlString]) == 0
    }

    /// Runs a command-line tool and waits for it to exit without holding a
    /// thread: the caller is suspended, not blocked. Returns its exit status,
    /// -1 when it could not be started.
    @discardableResult
    private nonisolated static func run(_ tool: String, _ arguments: [String]) async -> Int32 {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        return await withCheckedContinuation { exited in
            process.terminationHandler = { exited.resume(returning: $0.terminationStatus) }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                exited.resume(returning: -1)
            }
        }
    }
}
