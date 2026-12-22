import Foundation

/// The apps the picker lists. File system reads only, off the main actor.
nonisolated enum AppDiscovery {
    /// Every app in the standard folders and on the drives switched on in Settings. Stops with
    /// what it has when the task around it is cancelled.
    @concurrent static func installedApps() async -> [URL] {
        AppScan.apps(on: VolumeScanSettings().volumesToScan())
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
}
