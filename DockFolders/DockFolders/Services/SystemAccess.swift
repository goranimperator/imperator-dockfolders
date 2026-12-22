import ApplicationServices
import Foundation

/// The parts of the system a test must never reach: the directory the folders
/// live in, the Dock's list, the command-line tools that change the Dock, the
/// launcher helper in the app's bundle, and the mouse events of every app.
///
/// One file, because the test target leaves it out and has its own version
/// (`DockFoldersTests/Support.swift`). A test can then never reach the real Dock
/// or the real folders, not even by mistake. Keep anything new of this kind here.
enum SystemAccess {
    nonisolated static let applicationSupport = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask).first!

    /// The helper the "Build mousepos Helper" phase puts beside the app's binary.
    nonisolated static var launcherHelper: URL? {
        Bundle.main.url(forAuxiliaryExecutable: "mousepos")
    }

    static var hasAccessibility: Bool { AXIsProcessTrusted() }

    /// An event tap for the mouse in every app, one that can keep an event. Nil without Accessibility.
    static func mouseTap(for types: [CGEventType], _ callback: @escaping CGEventTapCallBack,
                         _ listener: UnsafeMutableRawPointer) -> CFMachPort? {
        CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap,
                          eventsOfInterest: types.reduce(0) { $0 | 1 << $1.rawValue }, callback: callback, userInfo: listener)
    }

    /// One section of the Dock's own list, `persistent-apps` or `persistent-others`.
    static func dockSection(_ section: String) -> [[String: Any]] {
        // The Dock and `defaults` write the list from other processes; without a
        // synchronize this process can read its own older copy.
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        guard let value = CFPreferencesCopyAppValue(
            section as CFString,
            "com.apple.dock" as CFString
        ) else { return [] }
        return value as? [[String: Any]] ?? []
    }

    /// Runs a command-line tool and waits for it to exit without holding a
    /// thread: the caller is suspended, not blocked. Returns its exit status,
    /// -1 when it could not be started.
    @discardableResult
    nonisolated static func run(_ tool: String, _ arguments: [String]) async -> Int32 {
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
