import Foundation
import Testing

/// The Dock queue, the launchers and adding apps, against the Dock in `Support.swift`. One test
/// at a time: they share that Dock, one directory and `DockController.shared`.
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

    private var listChanges = 0

    private func countListChanges() {
        withObservationTracking { _ = store.folders } onChange: {
            MainActor.assumeIsolated {
                self.listChanges += 1
                self.countListChanges()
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
        countListChanges()
        #expect(store.addApps(to: try folder("Dev"), appURLs: picked).isEmpty)
        #expect(listChanges == 1)
        try await settle()
        #expect(try apps(in: "Dev") == ["Alpha.app", "Beta.app", "Gamma.app"])
        #expect(TestDock.restarts == 2)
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
    }
}
