import SwiftUI
import UniformTypeIdentifiers

private struct PickerApp: Identifiable {
    let id: String
    let url: URL
    let name: String
    /// `AppDiscovery.identityPath(of:)`: what "Added" and the open panel's
    /// duplicate check compare.
    let identity: String
    let icon: NSImage

    init(url: URL) {
        self.url = url
        self.id = url.absoluteString
        self.name = url.deletingPathExtension().lastPathComponent
        // BrandBook 22.2: resolve symlinks for Cryptex-mounted apps.
        self.identity = AppDiscovery.identityPath(of: url)
        self.icon = NSWorkspace.shared.icon(forFile: identity)
    }
}

struct AppPickerView: View {
    let folder: DockFolder
    @Environment(FolderStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    @State private var allApps: [PickerApp] = []
    @State private var selectedURLs: Set<URL> = []
    @State private var isScanning = true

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
                    .disabled(selectedURLs.isEmpty)
            }
            .padding()

            HStack(spacing: 8) {
                HStack {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search apps", text: $searchText)
                        .textFieldStyle(.plain)
                }
                .padding(8)
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(.rect(cornerRadius: 8))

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
            let scanned = urls.map { PickerApp(url: $0) }
            // Apps chosen with Choose Apps while the scan ran stay in the list. One
            // the scan also found keeps the scan's row, and that row is selected.
            let byIdentity = Dictionary(scanned.map { ($0.identity, $0) }, uniquingKeysWith: { first, _ in first })
            var chosen: [PickerApp] = []
            for app in allApps {
                if let listed = byIdentity[app.identity] {
                    if selectedURLs.remove(app.url) != nil { selectedURLs.insert(listed.url) }
                } else {
                    chosen.append(app)
                }
            }
            allApps = (scanned + chosen).sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
            isScanning = false
        }
        .onChange(of: folder.apps) {
            addedPaths = Self.identities(of: folder.apps)
        }
    }

    @ViewBuilder
    private func appRow(_ app: PickerApp) -> some View {
        let alreadyAdded = addedPaths.contains(app.identity)
        let isSelected = selectedURLs.contains(app.url)
        HStack(spacing: 12) {
            Image(nsImage: app.icon)
                .resizable()
                .frame(width: 32, height: 32)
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
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture {
            guard !alreadyAdded else { return }
            if isSelected {
                selectedURLs.remove(app.url)
            } else {
                selectedURLs.insert(app.url)
            }
        }
        .opacity(alreadyAdded ? 0.5 : 1.0)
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
        for url in panel.urls {
            let identity = AppDiscovery.identityPath(of: url)
            guard !addedPaths.contains(identity) else { continue }
            if let listed = allApps.first(where: { $0.identity == identity }) {
                selectedURLs.insert(listed.url)
                continue
            }
            let app = PickerApp(url: url)
            let index = allApps.firstIndex {
                $0.name.localizedCaseInsensitiveCompare(app.name) == .orderedDescending
            } ?? allApps.endIndex
            allApps.insert(app, at: index)
            selectedURLs.insert(url)
        }
        // A search term that does not match the chosen app would hide the row
        // the user just picked.
        searchText = ""
    }

    private func addSelectedAndClose() {
        for url in selectedURLs {
            try? store.addApp(to: folder, appURL: url)
        }
        dismiss()
    }
}
