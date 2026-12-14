A fix for the popup's edges.

- The Dock popup no longer shows a faint dark rectangle with square corners around the rounded panel. Liquid Glass drew a shadow over the whole window, and the popup is now cut to its own outline: the panel and its triangle, nothing else.
- The dark tint is drawn only inside that outline. **Settings → Popup → Dark tint** still turns it on and off.
- The popup has no shadow around it.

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
