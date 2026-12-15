Choose the size of the icons in the Dock popup.

- **Settings → Folder panel → Icon sizes**: XS, S, M, L or XL. M is the default and the size the popup had before. Names scale with the icons and the popup grows or shrinks to fit. A change shows the next time the popup opens.
- The folder name above the icons is smaller on XS and S, and sits centred between the top edge of the panel and the first row of icons at every size.
- The size you pick is kept when you restart the app.
- The **Options** row in the sidebar no longer shows a pointer cursor.
- The Settings section for the popup is now called **Folder panel**, and **Show main window on launch** sits under **Open at login** in General.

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
