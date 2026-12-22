import SwiftUI

struct FolderDetailView: View {
    let folder: DockFolder
    @Binding var selectedFolder: DockFolder?
    @Environment(FolderStore.self) private var store
    @State private var isEditing = false
    @State private var editedName: String = ""
    /// Why the last rename failed, shown in an alert.
    @State private var renameError: String?
    @State private var showAppPicker = false
    @FocusState private var isNameFieldFocused: Bool
    @State private var isArranging = false

    /// The names given to apps in this folder, by app id. The folder keeps them by file name.
    private var customNames: [AppEntry.ID: String] {
        _ = store.labelsRevision
        let labels = DockFoldersPath.loadLabels(in: folder.url)
        return Dictionary(folder.apps.compactMap { app in
            labels[app.localURL.lastPathComponent].map { (app.id, $0) }
        }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding()

            Divider()

            GridSettingsBar(folder: folder)
            Divider()

            if folder.apps.isEmpty {
                emptyState
            } else {
                AppGridCarousel(
                    apps: folder.apps,
                    columns: folder.gridConfig.columns,
                    itemsPerPage: folder.gridConfig.itemsPerPage,
                    customNames: customNames,
                    removeFrom: "DockFolder",
                    isArranging: $isArranging,
                    onRemove: { app in
                        try? store.removeApp(from: folder, app: app, refreshDock: !isArranging)
                    },
                    onReorder: { newOrder in
                        store.reorderApps(in: folder, to: newOrder, refreshDock: !isArranging)
                    },
                    onSetLabel: { app, label in
                        store.saveLabel(for: folder, appFilename: app.localURL.lastPathComponent, label: label)
                    }
                )
                // One carousel per folder, so switching folders starts on page one
                // instead of animating the last folder's icons into this one's.
                .id(folder.url)
            }
        }
        .onChange(of: isArranging) { _, arranging in
            if !arranging { settleDockIcon() }
        }
        .onChange(of: folder.url) { _, _ in
            isArranging = false
            settleDockIcon()
        }
        .onChange(of: folder.apps.isEmpty) { _, empty in
            if empty { isArranging = false }
        }
        .onDisappear {
            settleDockIcon()
        }
        .onChange(of: isNameFieldFocused) { _, focused in
            if !focused && isEditing { commitRename() }
        }
        .sheet(isPresented: $showAppPicker) {
            AppPickerView(folder: folder)
        }
        .alert("Could not rename the DockFolder", isPresented: Binding(
            get: { renameError != nil },
            set: { if !$0 { renameError = nil } }
        )) {
            Button("OK") { renameError = nil }
        } message: {
            Text(renameError ?? "")
        }
    }

    private var header: some View {
        HStack {
            if isEditing {
                TextField("DockFolder name", text: $editedName)
                    .onSubmit(commitRename)
                    .textFieldStyle(.bordered)
                    .textInputBorderShape(.roundedRectangle)
                    .frame(maxWidth: 250)
                    .focused($isNameFieldFocused)
                    // Focused once the field is in the window (brandbook 19).
                    .onAppear { isNameFieldFocused = true }
                    // Escape keeps the old name (brandbook 19).
                    .onExitCommand { isEditing = false }
                    .clickAwayEndsEditing()
            } else {
                Text(folder.name)
                    .font(.title2)
                    .fontWeight(.bold)
                    // Only the name gives way at the window's minimum width; the
                    // buttons keep their full labels.
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .onTapGesture(count: 2) {
                        editedName = folder.name
                        isEditing = true
                    }
            }

            Spacer()

            if !folder.apps.isEmpty {
                if isArranging {
                    // The one red control on screen while arranging, so the way
                    // out is never in doubt.
                    Button(action: { withAnimation(.easeOut(duration: 0.2)) { isArranging = false } }) {
                        Text("Done")
                            .fontWeight(.semibold)
                            .frame(minWidth: 52)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppColors.brand)
                    .fixedSize()
                    .help("Stop arranging (Esc)")
                } else {
                    Button(action: { withAnimation(.easeOut(duration: 0.2)) { isArranging = true } }) {
                        Label("Arrange", systemImage: "square.grid.3x3")
                    }
                    // The forced accent would make this one brand red; an explicit
                    // tint puts it back on the neutral the rest of the header uses.
                    .tint(.primary)
                    .fixedSize()
                    .help("Move and remove apps. You can also hold an app to start.")
                }
            }

            Button(action: { showAppPicker = true }) {
                Label("Add Apps", systemImage: "plus.app")
            }
            .tint(.primary)
            .fixedSize()

            Button(action: { store.toggleDock(for: folder) }) {
                Label(
                    folder.isInDock ? "Remove from Dock" : "Add to Dock",
                    systemImage: folder.isInDock ? "minus.circle" : "dock.rectangle"
                )
            }
            .tint(.primary)
            .fixedSize()
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "app.dashed")
                .font(.system(size: 48))
                .foregroundStyle(.tertiary)
            Text("No apps yet")
                .font(.title3)
                .foregroundStyle(.secondary)
            Button("Add Apps") { showAppPicker = true }
                .buttonStyle(.bordered)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private func commitRename() {
        let trimmed = editedName.trimmingCharacters(in: .whitespacesAndNewlines)
        isEditing = false
        guard !trimmed.isEmpty, trimmed != folder.name else { return }
        do {
            try store.renameFolder(folder, to: trimmed)
            selectedFolder = store.folders.first { $0.name == trimmed }
        } catch {
            // The selection stays on the folder, under its old name.
            renameError = error.localizedDescription
        }
    }

    private func settleDockIcon() {
        store.settleDockIcons()
    }
}

struct GridSettingsBar: View {
    let folder: DockFolder
    @Environment(FolderStore.self) private var store

    /// The whole bar has to fit the pane at its narrowest, so it tries the roomy spacing first and
    /// falls back to a tighter one instead of clipping. The pickers sit left with one gap between
    /// them, and the preview sits at the right edge, never closer than that same gap.
    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(gap: 20, pickerWidth: 60)
            row(gap: 12, pickerWidth: 56)
            row(gap: 8, pickerWidth: 52)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
    }

    private func row(gap: CGFloat, pickerWidth: CGFloat) -> some View {
        HStack(spacing: gap) {
            LabelledPicker(
                title: "Per row",
                help: "How many apps the grid and the Dock popup show per row",
                options: GridConfig.columnOptions,
                width: pickerWidth,
                selection: Binding(
                    get: { folder.gridConfig.columns },
                    set: { newVal in
                        // The menu also sends the value it already shows, and a save restarts the Dock.
                        guard newVal != folder.gridConfig.columns else { return }
                        let perPage = PageSizes.nearest(to: folder.gridConfig.itemsPerPage, columns: newVal)
                        store.saveGridConfig(for: folder, config: GridConfig(columns: newVal, itemsPerPage: perPage))
                    }
                )
            )

            LabelledPicker(
                title: "Per page",
                help: "How many apps one page holds before the grid swipes sideways",
                // Only sizes that fill whole rows at this width.
                options: PageSizes.options(columns: folder.gridConfig.columns, current: folder.gridConfig.itemsPerPage),
                width: pickerWidth,
                selection: Binding(
                    get: { folder.gridConfig.itemsPerPage },
                    set: { newVal in
                        guard newVal != folder.gridConfig.itemsPerPage else { return }
                        var config = folder.gridConfig
                        config.itemsPerPage = newVal
                        store.saveGridConfig(for: folder, config: config)
                    }
                )
            )

            Spacer(minLength: gap)

            if hasCustomLabels {
                Button(action: {
                    store.resetAllLabels(for: folder)
                }) {
                    // The house reset icon (7.21); no hover, it dims only while pressed (7.1).
                    HStack(spacing: 4) {
                        Image(nsImage: ResetIcon.image)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 11, height: 11)
                        Text("Reset labels")
                            .font(.caption)
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(PressedButtonStyle())
                .fixedSize()
            }

            GridPreview(columns: folder.gridConfig.columns, itemsPerPage: folder.gridConfig.itemsPerPage)
        }
    }

    private var hasCustomLabels: Bool {
        _ = store.labelsRevision
        return !DockFoldersPath.loadLabels(in: folder.url).isEmpty
    }
}
