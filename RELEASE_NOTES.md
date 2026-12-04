A tidier sidebar, and bigger icons on the Dock tile.

- The icons on a folder's Dock tile are larger and sit closer together, like the grid in the popup, and the grid fills a little more of the tile. The popup's grid area is 4pt wider and taller. A tile redraws when you change its folder; **Refresh all folders** under Options redraws all of them at once.
- The popup's app icons are larger (64pt) and the names sit right under them, closer to the iOS folder look.
- The sidebar now ends with **Options**, with an icon and the same grey and hover as Add Folder. Cut app names, Refresh all folders and Reset app names sit under it, with more room above the first row.
- New app icon.
- **Check for updates**, **Check Now** and **Open at Login** moved to Settings, and **Check Now** is plain text there. The sidebar shows an update row, with a Download button, only when a newer version is out.

Requires macOS 14 or later, Apple silicon. Built against the macOS 27 SDK and tested on
macOS 27 only: older versions are expected to work but have not been verified.

Builds carry no Apple Developer ID and are not notarized, so macOS cannot vouch for the app.
Install at your own risk. It is provided as is, with no warranty, under the MIT license.

Gatekeeper blocks the first launch with a dialog that offers only Move to Trash and Done: choose
Done. Then clear the quarantine flag once with
`xattr -dr com.apple.quarantine "/Applications/Imperator DockFolders.app"`, after the app is in
`/Applications`, or open System Settings → Privacy & Security and click Open Anyway.

Grant Accessibility when prompted: it anchors the popup to the Dock icon and enables the fast
click path. It is optional; everything works without it. The only network request is the daily
update check, which sends nothing but the app's name and version.
