import SwiftUI
import UniformTypeIdentifiers

private struct PickerApp: Identifiable {
    /// `AppDiscovery.identityPath(of:)`: what "Added", the selection and the
    /// open panel's duplicate check compare.
    let id: String
    let url: URL
    let name: String
    let icon: NSImage

    init(url: URL) {
        self.url = url
        self.name = url.deletingPathExtension().lastPathComponent
        // BrandBook 22.2: resolve symlinks for Cryptex-mounted apps.
        self.id = AppDiscovery.identityPath(of: url)
        self.icon = NSWorkspace.shared.icon(forFile: id)
    }

    static func byName(_ a: PickerApp, _ b: PickerApp) -> Bool {
        a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
    }
}

struct AppPickerView: View {
    let folder: DockFolder
    @Environment(FolderStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    @State private var allApps: [PickerApp] = []
    @State private var selected: Set<PickerApp.ID> = []
    @State private var isScanning = true
    /// The apps the folder did not take, shown in an alert. The picker closes with it.
    @State private var notAdded: [AppNotAdded]?

    private var filteredApps: [PickerApp] {
        if searchText.isEmpty { return allApps }
        return allApps.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
    }

    /// The folder's apps by `AppDiscovery.identityPath(of:)`. Kept rather than
    /// computed per row: resolving a path reads the disk, and the rows render
    /// again on every keystroke in the search field.
    @State private var addedPaths: Set<String> = []

    private static func identities(of apps: [AppEntry]) -> Set<String> {
        Set(apps.map { AppDiscovery.identityPath(of: $0.url) })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Text("Add Apps")
                    .font(.headline)
                Spacer()
                Button("Done") { addSelectedAndClose() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected.isEmpty)
            }
            .padding()

            HStack(spacing: 8) {
                SearchField(prompt: "Search apps", text: $searchText)

                // The scan covers /Applications and, when it is switched on,
                // each external drive down to three levels. This reaches an app
                // anywhere else: deeper on a drive, on a network share, or on a
                // disk the user left out of the scan.
                Button("Choose Apps…") { chooseAppsFromDisk() }
                    .buttonStyle(.bordered)
            }
            .padding(.horizontal)
            .padding(.bottom, 8)

            Divider()

            if isScanning {
                VStack(spacing: 8) {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .scaleEffect(0.7)
                        .tint(.white)
                    Text("Looking for apps")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredApps.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "app.dashed")
                        .font(.system(size: 36))
                        .foregroundStyle(.tertiary)
                    Text(searchText.isEmpty ? "No apps found" : "No apps match “\(searchText)”")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Choose Apps…") { chooseAppsFromDisk() }
                        .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        let apps = filteredApps
                        ForEach(0..<apps.count, id: \.self) { index in
                            appRow(apps[index])
                            if index < apps.count - 1 {
                                Divider().padding(.leading, 52)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .frame(width: 420, height: 500)
        .task {
            addedPaths = Self.identities(of: folder.apps)
            // Walking every mounted drive can take a moment, and this used to
            // run on the main thread in onAppear, which froze the sheet while
            // it ran. The scan is `@concurrent`, at this task's priority
            // (user-initiated); the icons are read back on the main actor.
            let urls = await AppDiscovery.installedApps()
            // Closing the sheet stops the scan part way.
            guard !Task.isCancelled else { return }
            // Apps chosen with Choose Apps while the scan ran stay in the list.
            allApps = urls.map(PickerApp.init(url:)).merging(allApps, identity: \.id, by: PickerApp.byName)
            isScanning = false
        }
        .onChange(of: folder.apps) {
            addedPaths = Self.identities(of: folder.apps)
        }
        .alert(notAdded?.alertTitle ?? "", item: $notAdded) { _ in
            Button("OK") { }
        } message: { apps in
            Text(apps.alertMessage)
        }
        .onChange(of: notAdded == nil) { _, alertClosed in
            if alertClosed { dismiss() }
        }
    }

    @ViewBuilder
    private func appRow(_ app: PickerApp) -> some View {
        let alreadyAdded = addedPaths.contains(app.id)
        let isSelected = selected.contains(app.id)
        HStack(spacing: 12) {
            Image(nsImage: app.icon)
                .resizable()
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
            Text(app.name)
            Spacer()
            if alreadyAdded {
                Text("Added")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if isSelected {
                // A plain checkmark in the text colour, at the row's 13pt (7.5).
                Image(systemName: "checkmark")
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                    .accessibilityHidden(true)   // the row says it is selected
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture { toggle(app) }
        .opacity(alreadyAdded ? 0.5 : 1.0)
        // One element that says its name and whether it is picked. The tap is not something
        // VoiceOver can press.
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { toggle(app) }
        .disabled(alreadyAdded)
    }

    private func toggle(_ app: PickerApp) {
        if selected.remove(app.id) == nil { selected.insert(app.id) }
    }

    private func chooseAppsFromDisk() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.applicationBundle]
        panel.prompt = "Choose"
        panel.message = "Choose apps to add to this DockFolder."
        guard panel.runModal() == .OK else { return }

        // Chosen apps join the list selected rather than being added straight
        // away, so every app in this sheet is added by the same Done button.
        // An app the list already holds under another path (Safari picked inside
        // its Cryptex) selects that row rather than adding a second one.
        let chosen = panel.urls.map(PickerApp.init(url:)).filter { !addedPaths.contains($0.id) }
        allApps = allApps.merging(chosen, identity: \.id, by: PickerApp.byName)
        selected.formUnion(chosen.map(\.id))
        // A search term that does not match the chosen app would hide the row
        // the user just picked.
        searchText = ""
    }

    private func addSelectedAndClose() {
        let picked = allApps.filter { selected.contains($0.id) }
        let leftOut = store.addApps(to: folder, appURLs: picked.map(\.url))
        if leftOut.isEmpty {
            dismiss()
        } else {
            notAdded = leftOut
        }
    }
}
