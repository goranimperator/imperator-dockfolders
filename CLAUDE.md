# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Imperator DockFolders

macOS app (Swift/SwiftUI/AppKit) that creates custom app folder shortcuts in the Dock. Minimum macOS 27.3, no App Sandbox.

This app is part of the Imperator family. Visual + structural rules live in the **Imperator Apps BrandBook** at `https://github.com/goranimperator/imperator-apps-brandbook`: pull and read it before doing any UI work. DockFolders is already aligned: forced dark mode, brand-only red accent (`#A01818` via `AppColors.brand`, never bare `Color.accentColor`), and the standard `AppColors` / `PillIconButton` / `ViewExtensions` boilerplate is in place (`AppColors` with only the tokens this app uses, as BrandBook 2.6 allows).

## Build, deploy, run

```bash
# Build (Release)
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project DockFolders/DockFolders.xcodeproj \
  -scheme DockFolders -configuration Release build

# Deploy + restart. Always rm -rf first: plain `cp -R` will not overwrite
# the existing bundle, so the old binary lingers in /Applications.
pkill -x "Imperator DockFolders" 2>/dev/null; sleep 1
rm -rf "/Applications/Imperator DockFolders.app"
cp -R ~/Library/Developer/Xcode/DerivedData/DockFolders-*/Build/Products/Release/"Imperator DockFolders.app" "/Applications/Imperator DockFolders.app"
open "/Applications/Imperator DockFolders.app"
```

`PRODUCT_NAME`, `CFBundleDisplayName`, the window title, and the runtime process name (set via `ProcessInfo.processInfo.processName = ...` in `applicationWillFinishLaunching`, brandbook 15.2) are all `Imperator DockFolders`. The launcher helper checks for the app by bundle identifier: if you ever rename the product or bundle id, also patch `MouseLocation/main.swift`.

### Signing

The Build mousepos Helper phase signs the helper, and Xcode signs the app around it, last and without
`--deep`. Both use "Imperator Dev". `make dist` signs all of it once more, since it writes the version
into Info.plist. A Release build has two things more (2026-12-22), and `make verify` stops without them:

- **The hardened runtime** (`ENABLE_HARDENED_RUNTIME`, and `--options runtime` where `codesign` is
  called by hand). Without it any program of the same user could start the app with a library of its
  own inside, and the app has Accessibility.
- **No `com.apple.security.get-task-allow`** (`CODE_SIGN_INJECT_BASE_ENTITLEMENTS = NO`). Xcode puts it
  in Release builds too, and with it any program could take over the running app.

Both were tried on test programs. Debug has neither: Xcode's debugger needs the entitlement, and under
the hardened runtime a self-signed app cannot load its own debug library. The helper is signed the
same way in both, so switching between them rebuilds no launcher. To look at a build:

```bash
codesign -dvv --entitlements - "/Applications/Imperator DockFolders.app" 2>&1 | grep -E "flags|get-task-allow"
```

Expect one line, with `flags=0x10000(runtime)` in it.

### Tests

`make test` runs the target `DockFoldersTests` (Swift Testing), which covers the Dock queue, the
launchers, what a folder holds, what counts as a click on a folder in the Dock, where the popup opens, when it closes by itself and the shared files that are not views (see Files shared with MenuBarFolders), all but
`LaunchAtLogin`, which would change the real login item. It has no host app and compiles the tested files itself, so `test` neither builds nor starts the app, whose
launch upkeep works on the real Dock.

The Dock's list, the command-line tools that change it, the application support directory, the
helper in the bundle and the mouse events of every app are reached through `SystemAccess`
(`Services/SystemAccess.swift`) and nowhere else in the model. That file is not in the test target. The
tests have their own `SystemAccess` in `Support.swift`, over a temporary directory and a Dock in memory,
and it refuses every listener, so no test can restart the Dock, write to the real folders or hear the
mouse. Keep it that way: no `Process`, `CFPreferences` or
real path in a tested file. The one exception is `AppScan.swift`: it names the folders apps live in
and only reads them, and its tests search a temporary directory. `AppDiscovery.swift` is in the target
for `identityPath(of:)`, `icon(forFile:)` and `FoundApp`: no test may call `installedApps()`, which
searches the real folders and drives. A new file that a tested file uses goes into both targets.
`UpdateChecker` makes one network call, `fetch`. Its tests make checkers of their own, with settings
in memory (`MemoryDefaults`) and an answer of their own in `fetch`, so none asks GitHub or leaves a
file behind. No test may use `UpdateChecker.shared`.
`FolderStore` does read and write `UserDefaults.standard`, for the default folder. Under the test
runner that is the runner's own domain and not the app's, so a test must not rely on it.

A green run says nothing about `SystemAccess.swift` and `LaunchAtLogin.swift`, the views, the popup or
the click path.
Those are checked by hand: build, deploy, restart, click around.

## Architecture

### File system is the source of truth

```
~/Library/Application Support/DockFolders/
  FolderName/
    .gridconfig        JSON {"columns": 3, "itemsPerPage": 9}; a page is whole rows (PageSizes)
    .apporder          JSON ["App1.app", "App2.app", ...]
    .labels            JSON {"Slack.app": "Custom label", ...}
    Safari.app         symlink -> /Applications/Safari.app
    Slack.app          symlink -> /Applications/Slack.app
  .folderorder         JSON ["Dev", "Games", ...], the sidebar order, by name: renameFolder writes the new name into the old one's place
  .launchers/
    FolderName.app/    generated launcher bundle (custom .icns + compiled helper binary)
```

`FolderStore.reload()` rebuilds the in-memory `DockFolder` list from disk; every mutation writes through and reloads. Typed names are the exception: `.labels` is no part of `DockFolder`, so a new one reloads nothing, and a view that shows or counts them reads `labelsRevision` to be told. `DockFoldersPath` enum lives inside `FolderStore.swift` and is the only place that knows about file paths or JSON shape; the directory above it all comes from `SystemAccess`.

Every file is written whole or not at all (`DockFoldersPath.save`, `.atomic`). A plain write emptied
the file first, so on a full disk 100 typed names were gone (tried on a small disk image,
2026-12-22). `save` refuses a file it may not write: `.atomic` alone would replace it, and a `.labels`
that cannot be read would come back with one name in it. A change to these files goes through
`FolderStore.attempt`, which puts one that fails in `failure`. Rename and delete throw, and the views
put the error there too. `ContentView` has the alert for it. New DockFolder and Add Apps show their
errors in their own sheets, and a typed name that cannot be taken away with its app is left without a
word. A change that could not be saved draws no icon and asks for no Dock restart, and the window goes
on showing what is saved. After a rename or Add Apps where only the order could not be saved, the rest
of the change stands. A failed write to the Dock's own list still says nothing.

`DockFoldersPath.apps(in:)` is the one order of a folder's apps, for the list, the popup and the Dock
icon: `.apporder` first, then the rest as the disk lists them, or by name when the folder was never
arranged. It leaves out an alias that leads nowhere and a second link to the same app. A symlink to an
app that is gone stays, and shows as Missing. Until 2026-12-22
the icon had a rule of its own, so a folder never arranged could show other apps on its Dock icon than
on its first page. An icon drawn before that stays until the folder changes or Refresh all: a redraw at
launch would restart the Dock. In an arranged folder `addApps` writes the order anew, what is shown and
then the new ones in the order given (the picker gives them by name), so an app that was removed and
is added back goes last.

An app has the name the Finder shows (`AppScan.appName(at:)`), in every list and in the order of a folder
never arranged. It is asked for by the app's real path, since a symlink has a name of its own. Until
2026-12-23 it was the file's name: FindMy for Find My. `AppEntry` reads it when it is first asked for and
keeps it until the app is updated: a name costs 0.1 to 0.2 ms, and reading them all again at each reload
made one more than twice as slow (3.6 to 9 ms for 63 apps). The picker's names are read with the scan
(`FoundApp`), off the main actor, and an icon when its row comes on screen (`AppIcon`). Until 2026-12-23
it read all of them first: with 153 apps the main thread was busy for 47 to 68 ms before the list showed,
now 14 to 25. Typed names and `.apporder` still go by file name.

`DockFolder.id` is the folder's path and changes with its name. `diskID`, its number on disk, does not:
the grid in the window goes by that one (`.id(folder.diskID)`), so a new folder name keeps the page and a
name field that is open.

Folder and file URLs are built with `appending(path:directoryHint: .checkFileSystem)` and
`URL(filePath:directoryHint: .checkFileSystem)`: a URL to a directory that exists on disk ends with
a slash, as `appendingPathComponent` and `URL(fileURLWithPath:)` gave it. Paths are read with
`URL.fileSystemPath` (in `FolderStore.swift`): `path(percentEncoded: false)` without that slash, as
the deprecated `path` gave it. Folder ids, the Dock entry string, the Dock URL variants and every
path compare depend on these exact strings. `.inferFromPath` or a bare `path(percentEncoded:)`
changes them.

### Files shared with MenuBarFolders

These files are the same in `imperator-menu-bar-folders`, and all but `DropLanding.swift` say so in
their first line. Change one and copy it to the other repo unchanged, with its tests:

- `Services/`: `GridPaging`, `VolumeScanSettings`, `Array+Merging`, `AppScan`, `AppPresence`,
  `UpdateChecker`, `LaunchAtLogin`
- `Views/`: `AppGridCarousel`, `DropLanding`, `PageDots`, `ClickAwayEndsEditing`,
  `ReorderDifference+Apply`, `ResetIcon`, `PressedButtonStyle`, `BrandSwitch`, `LabelledPicker`,
  `GridPreview`, `SearchField`, `SidebarActionLabel`, `DragGrip`
- `DockFoldersTests/`: `GridPagingTests`, `VolumeScanSettingsTests`, `MergingTests`, `AppScanTests`,
  `AppPresenceTests`, `ReorderTests`, `UpdateCheckerTests`, `MemoryDefaults`

What differs between the apps is passed in: the grid takes the typed names as `customNames` and what
an app is removed from as `removeFrom`, and `merging(_:identity:by:)` takes what makes two rows the
same app (a path here, a bundle id there). So no file here names a folder type or a store. `AppIdentity.swift`
is each app's own: its name and its GitHub repo, which the update check and the login item's log line read.
The grid relies on each app's own `AppEntry` for `id`, `name`, `path` and `icon`, and the views on
`AppColors` (`error`, `brand`, `tileFill`).

`LabelledPicker` sends every choice on, also the value it already shows. The Per row and Per page
setters skip that one (see Icon generation).

### Launcher → app IPC

When the user clicks a dock folder icon, LaunchServices runs the launcher .app's
`Contents/MacOS/launch`: a copy of the compiled helper (`MouseLocation/main.swift`), NOT a shell
script. One binary does the whole chain in-process (the old bash + mousepos + pgrep + notifyutil
chain spawned four processes per click and roughly doubled click-to-popup):

1. Derives the folder name from its own bundle path (`.../<Name>.app/Contents/MacOS/launch`),
   so the identical binary is copied verbatim into every launcher bundle.
2. Captures the mouse position via `CGEvent` and writes `folder name + x + y` to
   `dockfolders_open` in the user's own temporary directory. Until 2026-12-22 the file was in `/tmp`,
   where another user's file could be in the way, and where a second user's app could read the click
   too, since Darwin notifications reach every user on the Mac (not tried with two users).
3. App already running (`NSRunningApplication` check): posts Darwin notification
   `com.dockfolders.open` via `CFNotificationCenterPostNotification`; `AppDelegate` listens via
   `CFNotificationCenterGetDarwinNotifyCenter()` and opens the popup.
4. App not running: launches it via `NSWorkspace.openApplication` with `--background`: **no
   notification**. The app consumes the handoff file itself at launch
   (`consumePendingHandoff()`, freshness-guarded to 10s). Darwin notifications are not queued, so
   a notification posted while the app was still in dyld was silently lost and the first Dock
   click after login produced no popup; the launch-time file check is what makes the cold path
   deterministic. Do not reintroduce a notify-after-start into the helper.

The name in the file is only trusted as the name of a folder of the app's own: `loadFolder(named:)`
refuses what `FolderNameError` refuses, a leading dot or a slash.

If the bundle identifier `com.dockfolders.app` ever changes, update `MouseLocation/main.swift`. Any
change to that file's code changes the helper's CDHash: every launcher is rebuilt at the next launch,
and the Dock restarts once, on every user's Mac. So change it only for a reason, and all at once.

The helper is compiled by the **Build mousepos Helper** build phase from `MouseLocation/main.swift` into
`Contents/MacOS/mousepos`; `LauncherGenerator.generateLauncher()` copies it into each launcher bundle as
`launch`. The phase runs when that file or any build setting has changed (`ARCHS`, the deployment target
and Xcode's own version are among them), and when the helper in the bundle is gone or signed anew, as
`make dist` does. In every other build the helper stays as it is, and the app's signature is valid
(thirteen builds in a row, 2026-12-23). Until then it ran in every build. Versions before 2026-12-21 also
mirrored it to `.launchers/mousepos` for launcher scripts older than 1.0.1; the launch upkeep rebuilds
every such script (it is not signed code), so the mirror went and the upkeep deletes the old copy. The
upkeep also deletes the launcher of a folder with no tile in the Dock, unless the Dock's list reads empty.

Folders whose names differ only in case, spaces, dots and hyphens ("Dev 1", "dev-1") share a launcher
bundle id. Leave it so: each launcher starts itself, also while another still runs (tried with three
stand-ins, 2026-12-23), and the Dock keeps the id with the tile, so a new one is a risk to Docks that work.

Launcher bundle lifecycle rules (each guards against a real, observed white-Dock-tile bug):
- Bundles are built in a **unique staging dir** and atomically swapped into place: the Dock
  re-harvests tile icons when a bundle changes on disk, and a harvest that catches a half-written
  bundle is cached as "no icon" (white generic tile). The staging name is new for every build, so
  files left by one that never finished cannot end up in the next. Two builds never overlap: they
  all run in the Dock work queue, the launch upkeep (`DockController.maintainLaunchers()`) too since
  2026-12-21.
- The staged bundle is **validated** (launch + Info.plist + AppIcon.icns) before the swap: it
  already carries the current helper, so a partial build reaching the live path would be skipped as
  "current" forever.
- The launcher's `AppIcon.icns` is drawn once at 1024 and scaled into all ten slots (16 to 512 at 1x
  and 2x), written by ImageIO (`com.apple.icns`), so every slot is sRGB. Goran chose sRGB over the
  Display P3 the old screen-following drawing gave (2026-12-20; the difference is 0.13/255 on
  average, at most 37 on vivid colours).
- Every folder in the Dock has a launcher with the current helper. The launch upkeep
  (`LauncherGenerator.maintainLaunchers(for:)`) builds **only** one that is gone or whose helper's
  code differs, compared by CDHash (`codeDirectoryHash(of:)`, the Security framework's
  `kSecCodeInfoUnique`). Refresh all and a change to the folder build one that is gone too; until
  2026-12-22 nothing did, and its tile stayed a question mark.
- A launcher build restarts the Dock only when the launcher was swapped into place, which is what
  `generateLauncher` answers. A build that failed used to count as well, and restarted the Dock at
  every launch (fixed 2026-12-22).
- Never compare a hash of the whole file: the signature carries its signing time, so every build
  differed, every new version rebuilt every launcher at its first launch and restarted the Dock, and
  a Dock restart brings every minimized window back onto the screen (fixed 2026-12-20). Do not bring
  back regenerate-everything-at-every-launch.

Do not move the helper compile back to runtime:
`/usr/bin/swiftc` is an xcode-select shim, so on a Mac without developer tools it pops the
"Install Command Line Developer Tools" dialog at the user
(`xcode-select: note: No developer tools were found, requesting install.`).

### Dock integration

`DockController.swift` writes launcher .app bundles into `com.apple.dock`'s `persistent-apps` (not `persistent-others`) so they appear among regular apps.

**A Dock tile is tied to a folder by the file it stands for, never by its title.** A folder named after an app in the same Dock ("Safari") has that app's title too; matching titles anchored the folder's popup over Safari and let a click on Safari open the folder. `LauncherGenerator.folderName(forDockURL:)` is the one mapping: a tile is a folder's if its URL is `.launchers/<name>.app` (or, for entries from the first release, the folder directory itself). `DockIconLocator` reads the tile's `AXURL` and `DockController` parses the stored `_CFURLString`, both through that function, string work only, since the click path calls it for every tile. `addToDock` writes a real file URL (`absoluteString`, so `#`, `?`, `%` are encoded); escaping only spaces broke names like "Dev #1". What `defaults` gets is XML that `PropertyListSerialization` wrote (`writeToDock`), never by hand: a raw `&` made it invalid, and nothing was added. The list is read through `CFPreferences`, after `CFPreferencesAppSynchronize`, because the Dock and `defaults` write it from other processes. An entry from before the address was encoded is matched by its raw string (`oldURLStrings(for:)`), since a `#` in it cuts the parsed path short.

All Dock work runs as one queue in `DockController`: jobs in order, and one `killall Dock` when the queue empties. Three things keep the queue from leaving the Dock wrong (2026-12-21): a removed folder's launcher is deleted just before that restart, not when its job runs, so its tile never points at nothing while it waits; Refresh all (`regenerateAllIcons`, seconds with many folders) runs a restart still due before it starts; and the app quits only once the queue is empty (`applicationShouldTerminate` answers `.terminateLater`, ten seconds at most). A rename is one job (`moveInDock`), so a quit cannot fall between its removal and its add. On a disk that ignores case, a folder renamed in case only has one launcher file under both names: `addTile` gives the old one the new name instead of leaving it to the restart, which deleted it and left the tile dead (fixed 2026-12-22). `addToDock` writes no entry unless the folder and its launcher both exist, and a `defaults` write that fails restarts nothing: an entry for a launcher that was never built shows as a question mark. **Every Dock restart brings every minimized window back onto the screen**; Goran accepts that for speed (2026-12-20). Tried and taken out: Add to Dock through `CoreDockAddFileToDock` (private, HIServices), which in his test was slower and still ended in a restart. Weighed and not built: removing through the tile's own menu (`AXShowMenu`), which shows the menu on screen. Nothing here may move the pointer or post mouse events (Goran, 2026-12-20).

### Popup panel

`FolderPopupPanel.swift` is a custom `NSPanel` subclass (`PopupPanel`, `.borderless | .nonactivatingPanel`). The custom `PopupShape` draws the body at 16pt with a continuous curve (BrandBook 6.3/13: the macOS 27 window corner radius, one value for every window; passed as 16 and not 16.75, because the popup is clipped by exact paths and 16.75 is for an `NSVisualEffectView` layer corner) plus an arrow 5pt tall and 12pt wide where it leaves the body. The panel is positioned over the Dock icon that `DockIconLocator` finds (Accessibility API), with the mouse position as fallback; the arrow itself is always drawn at the panel's centre, so a panel clamped against a screen edge can point beside its tile.

The background is Liquid Glass, and the rules for it are BrandBook section 24, not repeated here: the two private selectors on the panel (24.2, `PopupPanel` overrides them), Glass / Frost / Dark frost and the `NSGlassTintAmount` mapping (24.3), the glass tint and shadow covering the whole window rectangle and the `CAShapeLayer` fix (24.4), the panel level (24.5, `PopupPanel.level`), and how to capture the window and read the corner alpha (24.6). What is specific to this app:

- The choice is **Settings → Folder panel → Background** (`popupBackground`, `PopupBackground`). The default is `darkFrost`: the popup floats over whatever is behind the Dock, and names under icons must stay readable over any wallpaper or window. Glass is the exception that lets that content show.
- The outline mask is set in `FolderPopupController.show()` on the `NSHostingView`, from `PopupShape` at the panel's measured size with the arrow at the panel's centre, and `hasShadow` is off in both places a panel is made.
- The dark fill is drawn by SwiftUI inside `PopupShape` under the glass; only Glass uses a glass `.tint`. Frost and Dark frost use `.regular`, not `.clear`, because `.clear` let the Dock's own label for the clicked tile show through the panel.
- This glass background replaces the `.hudWindow` `NSVisualEffectView` that BrandBook 6.3 once showed (gone from the book since 2026-12-21). The app is macOS 27.3+ only, so there is no fallback to it.

If a macOS update changes how the glass looks, 24.2 says what to check.

- Place: `PopupPlacement.origin(of:over:pointer:on:)`, tested. The tip of the arrow meets what one sees of the icon, at every icon size: a point and a tenth of the tile's short side under the top of the tile. An icon has 100 of 1024 parts of air on each side, and the Dock's tile is 2 points wider and 14 higher than its icon, with its lower edge in the same place when the Dock magnifies (read from the Dock 2026-12-23, icons of 32 points, 48 magnified). Until then the tip was 25 points over the tile's middle. For an icon of 48 points that is the same place, tuned there by eye, and for one of 128 it was 31 points into the icon. Accessibility does not say where in its tile the icon is: that it is 2 points under the top is worked out from the frames of the tile and the Dock, and no tile of a Dock on the side was read. `updatePanelPosition` follows the tile sideways only, since the tile shrinks when the pointer leaves it for the popup.
- Dismissal: outside mouse-downs fed from `DockClickListener` (see Popup latency) + local Escape-key monitor. The README promises that the app never sees what is typed in other apps: no global key monitor (there was one until 2026-12-22) and no key events in a tap. `panel.makeKey()` in `show()` is what brings Escape to the local one, so it must stay. The panel has the keyboard also while another app is in front: a probe panel made the same way kept it while a stand-in launcher started and ended beside it (five of five runs, 2026-12-22, with no key pressed). The 200ms pointer check (`checkMouseDismiss`) skips while the mouse button is down, and asks `PointerLeaving` (`PopupPlacement.swift`), one for each popup that opens. It closes the popup when the pointer is neither in it nor below it, where the Dock is. While `waitsForPointer` is set the popup stays until the pointer has been in it. A click-and-drag swipe sets it, so one released past the panel's side does not close the popup mid page turn. So does a popup that opens with the pointer somewhere else: VoiceOver and the keyboard press a Dock tile without the pointer, and until 2026-12-23 the popup was gone again within 0.2 s. Where the pointer was at the press comes from the launcher's file. `dismiss()` drops the content view, the folder's icons and its pager with it, while the panel waits hidden; `show()` builds a fresh hosting view each time. The fast path only counts a mouse-up as a Dock click (`DockPress.isClick`) if the button went down within 12pt of it, less than 0.4s before, with Control not held: Control-click and a long press open the Dock's own menu and run no launcher, so the popup stays shut. Option-click runs the launcher and stays fast. A Command-click on a folder's tile, which the Dock would answer by showing the launcher in `.launchers` in the Finder, is taken from the Dock (down, drags and up) and opens the popup on release, as a plain click does (Goran, 2026-12-21). Every other event passes untouched. A press from before the popup opened does not close it (`shownAt`): nothing waits for the listener, so a busy app can hear a click after the launcher's notice of the same click. The Dock menu's own "Show in Finder" still shows the launcher; that menu is the Dock's.
- An app that does not open: the popup closes and an alert says so, with the path (`tellNotOpened`). Whether the app is there is asked first, or macOS could put up an alert of its own. The alert runs from `RunLoop.main.perform` and not from a `Task`: inside one it would hold up every other task until it is closed. While an alert or a file dialog is up, `openFolderPopup` opens nothing and brings the app forward, because a modal window takes every click and its run loop mode stops the popup's timer.
- Paging: trackpad swipe, mouse wheel, page dots, and click-and-drag (ported from MenuBarFolders). An app cell is not a tap gesture: one `DragGesture(minimumDistance: 0)` decides, so a press that never travels launches the app and a swipe that started on an icon never does.
- Cell width comes from `PopupIconSize` (Settings → Folder panel → Icon sizes, `popupIconSize`: xs 40/60, s 52/72 the default, m 64/88 (the size before sizes existed), l 76/104, xl 88/120 as icon/cell pt, label font 9/10/11/12/13, header font 16/18/20/20/20; `headerGap` under the folder name is measured per size, 3/2/0/-1/-2pt, so the name sits as far from the first row of icon art as from the top edge of the panel, because the art has its own margin inside its frame that grows with the icon; the Settings control is own buttons, not a radio-group `Picker`, which overwrote the stored value when the window opened) and is uniform across the grid so layout stays aligned even when the "Cut app names" setting truncates names: that toggle only changes line count, never cell size. Empty placeholder cells and `pageWidth` use the same width.
- Custom app labels always render in full (2 lines) regardless of cut mode.

### Swipe / scroll handling

Trackpad swipe navigates one page per gesture. Two implementations because event delivery differs:

- **In the popup**: `PopupPanel.scrollWheel(with:)` override. Global monitors don't fire inside non-activating panels.
- **In the main app**: `ScrollWheelOverlay` inside `AppGridCarousel`, an `NSViewRepresentable` whose `NSView` installs a local `.scrollWheel` monitor and only checks whether the pointer is over its own bounds. It used to override `scrollWheel(with:)` from behind the grid, which only ever saw scrolls in the gaps between icons: over an icon SwiftUI's own view takes the event and an unused scroll goes up the superview chain, never sideways. The view returns nil from `hitTest`, so it never takes a click.

Both feed `PageSwipeAccumulator` (in `GridPaging.swift`): one page per gesture. A trackpad needs a horizontal swipe and ignores momentum; a plain mouse wheel has no phases and usually no horizontal axis, so each wheel event counts as at least one detent, one detent turns a page, and a 0.25s pause ends its gesture. Routing is by gesture phase only: precise deltas without a phase (Mos, remote desktops) are treated as a wheel. Before it, a mouse wheel could never turn a page.

A click-and-drag swipe in the main window is measured in the page on screen (`pageSpace`), not in the
strip of pages it moves: measured in the strip, the pages followed the pointer at about half its
distance when the drag began between two icons (fixed 2026-12-22). How far it has pulled sits in
`PagePull`, which only `StripOffset` reads. As state of the grid, every step of a drag built every
app's cell again. The press and the swipe under way sit in a class too (`Hand`): as state, each step
built every cell again when `isArranging` came from `Binding(get:set:)` or an `@Bindable` model, though
not when it came from `@State` (measured 2026-12-22).

### Icon generation

`IconGenerator.generateIcon(for:)` renders a 1024×1024 sRGB folder icon: the whole canvas filled dark (30/255 grey; macOS applies its own squircle mask to an app icon) and the grid of app icons inside. There is no light variant: the app is always dark (BrandBook 14.1), so the drawing runs under `darkAqua` (`drawDark(into:)`, which the popup's icons use too). It runs off the main thread, and Apple documents no drawing appearance there. Whether an app icon's dark variant drew without it was not measured (2026-12-21). Writes the same icon both to the folder directory and the launcher .app bundle, each in the ten sizes of `tenSizes(of:)`. Until 2026-12-23 the folder got the 1024 picture alone. `setIcon` then made the other sizes itself, in 193 ms against 65, and IconServices wrote ten faults to the system's log each time, now and then with a diagnostic report. How the icon looks did not change. `regenerateAllIcons()` reruns for every folder and restarts the Dock when a folder in the Dock got a new launcher icon, since the Dock shows the old one until then. A folder rearranged in the editor is drawn again when arranging ends, when the editor moves on, and before a quit (`FolderStore.settleDockIcons()`). The main window opens where it was left (`setFrameUsingName`), centred only the first time. Apps picked with Choose Apps while the picker still scans stay in its list.

`FolderStore` asks `DockController.refreshIcon(forFolderAt:)` after a change to a folder in the Dock (`saveGridConfig`, `reorderApps`, `addApps`/`removeApp`). The Per row and Per page menus also send the value they already show, so their setters skip it: until 2026-12-22 that restarted the Dock for nothing, and could change the page size. `renameFolder` moves the folder on disk first, then takes its tile out of the Dock and puts one back under the new name, in one job. Whether the folder is in the Dock is read from the Dock then, not from the `DockFolder` value passed in, which can be from before the last reload. The new tile goes where the old one was in the Dock, not at the end. `deleteFolder` also deletes first and clears the default folder and the tile only once that worked. A name that starts with a dot or holds a slash is refused (`FolderNameError`): the dot hides the folder from the list, the slash moves it into another folder or out of the app's. Removing an app also removes its typed name from `.labels`, or the app added back later got it again. Icons are cached per app with the date of its `Contents/Info.plist` (`AppEntry.iconStamp`), so an app that updates its icon is drawn again, in the main window and in the popup. In the window that rests on `AppEntry ==` comparing the icon image as well: with the id alone the reloaded list was equal and no view was told (fixed 2026-12-22). The Dock work queue draws the icon off the main thread and restarts the Dock once, when the queue empties (see the Dock integration notes).

`addApps` links everything picked, then asks for one icon and reloads once; with a reload per app, 20 apps took 80 ms and not 7 (measured 2026-12-22). A link has its app's file name, so a folder holds one app per file name. A link whose app is gone, as after a move, gives way to the app picked, which takes over its place in `.apporder` and its typed name. An app on a drive that is not connected counts as gone too. A file name that another app has, and what the disk refuses, come back as `AppNotAdded`, and the picker shows them in one alert before it closes; until 2026-12-22 it closed without a word. The alert's text (`alertMessage`) must stay short for any number of apps: an alert does not scroll, and one paragraph per app put OK below the screen.

### macOS Sequoia / Cryptex symlinks

System apps like Safari, Mail, and Maps live behind Cryptex symlinks on macOS 15+. URL-based `FileManager.contentsOfDirectory(at:includingPropertiesForKeys:)` silently skips these. `AppScan.swift` uses the string-based `contentsOfDirectory(atPath:)` API instead, and every app icon is read by `AppDiscovery.icon(forFile:)`, which resolves the symlinks first: macOS puts an alias badge on a symlink's icon, and an app behind a Cryptex can get the wrong artwork for the dark appearance. The picker's "Added" mark and its open-panel duplicate check compare `AppDiscovery.identityPath(of:)` on both sides: the scan lists `/Applications/Safari.app`, a folder's link resolves to `/System/Cryptexes/App/...` and the open panel can return the `/System/Volumes/Preboot/...` path, and only a full symlink resolution brings all three to one string. Compared unresolved, Safari was never marked Added (fixed 2026-12-21). See BrandBook section 22.

### App discovery and external drives

`AppScan.apps(in:on:)` walks four fixed paths (`/Applications`, `/System/Applications`,
`~/Applications`, Xcode's bundled apps) with no depth limit, plus every external volume switched on,
capped at three levels below the volume root. The cap is what makes scanning a volume safe at
all: a drive is a whole filesystem, not a curated `/Applications`. Links are followed. Two paths with
the same real path are one app, listed under the path found first.

Volumes are filtered on resource keys (`AppScan.externalVolumes()`), and each exclusion earns its place: the root filesystem is
already covered by the fixed paths, a non-local volume would let `contentsOfDirectory` block for
as long as a network server takes to answer, and non-browsable or internal volumes are not what
"external drive" promises. `Backups.backupdb` is never descended into. `VolumeScanSettings`
holds the master switch, default on, and one choice per drive by volume UUID, so it survives
unplugging or renaming the drive. The switch by name from before 2026-12-21 still counts for a drive
with no choice of its own. Two drives with one name show their mount folder in Settings.

The scan (`AppDiscovery.installedApps()`) and the drive list in Settings (`ExternalDrive.mounted()`)
are `@concurrent`: a sleeping drive or a server that stopped answering holds them for as long as it
takes. The picker awaits the scan from its `.task`, so closing the sheet stops it; it used to run
synchronously in `.onAppear`, which froze the sheet. `Choose Apps` in the picker is an `NSOpenPanel` and is the
answer to anything the scan cannot reach, so do not raise the depth cap to chase a stray case.

### The app has no menu bar icon, and the MenuBarExtra scene must stay

`DockFoldersApp.body` declares a `MenuBarExtra` with `isInserted: .constant(false)`. It puts
nothing in the menu bar, and it is not dead code. The app's windows are built in `AppDelegate`
rather than by a scene, so with only a `Settings` scene SwiftUI gives the app no main menu at
all: no `Settings…` item, no Cmd-comma, and `NSApp.activate` stops bringing the app forward.
Deleting that scene as cleanup breaks all three.

### Arranging the grid (iPhone / Launchpad model)

`AppGridCarousel.swift` reorders with Apple's own drag to reorder
(BrandBook 7.18): `.reorderable()` on the icons and `.reorderContainer(for:)` on the grid. Holding
an app (380ms) or pressing **Arrange** starts arranging: icons wiggle, remove badges appear (only
then), and the hold goes straight on into the drag without letting go (`GridPressNSView`). The
dragged icon lifts, the others slide out of its way, SwiftUI hands over the move once on the drop,
and `DropLanding.swift` glides the icon into its slot. A drag held within 36pt of a side edge turns
the page after 550ms. Every page sits side by side in one `PagedGridLayout`, so a move to another
page is an ordinary move. Only an app's icon and its name count as a hit: a click elsewhere in a
cell ends arranging, and a drag there turns the page. **Done**, Escape or a click on empty grid
space ends it.

- The wiggle is a `TimelineView` (paused when not arranging), never `repeatForever`: a repeating
  animation leaks into every change in the same transaction and set the slide-into-slot wobbling.
- While arranging, reorders and removals pass `refreshDock: false`; the Dock icon is regenerated and
  the Dock restarted once, when arranging ends. Refreshing per drop ran `killall Dock`
  synchronously on the main thread: the window froze and the Dock flashed once per moved icon.

The sidebar folder list (`FolderListView`) reorders the same way: `.reorderable()` on the rows and
`.reorderContainer(for:)` on the stack, one write on drop. There is no auto-scroll while dragging
past the visible rows.

**Rename** is in the context menu of a row and of an app in the grid. The grid's menu is an `NSMenu`
that its own press listener opens (`GridPressNSView`), on a right-click and on a click with Control
held. SwiftUI's `.contextMenu` on an app (BrandBook 7.8) did not work there: the grid's tap and drag
gestures took every first right-click, and the menu came at the second (macOS 27.3, 2026-12-22). The
listener takes the click it opens the menu for, so it ends an open name field itself. AppKit calls the
listeners of a window in an order that changes from run to run, so `ClickAwayEndsEditing` may not hear
that click. Both menus call `comeForwardForTyping()` before the field opens: a right-click leaves another
app in front, and what is typed would go there.

### VoiceOver

A tap gesture is nothing VoiceOver can press, so what is not a `Button` says what it is and does
itself: a sidebar row, a row in the picker and an app in the popup are one element each, with a name,
`.isButton`, `.isSelected` where it applies, and an `.accessibilityAction`. The tools in a row name the
folder they act on. Icons beside a name and the drag grip are hidden, and so are the popup's pages that
are not on screen (`HiddenOffPage`). An app in the grid has Move Left, Move Right and Rename as named
actions, a row Move Up and Move Down. Rename runs a turn later (`Task`): inside VoiceOver's own call the
name field got no focus. All of it is read and pressed through the Accessibility API in a test window
(2026-12-23). Nobody has tried it with VoiceOver itself.

Rows have no hover state (BrandBook 7.5): every row shows its tools, the Dock toggle and the trash, in `.secondary`, no cursor changes, and nothing in a row changes under the pointer. The Dock toggle shows Apple's `dock.rectangle` while the folder is in the Dock and the house's slashed form of it (`DockGlyph`, drawn because SF Symbols has none, BrandBook 7.21) while it is not; a click adds or removes the folder, as the context menu and the detail header's button do. A drop in the grid stays on the page on screen (`keepOnPage`): a page's rows can hold more slots than the page does (4 per row, 9 per page is 12 slots), and the reorder works on one flat list, so a drop in an empty slot can read as before the next page's first app, and a drop from an earlier page before this page's first app is shifted back a page by the removal. Whether SwiftUI reports the first was not measured (2026-12-21); the second follows from the list.

### Multiple displays: never `NSScreen.main`

`NSScreen.main` is the screen with the key window, not the screen the Dock is on. Two rules:

- AX positions and `CGEvent` locations have their origin at the top left of the **primary**
  screen. `NSPoint(fromTopLeft:)` and `NSRect(fromTopLeft:)` (`DockClickListener.swift`) turn them over
  against `NSScreen.screens.first`, never `NSScreen.main`; do not write it by hand. With displays of
  different heights, the wrong flip put every Dock tile off by the difference, so the popup opened
  at the wrong height and the click tap missed tiles and fell back to the slow launcher path.
- The popup clamps and dismisses against the screen holding the clicked Dock icon
  (`FolderPopupController.currentScreen`), looked up from the icon position.

### Swift 6, main actor by default, Observation

`SWIFT_VERSION = 6.0`, `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` and
`SWIFT_APPROACHABLE_CONCURRENCY = YES`, the Xcode 27 template defaults: everything is
`@MainActor` unless it says otherwise, and the compiler rejects data races.

What runs off the main actor says so with `nonisolated`, and each one is there because a
`@concurrent` function calls it: `DockFoldersPath`, `GridConfig`, `LauncherGenerator` (launch-time
`maintainLaunchers(for:)`), `AppDiscovery`, `AppScan`, `ExternalDrive` and `VolumeScanSettings`
(picker scan, drive list), `IconGenerator` and the `rowCount` it uses (icon redraw), the two paths in
`SystemAccess`, plus the `Shape` types SwiftUI calls off the main actor. `ClickTaps` and the
rules it uses (`DockPress`, `TakenClick`, `DockEdge`) run on a thread of their own (see Popup latency).
Its tap callbacks are static properties for a reason: a closure written inside a main-actor function
belongs to the main actor, and traps on the thread that calls it. Anything that touches
`NSApp`, a window or a view stays on the main actor. No code uses `Task.detached`.

Main-thread callbacks enter the main actor without a hop. The `NSApplicationDelegate` methods are
main-actor, and the launch methods do their work before they return, so
`applicationWillFinishLaunching` (dark appearance, accent, process name) is done before
`applicationDidFinishLaunching` starts. Reopen still shows the main window in a `Task`, after
AppKit's own reopen handling, the order it has always had. The Darwin
notification callback (the Darwin center calls back on the main thread, measured for a post from
the main thread, another thread and another process) uses `MainActor.assumeIsolated`. So does the popup's 200ms pointer
check, a run-loop timer in the `.default` mode. Keep it one: it pauses while AppKit tracks an event
(an open menu, a live resize), and a `Task.sleep` loop would not. The hourly update tick is the one
that hops: a `Timer.scheduledTimer` that starts a `Task`, since nothing waits for it. The
wake listener is the typed `NSWorkspace.DidWakeMessage` observer; its token is stored, because an
observation ends when its token is released.

`FolderStore` is `@Observable`; views read it with `@Environment(FolderStore.self)`. No
`ObservableObject`, `@Published` or `@EnvironmentObject` remain.

### Update check

`UpdateChecker` (Services) is the app's only network traffic: once a day, a `GET` to GitHub's
`releases/latest` for this repo (`AppIdentity.repoSlug`), with the app's name and version as the
User-Agent. `URLSession` adds the user's preferred languages (`Accept-Language`, read 2026-12-22 from a
server on this Mac) and keeps the last answer in `~/Library/Caches/com.dockfolders.app`; the README
says both. An hourly timer checks whether a day has passed since the last
*successful* check, so a failure retries within the hour and a Mac that slept through the mark checks
soon after waking. The timer exists only while the check is on: the switch in Settings calls
`refreshSchedule()`.

Tags are compared numerically per component (`1.0.10` is newer than `1.0.9`), and a tag that does not
parse is never offered. A newer version sets `available`, which shows a row in the sidebar and a
Download button in Settings, and posts one notification per version (`notifiedUpdateVersion`). The
notification permission is requested only then, never at first launch, and a no counts for that version.
Links open only for `https://github.com`.

`available` is kept apart from `status` and is stored (`availableUpdate`). Only a successful check
changes it, so a failed check and a restart leave a known update on screen; until 2026-12-22 it was
part of `status`, and both took it away. Switching the check off clears it and the time of the last
check, so switching it on again asks at once.

The sidebar shows the update row only while a newer release is out; the switch, last result (`UpdateChecker.statusText`) and Check Now are in Settings only. No self-install: the
app is not notarized, so updating stays the manual README flow. The README's Network row and
Notifications section describe all of this; keep them true if the check changes.

Overwriting a release (delete + recreate the tag) briefly makes `releases/latest` point at the
previous one, or 404. The checker treats that as a failed check and retries.

## Inline editing pattern (double-click to rename)

Folder name in the sidebar, folder name in the detail header, and per-app label in the grid all use the same flow:

- `Text(...)` with `.onTapGesture(count: 2)` enters edit mode.
- A `TextField` is shown with `@FocusState`, focused from the field's own `.onAppear` (brandbook 19; no delayed dispatch), and committed by `.onSubmit` (Return) and when it loses focus (an `onChange` of the focus state). Escape (`.onExitCommand`) ends the edit and keeps the old name in all three, the folder name, a grid label and a sidebar row (brandbook 19; until 2026-12-21 the folder name saved on Escape and the other two ignored it).
- **Rename** in the context menu of a sidebar row or an app opens the same field (`startRename`).
- `.clickAwayEndsEditing()` on the field (`ClickAwayEndsEditing.swift`) takes the focus from it on a left or right click outside, which saves the name. Until 2026-12-22 the sidebar's field had no such rule and stayed open. The edit ends as the button goes down, so nothing may move then: a sidebar row keeps its height while its field is open, or the click misses the button it was on in a row below. It watches clicks while the field is on screen and tests them against the field's own editor (`window.firstResponder`), so a click inside the field keeps the edit.

Use that modifier rather than reinventing it: `.background { Color.clear.onTapGesture {...} }` looks like it should work but is blocked by child interactive content.

## Code signing certificate (one-time per Mac)

The app uses a self-signed cert "Imperator Dev", not ad-hoc, so macOS persists Accessibility (TCC) permissions across rebuilds and machine transfers. Create it once:

```bash
cat > /tmp/cert.conf <<'CONF'
[ req ]
default_bits = 2048
prompt = no
distinguished_name = dn
x509_extensions = v3_code
[ dn ]
CN = Imperator Dev
O = Imperator
[ v3_code ]
keyUsage = digitalSignature
extendedKeyUsage = codeSigning
basicConstraints = CA:false
CONF

openssl req -x509 -newkey rsa:2048 -keyout /tmp/cert-key.pem -out /tmp/cert.pem -days 3650 -nodes -config /tmp/cert.conf
openssl pkcs12 -export -out /tmp/cert.p12 -inkey /tmp/cert-key.pem -in /tmp/cert.pem -passout pass:temp123 -legacy
security import /tmp/cert.p12 -k ~/Library/Keychains/login.keychain-db -P temp123 -T /usr/bin/codesign
security add-trusted-cert -p codeSign -k ~/Library/Keychains/login.keychain-db /tmp/cert.pem
security find-identity -v -p codesigning   # should show "Imperator Dev"
```

To install on another Mac: import the `.p12`, unzip the built `.app` into `/Applications/`, `xattr -dr com.apple.quarantine` on the app (or Open Anyway in System Settings → Privacy & Security, since right-click Open no longer works), `open`, then grant Accessibility on first prompt.

## Conventions

- All UI text, documentation, and commit messages in English. Swedish is fine in conversation but never ends up in committed content.
- Never use bare `Color.accentColor`: always `AppColors.brand` (BrandBook 14.2). Same for inlined `Color(red: 0xa0/255, ...)`; route everything through the enum.
- Symlinks, not Finder aliases: created via `FileManager.createSymbolicLink`.
- `HSplitView`, not `NavigationSplitView`: needed for explicit toolbar control.
- Darwin notifications, not URL schemes: the launcher must work when the main app is not running.
- A settings key that two files use is a constant (`SettingsKey`, `DefaultFolder.key`, `storageKey` on a type): a misspelled string compiles.
- No new third-party libraries: SwiftUI + AppKit only.

## Known limitations

- Bundle identifier `com.dockfolders.app` is hard-coded in the launcher helper `MouseLocation/main.swift`.
- Dock icon cache occasionally needs a manual `killall Dock` / `lsregister` to refresh after a major change.
- App is arm64-only. `xcodebuild` builds for the host arch; a universal build needs `ARCHS="arm64 x86_64"` (the mousepos build phase already loops over `ARCHS`).

## Toolchain and SDK (macOS 27)

AppKit chooses a control's generation from the `sdk` field in `LC_BUILD_VERSION`, not from the
running macOS. An old stamp means old-looking controls forever. This is an Xcode project, so the
stamp follows the SDK Xcode builds against: Xcode 27.x gives `sdk 27.x` while `MACOSX_DEPLOYMENT_TARGET`
keeps `minos 27.3`. Verify after any toolchain change:

```bash
otool -l "build/dd/Build/Products/Release/Imperator DockFolders.app/Contents/MacOS/Imperator DockFolders" | awk '/LC_BUILD_VERSION/,/^$/' | grep -E "minos|sdk"
```

Expect `minos 27.3` and `sdk 27.3` with Xcode 27.3 (the installed app, 2026-12-21). An `sdk` below 27.3 means the build used an old toolchain.

Toggle rules that follow from this (BrandBook 7.2):
- `.toggleStyle(.switch)`, `.scaleEffect(0.55)`, `.tint(AppColors.brand)`, `.labelsHidden()`, and a real title in `Toggle(_:isOn:)` even though it is hidden: VoiceOver reads it.
- **No toggle ever gets a cursor modifier.** Switches keep the system arrow, the way System
  Settings behaves. This covers the toggle, its label and the HStack wrapping them.
- `scaleEffect` scales only the rendering; the switch still claims 54x24pt in layout. It is scaled
  from the side that faces its neighbour, `anchor: .trailing` at the end of a row, so the drawn
  capsule ends where the row ends; the row holding it is `.frame(height: 16)`. In the Options rows
  every trailing control sits in a shared `.frame(width: trailingControlWidth, alignment: .trailing)`,
  so the switch ends where the pills below it end.

## Release

`origin` is GitHub: `git@github.com:goranimperator/imperator-dockfolders.git`. Releases are cut
with the `imperator-release` skill: audit first, tag and publish last, never without Goran's
explicit word. Version lives in `MARKETING_VERSION` in `project.pbxproj`; `CURRENT_PROJECT_VERSION`
is the commit count INCLUDING the release commit: `git rev-list --count HEAD` plus one, since
that commit does not exist yet when the target stamps the number. `make release` does this, after the
build has worked, so a build that fails leaves the tree clean for the next try. `RELEASE_BUILD_NUMBER` in
the Makefile is the value, not `BUILD_NUMBER`.

**Every release includes a README pass, before anything is tagged.** Not optional, not a
nice-to-have: Goran has called this out explicitly. Walk the README section by section against
what actually changed and verify each claim against the code: install steps, requirements,
permissions (what is asked for AND the table of what is not), the Use bullets, build commands
and build phases, the layout tree, third-party. Do the same for this file. Then report what was
stale and what was corrected. A release whose README still describes the previous version ships
wrong instructions to everyone who downloads it.

## Popup latency (resolved 2026-08-15)

Click-to-popup on the dev Mac:

| Path | v1.0.0 | now |
|---|---|---|
| Warm, Accessibility granted (event-tap fast path) | ~150-170ms | **~12-19ms** |
| Warm, no Accessibility (launcher path) | ~150-170ms | **101-105ms** |
| Cold (first click after login) | 1242-1320ms, sometimes never | **375-386ms, deterministic** |

Fast path: a CGEvent tap (`DockClickListener`) sees the
mouse-up, `DockIconLocator.folderTile(at:matching:)` frame-matches it to a Dock tile (cached
dock-frame gate keeps non-Dock clicks to one rect test; on a miss near a screen's bottom or side
edge the frame is read again, at most once a second, since the Dock moves, grows and hides without
a restart), and the popup opens without waiting for
LaunchServices. The launcher still spawns and its Darwin notification arrives ~100ms later;
`isEcho(folderName:)` drops it (a visible popup of the same folder under 1s old) before any folder
lookup or Accessibility call. Popup dismissal for outside clicks is fed
mouse-downs by the same tap (NSEvent global monitors see neither own-app clicks nor synthetic
events); clicks inside the panel are filtered by frame in `handleMouseDown`. The toggle
guard in show() is a 0.35s window that is never consumed by the first echo: one physical click
can echo twice (tap + Darwin notification). A popup closed by the mouse-down of a click on its own
tile counts as closed from the release (`pressEnded()`), so a click held longer than 0.35s does not
reopen it.

The tap can keep an event (`.defaultTap`), which takes a Command-click from the Dock, so every app
waits for its answer. It answers on a thread of its own (`ClickTaps`), and what it heard reaches the
main thread afterwards, in order. Until 2026-12-22 it answered on the main thread: with the app busy
for a second, a click in any app took a second. The thread asks the main thread only for a press with
Command held near a screen edge (`DockEdge`), and lets it go on when the answer takes more than 0.3 s.
Drags have a tap of their own, on only while a press is taken. A lost release never costs another click
its own (`TakenClick`). A listen-only tap beside it was tried and taken out: macOS switches one on the
main thread off when the app has been busy for a second, and tells first at the next click, which is lost.

`startIfAllowed()` makes the taps when the app has Accessibility and does not listen already. It is
asked at launch, when the app comes forward and after each click that came through the launcher, since
macOS does not tell when the grant comes. A tap the system switches off is switched on again, and both
go when the grant is gone (tried with a stand-in for the grant, not with the real one).

To try them without the real Dock or anyone's clicks, make them with `CGEvent.tapCreateForPid` for the
program's own pid and send events with `postToPid`: that is how all of the above was measured.

NSEvent global monitors do NOT see CGEventPost-synthesized events: only a CGEvent tap does.
Anything driving the app synthetically (tests) must go through the tap path.

Launcher-path fixes, in order of impact:
1. **Darwin-notification race**: the old launcher script polled `pgrep` (which sees the process
   long before the Darwin listener is registered) and then posted a notification that was
   silently dropped. Fixed by `consumePendingHandoff()` at launch + the launcher never notifying
   on cold start.
2. **Single-binary launcher**: bash + mousepos + pgrep + notifyutil (four spawns per click,
   `notifyutil` alone ~100ms wall) replaced by one compiled helper doing everything in-process.
3. **Prewarm + AX dedup**: `FolderPopupController.prewarm()` runs one SwiftUI layout pass and
   parks a ready panel at launch (~30ms off the first click); the AX dock-icon lookup result is
   passed from `openFolderPopup` into `show()` instead of being queried twice.

Remaining floor is LaunchServices spawning the launcher bundle (~50ms) + helper (~35ms) + in-app
render (~15ms). Not reducible without abandoning the Dock-tile-is-an-app model.
