Choose what the Dock popup is made of.

- **Settings → Folder panel → Background** replaces the Dark tint switch with three choices: **Glass** (clear Liquid Glass that follows the Liquid Glass slider in System Settings, Appearance), **Frost** (frosted glass) and **Dark frost** (frosted glass over a dark fill, the default and what Dark tint on gave before).
- Icon sizes now default to **S**. M is the size the popup had before sizes existed, and is still there.
- In Settings, each section title now starts at the left edge of the section's rounded background instead of being indented.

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
