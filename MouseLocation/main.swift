// Launcher helper. Compiled by the "Build mousepos Helper" build phase and
// copied into every generated launcher bundle as Contents/MacOS/launch.
//
// This replaces the old bash script + mousepos + pgrep + notifyutil chain:
// four process spawns per Dock click became one binary doing the same work
// in-process, which is what keeps click-to-popup fast.
//
// Behavior:
//   1. Capture the mouse position via CGEvent.
//   2. Write "<folder name>\n<x>\n<y>" to dockfolders_open in the user's own
//      temporary directory.
//   3. App running: post the Darwin notification com.dockfolders.open.
//      App not running: launch it in the background WITHOUT notifying:
//      Darwin notifications are not queued, so the app consumes the handoff
//      file itself at launch (consumePendingHandoff in the main app).
//
// The folder name is derived from the bundle this binary runs inside
// (.../<FolderName>.app/Contents/MacOS/launch), so one identical binary
// serves every launcher bundle.
//
// Every change to this code rebuilds all launchers at the app's next launch,
// and the Dock restarts once for it, on every user's Mac.

import AppKit

let appBundleID = "com.dockfolders.app"

// Mouse position, top-left origin (the app converts to AppKit coordinates).
let location = CGEvent(source: nil)?.location ?? .zero

// Folder name from our own bundle path.
let execURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
let bundleURL = execURL            // .../<Name>.app/Contents/MacOS/launch
    .deletingLastPathComponent()   // MacOS
    .deletingLastPathComponent()   // Contents
    .deletingLastPathComponent()   // <Name>.app
let folderName = bundleURL.deletingPathExtension().lastPathComponent
// Anywhere but in a launcher there is no folder to open.
guard !folderName.isEmpty, bundleURL.pathExtension == "app" else { exit(1) }

let handoff = String(format: "%@\n%.0f\n%.0f", folderName, location.x, location.y)
let handoffFile = FileManager.default.temporaryDirectory.appending(path: "dockfolders_open", directoryHint: .notDirectory)
try? handoff.write(to: handoffFile, atomically: true, encoding: .utf8)

let running = !NSRunningApplication.runningApplications(withBundleIdentifier: appBundleID).isEmpty

if running {
    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        CFNotificationName("com.dockfolders.open" as CFString),
        nil, nil, true
    )
} else if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: appBundleID) {
    let config = NSWorkspace.OpenConfiguration()
    config.activates = false
    config.addsToRecentItems = false
    config.arguments = ["--background"]
    let done = DispatchSemaphore(value: 0)
    NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, _ in
        done.signal()
    }
    _ = done.wait(timeout: .now() + 5)
}
