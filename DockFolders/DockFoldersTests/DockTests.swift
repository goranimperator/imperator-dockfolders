import AppKit
import ImageIO
import Testing

/// The Dock queue, the launchers and what a folder holds, against the Dock in `Support.swift`. One
/// test at a time: they share that Dock, one directory and `DockController.shared`.
@Suite(.serialized)
final class DockTests {
    private let store: FolderStore
    private let dock = DockController.shared

    init() throws {
        try TestDock.startFresh()
        store = FolderStore()
    }

    isolated deinit {
        TestDock.cleanUp()
    }

    /// Waits until the queue is empty, its Dock restart included.
    private func settle() async throws {
        while !dock.isIdle { try await Task.sleep(for: .milliseconds(2)) }
        store.reload()
    }

    private func folder(_ name: String) throws -> DockFolder {
        try #require(store.folders.first { $0.name == name })
    }

    @discardableResult
    private func addFolder(_ name: String, inDock: Bool = true) async throws -> DockFolder {
        try store.createFolder(name: name)
        if inDock {
            store.toggleDock(for: try folder(name))
            try await settle()
        }
        return try folder(name)
    }

    // MARK: - Tiles

    @Test func aFolderPutInTheDockGetsATileThatWorks() async throws {
        let dev = try await addFolder("Dev")
        #expect(dev.isInDock)
        #expect(TestDock.tiles == ["Dev.app"])
        #expect(TestDock.deadTiles == [])
        #expect(TestDock.restarts == 1)
    }

    /// A raw `#` cut the stored path short, and a raw `&` made the list invalid XML, so
    /// nothing was added.
    @Test(arguments: ["Dev #1", "Tools & Utils", "50% <new>?"])
    func aNameWithReservedCharactersWorks(name: String) async throws {
        let folder = try await addFolder(name)
        #expect(folder.isInDock)
        #expect(TestDock.tiles == ["\(name).app"])
        #expect(TestDock.deadTiles == [])

        store.toggleDock(for: folder)
        try await settle()
        #expect(TestDock.tiles == [])
    }

    @Test func aRenamedFolderKeepsItsPlaceInTheDock() async throws {
        TestDock.addTile(forAppAt: "/System/Applications/Chess.app")
        let dev = try await addFolder("Dev")
        TestDock.addTile(forAppAt: "/System/Applications/Calculator.app")

        try store.renameFolder(dev, to: "Work")
        try await settle()
        #expect(TestDock.tiles == ["Chess.app", "Work.app", "Calculator.app"])
        #expect(TestDock.deadTiles == [])
        #expect(TestDock.launchersOnDisk == ["Work.app"])
        #expect(TestDock.restarts == 2)
    }

    /// A folder added last and one that takes another's place are written in two ways.
    @Test func aTileIsWrittenAsTheDockWritesIt() async throws {
        let name = "Café & <Bar>"
        try await addFolder(name)
        let added = try #require(TestDock.sections["persistent-apps"]) as NSArray
        for (from, to) in [(name, "Work"), ("Work", name)] {
            try store.renameFolder(try folder(from), to: to)
            try await settle()
        }
        #expect(TestDock.sections["persistent-apps"] as NSArray? == added)

        TestDock.sections = [:]
        TestDock.addTile(forAppAt: TestDock.launchers.fileSystemPath + "/\(name).app")
        #expect(TestDock.sections["persistent-apps"] as NSArray? == added)
    }

    /// On a disk that ignores case `dev.app` and `Dev.app` are one file, so deleting the old
    /// launcher deleted the new one and left the tile dead.
    @Test func aRenameInCaseOnlyKeepsTheLauncher() async throws {
        let dev = try await addFolder("dev")
        try store.renameFolder(dev, to: "Dev")
        try await settle()
        #expect(TestDock.tiles == ["Dev.app"])
        #expect(TestDock.deadTiles == [])
        #expect(TestDock.launchersOnDisk == ["Dev.app"])
        #expect(TestDock.restarts == 2)

        // The upkeep ties a launcher to its folder by the name on disk.
        dock.maintainLaunchers()
        try await settle()
        #expect(TestDock.launchersOnDisk == ["Dev.app"])
        #expect(TestDock.restarts == 2)
    }

    /// The same file again, when the old name leaves the Dock and the new one enters it
    /// before the restart that deletes the old launcher.
    @Test func aFolderAddedBackInAnotherCaseKeepsItsLauncher() async throws {
        store.toggleDock(for: try await addFolder("dev"))
        try store.renameFolder(try folder("dev"), to: "Dev")
        store.toggleDock(for: try folder("Dev"))
        try await settle()
        #expect(TestDock.tiles == ["Dev.app"])
        #expect(TestDock.deadTiles == [])
        #expect(TestDock.launchersOnDisk == ["Dev.app"])
    }

    /// Matched by title, the folder's popup opened over the app and a click on the app
    /// opened the folder.
    @Test func aFolderNamedAfterAnAppLeavesThatAppAlone() async throws {
        TestDock.addTile(forAppAt: "/System/Applications/Chess.app")
        let chess = try await addFolder("Chess", inDock: false)
        #expect(!chess.isInDock)

        store.toggleDock(for: chess)
        try await settle()
        store.toggleDock(for: try folder("Chess"))
        try await settle()
        #expect(TestDock.tiles == ["Chess.app"])
        #expect(TestDock.deadTiles == [])
    }

    /// Until the Dock restarts it still shows the tile, and a click on it must find the launcher.
    @Test func aRemovedFolderKeepsItsLauncherUntilTheRestart() async throws {
        let dev = try await addFolder("Dev")
        let work = try await addFolder("Work", inDock: false)
        var seen: [[String]] = []
        TestDock.beforeWrite = { seen.append(TestDock.launchersOnDisk) }

        store.toggleDock(for: dev)
        store.toggleDock(for: work)
        try await settle()
        #expect(seen == [["Dev.app"], ["Dev.app", "Work.app"]])
        #expect(TestDock.launchersOnDisk == ["Work.app"])
        #expect(TestDock.restarts == 2)
    }

    /// An entry that could not be written must not cost the user a Dock restart, which brings
    /// every minimized window back, and a tile that could not be removed keeps its launcher.
    @Test func aRefusedWriteRestartsNothing() async throws {
        let dev = try await addFolder("Dev")
        let work = try await addFolder("Work", inDock: false)
        TestDock.refusesWrites = true

        store.toggleDock(for: work)
        store.toggleDock(for: dev)
        try await settle()
        #expect(TestDock.restarts == 1)
        #expect(TestDock.tiles == ["Dev.app"])

        TestDock.refusesWrites = false
        store.toggleDock(for: try folder("Work"))
        try await settle()
        #expect(TestDock.tiles == ["Dev.app", "Work.app"])
        #expect(TestDock.deadTiles == [], "the next restart deleted the launcher of a tile still there")
    }

    /// Entries written before the address was encoded, and the folder itself, which the first
    /// release put in the Dock.
    @Test(arguments: [".launchers/Dev #1.app", ".launchers/Dev%20#1.app", ".launchers/Dev #1.app/", "Dev #1/", "Dev%20#1/"])
    func aTileFromAnOlderVersionIsTheFolders(entry: String) async throws {
        try await addFolder("Dev #1", inDock: false)
        TestDock.addTile(url: "file://" + SystemAccess.applicationSupport.fileSystemPath + "/DockFolders/" + entry)
        store.reload()
        #expect(try folder("Dev #1").isInDock)

        store.toggleDock(for: try folder("Dev #1"))
        try await settle()
        #expect(TestDock.sections["persistent-apps"]?.isEmpty == true)
        #expect(try !folder("Dev #1").isInDock)
    }

    // MARK: - Names

    /// A leading dot hides a folder from the list, and a slash leads out of the app's own directory.
    @Test(arguments: [".hidden", ".", "..", "a/b", "../outside", "/"])
    func aNameThatIsNoFolderOfTheAppsIsRefused(name: String) async throws {
        let dev = try await addFolder("Dev", inDock: false)
        #expect(throws: FolderNameError.self) { try store.createFolder(name: name) }
        #expect(throws: FolderNameError.self) { try store.renameFolder(dev, to: name) }
        #expect(store.folders == [dev])
    }

    /// The name of the folder to open comes from a file, written by a launcher or by anything else.
    @Test func onlyTheAppsOwnFoldersOpen() async throws {
        try await addFolder("Dev", inDock: false)
        let outside = SystemAccess.applicationSupport.appending(path: "outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: false)
        #expect(store.loadFolder(named: "Dev")?.name == "Dev")
        #expect(store.loadFolder(named: "Gone") == nil)
        for name in ["../outside", "Dev/../../outside", ".launchers", ".."] {
            try #require(FileManager.default.fileExists(atPath: DockFoldersPath.baseURL.fileSystemPath + "/" + name))
            #expect(store.loadFolder(named: name) == nil, "\(name)")
        }
    }

    /// The popup can open a folder that is not in the list yet. Not compared by id: the tests' directory
    /// is behind a symlink, which only the list's paths have followed.
    @Test func aFolderLoadedByNameIsTheOneInTheList() async throws {
        let dev = try await addFolder("Dev")
        store.saveGridConfig(for: dev, config: GridConfig(columns: 5, itemsPerPage: 10))
        #expect(store.addApps(to: dev, appURLs: [try makeApp("Foo.app")]).isEmpty)
        try await settle()
        let found = try #require(store.loadFolder(named: "Dev"))
        #expect(found.name == "Dev")
        #expect(try found.diskID == folder("Dev").diskID)
        #expect(found.apps.map(\.name) == ["Foo"])
        #expect(found.isInDock)
        #expect(found.gridConfig == GridConfig(columns: 5, itemsPerPage: 10))
    }

    // MARK: - Adding apps

    private static let disk = SystemAccess.applicationSupport.appending(path: "Disk", directoryHint: .isDirectory)

    /// An empty app bundle at a path on the tests' own disk.
    private func makeApp(_ path: String) throws -> URL {
        let app = Self.disk.appending(path: path, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        return app
    }

    /// Where a folder's apps are on that disk, in the folder's order.
    private func apps(in name: String) throws -> [String] {
        let root = AppDiscovery.identityPath(of: Self.disk) + "/"
        return try folder(name).apps.map { AppDiscovery.identityPath(of: $0.url).replacing(root, with: "") }
    }

    private var changes = 0

    /// Counts every change to what `read` reads from the store.
    private func countChanges(to read: @escaping @MainActor () -> Void) {
        withObservationTracking(read) {
            MainActor.assumeIsolated {
                self.changes += 1
                self.countChanges(to: read)
            }
        }
    }

    /// The link to where the app was stood in the way, so the app could not be added again.
    @Test func aMovedAppTakesItsOldPlaceAndName() async throws {
        try await addFolder("Dev", inDock: false)
        let zulu = try makeApp("Zulu.app")
        #expect(store.addApps(to: try folder("Dev"), appURLs: [try makeApp("Alpha.app"), zulu]).isEmpty)
        store.reorderApps(in: try folder("Dev"), to: try folder("Dev").apps.reversed())
        store.saveLabel(for: try folder("Dev"), appFilename: "Zulu.app", label: "Mine")
        try FileManager.default.removeItem(at: zulu)

        #expect(store.addApps(to: try folder("Dev"), appURLs: [try makeApp("Moved/Zulu.app")]).isEmpty)
        #expect(try apps(in: "Dev") == ["Moved/Zulu.app", "Alpha.app"])
        #expect(DockFoldersPath.loadLabels(in: try folder("Dev").url) == ["Zulu.app": "Mine"])
    }

    /// A folder holds one app per file name. The second one was left out in silence.
    @Test func aTakenFileNameIsReportedAndTheRestAdded() async throws {
        try await addFolder("Dev", inDock: false)
        let second = try makeApp("Two/Foo.app")
        let left = store.addApps(to: try folder("Dev"),
                                 appURLs: [try makeApp("One/Foo.app"), second, try makeApp("Zulu.app")])
        #expect(left.map(\.url) == [second])
        #expect(left.alertTitle == "Could not add Foo")
        #expect(left.alertMessage.hasSuffix("to add \(second.fileSystemPath)."), "which of the two")
        #expect(try apps(in: "Dev") == ["One/Foo.app", "Zulu.app"])
    }

    /// The alert named each app in a paragraph of its own, and forty put its button below the screen.
    @Test func manyTakenFileNamesMakeAShortAlert() async throws {
        try await addFolder("Dev", inDock: false)
        let names = (10..<50).map { "App \($0)" }
        #expect(store.addApps(to: try folder("Dev"), appURLs: try names.map { try makeApp("One/\($0).app") }).isEmpty)
        let left = store.addApps(to: try folder("Dev"), appURLs: try names.map { try makeApp("Two/\($0).app") })
        #expect(left.alertTitle == "Could not add 40 apps")
        #expect(left.alertMessage.hasSuffix("to add: \(names.joined(separator: ", "))."))
        #expect(left.alertMessage.count < 500)
    }

    @Test func nothingAddedRestartsNothing() async throws {
        try await addFolder("Dev")
        let foo = try makeApp("One/Foo.app")
        #expect(store.addApps(to: try folder("Dev"), appURLs: [foo]).isEmpty)
        try await settle()
        #expect(TestDock.restarts == 2)

        // The same app by another path is in the folder already, which is no fault.
        let link = try makeApp("Link").appending(path: "Foo.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: foo)
        #expect(store.addApps(to: try folder("Dev"), appURLs: [link]).isEmpty)
        #expect(store.addApps(to: try folder("Dev"), appURLs: [try makeApp("Two/Foo.app")]).count == 1)
        try await settle()
        #expect(TestDock.restarts == 2)
        #expect(try apps(in: "Dev") == ["One/Foo.app"])
    }

    /// What the disk refuses is reported too, and the old link stays.
    @Test func aFolderThatCannotBeWrittenReportsEveryApp() async throws {
        let dev = try await addFolder("Dev", inDock: false)
        let foo = try makeApp("Foo.app")
        #expect(store.addApps(to: dev, appURLs: [foo]).isEmpty)
        try FileManager.default.removeItem(at: foo)
        let path = dev.url.path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path) }

        let picked = [try makeApp("Moved/Foo.app"), try makeApp("Zulu.app")]
        let left = store.addApps(to: try folder("Dev"), appURLs: picked)
        #expect(left.map(\.url) == picked)
        #expect(left.alertTitle == "Could not add 2 apps")
        #expect(left.alertMessage == left.first?.error.localizedDescription, "the disk's answer, once")
        #expect(try apps(in: "Dev") == ["Foo.app"])
    }

    /// Each reload reads every folder again, so one per app made a long list slow to add.
    @Test func manyAppsAreReadBackOnce() async throws {
        try await addFolder("Dev")
        let picked = try ["Alpha.app", "Beta.app", "Gamma.app"].map(makeApp)
        countChanges { _ = self.store.folders }
        #expect(store.addApps(to: try folder("Dev"), appURLs: picked).isEmpty)
        #expect(changes == 1)
        try await settle()
        #expect(try apps(in: "Dev") == ["Alpha.app", "Beta.app", "Gamma.app"])
        #expect(TestDock.restarts == 2)
    }

    /// They landed as the disk lists them, and an app added back went to its place from before.
    @Test func newAppsGoLastInAnArrangedFolder() async throws {
        try await addFolder("Dev", inDock: false)
        func add(_ names: String...) throws {
            let apps = try names.map { try makeApp("\($0).app") }
            #expect(store.addApps(to: try folder("Dev"), appURLs: apps).isEmpty)
        }
        try add("Alpha", "Zulu")
        try add("Beta")
        #expect(try names(in: "Dev") == ["Alpha", "Beta", "Zulu"], "by name until it is arranged")

        store.reorderApps(in: try folder("Dev"), to: try folder("Dev").apps.reversed())
        try add("Delta", "Epsilon", "Gamma")
        try #require(try namesOnDisk(in: "Dev").filter(["Delta", "Epsilon", "Gamma"].contains) != ["Delta", "Epsilon", "Gamma"])
        #expect(try names(in: "Dev") == ["Zulu", "Beta", "Alpha", "Delta", "Epsilon", "Gamma"])

        store.removeApp(from: try folder("Dev"), app: try folder("Dev").apps[1])
        try add("Beta")
        #expect(try names(in: "Dev") == ["Zulu", "Alpha", "Delta", "Epsilon", "Gamma", "Beta"])
    }

    // MARK: - Saving

    enum Change: String, CaseIterable {
        case appOrder = "Could not save the order of the apps"
        case gridSize = "Could not save the grid size"
        case typedName = "Could not save the app name"
        case resetNames, resetAllNames = "Could not reset the app names"
        case removedApp = "Could not remove Beta"

        var alertTitle: String { self == .resetNames ? Change.resetAllNames.rawValue : rawValue }

        /// The file the change writes. The others take something away, which the folder must allow.
        var file: String? {
            switch self {
            case .appOrder: ".apporder"
            case .gridSize: ".gridconfig"
            case .typedName: ".labels"
            case .resetNames, .resetAllNames, .removedApp: nil
            }
        }
    }

    private func make(_ change: Change, in name: String) throws {
        let folder = try folder(name)
        switch change {
        case .appOrder: store.reorderApps(in: folder, to: folder.apps.reversed())
        case .gridSize: store.saveGridConfig(for: folder, config: GridConfig(columns: 5, itemsPerPage: 10))
        case .typedName: store.saveLabel(for: folder, appFilename: "Beta.app", label: "Yours")
        case .resetNames: store.resetAllLabels(for: folder)
        case .resetAllNames: store.resetAllLabelsAcrossFolders()
        case .removedApp: store.removeApp(from: folder, app: try #require(folder.apps.first { $0.name == "Beta" }))
        }
    }

    /// A folder with two apps, arranged, with a grid size of its own and a typed name.
    private func addFolderWithEveryFile(_ name: String, inDock: Bool = true) async throws -> DockFolder {
        let new = try await addFolder(name, inDock: false)
        #expect(store.addApps(to: new, appURLs: try ["Alpha", "Beta"].map { try makeApp("\($0).app") }).isEmpty)
        store.reorderApps(in: try folder(name), to: try folder(name).apps)
        store.saveGridConfig(for: try folder(name), config: GridConfig(columns: 2, itemsPerPage: 4))
        store.saveLabel(for: new, appFilename: "Alpha.app", label: "Mine")
        if inDock {
            store.toggleDock(for: try folder(name))
            try await settle()
        }
        return try folder(name)
    }

    /// Everything a folder's own files say, and the names of its links.
    private func contents(of folder: DockFolder) throws -> [String: Data] {
        try FileManager.default.contentsOfDirectory(atPath: folder.url.fileSystemPath).reduce(into: [:]) { all, name in
            guard name != "Icon\r" else { return }
            all[name] = name.hasSuffix(".app") ? Data() : try Data(contentsOf: folder.url.appending(path: name))
        }
    }

    private func setMode(_ mode: Int, of url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.fileSystemPath)
    }

    /// The change was gone after the next reload, without a word, and the Dock restarted for it.
    @Test(arguments: Change.allCases)
    func aChangeThatCannotBeSavedIsTold(_ change: Change) async throws {
        let dev = try await addFolderWithEveryFile("Dev")
        let before = try contents(of: dev), restarts = TestDock.restarts
        let refusing = change.file.map { dev.url.appending(path: $0) } ?? dev.url
        try setMode(change.file == nil ? 0o500 : 0o400, of: refusing)
        defer { try? setMode(0o700, of: refusing) }

        try make(change, in: "Dev")
        let failure = try #require(store.failure)
        #expect(failure.title == change.alertTitle)
        #expect(failure.message.contains(change == .removedApp ? "Beta" : change.file ?? ".labels"), "\(failure.message)")
        #expect(try contents(of: dev) == before)
        #expect(try folder("Dev") == dev)
        try await settle()
        #expect(TestDock.restarts == restarts)
    }

    @Test func changesThatWorkTellNothing() async throws {
        let dev = try await addFolderWithEveryFile("Dev", inDock: false)
        for change in Change.allCases { try make(change, in: "Dev") }
        // Nothing left to reset, and a link that was taken away in the Finder.
        store.resetAllLabels(for: dev)
        let stale = try folder("Dev")
        try FileManager.default.removeItem(at: stale.apps[0].localURL)
        store.removeApp(from: try folder("Dev"), app: stale.apps[0])
        #expect(store.failure?.title == nil)
        #expect(try folder("Dev").apps.isEmpty)
    }

    /// One folder that refuses must not keep the others from it.
    @Test func resetAllNamesGoesOnPastAFolderThatRefuses() async throws {
        let dev = try await addFolderWithEveryFile("Dev", inDock: false)
        let work = try await addFolderWithEveryFile("Work", inDock: false)
        try setMode(0o500, of: dev.url)
        defer { try? setMode(0o700, of: dev.url) }
        countChanges { _ = self.store.hasAnyCustomLabels() }

        store.resetAllLabelsAcrossFolders()
        #expect(store.failure?.title == Change.resetAllNames.alertTitle)
        #expect(DockFoldersPath.loadLabels(in: dev.url) == ["Alpha.app": "Mine"])
        #expect(DockFoldersPath.loadLabels(in: work.url) == [:])
        #expect(changes == 1)
    }

    /// A write cut short, by a full disk or a crash, left an empty file: the order or the names were
    /// gone. A second name for each file shows whether its old text was ever touched.
    @Test func aFileIsReplacedWhole() async throws {
        let dev = try await addFolderWithEveryFile("Dev", inDock: false)
        try await addFolder("Work", inDock: false)
        store.reorderFolders(to: store.folders)
        let base = DockFoldersPath.baseURL
        let files = [".apporder", ".gridconfig", ".labels"].map { dev.url.appending(path: $0) } + [base.appending(path: ".folderorder")]
        let old = try files.map { try Data(contentsOf: $0) }
        let kept = files.map { Self.disk.appending(path: "kept\($0.lastPathComponent)") }
        for (file, second) in zip(files, kept) { try FileManager.default.linkItem(at: file, to: second) }

        for change in [Change.appOrder, .gridSize, .typedName] { try make(change, in: "Dev") }
        store.reorderFolders(to: store.folders.reversed())
        #expect(store.failure?.title == nil)
        for (n, file) in files.enumerated() {
            #expect(try Data(contentsOf: kept[n]) == old[n], "\(file.lastPathComponent) was written over")
            #expect(try Data(contentsOf: file) != old[n])
        }
    }

    /// Replaced whole, it would come back with the one new name in it.
    @Test func aFileThatCannotBeReadIsNotReplaced() async throws {
        let dev = try await addFolderWithEveryFile("Dev", inDock: false)
        let labels = dev.url.appending(path: ".labels")
        try setMode(0o000, of: labels)
        var system = ""
        do { try Data().write(to: labels) } catch { system = error.localizedDescription }

        store.saveLabel(for: dev, appFilename: "Beta.app", label: "Yours")
        try setMode(0o600, of: labels)
        #expect(DockFoldersPath.loadLabels(in: dev.url) == ["Alpha.app": "Mine"])
        #expect(store.failure?.message == system)
    }

    /// A file edited by hand, or cut short by an older version. A grid of 0 would trap at launch.
    @Test(arguments: ["", "[", #"{"columns":0,"itemsPerPage":0}"#])
    func aDamagedFileIsNoHindrance(text: String) async throws {
        let dev = try await addFolderWithEveryFile("Dev", inDock: false)
        try await addFolder("Alpha", inDock: false)
        store.reorderFolders(to: store.folders.reversed())
        for file in [".apporder", ".gridconfig", ".labels"] { try Data(text.utf8).write(to: dev.url.appending(path: file)) }
        try Data(text.utf8).write(to: DockFoldersPath.baseURL.appending(path: ".folderorder"))

        store.reload()
        #expect(store.folders.map(\.name) == ["Alpha", "Dev"])
        #expect(try names(in: "Dev") == ["Alpha", "Beta"])
        #expect(try folder("Dev").gridConfig == (text.hasPrefix("{") ? GridConfig(columns: 1, itemsPerPage: 1) : .default))
        #expect(!store.hasAnyCustomLabels())
        for change in Change.allCases { try make(change, in: "Dev") }
        #expect(store.failure?.title == nil)
    }

    @Test func foldersThatCannotBeReorderedStayPut() async throws {
        for name in ["Dev", "Work"] { try await addFolder(name, inDock: false) }
        store.reorderFolders(to: store.folders)
        let order = DockFoldersPath.baseURL.appending(path: ".folderorder")
        try setMode(0o400, of: order)
        defer { try? setMode(0o600, of: order) }

        store.reorderFolders(to: store.folders.reversed())
        #expect(store.failure?.title == "Could not save the order of the DockFolders")
        #expect(store.folders.map(\.name) == ["Dev", "Work"])
    }

    /// The folder has its new name by then, so the rest of the rename must go on.
    @Test func aRenameGoesThroughWhenTheOrderCannotBeSaved() async throws {
        let dev = try await addFolder("Dev")
        store.reorderFolders(to: store.folders)
        let order = DockFoldersPath.baseURL.appending(path: ".folderorder").fileSystemPath
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: order)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: order) }

        try store.renameFolder(dev, to: "Work")
        #expect(store.failure?.title == "Could not save the order of the DockFolders")
        try await settle()
        #expect(store.folders.map(\.name) == ["Work"])
        #expect(TestDock.tiles == ["Work.app"])
    }

    @Test func appsAreAddedWhenTheirOrderCannotBeSaved() async throws {
        let dev = try await addFolderWithEveryFile("Dev", inDock: false)
        try setMode(0o400, of: dev.url.appending(path: ".apporder"))
        #expect(store.addApps(to: dev, appURLs: [try makeApp("Gamma.app")]).isEmpty)
        #expect(try names(in: "Dev") == ["Alpha", "Beta", "Gamma"])
        #expect(store.failure?.title == Change.appOrder.alertTitle)
    }

    /// The app is gone from the folder, and that is what was asked for.
    @Test func anAppIsRemovedWhenItsTypedNameCannotBe() async throws {
        let dev = try await addFolderWithEveryFile("Dev", inDock: false)
        // Two names, so the file has to be written and not just taken away.
        store.saveLabel(for: dev, appFilename: "Beta.app", label: "Yours")
        try setMode(0o400, of: dev.url.appending(path: ".labels"))
        store.removeApp(from: dev, app: dev.apps[0])
        #expect(try names(in: "Dev") == ["Beta"])
        #expect(store.failure?.title == nil)
    }

    /// Its link leads nowhere, so a check that follows it finds nothing to remove.
    @Test func aMissingAppCanBeRemoved() async throws {
        let dev = try await addFolderWithEveryFile("Dev", inDock: false)
        try FileManager.default.removeItem(at: dev.apps[0].url)
        store.removeApp(from: dev, app: try folder("Dev").apps[0])
        #expect(try names(in: "Dev") == ["Beta"])
        #expect(try contents(of: dev)[".labels"] == nil, "the file goes with the last name")
        #expect(store.failure?.title == nil)
    }

    // MARK: - The same in the list, the popup and the Dock icon

    private func names(in name: String) throws -> [String] {
        try folder(name).apps.map(\.name)
    }

    /// The apps as the disk lists them, which is no order to show them in.
    private func namesOnDisk(in name: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder(name).url.fileSystemPath)
            .filter { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) }
    }

    /// Colours that tell the apps on a drawn icon apart.
    private static let paints: [String: [UInt8]] = [
        "Alpha": [255, 0, 0], "Beta": [0, 255, 0], "Delta": [0, 0, 255], "Gamma": [255, 255, 0], "Zulu": [0, 255, 255],
    ]

    /// An app with a flat colour for an icon, set as the Finder sets one. Its name in the Finder comes
    /// first: macOS reads the app when it gets the icon, and keeps the name it found.
    private func makePaintedApp(_ name: String, shownAs shown: String? = nil) throws -> URL {
        let app = try makeApp(shown.map { "\($0)/\(name).app" } ?? "\(name).app")
        if let shown { try show(app, inFinderAs: shown) }
        let paint = try #require(Self.paints[name]).map { CGFloat($0) / 255 }
        let sRGB = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let canvas = try #require(CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: sRGB, bitmapInfo: CGBitmapInfo(alpha: .premultipliedLast)))
        canvas.setFillColor(CGColor(srgbRed: paint[0], green: paint[1], blue: paint[2], alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        let icon = NSImage(cgImage: try #require(canvas.makeImage()), size: .zero)
        #expect(NSWorkspace.shared.setIcon(icon, forFile: app.fileSystemPath))
        return app
    }

    /// The apps on the Dock icon of a folder with two per row and four per page, row by row.
    private func namesOnIcon(of name: String) throws -> [String] {
        let icon = try #require(IconGenerator.renderIcon(for: try folder(name).url))
        let pixels = try #require(icon.dataProvider?.data as Data?)
        return [(307, 307), (717, 307), (307, 717), (717, 717)].compactMap { x, y in
            let start = y * icon.bytesPerRow + x * 4
            let colour = pixels[start..<start + 3]
            if colour.allSatisfy({ $0 == 30 }) { return nil }
            return Self.paints.first { zip($0.value, colour).allSatisfy { abs(Int($0) - Int($1)) < 60 } }?.key ?? "unknown"
        }
    }

    /// A folder never arranged had its apps drawn as the disk lists them, so its Dock icon
    /// showed other apps than the first page of its popup.
    @Test func theDockIconShowsTheFirstPage() async throws {
        let dev = try await addFolder("Dev", inDock: false)
        store.saveGridConfig(for: dev, config: GridConfig(columns: 2, itemsPerPage: 4))
        #expect(store.addApps(to: dev, appURLs: try Self.paints.keys.map { try makePaintedApp($0) }).isEmpty)
        try #require(try namesOnDisk(in: "Dev") != Self.paints.keys.sorted())
        #expect(try names(in: "Dev") == ["Alpha", "Beta", "Delta", "Gamma", "Zulu"])
        #expect(try namesOnIcon(of: "Dev") == ["Alpha", "Beta", "Delta", "Gamma"])

        store.reorderApps(in: try folder("Dev"), to: try folder("Dev").apps.reversed())
        #expect(try namesOnIcon(of: "Dev") == ["Zulu", "Gamma", "Delta", "Beta"])
    }

    /// An alias to an app that is gone and a second link to one app show nothing. The list left
    /// the alias out, the icon drew a blank for it.
    @Test func linksMadeInTheFinderShowTheSameEverywhere() async throws {
        let dev = try await addFolder("Dev", inDock: false)
        store.saveGridConfig(for: dev, config: GridConfig(columns: 2, itemsPerPage: 4))
        let apps = try ["Alpha", "Beta", "Gamma"].map { try makePaintedApp($0) }
        #expect(store.addApps(to: dev, appURLs: apps).isEmpty)
        try FileManager.default.createSymbolicLink(at: dev.url.appending(path: "Alpha 2.app"), withDestinationURL: apps[0])
        let gone = try makeApp("Gone.app")
        try URL.writeBookmarkData(try gone.bookmarkData(options: .suitableForBookmarkFile), to: dev.url.appending(path: "Gone.app"))
        try FileManager.default.removeItem(at: gone)

        store.reload()
        #expect(try names(in: "Dev") == ["Alpha", "Beta", "Gamma"])
        #expect(try namesOnIcon(of: "Dev") == ["Alpha", "Beta", "Gamma"])

        // Once the folder is arranged, a new link goes last.
        store.reorderApps(in: try folder("Dev"), to: try folder("Dev").apps.reversed())
        try FileManager.default.createSymbolicLink(at: dev.url.appending(path: "Delta.app"), withDestinationURL: try makePaintedApp("Delta"))
        store.reload()
        #expect(try names(in: "Dev") == ["Gamma", "Beta", "Alpha", "Delta"])
        #expect(try namesOnIcon(of: "Dev") == ["Gamma", "Beta", "Alpha", "Delta"])
    }

    /// The popup drew an updated app's new icon while the window kept the old one.
    @Test func anUpdatedAppGetsItsNewIconInTheList() async throws {
        let app = try makeApp("Alpha.app/Contents").deletingLastPathComponent()
        let info = app.appending(path: "Contents/Info.plist")
        try Data().write(to: info)
        #expect(store.addApps(to: try await addFolder("Dev", inDock: false), appURLs: [app]).isEmpty)
        let before = try folder("Dev").apps[0].icon
        countChanges { _ = self.store.folders }
        store.reload()
        #expect(changes == 0, "nothing is new")

        try FileManager.default.setAttributes([.modificationDate: Date.now + 60], ofItemAtPath: info.fileSystemPath)
        store.reload()
        #expect(changes == 1)
        #expect(try folder("Dev").apps[0].icon !== before)

        store.refreshAll()
        #expect(changes == 2)
        try await settle()
    }

    // MARK: - Names as in the Finder

    /// Gives an app a name in the Finder that is not its file's, as Find My has in FindMy.app.
    private func show(_ app: URL, inFinderAs name: String) throws {
        let contents = app.appending(path: "Contents"), file = app.deletingPathExtension().lastPathComponent
        let strings = contents.appending(path: "Resources/en.lproj")
        try FileManager.default.createDirectory(at: strings, withIntermediateDirectories: true)
        try "\"CFBundleDisplayName\" = \"\(name)\";".write(to: strings.appending(path: "InfoPlist.strings"), atomically: true, encoding: .utf8)
        let info: [String: Any] = ["CFBundlePackageType": "APPL", "CFBundleDisplayName": file, "LSHasLocalizedDisplayName": true,
                                   "CFBundleDevelopmentRegion": "en"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appending(path: "Info.plist"))
    }

    /// Every list showed the name of the file. A name typed in the app is still kept by that one.
    @Test func anAppHasTheNameTheFinderShows() async throws {
        let app = try makeApp("One/FindIt.app"), other = try makeApp("Two/FindIt.app")
        for copy in [app, other] { try show(copy, inFinderAs: "Find It") }
        let dev = try await addFolder("Dev", inDock: false)
        #expect(store.addApps(to: dev, appURLs: [app]).isEmpty)
        #expect(try names(in: "Dev") == ["Find It"])
        #expect(try folder("Dev").apps[0].localURL.lastPathComponent == "FindIt.app")
        #expect(store.addApps(to: try folder("Dev"), appURLs: [other]).alertTitle == "Could not add Find It")

        try FileManager.default.removeItem(at: app)
        store.reload()
        #expect(try names(in: "Dev") == ["FindIt"], "an app that is gone has only its file's name")
    }

    /// The list, the popup and the Dock icon go by the name that is shown.
    @Test func aFolderNeverArrangedIsInTheOrderOfThoseNames() async throws {
        let dev = try await addFolder("Dev", inDock: false)
        store.saveGridConfig(for: dev, config: GridConfig(columns: 2, itemsPerPage: 4))
        let apps = [try makePaintedApp("Alpha", shownAs: "Zebra"), try makePaintedApp("Beta"), try makePaintedApp("Gamma")]
        #expect(store.addApps(to: dev, appURLs: apps).isEmpty)
        #expect(try names(in: "Dev") == ["Beta", "Gamma", "Zebra"])
        #expect(try namesOnIcon(of: "Dev") == ["Beta", "Gamma", "Alpha"], "told apart by the colours of the files")
    }

    /// Safari and its like are symlinks in /Applications, and a symlink has a name of its own.
    @Test func thePickerNamesAnAppReachedByASymlink() throws {
        let app = try makeApp("FindIt.app"), link = Self.disk.appending(path: "Link.app")
        try show(app, inFinderAs: "Find It")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app)
        let found = [app, link].map(FoundApp.init)
        #expect(found.map(\.name) == ["Find It", "Find It"])
        #expect(found[0].id == found[1].id)
    }

    /// macOS puts an alias badge on the icon of a symlink.
    @Test func anAppReachedByASymlinkHasItsOwnIcon() throws {
        let app = try makePaintedApp("Alpha"), link = Self.disk.appending(path: "Link.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app)
        let icons = [app, link].map { AppDiscovery.icon(forFile: $0.fileSystemPath).tiffRepresentation }
        #expect(icons[0] != nil)
        #expect(icons[0] == icons[1])
    }

    @Test(arguments: [(0, "0 apps"), (1, "1 app"), (2, "2 apps")])
    func aFolderSaysHowManyAppsItHas(count: Int, text: String) async throws {
        let dev = try await addFolder("Dev", inDock: false)
        #expect(store.addApps(to: dev, appURLs: try (0..<count).map { try makeApp("App \($0).app") }).isEmpty)
        #expect(try folder("Dev").appCountText == text)
    }

    /// A click in the popup on an app that is gone closed the popup without a word.
    @Test func anAppThatDoesNotOpenSaysWhere() async throws {
        let app = try makeApp("Foo.app")
        #expect(store.addApps(to: try await addFolder("Dev", inDock: false), appURLs: [app]).isEmpty)
        let entry = try folder("Dev").apps[0]
        #expect(entry.notOpenedMessage == "macOS could not open the app at \(entry.path).")
        try FileManager.default.removeItem(at: app)
        #expect(entry.notOpenedMessage.hasPrefix("It is not at \(entry.path)."))
        #expect(entry.notOpenedMessage.contains("Add Apps"))
    }

    /// The grid in the window goes by this. By its path, a folder was another one under a new name, and
    /// the grid went back to its first page.
    @Test func aRenamedFolderIsStillTheSameFolder() async throws {
        let dev = try await addFolder("Dev", inDock: false), work = try await addFolder("Work", inDock: false)
        #expect(dev.diskID != work.diskID)
        #expect(store.loadFolder(named: "Dev")?.diskID == dev.diskID)
        for name in ["Tools", "TOOLS"] {
            try store.renameFolder(try #require(store.folders.first { $0.diskID == dev.diskID }), to: name)
            #expect(try folder(name).diskID == dev.diskID, "\(name)")
        }
        try store.deleteFolder(try folder("TOOLS"))
        #expect(try await addFolder("TOOLS", inDock: false).diskID != dev.diskID, "a new folder in its place")
    }

    /// The grid outlives a new folder name, so what it asks for can come with the app as it was before.
    @Test func anAppIsRemovedFromAFolderRenamedSince() async throws {
        let dev = try await addFolder("Dev", inDock: false)
        #expect(store.addApps(to: dev, appURLs: try ["Alpha.app", "Beta.app"].map(makeApp)).isEmpty)
        let alpha = try folder("Dev").apps[0]
        try store.renameFolder(try folder("Dev"), to: "Tools")
        store.removeApp(from: try folder("Tools"), app: alpha)
        #expect(try names(in: "Tools") == ["Beta"])
        #expect(store.failure == nil)
    }

    /// Reset app names in the sidebar came and went only when something else redrew it.
    @Test func theFirstTypedNameAndTheLastAreNoticed() async throws {
        let dev = try await addFolder("Dev", inDock: false)
        countChanges { _ = self.store.hasAnyCustomLabels() }
        store.saveLabel(for: dev, appFilename: "Alpha.app", label: "Mine")
        #expect(changes == 1)
        #expect(store.hasAnyCustomLabels())

        store.saveLabel(for: dev, appFilename: "Alpha.app", label: nil)
        #expect(changes == 2)
        #expect(!store.hasAnyCustomLabels())
    }

    /// A typed name is no part of the folder list, yet each one read every folder again.
    @Test func aTypedNameReadsNoFolderAgain() async throws {
        let dev = try await addFolder("Dev", inDock: false)
        let work = try await addFolder("Work", inDock: false)
        let reads = TestDock.reads
        for folder in [dev, work] { store.saveLabel(for: folder, appFilename: "Alpha.app", label: "Mine") }
        store.resetAllLabels(for: dev)
        #expect(DockFoldersPath.loadLabels(in: dev.url) == [:])
        #expect(DockFoldersPath.loadLabels(in: work.url) == ["Alpha.app": "Mine"])

        store.resetAllLabelsAcrossFolders()
        #expect(!store.hasAnyCustomLabels())
        #expect(TestDock.reads == reads)
    }

    // MARK: - Launch upkeep

    private func launcherHelper(of name: String) -> URL {
        TestDock.launchers.appending(path: "\(name).app/Contents/MacOS/launch")
    }

    /// Puts another program in the launcher, as one built by an older version has.
    private func makeOld(_ name: String) throws {
        let helper = launcherHelper(of: name)
        try FileManager.default.removeItem(at: helper)
        try FileManager.default.copyItem(at: URL(filePath: "/usr/bin/false"), to: helper)
    }

    private func isCurrent(_ name: String) -> Bool {
        FileManager.default.contentsEqual(atPath: launcherHelper(of: name).path(percentEncoded: false), andPath: "/usr/bin/true")
    }

    @Test func upkeepRebuildsOnlyALauncherWithAnOldHelper() async throws {
        try await addFolder("Dev")
        dock.maintainLaunchers()
        try await settle()
        #expect(TestDock.restarts == 1, "a current launcher is left alone")

        try makeOld("Dev")
        #expect(!isCurrent("Dev"))
        dock.maintainLaunchers()
        try await settle()
        #expect(isCurrent("Dev"))
        #expect(TestDock.restarts == 2)
    }

    /// What builds launchers again.
    enum Occasion: CaseIterable { case launch, refreshAll, change }

    private func rebuild(on occasion: Occasion) async throws {
        switch occasion {
        case .launch: dock.maintainLaunchers()
        case .refreshAll: store.refreshAll()
        case .change: store.saveGridConfig(for: try folder("Dev"), config: GridConfig(columns: 2, itemsPerPage: 4))
        }
        try await settle()
    }

    private func deleteLauncher(of name: String) throws {
        try FileManager.default.removeItem(at: TestDock.launchers.appending(path: "\(name).app"))
    }

    /// The tile stayed a question mark until the folder was taken out of the Dock and put back.
    @Test(arguments: Occasion.allCases)
    func aLauncherThatIsGoneIsBuiltAgain(on occasion: Occasion) async throws {
        try await addFolder("Dev")
        try await addFolder("Work", inDock: false)
        try deleteLauncher(of: "Dev")
        #expect(TestDock.deadTiles == ["Dev.app"])

        try await rebuild(on: occasion)
        #expect(TestDock.deadTiles == [])
        #expect(TestDock.launchersOnDisk == ["Dev.app"], "a folder outside the Dock gets no launcher")
        #expect(TestDock.restarts == 2)
    }

    /// `.launchers` itself can be gone, with every launcher in it.
    @Test(arguments: [Occasion.launch, .refreshAll])
    func everyLauncherComesBackWithOneRestart(on occasion: Occasion) async throws {
        try await addFolder("Dev")
        try await addFolder("Work")
        try FileManager.default.removeItem(at: TestDock.launchers)

        try await rebuild(on: occasion)
        #expect(TestDock.deadTiles == [])
        #expect(TestDock.restarts == 3)
    }

    /// The Dock shows the old icon until it restarts.
    @Test(arguments: [Occasion.refreshAll, .change])
    func aNewIconReachesTheDockWithOneRestart(on occasion: Occasion) async throws {
        try await addFolder("Dev")
        let icon = TestDock.launchers.appending(path: "Dev.app/Contents/Resources/AppIcon.icns")
        try FileManager.default.removeItem(at: icon)

        try await rebuild(on: occasion)
        #expect(FileManager.default.fileExists(atPath: icon.path(percentEncoded: false)))
        #expect(TestDock.restarts == 2)
    }

    /// Given one large picture for the folder, macOS made six sizes itself, in three times the time and
    /// with ten faults in the system's log.
    @Test func aFolderAndItsLauncherHaveAnIconInTenSizes() async throws {
        let dev = try await addFolder("Dev")
        let launcher = try Data(contentsOf: TestDock.launchers.appending(path: "Dev.app/Contents/Resources/AppIcon.icns"))
        // The Finder keeps a folder's icon in the resource fork of a hidden file, after a header.
        let fork = try Data(contentsOf: dev.url.appending(path: "Icon\r/..namedfork/rsrc"))
        let folder = Data(fork[try #require(fork.range(of: Data("icns".utf8))).lowerBound...])
        for (what, file) in [("folder", folder), ("launcher", launcher)] {
            let source = try #require(CGImageSourceCreateWithData(file as CFData, nil))
            let sizes = (0..<CGImageSourceGetCount(source)).compactMap { CGImageSourceCreateImageAtIndex(source, $0, nil)?.width }
            #expect(sizes.sorted() == [16, 32, 32, 64, 128, 256, 256, 512, 512, 1024], "\(what)")
        }
    }

    /// Refresh all asks the Dock when its turn comes, after the removal queued before it.
    @Test func refreshAllBuildsNoLauncherForAFolderJustRemoved() async throws {
        store.toggleDock(for: try await addFolder("Dev"))
        store.refreshAll()
        try await settle()
        #expect(TestDock.launchersOnDisk == [])
        #expect(TestDock.restarts == 2)
    }

    /// Every restart brings each minimized window back, so a build that fails must not cause
    /// one, least of all at every launch.
    @Test(arguments: Occasion.allCases)
    func aBuildThatFailsRestartsNothing(on occasion: Occasion) async throws {
        try await addFolder("Dev")
        try await addFolder("Work")
        try makeOld("Dev")
        try deleteLauncher(of: "Work")
        TestDock.lockLaunchers(true)

        try await rebuild(on: occasion)
        #expect(!isCurrent("Dev"))
        #expect(TestDock.deadTiles == ["Work.app"])
        #expect(TestDock.restarts == 2)
    }

    /// The same when the launcher is built but cannot take the old one's place.
    @Test func aLauncherLockedInTheFinderRestartsNothing() async throws {
        try await addFolder("Dev")
        try makeOld("Dev")
        let path = TestDock.launchers.appending(path: "Dev.app").path(percentEncoded: false)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: path) }

        try await rebuild(on: .launch)
        #expect(!isCurrent("Dev"))
        #expect(TestDock.launchersOnDisk == ["Dev.app"])
        #expect(TestDock.restarts == 1)
    }

    /// A launcher without its icon is a white tile, and with the new helper in it the upkeep
    /// would take it for a current one and never build it again.
    @Test func aHalfBuiltLauncherIsThrownAway() async throws {
        let dev = try await addFolder("Dev")
        try makeOld("Dev")
        // A folder that cannot be read has no icon to draw.
        let path = dev.url.path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path) }

        try await rebuild(on: .launch)
        #expect(!isCurrent("Dev"))
        #expect(TestDock.launchersOnDisk == ["Dev.app"])
        #expect(TestDock.restarts == 1)
    }

    /// A folder deleted in the Finder leaves a tile with nothing to build a launcher from.
    @Test func aTileWithoutAFolderIsLeftAlone() async throws {
        let dev = try await addFolder("Dev")
        try deleteLauncher(of: "Dev")
        try FileManager.default.removeItem(at: dev.url)

        try await rebuild(on: .launch)
        #expect(TestDock.launchersOnDisk == [])
        #expect(TestDock.restarts == 1)
    }

    @Test func upkeepDeletesALauncherWithNoTile() async throws {
        try await addFolder("Dev")
        try await addFolder("Work")
        TestDock.sections["persistent-apps"]?.removeFirst()
        dock.maintainLaunchers()
        try await settle()
        #expect(TestDock.launchersOnDisk == ["Work.app"])

        // A list that could not be read looks empty.
        TestDock.sections = [:]
        dock.maintainLaunchers()
        try await settle()
        #expect(TestDock.launchersOnDisk == ["Work.app"])

        // One with other apps only does not.
        TestDock.addTile(forAppAt: "/System/Applications/Mail.app")
        dock.maintainLaunchers()
        try await settle()
        #expect(TestDock.launchersOnDisk == [])
    }
}
