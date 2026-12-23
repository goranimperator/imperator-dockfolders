An audit of the whole app led to this release. Most of it is fixes, and some of it is new.

New:

- Right-click an app in the main window, or a folder in the sidebar, and choose Rename.
- Apps have the names the Finder shows: Find My, not FindMy.
- For VoiceOver, the apps in the popup, the rows in Add Apps and the folders in the sidebar are buttons with names. A popup that you open with VoiceOver or the keyboard stays open until the pointer has been in it.

Fixed:

- The arrow of the popup meets the icon in the Dock at every icon size. Before, the distance was right only for icons of 48 points.
- A click in the popup on an app that is gone or has moved says where it should be. Before, the popup closed without a word.
- When an app has moved, pick it once more in Add Apps. It takes its old place in the folder and keeps the name you typed. If the folder cannot take an app, a message says which one and why.
- The Dock icon of a folder shows the same apps as the first page of its popup, also when you have not arranged the folder.
- A change that cannot be saved says so, and the window goes on showing what is saved. A full disk no longer empties the files with your order and the names you typed.
- When you change only the letter case of a folder's name, its Dock icon no longer turns into a question mark. A folder whose launcher is gone gets a new one.
- Per row and Per page no longer restart the Dock when you choose the value they already show.
- A page in the main window follows the pointer when a drag starts between two icons.
- A click outside the name field in the sidebar saves the name.
- An app that gets a new icon shows it in the main window too, not only in the popup.
- An update that the app has found stays in Settings after a failed check and after a restart.

Safer and faster:

- The app is signed with the hardened runtime, so other programs cannot load their code into it and use its Accessibility permission.
- DockFolders no longer listens for keys in other apps. Before, it did so while a popup was open, to close it with Escape. Escape still closes the popup.
- Clicks in other apps do not wait for DockFolders when it is busy. Only a Command-click near the bottom or a side of a screen waits, 0.3 seconds at most.
- A click on a folder in the Dock is fast as soon as you grant Accessibility. Before, the app had to restart.
- The app draws a folder icon in less than half the time, and the list in Add Apps shows sooner.

At the first launch after the update, the app builds a new launcher for each folder in the Dock. Then the Dock restarts once, and every minimized window comes forward.

Your folders, the names you typed and your settings are unchanged. A folder that you have not arranged is sorted by the names the Finder shows, so an app in it can change place. The address dockfolders:// is gone. It was never documented.

Requires macOS 27.3 or later on Apple silicon.

Builds carry no Apple Developer ID and are not notarized, so macOS cannot vouch for the app.
Install at your own risk. It is provided as is, with no warranty, under the MIT license.

Gatekeeper blocks the first launch with a dialog that offers only Move to Trash and Done: choose
Done. Then clear the quarantine flag once with
`xattr -dr com.apple.quarantine "/Applications/Imperator DockFolders.app"`, after the app is in
`/Applications`, or open System Settings → Privacy & Security and click Open Anyway.

Grant Accessibility when prompted: it anchors the popup to the Dock icon and enables the fast
click path. It is optional. Everything works without it. The only network request is the daily
update check. The app sends its name and version, and macOS adds your preferred languages.
