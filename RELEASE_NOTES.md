DockFolders now follows the Imperator brandbook, changes the Dock faster, and keeps your folders in order.

- The Dock restarts once for a batch of changes, not once per change. Adding, removing and renaming a folder runs in one queue, and quitting the app waits until the queue is done.
- Each folder in the sidebar has a Dock icon. Click it to add the folder to the Dock or remove it. It is struck through while the folder is not in the Dock.
- A renamed folder keeps its place in the sidebar and in the Dock.
- Command-click on a folder in the Dock opens its popup, like a plain click. Before, it showed the folder's launcher in the Finder.
- Per page now follows per row, so a page is always whole rows: 4, 6 or 8 at 2 per row; 6, 9 or 12 at 3; 4 to 20 at 4; 5 to 25 at 5.
- A dropped app stays on the page you dropped it on.
- Settings has a Default DockFolder: the main window opens on it.
- Escape cancels a rename. A name that starts with a dot or holds a slash is refused, and a rename or delete that fails says so.
- Each external drive keeps its own switch in Settings, also next to a drive with the same name.
- Safari and other system apps show as Added in the app picker when the folder already has them.
- Icons update when an app updates, and the Missing mark updates when a drive comes or goes.
- Switches and icon buttons have names for VoiceOver.
- The texts say DockFolder where they mean one of your folders.

Your folders, apps, names and settings are unchanged.

Requires macOS 27.3 or later on Apple silicon. Version 1.0.18.1 required macOS 26.

Builds carry no Apple Developer ID and are not notarized, so macOS cannot vouch for the app.
Install at your own risk. It is provided as is, with no warranty, under the MIT license.

Gatekeeper blocks the first launch with a dialog that offers only Move to Trash and Done: choose
Done. Then clear the quarantine flag once with
`xattr -dr com.apple.quarantine "/Applications/Imperator DockFolders.app"`, after the app is in
`/Applications`, or open System Settings → Privacy & Security and click Open Anyway.

Grant Accessibility when prompted: it anchors the popup to the Dock icon and enables the fast
click path. It is optional; everything works without it. The only network request is the daily
update check, which sends nothing but the app's name and version.
