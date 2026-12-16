The popup's corners now match macOS 27 windows.

- The Dock popup's corner radius is 17pt (was 18). macOS 27 gives every window one radius, and the corners of the Finder, TextEdit and Claude windows match this value best when drawn with the same continuous curve.

Requires macOS 26 or later, Apple silicon. Built against the macOS 27 SDK and tested on
macOS 27 only: macOS 26 is expected to work but has not been verified.

Builds carry no Apple Developer ID and are not notarized, so macOS cannot vouch for the app.
Install at your own risk. It is provided as is, with no warranty, under the MIT license.

Gatekeeper blocks the first launch with a dialog that offers only Move to Trash and Done: choose
Done. Then clear the quarantine flag once with
`xattr -dr com.apple.quarantine "/Applications/Imperator DockFolders.app"`, after the app is in
`/Applications`, or open System Settings → Privacy & Security and click Open Anyway.

Grant Accessibility when prompted: it anchors the popup to the Dock icon and enables the fast
click path. It is optional; everything works without it. The only network request is the daily
update check, which sends nothing but the app's name and version.
