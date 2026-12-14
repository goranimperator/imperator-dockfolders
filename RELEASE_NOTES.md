A Liquid Glass popup, and the app now needs macOS 26 or later.

- The Dock popup is Liquid Glass with a thin light rim. **Settings → Popup → Dark tint** is on by default and puts a dark tint under the glass; turn it off for plain glass.
- The popup sits above the Dock's own label for the tile, so the label no longer shows through.
- Renaming an app in a folder (double-click the name, type, Return) now shows the new name at once. Before, it only appeared after you switched to another folder and back. **Reset labels** in the folder's settings bar also updates at once.
- The Settings window is as tall as its content, with no scrollbar, and has less padding.
- macOS 14 and 15 are no longer supported. The glass needs macOS 26.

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
