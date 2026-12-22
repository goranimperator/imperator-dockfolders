// The same file in Imperator MenuBarFolders and Imperator DockFolders, for the tests they share.
import Foundation

/// Settings kept in memory, so a test leaves no file behind.
nonisolated final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values[key] = nil }
}
