// The same file in Imperator MenuBarFolders and Imperator DockFolders, as AppScan.swift is.
import Foundation
import Testing
#if canImport(MenuBarFolders)
@testable import MenuBarFolders   // the DockFolders tests are built together with the code
#endif

struct AppScanTests {
    /// A disk of its own for one test.
    private struct Disk {
        let root: URL
        var path: String { root.path(percentEncoded: false) }

        init() throws {
            root = FileManager.default.temporaryDirectory.appending(path: "AppScanTests-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }

        func folder(_ path: String) throws {
            try FileManager.default.createDirectory(at: root.appending(path: path), withIntermediateDirectories: true)
        }

        func link(_ path: String, to target: String) throws {
            try FileManager.default.createSymbolicLink(at: root.appending(path: path), withDestinationURL: root.appending(path: target))
        }
    }

    private func names(_ urls: [URL]) -> [String] { urls.map(\.lastPathComponent).sorted() }

    @Test func aFolderIsSearchedHoweverDeepItGoes() throws {
        let disk = try Disk()
        try disk.folder("Top.app")
        try disk.folder("a/b/c/d/e/Deep.app")
        #expect(names(AppScan.apps(in: [disk.path])) == ["Deep.app", "Top.app"])
    }

    @Test func aDriveIsSearchedThreeLevelsDown() throws {
        let disk = try Disk()
        try disk.folder("One.app")
        try disk.folder("a/Two.app")
        try disk.folder("a/b/Three.app")
        try disk.folder("a/b/c/Four.app")
        #expect(names(AppScan.apps(in: [], on: [disk.root])) == ["One.app", "Three.app", "Two.app"])
    }

    /// A link further down led to Games first, with one level left, and Games was then skipped when
    /// the search came to it from the top with two. Which folder is read first is not promised, so
    /// there are many links.
    @Test func aFolderFirstReachedThroughALinkIsStillSearchedInFull() throws {
        let disk = try Disk()
        try disk.folder("Games/Direct.app")
        try disk.folder("Games/Steam/Deep.app")
        for i in 0..<24 {
            try disk.folder("links\(i)")
            try disk.link("links\(i)/games", to: "Games")
        }
        #expect(names(AppScan.apps(in: [], on: [disk.root])) == ["Deep.app", "Direct.app"])
    }

    @Test func foldersThatLinkInACircleAreSearchedOnce() throws {
        let disk = try Disk()
        try disk.folder("A/InA.app")
        try disk.folder("B/InB.app")
        try disk.link("A/toB", to: "B")
        try disk.link("B/toA", to: "A")
        try disk.link("A/up", to: ".")
        #expect(names(AppScan.apps(in: [disk.path])) == ["InA.app", "InB.app"])
    }

    @Test func anAppFoundTwiceIsListedOnce() throws {
        let disk = try Disk()
        try disk.folder("Real/Game.app")
        try disk.link("Game.app", to: "Real/Game.app")
        #expect(names(AppScan.apps(in: [disk.path])) == ["Game.app"])
    }

    @Test func anAppIsNotOpenedUpAndBackupsAreLeftAlone() throws {
        let disk = try Disk()
        try disk.folder("Outer.app/Contents/Inner.app")
        try disk.folder("Backups.backupdb/Mac/Old.app")
        try disk.folder(".hidden/Secret.app")
        #expect(names(AppScan.apps(in: [disk.path])) == ["Outer.app"])
    }

    @Test func aCancelledSearchStops() async throws {
        let disk = try Disk()
        try disk.folder("Top.app")
        let path = disk.path
        let found = await Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return AppScan.apps(in: [path])
        }.value
        #expect(found.isEmpty)
    }

    @Test(arguments: [("Plain.app", "Plain"), ("Foo.apple.app", "Foo.apple"), ("My.app Helper.app", "My.app Helper")])
    func onlyTheLastSuffixLeavesTheName(bundle: String, name: String) throws {
        let disk = try Disk()
        try disk.folder(bundle)
        #expect(AppScan.appName(at: disk.root.appending(path: bundle)) == name)
    }
}
