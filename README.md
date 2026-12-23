<p align="center"><img src="docs/icon.png" width="128" alt="Imperator DockFolders icon"></p>

<h1 align="center">Imperator DockFolders</h1>

<p align="center">Custom app folders in the macOS Dock.</p>

---

Group the apps you actually use into a folder, put that folder in the Dock, and click it to get
a grid of those apps. Not a Finder stack of aliases, but a real popup you lay out yourself: your
own order, your own labels, your own grid size, paged if you want more than fits.

macOS lets you drag a folder to the right side of the Dock and get a stack. DockFolders puts
your folders on the **left** side among the real apps, gives each one a generated icon showing
what is inside, and opens a keyboard-dismissable popup anchored to the Dock icon.

<p align="center">
  <img src="docs/screenshot-popup.png" width="336" alt="The Apps folder's popup above its Dock tile, the tile showing the folder's first apps: a four by four grid of apps with page dots">
</p>

<p align="center">
  <img src="docs/screenshot-main-window.png" width="720" alt="The main window: folders in the sidebar with the selected one on a grey fill, each with its Dock toggle and trash, and the Apps folder's apps in a paged grid">
</p>

<p align="center">
  <img src="docs/screenshot-settings.png" width="420" alt="The Settings window: Folder panel with Background and Icon sizes, General with Default DockFolder, Show main window on launch and Open at Login, External drives, and Updates">
</p>

## Requirements

Requires macOS 27.3 or later, on Apple silicon. Built and tested on macOS 27.3.

Install at your own risk. The app is not notarized and carries no Apple Developer signature, so
macOS cannot vouch for it. It is provided as is, with no warranty, under the MIT license.

## Install

1. Download the zip from [Releases](https://github.com/goranimperator/imperator-dockfolders/releases)
   and unpack it.
2. Drag **Imperator DockFolders.app** into `/Applications`. It has to live there: the launcher
   bundles start the app by bundle identifier, and Launch Services resolves that most reliably
   from `/Applications`.
3. Builds carry no Apple Developer ID and are not notarized, so Gatekeeper blocks the first
   launch. The dialog says Apple could not verify the app and offers only **Move to Trash** and
   **Done**: choose **Done**, not Move to Trash. On current macOS a right-click and **Open** no
   longer gets past it. Clear the quarantine flag once instead:

```bash
xattr -dr com.apple.quarantine "/Applications/Imperator DockFolders.app"
```

   Or open **System Settings → Privacy & Security**, scroll down to the line about Imperator
   DockFolders and click **Open Anyway**, then confirm with your password or Touch ID. That line
   only appears for a while after a blocked launch, so start the app once first. The flag has to
   come off the copy you actually start, so do it after the app is in `/Applications`.

   The app is signed, just with a self-signed certificate rather than a Developer ID. That is
   deliberate: a stable signature is what lets macOS keep your Accessibility grant across
   updates.

4. Launch it and grant Accessibility when asked. See below for exactly what that is for.

## Permissions

DockFolders asks for **one** system permission up front, and degrades gracefully without it.
macOS may ask two more questions later: the first time the app reads an external drive, and the
first time there is an update to tell you about. Here is every permission-relevant thing the app
does, and why.

### Accessibility: asked for, optional

**System Settings → Privacy & Security → Accessibility**

macOS prompts for this on first launch. The app uses it for your clicks on DockFolders in the Dock:

- It **finds your folder's icon in the Dock**, so the popup can point its little arrow at the
  right tile and follow it when the Dock grows. For that it asks the Dock where each tile is, how
  big it is and which file it stands for.
- It **listens for mouse clicks**, so a DockFolder opens at once (~15ms) and does not wait for
  macOS to start the launcher (~100ms). It hears when the left or right mouse button goes down and
  when the left one comes up, in every app. A press outside an open popup closes the popup.
- It **keeps a Command-click on a DockFolder** from the Dock, from press to release. The Dock would
  show the launcher in the Finder, and the app opens the popup instead. All other clicks go on to
  their apps at once. Only a press with Command held within 300 points of the bottom or a side of a
  screen, where a Dock can be, waits while the app looks at the Dock, 0.3 seconds at most.

The app never sees what you type in other apps. It does not read other apps' windows, and it does
not click, type or change anything in them.

While a popup is open, the app also follows the pointer. The popup closes when you move away from it
and the Dock. A popup you open with VoiceOver or the keyboard stays until the pointer has been in it.
That needs no permission.

**If you deny it:** your DockFolders still open. The launcher serves the click (~100ms), and the
popup opens at the pointer, which for a Dock click is within a few pixels of the icon anyway. The
popup then does not follow its tile. It stays open when you click another app in the Dock, and a
Command-click shows the launcher in the Finder. Escape still closes the popup, and so does moving
the pointer away from it and the Dock.

You can grant it later, or never. The app notices when you come back to it, or at your next click on
a DockFolder.

macOS remembers this grant against the app's code signature. DockFolders ships signed with a
stable self-signed certificate specifically so the grant survives updates; reinstalling a newer
build does not make you re-tick the box. The app is signed with the hardened runtime, so other
programs cannot load their code into it and use the grant.

### Removable volumes: asked by macOS, only if you have an external drive

The app picker also lists apps on mounted external drives (see **Use**). macOS asks before any
app reads a removable drive, so the first scan of one can bring up a prompt naming DockFolders.
If you allow it, apps on the drive show up in the picker. If you deny it, its apps are simply not
listed, and **Choose Apps** in the picker still adds an app from it, because a file you pick in
the system file dialog is yours to open. You can also turn the drive scan off entirely in
**Settings → External drives**, and then the question never comes up.

### Notifications: asked when there is an update

Once a day the app checks GitHub for a newer release (see **Updates** under Use). The first time
it finds one, it asks to show notifications, so it can tell you once per new version. Deny it and
nothing breaks: the update still shows as a row in the sidebar and in **Settings → Updates**.

### Not asked for, and not needed

To be explicit, since these are the ones people worry about:

| Permission | Needed? | Why not |
|---|---|---|
| **Full Disk Access** | No | The Dock configuration is read and written through `CFPreferences` and `/usr/bin/defaults`, which are the supported APIs for the `com.apple.dock` preference domain. The app never reads `~/Library/Preferences/com.apple.dock.plist` directly, which is what would require FDA. |
| **Files & Folders** (Desktop, Documents, Downloads) | No | The app scans `/Applications`, `/System/Applications`, `~/Applications`, `/Applications/Xcode.app/Contents/Applications`, and mounted external drives (see Removable volumes above). Never Desktop, Documents or Downloads, so no prompt for those appears and none of your documents are touched. An app you pick yourself with **Choose Apps** is read through the system file dialog. |
| **Input Monitoring** | No | The app has no listener for keys in other apps. It gets the keys you press in its own windows and popup, as every app does. The mouse clicks above come with the Accessibility grant. |
| **Automation / Apple Events** | No | No AppleScript and no cross-application scripting. Restarting the Dock is `killall Dock`, a plain signal to your own process, not an Apple Event. |
| **Screen Recording** | No | Nothing is captured. Folder icons are drawn from each app's own icon via `NSWorkspace`. |
| **Network** | One request a day | The update check: one `GET` a day to `api.github.com/repos/goranimperator/imperator-dockfolders/releases/latest`. The app sends its name and version, as the User-Agent GitHub requires. macOS adds your preferred languages, and GitHub sees your IP address, as with any web request. No telemetry, no analytics, nothing about your folders or apps. Check Now sends the same request on demand, even with the daily check off. Turn the daily check off in **Settings → Updates**; turning it on again checks at once. |
| **App Sandbox** | Not enabled | Writing to the Dock's preference domain and creating launcher bundles outside a container are both impossible inside the sandbox. This is why the app cannot ship on the Mac App Store. |

### Where it writes

Your DockFolders live in one directory:

```
~/Library/Application Support/DockFolders/
```

It holds the folders, the symlinks to your apps, the per-folder layout config, and the generated
launcher bundles. Take your DockFolders out of the Dock before you delete it, or their tiles stay
in the Dock as question marks.

The app also writes here:

- **`~/Library/Preferences/com.dockfolders.app.plist`**: your settings, the place and size of the
  window, and the state of the update check.
- **`com.apple.dock` preferences**: the app adds its launcher bundles to the Dock's
  `persistent-apps` list. It removes them from there and from `persistent-others`. It never
  changes any other tile.
- **`dockfolders_open` in your own temporary folder** (`$TMPDIR`): a small handoff file. The
  launcher writes the folder name and the mouse position there and tells the app. The app reads the
  file and deletes it at once. Other users of the Mac cannot read it.
- **`~/Library/Caches/com.dockfolders.app`** and **`~/Library/HTTPStorages/com.dockfolders.app`**:
  macOS keeps GitHub's last answer to the update check here, and notes about the connection.

### Login item: only if you turn it on

**Settings → General → Open at Login** registers the app with `SMAppService`. It shows up in
System Settings → General → Login Items like any other, and the toggle removes it. Off by
default.

## Use

- **Open at Login** is in **Settings** and drives an `SMAppService` registration.
- **Settings → General → Default DockFolder** picks the folder the main window opens on;
  **Choose a DockFolder** opens it on no folder. A renamed folder stays the default, and a deleted
  one clears it.
- **Settings → General → Show main window on launch** (on by default) opens the main window when the app starts. With it off the app starts in the background and only the Dock folders show.
- **Settings → Folder panel → Icon sizes** sets the size of the icons in the popup: XS (40pt), S (52pt, the default), M (64pt, the size the popup had before this setting), L (76pt) or XL (88pt). Names scale with them, and the popup grows or shrinks to fit. It applies the next time the popup opens.
- **Settings → Folder panel → Background** sets what the popup is made of: **Glass** (clear Liquid Glass, tinted darker as you move the Liquid Glass slider in System Settings → Appearance toward tinted), **Frost** (frosted glass) or **Dark frost** (frosted glass over a dark fill, the default). The popup answers two private AppKit questions so the glass keeps its lens look while the app is in the background; if a macOS update stops AppKit asking, the glass looks frosted instead and nothing else breaks.
- **Add DockFolder** in the sidebar, then **Add Apps** to pick from everything installed.
- **External drives** are scanned too, on the drive itself and up to three folders down. Turn
  the scan off, or switch off one drive at a time, in **Settings → External drives**; each
  drive keeps its own switch, even next to another drive with the same name. **Choose
  Apps** in the picker opens a file dialog and reaches an app anywhere, however deep and on any
  volume.
- **An app you moved** on disk shows as Missing. A click on it in the popup says where it should be.
  Pick it again in **Add Apps**: it takes its old place in the DockFolder and keeps the name you
  typed. A DockFolder holds one app per file name.
  While that app is on disk, the picker leaves out another one with the same file name and tells
  you which. An app on a drive that is not connected counts as Missing.
- **Double-click** a folder name or an app label to rename it. You can also right-click an app in the
  grid, or a folder in the sidebar, and choose **Rename**. Return or a click elsewhere saves the new
  name, and Escape keeps the old one. A DockFolder name cannot start with a dot or hold a slash.
  Custom labels are yours and stay put; the underlying app is untouched.
- **Arrange** apps the way you would on an iPhone: hold an app (or click **Arrange**) and the
  icons start to wiggle. Drag one and the others move out of its way; hold it at a side edge to
  turn the page. The minus badge at an icon's top left removes it. **Done**, Escape or a click on empty space stops
  arranging, and the folder's Dock icon is redrawn once, then. Apps you add later go last. A
  DockFolder you have not arranged is in alphabetical order by the apps' own names.
- **Drag** folders in the sidebar to reorder them. Each row has a Dock icon and a delete button.
  Click the Dock icon to add the folder to the Dock or remove it; it is struck through while the
  folder is not in the Dock.
- **Grid** controls set the columns (2, 3, 4 or 5) and the apps per page. A page is always
  whole rows, so the sizes on offer follow the columns: 4, 6 or 8 at 2 per row; 6, 9 or 12 at 3;
  4, 8, 12, 16 or 20 at 4; 5, 10, 15, 20 or 25 at 5. Changing the columns moves the page size to
  the nearest one on offer. More apps than fit means pages.
- **Renaming** a folder that is in the Dock keeps its tile where it was in the Dock.
- **Options**, under Add DockFolder in the sidebar, holds a switch and two buttons that apply to
  every folder (Reset app names shows while you have typed names). **Cut app names** keeps long names to one line in the Dock popup; names you typed
  yourself always show in full. **Refresh all DockFolders** rereads every DockFolder and redraws the
  icons, for when an app's icon has changed. **Reset app names** removes every name you typed,
  after asking.
- **Page** through a folder by swiping sideways on a trackpad, scrolling a mouse wheel, or
  clicking and dragging, in the popup and in the main window alike.
- **Add to Dock** builds a launcher bundle with the generated icon and drops it into the Dock.
- With Accessibility granted, a Command-click on a folder in the Dock opens its popup too. Without
  it, the Dock shows the folder's launcher in the Finder.
- **Escape**, a click outside the popup, or moving the pointer away from it and the Dock closes it.
- **Updates**: once a day the app checks GitHub for a newer release. When there is one, a row in
  the sidebar says so with a **Download** button, and you get one notification per new version.
  Both open the release page; installing works as described under Install, including the
  Gatekeeper step: a downloaded update is blocked on first launch just like the first install, so
  choose **Done** and run the `xattr` command again. The row stays until you have the new version or
  turn the check off. **Settings → Updates** has the switch and a **Check Now** button.

Apps are added as **symlinks**, not copies and not Finder aliases. Nothing is duplicated on
disk and nothing is moved.

## Build

Requires Xcode 27.3 or later. The project builds in Swift 6 language mode, main actor by default,
so the compiler rejects data races. Note the `DEVELOPER_DIR` prefix: a Command Line Tools-only
setup cannot build this.

AppKit picks which generation of a control to draw from the SDK recorded in the binary's
`LC_BUILD_VERSION`, not from the macOS it runs on. A binary stamped with an old SDK draws
old-looking switches forever. Building with Xcode 27 stamps `sdk 27.x` while `minos` stays at
the deployment target (27.3), so the app gets current controls:

```bash
otool -l "/Applications/Imperator DockFolders.app/Contents/MacOS/Imperator DockFolders" | awk '/LC_BUILD_VERSION/,/^$/' | grep -E "minos|sdk"
```

That must report `minos 27.3` and `sdk 27.3`. An `sdk` below 27.3 means the build used an old
toolchain and every control in the app is a generation behind.

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project DockFolders/DockFolders.xcodeproj -scheme DockFolders -configuration Release build
```

The build phase **Build mousepos Helper** compiles `MouseLocation/main.swift` into
`Contents/MacOS/mousepos` and signs it. It runs again when that file or a build setting changes.
Every launcher bundle the app makes has a copy of this binary as its executable. The binary captures
the mouse position, writes the handoff file and signals the app, all in one process, which keeps a
Dock click fast. The helper is compiled at build time on purpose. On the user's Mac that would need
`swiftc`, and on a Mac without Xcode `swiftc` opens the "Install Command Line Developer Tools"
dialog.

Xcode signs the app around it. Both use the self-signed `Imperator Dev` identity, which is what
makes the Accessibility grant survive an update. The build stops with an error if the identity is
not in your keychain. [CLAUDE.md](CLAUDE.md#code-signing-certificate-one-time-per-mac) shows how to
make it, once per Mac. Only a Release build has the hardened runtime. With this kind of certificate a
Debug build could not load its own debug library under it.

Run the tests:

```bash
make test
```

They cover the Dock work, the launchers, and the rules behind the grid, the app search, the drive
switches and the update check. They use a Dock and a folder directory of their own, so your real ones
are never touched. They never ask GitHub, and they neither build nor start the app.

Deploy over an existing install with `rm -rf` first: a plain `cp -R` will not replace the old
bundle:

```bash
pkill -x "Imperator DockFolders"; rm -rf "/Applications/Imperator DockFolders.app"; cp -R ~/Library/Developer/Xcode/DerivedData/DockFolders-*/Build/Products/Release/"Imperator DockFolders.app" /Applications/
```

## Layout

```
DockFolders/DockFolders/
  DockFoldersApp.swift      app delegate, Darwin listener, popup entry
  AppIdentity.swift         the app's name and GitHub repo, for the shared files that need them
  Models/
    DockFolder.swift        one folder: apps, grid config, whether it is in the Dock
    AppEntry.swift          one app: resolved URL, display name, cached icon
  Services/
    FolderStore.swift       disk is the source of truth; every mutation writes through
    DockController.swift    reads/writes com.apple.dock persistent-apps
    DockClickListener.swift hears the clicks on the folders in the Dock
    LauncherGenerator.swift generates the launcher .app bundles
    IconGenerator.swift     draws the folder icons, in the ten sizes of an icon file
    AppDiscovery.swift      the apps the picker lists, and every app's icon
    AppScan.swift           searches the application directories and external drives (shared)
    VolumeScanSettings.swift which external drives are searched (shared)
    AppPresence.swift       which apps of the open folder are missing from disk (shared)
    GridPaging.swift        page sizes, slots and swipe rules of the grid (shared)
    Array+Merging.swift     adds chosen apps to the picker's list (shared)
    UpdateChecker.swift     daily check for a newer release on GitHub (shared)
    LaunchAtLogin.swift     the login item behind Open at Login (shared)
    DockIconLocator.swift   Accessibility lookup of the Dock tiles
    PopupPlacement.swift    where the popup opens, and when it closes by itself
    SystemAccess.swift      the Dock's list, the tools that change it, and where the folders live
    AppColors.swift         brand tokens
  Views/
    FolderPopupPanel.swift  the Dock popup: NSPanel subclass, arrow shape, paged app grid
    ContentView.swift       main window shell, sidebar split, Options
    FolderListView.swift    sidebar list of folders, drag to reorder
    FolderDetailView.swift  folder editor: header, inline rename, grid settings
    AppGridCarousel.swift   the app grid: pages, arranging, typed names (shared)
    AppPickerView.swift     picker for adding installed apps
    SettingsView.swift      Settings window
    PillIconButton.swift    shared pill icon button (BrandBook)
    PressedButtonStyle.swift how a button looks while it is pressed (shared)
    ResetIcon.swift         the icon of the reset buttons (shared)
    ViewExtensions.swift    shared view helpers (BrandBook)
    ClickAwayEndsEditing.swift a click outside a name field saves the name (shared)
    PageDots.swift          the dots under a grid of several pages (shared)
    LabelledPicker.swift    a menu of numbers with its name: Per row, Per page (shared)
    GridPreview.swift       the small picture of a page beside those menus (shared)
    BrandSwitch.swift       the switch in the family's size and colour (shared)
    SearchField.swift       the search field in the app picker (shared)
    SidebarActionLabel.swift icon and title of Add DockFolder and Options (shared)
    ReorderDifference+Apply.swift applies a drag to reorder to a list (shared)
    DragGrip.swift          the drag-to-reorder grip on sidebar rows (shared)
    DropLanding.swift       a dropped item glides into its slot (BrandBook 7.18, shared)
  Resources/                AppIcon.icns, asset catalog
DockFolders/DockFoldersTests/
  DockTests.swift           tests of the Dock work, the launchers and what a folder holds
  DockClickTests.swift      tests of what counts as a click on a folder in the Dock
  PopupPlacementTests.swift tests of where the popup opens and when it closes by itself
  Support.swift             the Dock and folder directory the tests use
  *Tests.swift              tests of the shared files (shared)
  MemoryDefaults.swift      settings kept in memory for those tests (shared)
MouseLocation/main.swift    the launcher helper source
```

A file marked "shared" is the same in
[Imperator MenuBarFolders](https://github.com/goranimperator/imperator-menubarfolders): change it in
one and copy it to the other.

State on disk:

```
~/Library/Application Support/DockFolders/
  FolderName/
    .gridconfig      {"columns": 3, "itemsPerPage": 9}
    .apporder        ["App1.app", "App2.app"]
    .labels          {"Slack.app": "Custom label"}
    Safari.app       symlink -> /Applications/Safari.app
  .folderorder       ["Dev", "Games"], the sidebar order
  .launchers/
    FolderName.app/  generated launcher bundle, for a folder in the Dock
```

## Release

Cut with `make release VERSION=x.y.z`. It refuses a dirty tree, builds and signs the zip, writes
`MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` into the project, commits, tags, pushes, and
publishes the GitHub release with `RELEASE_NOTES.md` as the body. If the build fails, the project is
unchanged.

```bash
make dist VERSION=x.y.z
make verify VERSION=x.y.z
make release VERSION=x.y.z
```

`dist` is safe: it touches nothing in git and nothing on the remote, so use it to build a test
zip. `verify` unpacks the zip and checks the app inside it, which is the one people download.
`release` is the irreversible one.

## Known limits

- Not notarized and signed with a self-signed certificate, so Gatekeeper blocks the first launch
  and the app can never ship on the Mac App Store.
- Apple silicon only. The build produces a host-arch binary; a universal build needs
  `ARCHS="arm64 x86_64"`.
- The Dock's icon cache occasionally needs a manual `killall Dock` to pick up a changed folder
  icon.
- Folders live at a fixed path, `~/Library/Application Support/DockFolders/`. It is not
  configurable.
- An app on a drive that is not connected stays in its DockFolder with a blank icon. The main
  window marks it as Missing until the drive is back.
- The drive scan reaches three folders below a drive's root. Anything deeper is added with
  **Choose Apps** in the picker.
- Dragging a folder past the rows you can see does not scroll the sidebar.
- With the Dock on the left or right side of the screen, a popup opens above the folder's icon and
  not beside it.
- Popup placement with more than one display is fixed in code but has only been tested with a
  single display.

## Third-party

None. SwiftUI and AppKit only, no package dependencies, no vendored code.

## License

MIT. See [LICENSE](LICENSE).
