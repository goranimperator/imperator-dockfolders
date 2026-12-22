import CoreGraphics
import Foundation

/// The tests' own `SystemAccess`. The app's (`Services/SystemAccess.swift`) is not
/// in this target, so no test can reach the real Dock or the real folders.
enum SystemAccess {
    nonisolated static let applicationSupport = FileManager.default.temporaryDirectory
        .appending(path: "DockFoldersTests-\(ProcessInfo.processInfo.processIdentifier)", directoryHint: .isDirectory)

    /// Any signed program stands in for the launcher helper: nothing runs it.
    nonisolated static let launcherHelper: URL? = URL(filePath: "/usr/bin/true")

    static var hasAccessibility = false
    static var tapsAskedFor = 0

    /// No test hears the mouse: every tap is refused.
    static func mouseTap(for types: [CGEventType], _ callback: @escaping CGEventTapCallBack,
                         _ listener: UnsafeMutableRawPointer) -> CFMachPort? {
        tapsAskedFor += 1
        return nil
    }

    static func dockSection(_ section: String) -> [[String: Any]] {
        TestDock.reads += 1
        return TestDock.sections[section] ?? []
    }

    @discardableResult
    static func run(_ tool: String, _ arguments: [String]) async -> Int32 {
        TestDock.run(tool, arguments)
    }
}

/// A Dock held in memory. It answers the two commands the app runs, `defaults write`
/// and `killall`, and tells which of its tiles stand for a file that is gone.
enum TestDock {
    static var sections: [String: [[String: Any]]] = [:]
    static var restarts = 0
    /// How often one of its two sections was read. Every reload of the folders reads both.
    static var reads = 0
    /// Makes every `defaults write` fail.
    static var refusesWrites = false
    /// Runs before each write to the list.
    static var beforeWrite: () -> Void = {}

    static let launchers = SystemAccess.applicationSupport.appending(path: "DockFolders/.launchers", directoryHint: .isDirectory)

    /// An empty Dock and an empty directory of folders.
    static func startFresh() throws {
        cleanUp()
        try FileManager.default.createDirectory(at: launchers, withIntermediateDirectories: true)
        sections = [:]
        restarts = 0
        refusesWrites = false
        beforeWrite = {}
    }

    static func cleanUp() {
        lockLaunchers(false)
        try? FileManager.default.removeItem(at: SystemAccess.applicationSupport)
    }

    /// Takes away, or gives back, the right to write in `.launchers`, so that no launcher
    /// can be built.
    static func lockLaunchers(_ locked: Bool) {
        try? FileManager.default.setAttributes([.posixPermissions: locked ? 0o500 : 0o700],
                                               ofItemAtPath: launchers.path(percentEncoded: false))
    }

    /// Puts a tile for an app at the end of the Dock, as the Dock itself writes it.
    static func addTile(forAppAt path: String) {
        addTile(url: URL(filePath: path, directoryHint: .isDirectory).absoluteString)
    }

    static func addTile(url: String) {
        sections["persistent-apps", default: []].append([
            "tile-data": ["file-data": ["_CFURLString": url, "_CFURLStringType": 15]],
            "tile-type": "file-tile",
        ])
    }

    /// What the Dock shows, by file name, from left to right.
    static var tiles: [String] { tileURLs.map(\.lastPathComponent) }

    /// The tiles the Dock would show as a question mark.
    static var deadTiles: [String] {
        tileURLs.filter { !FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }.map(\.lastPathComponent)
    }

    /// Every name in `.launchers`, exactly as it is on disk, half-built launchers included.
    static var launchersOnDisk: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: launchers.path(percentEncoded: false))) ?? []).sorted()
    }

    private static var tileURLs: [URL] {
        (sections["persistent-apps"] ?? []).compactMap { entry in
            let file = (entry["tile-data"] as? [String: Any])?["file-data"] as? [String: Any]
            return (file?["_CFURLString"] as? String).flatMap { URL(string: $0) }
        }
    }

    static func run(_ tool: String, _ arguments: [String]) -> Int32 {
        if tool == "/usr/bin/killall", arguments == ["Dock"] {
            restarts += 1
            return 0
        }
        guard tool == "/usr/bin/defaults", arguments.prefix(2) == ["write", "com.apple.dock"], arguments.count > 3,
              let xml = arguments.last else { return 1 }
        beforeWrite()
        guard !refusesWrites, let value = try? PropertyListSerialization.propertyList(from: Data(xml.utf8), format: nil)
        else { return 1 }
        if arguments[3] == "-array-add", let entry = value as? [String: Any] {
            sections[arguments[2], default: []].append(entry)
        } else if let entries = value as? [[String: Any]] {
            sections[arguments[2]] = entries
        } else {
            return 1
        }
        return 0
    }
}
