import AppKit

/// The apps the picker lists, and any app's real path and icon. Reads the disk, also off the main actor.
nonisolated enum AppDiscovery {
    /// Every app in the standard folders and on the drives switched on in Settings. Stops with
    /// what it has when the task around it is cancelled.
    @concurrent static func installedApps() async -> [FoundApp] {
        AppScan.apps(on: VolumeScanSettings().volumesToScan()).map(FoundApp.init)
    }

    /// One path per app however it was reached, for telling whether two URLs are
    /// the same app. Safari, and the other apps macOS keeps in its Cryptex, is a
    /// symlink in /Applications: the scan lists /Applications/Safari.app, a
    /// folder's link resolves to /System/Cryptexes/App/..., and the open panel can
    /// return /System/Volumes/Preboot/Cryptexes/App/.... Resolving every symlink
    /// in the path brings all three to the last. Reads the disk.
    static func identityPath(of url: URL) -> String {
        url.resolvingSymlinksInPath().fileSystemPath
    }

    /// The app's icon, by its real path: a symlink's has an alias badge, and can be the wrong one for
    /// the dark appearance (BrandBook 22.2).
    static func icon(forFile path: String) -> NSImage {
        NSWorkspace.shared.icon(forFile: identityPath(of: URL(filePath: path, directoryHint: .checkFileSystem)))
    }
}

/// An app the picker can list, all but its icon. Made off the main actor, since it reads the disk.
nonisolated struct FoundApp: Identifiable, Sendable {
    let url: URL
    /// `AppDiscovery.identityPath(of:)`: what "Added", the selection and the
    /// open panel's duplicate check compare.
    let id: String
    let name: String

    init(url: URL) {
        self.url = url
        id = AppDiscovery.identityPath(of: url)
        // By the real path: a symlink has a name of its own.
        name = AppScan.appName(at: URL(filePath: id, directoryHint: .checkFileSystem))
    }
}
