// The same file in Imperator MenuBarFolders and Imperator DockFolders, as AppPresence.swift is.
import Foundation
import Testing
#if canImport(MenuBarFolders)
@testable import MenuBarFolders   // the DockFolders tests are built together with the code
#endif

struct AppPresenceTests {
    private func path() -> String {
        FileManager.default.temporaryDirectory.appending(path: "AppPresenceTests-\(UUID().uuidString).app").path(percentEncoded: false)
    }

    @Test func anAppThatIsNotThereIsMissing() async throws {
        let presence = AppPresence(), here = path(), gone = path()
        try FileManager.default.createDirectory(atPath: here, withIntermediateDirectories: true)
        await presence.check([here, gone])
        #expect(presence.missing == [gone])
    }

    /// The icon drawn while the app was away is macOS's blank one, so the app has to be told.
    @Test func anAppThatComesBackIsReportedOnce() async throws {
        let presence = AppPresence(), app = path()
        var returned: [String] = []
        presence.onReturn = { returned.append($0) }
        await presence.check([app])
        #expect(returned.isEmpty)

        try FileManager.default.createDirectory(atPath: app, withIntermediateDirectories: true)
        await presence.check([app])
        await presence.check([app])
        #expect(presence.missing.isEmpty)
        #expect(returned == [app])
    }

    /// Another folder on screen puts the app out of sight, not back. Its drive can also mount
    /// meanwhile, and then it is back when its own folder shows again.
    @Test func anAppOfAnotherFolderIsReportedWhenItIsBackAndNotBefore() async throws {
        let presence = AppPresence(), app = path(), other = path()
        var returned: [String] = []
        presence.onReturn = { returned.append($0) }
        await presence.check([app])
        await presence.check([other])
        #expect(returned.isEmpty)
        #expect(presence.missing == [other])

        try FileManager.default.createDirectory(atPath: app, withIntermediateDirectories: true)
        await presence.check([other])
        await presence.check([app])
        await presence.check([app])
        #expect(returned == [app])
    }
}
