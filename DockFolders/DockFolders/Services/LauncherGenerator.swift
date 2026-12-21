import AppKit
import ImageIO
import Security
import UniformTypeIdentifiers

/// Runs off the main actor (`maintainLaunchers()` at launch, the Dock work
/// queue's icon jobs), so it opts out of the module's default main-actor isolation.
/// File work only, no UI.
nonisolated class LauncherGenerator {
    static var launchersURL: URL {
        DockFoldersPath.baseURL.appending(path: ".launchers", directoryHint: .checkFileSystem)
    }

    static func launcherURL(for folderURL: URL) -> URL {
        let name = folderURL.lastPathComponent
        return launchersURL.appending(path: "\(name).app", directoryHint: .checkFileSystem)
    }

    /// The folder a Dock tile belongs to, from the file URL the tile stands
    /// for: its launcher bundle in `.launchers`, or the folder directory itself
    /// (the first release put that in the Dock). Nil for anything else.
    ///
    /// This is how a tile is tied to a folder, never by its title: a folder named
    /// after an app in the same Dock has that app's title too. DockIconLocator
    /// and DockController both go through here so they cannot disagree. String
    /// work only, because the click path calls it for every Dock tile.
    static func folderName(forDockURL url: URL) -> String? {
        guard url.isFileURL else { return nil }
        let path = url.standardizedFileURL.fileSystemPath as NSString
        let parent = path.deletingLastPathComponent
        let last = path.lastPathComponent
        if parent == launchersPath, last.hasSuffix(".app"), last.count > 4 {
            return String(last.dropLast(4))
        }
        if parent == basePath, !last.hasPrefix(".") {
            return last
        }
        return nil
    }

    private static let launchersPath = launchersURL.standardizedFileURL.fileSystemPath
    private static let basePath = DockFoldersPath.baseURL.standardizedFileURL.fileSystemPath

    private static var bundledHelperURL: URL? {
        Bundle.main.url(forAuxiliaryExecutable: "mousepos")
    }

    /// The code directory hash of the helper shipped inside the running app.
    /// Cached; the bundle is immutable while the app runs.
    private static let bundledHelperCode: Data? = bundledHelperURL.flatMap(codeDirectoryHash)

    /// The CDHash of a signed executable: it changes with the code and nothing
    /// else. A SHA-256 of the whole file changed with every build, because the
    /// signature carries its signing time, so each new version rebuilt every
    /// launcher at its first launch and restarted the Dock, which brings every
    /// minimized window back onto the screen. Nil for anything not signed code,
    /// such as the old shell-script launchers.
    static func codeDirectoryHash(of url: URL) -> Data? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, [], &information) == errSecSuccess,
              let information = information as? [String: Any] else { return nil }
        return information[kSecCodeInfoUnique as String] as? Data
    }

    /// `icon` is the folder's icon when the caller has just drawn it; without
    /// one the launcher draws its own.
    static func generateLauncher(for folderURL: URL, icon: CGImage? = nil) {
        let fm = FileManager.default
        let name = folderURL.lastPathComponent
        let appURL = launcherURL(for: folderURL)

        // Build the complete bundle in a hidden staging directory, then swap it
        // into place. The bundle must never exist half-written at its real path:
        // the Dock re-harvests icons when a tile's bundle changes on disk, and a
        // scan that catches the bundle before AppIcon.icns lands gets cached as
        // "no icon" -- a white generic tile until the cache is flushed.
        //
        // The staging name is unique per invocation: generateLauncher runs both
        // from the launch-time upkeep (`maintainLaunchers()`) and from
        // DockController's work queue with no lock between them, so a shared
        // staging path would let two builds of the same folder delete each
        // other's half-built trees and swap a fragment bundle into the live
        // path. Unique names make concurrent builds independent; the final swap
        // is last-writer-wins between complete bundles, which is fine.
        ensureLaunchersDirectory()
        let stagingURL = launchersURL.appending(path: ".staging-\(UUID().uuidString).app", directoryHint: .checkFileSystem)
        let contentsURL = stagingURL.appending(path: "Contents", directoryHint: .checkFileSystem)
        let macosURL = contentsURL.appending(path: "MacOS", directoryHint: .checkFileSystem)

        do {
            try fm.createDirectory(at: macosURL, withIntermediateDirectories: true)
        } catch {
            return
        }

        let safeBundleId = name
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: ".", with: "-")
            .lowercased()

        let plist: [String: Any] = [
            "CFBundleExecutable": "launch",
            "CFBundleIdentifier": "com.imperator.dockfolders.launcher.\(safeBundleId)",
            "CFBundleName": name,
            "CFBundleIconFile": "AppIcon",
            "CFBundleVersion": "1.0",
            "CFBundleShortVersionString": "1.0",
            "CFBundlePackageType": "APPL",
            "LSUIElement": true,
        ]
        let plistURL = contentsURL.appending(path: "Info.plist", directoryHint: .checkFileSystem)
        if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
            try? data.write(to: plistURL, options: .atomic)
        }

        // The executable is the prebuilt launcher helper (MouseLocation/main.swift),
        // not a shell script: one binary does mouse capture, handoff write, Darwin
        // notify / background app launch in-process. The old bash + mousepos +
        // pgrep + notifyutil chain spawned four processes per Dock click. The
        // helper derives the folder name from its own bundle path, so the same
        // binary is copied verbatim into every launcher.
        let launchURL = macosURL.appending(path: "launch", directoryHint: .checkFileSystem)
        if let bundled = bundledHelperURL {
            try? fm.copyItem(at: bundled, to: launchURL)
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: launchURL.fileSystemPath)
        }

        if let icon = icon ?? IconGenerator.renderIcon(for: folderURL) {
            Self.writeIcnsToBundle(icon, at: stagingURL)
        }

        // The bundle already carries the current helper, so a partial build
        // must never reach the live path: updateAllLaunchersIfNeeded would see
        // it as current and skip it forever (dead click / white tile with no
        // self-heal). Abort and keep the old bundle -- its stale hash guarantees
        // a retry at the next launch.
        let required = [
            launchURL,
            plistURL,
            stagingURL.appending(path: "Contents/Resources/AppIcon.icns", directoryHint: .checkFileSystem),
        ]
        guard required.allSatisfy({ fm.fileExists(atPath: $0.fileSystemPath) }) else {
            try? fm.removeItem(at: stagingURL)
            return
        }

        // A newer request for this folder is drawing it again: leave the live
        // bundle alone rather than swap in one that is already out of date.
        if Task.isCancelled {
            try? fm.removeItem(at: stagingURL)
            return
        }

        // Atomic swap into the real path. moveItem fails if the destination
        // exists; replaceItemAt covers that, including a destination created by
        // a concurrent build between the two calls.
        do {
            try fm.moveItem(at: stagingURL, to: appURL)
        } catch {
            _ = try? fm.replaceItemAt(appURL, withItemAt: stagingURL)
        }
        try? fm.removeItem(at: stagingURL)
    }

    static func removeLauncher(for folderURL: URL) {
        try? FileManager.default.removeItem(at: launcherURL(for: folderURL))
    }

    /// The upkeep at app launch, off the main actor: mirrors the helper into
    /// `.launchers`, then rebuilds each launcher whose helper is stale. Returns
    /// true if any launcher was rebuilt, so the caller restarts the Dock.
    @concurrent static func maintainLaunchers() async -> Bool {
        ensureMouseposHelper()
        return updateAllLaunchersIfNeeded()
    }

    /// Regenerate launcher bundles whose helper's code differs from the one in
    /// the running app, compared by CDHash (old shell-script bundles are not
    /// signed code and always miss).
    /// Skips bundles that are already current, so a normal app launch touches
    /// nothing on disk and the Dock never re-harvests icons for no reason.
    /// Returns true if anything was regenerated.
    @discardableResult
    static func updateAllLaunchersIfNeeded() -> Bool {
        let fm = FileManager.default
        guard let expected = bundledHelperCode,
              fm.fileExists(atPath: launchersURL.fileSystemPath),
              let contents = try? fm.contentsOfDirectory(
                  at: launchersURL,
                  includingPropertiesForKeys: nil,
                  options: [.skipsHiddenFiles]
              ) else { return false }

        let baseURL = DockFoldersPath.baseURL
        var changed = false
        for appURL in contents where appURL.pathExtension == "app" {
            let name = appURL.deletingPathExtension().lastPathComponent
            let folderURL = baseURL.appending(path: name, directoryHint: .checkFileSystem)
            guard fm.fileExists(atPath: folderURL.fileSystemPath) else { continue }

            let helper = appURL.appending(path: "Contents/MacOS/launch")
            if codeDirectoryHash(of: helper) != expected {
                generateLauncher(for: folderURL)
                changed = true
            }
        }
        return changed
    }

    /// Writes `icon` as the bundle's `Contents/Resources/AppIcon.icns`, with the
    /// ten images an iconset holds: 16, 32, 128, 256 and 512 points at 1x and
    /// 2x. Each is drawn from `icon` into a bitmap of exactly its pixel size,
    /// and ImageIO writes the file, which takes the place of an iconset folder
    /// and an `iconutil` process. The file is written only once it is complete.
    static func writeIcnsToBundle(_ icon: CGImage, at appURL: URL) {
        let resourcesURL = appURL.appending(path: "Contents/Resources")
        try? FileManager.default.createDirectory(at: resourcesURL, withIntermediateDirectories: true)

        let slots = [16, 32, 128, 256, 512].flatMap { size in [(size, 1), (size, 2)] }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.icns.identifier as CFString, slots.count, nil
        ) else { return }

        for (size, scale) in slots {
            let px = size * scale
            guard let image = px == icon.width ? icon : scaled(icon, to: px) else { return }
            // 144 dpi marks the 2x image of a size, so it does not take the
            // place of the 1x image with the same pixel count.
            let dpi = 72 * scale
            let properties = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
            CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination) else { return }
        try? (data as Data).write(to: resourcesURL.appending(path: "AppIcon.icns"))
    }

    /// `icon` drawn into a bitmap of `px` by `px` pixels, its own color space.
    private static func scaled(_ icon: CGImage, to px: Int) -> CGImage? {
        guard let space = icon.colorSpace,
              let context = CGContext(
                  data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: CGBitmapInfo(alpha: .premultipliedLast)
              ) else { return nil }
        context.interpolationQuality = .high
        context.draw(icon, in: CGRect(x: 0, y: 0, width: px, height: px))
        return context.makeImage()
    }

    static func ensureLaunchersDirectory() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: launchersURL.fileSystemPath) {
            try? fm.createDirectory(at: launchersURL, withIntermediateDirectories: true)
        }
    }

    /// Copy the prebuilt mouse-position helper out of the app bundle into the
    /// launchers directory, where the generated launcher scripts can run it.
    ///
    /// The helper is compiled by the "Build mousepos Helper" build phase and
    /// ships signed inside `Contents/MacOS`. It used to be compiled here at
    /// runtime via `/usr/bin/swiftc`, but that is an xcode-select shim: on a Mac
    /// without developer tools it pops the "Install Command Line Developer
    /// Tools" system dialog at the user on first launch.
    static func ensureMouseposHelper() {
        let fm = FileManager.default
        guard let bundled = bundledHelperURL else { return }

        ensureLaunchersDirectory()
        let helperURL = launchersURL.appending(path: "mousepos", directoryHint: .checkFileSystem)

        // Overwrite on every launch rather than copying once: self-heals a stale
        // or wrong-architecture helper left behind by an older version. Copy to a
        // temp name and rename so a pre-1.0.1 launcher script never execs a
        // half-copied binary.
        let tmpURL = launchersURL.appending(path: ".mousepos-\(UUID().uuidString)", directoryHint: .checkFileSystem)
        do {
            try fm.copyItem(at: bundled, to: tmpURL)
            _ = try? fm.replaceItemAt(helperURL, withItemAt: tmpURL)
            if fm.fileExists(atPath: tmpURL.fileSystemPath), !fm.fileExists(atPath: helperURL.fileSystemPath) {
                try fm.moveItem(at: tmpURL, to: helperURL)
            }
        } catch {
            try? fm.removeItem(at: tmpURL)
        }
        try? fm.removeItem(at: tmpURL)
    }
}
