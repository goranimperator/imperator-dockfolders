import SwiftUI

struct ContentView: View {
    @Environment(FolderStore.self) private var store
    @State private var selectedFolder: DockFolder?
    @AppStorage(DefaultFolder.key) private var defaultFolder: String = ""
    @State private var showNewFolderSheet = false
    @State private var refreshSpinAngle: Double = 0
    @State private var showResetNamesAlert = false
    @AppStorage("cutAppNames") private var cutAppNames: Bool = false
    /// Always starts closed: open state lives only as long as the window, as in
    /// Imperator MenuBarFolders' sidebar.
    @State private var optionsExpanded = false

    /// Width of the trailing control column in the sidebar option rows. The switch
    /// and the pills are right-aligned in it, so their right edges line up.
    private static let trailingControlWidth: CGFloat = 30

    /// The sidebar at its widest, the split view's 1pt divider and the detail pane at its
    /// narrowest: the window is never smaller, so neither pane is squeezed and clipped.
    static let sidebarMaxWidth: CGFloat = 300
    static let detailMinWidth: CGFloat = 500
    static let minimumSize = CGSize(width: sidebarMaxWidth + 1 + detailMinWidth, height: 500)

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                    FolderListView(selectedFolder: $selectedFolder)

                    Divider()

                    if let update = UpdateChecker.shared.available {
                        updateRow(update)
                        Divider()
                    }

                    HStack {
                        Button(action: { showNewFolderSheet = true }) {
                            SidebarActionLabel(systemImage: "folder.badge.plus", title: "Add DockFolder")
                        }
                        .buttonStyle(PressedButtonStyle())
                        Spacer()
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)

                    Divider()

                    optionsSection
                }
                .frame(minWidth: 200, idealWidth: 240, maxWidth: Self.sidebarMaxWidth)

            // The detail pane keeps room for its header and bar, so the window cannot
            // be dragged small enough to break them (as in Imperator MenuBarFolders).
            if let folder = selectedFolder {
                FolderDetailView(folder: folder, selectedFolder: $selectedFolder)
                    .frame(minWidth: Self.detailMinWidth, maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "folder")
                        .font(.system(size: 48))
                        .foregroundStyle(.tertiary)
                    // The size of the sidebar's Add DockFolder (13pt).
                    Text("Choose a DockFolder")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .frame(minWidth: Self.detailMinWidth, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
        // Opens on the default folder chosen in Settings, if there is one.
        .onAppear {
            if selectedFolder == nil {
                selectedFolder = store.folders.first { $0.name == defaultFolder }
            }
        }
        .sheet(isPresented: $showNewFolderSheet) {
            NewFolderSheet(isPresented: $showNewFolderSheet, selectedFolder: $selectedFolder)
        }
        .alert("Reset all custom app names?", isPresented: $showResetNamesAlert) {
            Button("Cancel", role: .cancel) { }
            Button("Reset", role: .destructive) {
                store.resetAllLabelsAcrossFolders()
            }
        } message: {
            Text("All custom labels will be removed and every app will revert to its original name in every DockFolder. This action cannot be undone.")
        }
        .onChange(of: store.folders) { _, newFolders in
            if let sel = selectedFolder {
                selectedFolder = newFolders.first { $0.name == sel.name }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.reload()
        }
    }

    /// Shown only while a newer release is out. The Download button opens the
    /// release page; installing stays manual (README, Install).
    private func updateRow(_ update: UpdateChecker.Release) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill")
                .resizable()
                .scaledToFit()
                .frame(width: SidebarActionLabel.iconSize, height: SidebarActionLabel.iconSize)
                .foregroundStyle(.primary)
            VStack(alignment: .leading, spacing: 1) {
                Text("Version \(update.version) is out")
                    .font(.system(size: 12, weight: .medium))
                Text("You have \(UpdateChecker.currentVersion)")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Download") { UpdateChecker.open(update.page) }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(.white)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    /// The folder-wide options, folded away under Add DockFolder so the sidebar opens
    /// on the folders themselves. Button-based disclosure per BrandBook 7.4, not
    /// DisclosureGroup, with its header an action row like Add DockFolder, as
    /// MenuBarFolders' sidebar Settings (6.4): the chevron at the trailing edge,
    /// no hover, no animation. Remembers whether it was open. The title sits a
    /// little closer to its rows than to the divider above, so it reads as their
    /// heading (Goran's call).
    private var optionsSection: some View {
        VStack(spacing: 0) {
            Button(action: toggleOptions) {
                HStack(spacing: SidebarActionLabel.gap) {
                    SidebarActionLabel(systemImage: "slider.horizontal.3", title: "Options")
                    Spacer(minLength: 4)
                    // Turns a quarter, so the same glyph says closed and open. Instantly.
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.secondary)
                        .rotationEffect(.degrees(optionsExpanded ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressedButtonStyle())
            .accessibilityValue(optionsExpanded ? "Expanded" : "Collapsed")
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, optionsExpanded ? 16 : 10)

            if optionsExpanded {
                VStack(alignment: .leading, spacing: 12) {
                    optionRow(
                        "Cut app names",
                        detail: "Long names take one line in the Dock popup. Names you typed yourself always show in full."
                    ) {
                        // Scaled from its trailing edge, so the drawn switch ends where
                        // the pills below end (7.2).
                        Toggle("Cut app names", isOn: $cutAppNames)
                            .toggleStyle(.switch)
                            .scaleEffect(0.55, anchor: .trailing)
                            .tint(AppColors.brand)
                            .labelsHidden()
                            .frame(height: 16)
                    }

                    optionRow(
                        "Refresh all DockFolders",
                        detail: "Rereads every DockFolder and redraws the icons. For when an app's icon has changed."
                    ) {
                        PillIconButton(
                            image: Image(systemName: "arrow.triangle.2.circlepath"),
                            backgroundColor: .white,
                            iconColor: .black,
                            rotation: refreshSpinAngle
                        ) {
                            withAnimation(.interpolatingSpring(stiffness: 40, damping: 5)) {
                                refreshSpinAngle += 360
                            }
                            store.refreshAll()
                        }
                        .help("Refresh all DockFolders")
                    }

                    if store.hasAnyCustomLabels() {
                        optionRow(
                            "Reset app names",
                            detail: "Removes the names you typed in every DockFolder. Each app gets its own name back."
                        ) {
                            PillIconButton(
                                image: Image(nsImage: ResetIcon.image),
                                backgroundColor: .white,
                                iconColor: .black
                            ) {
                                showResetNamesAlert = true
                            }
                            .help("Reset all custom app names")
                            .accessibilityLabel("Reset app names")
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }
        }
    }

    /// No animation: it snaps open and shut, as the sidebar accordion in
    /// MenuBarFolders does (6.4).
    private func toggleOptions() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { optionsExpanded.toggle() }
    }

    /// One option: its title and control on a line, fine print underneath.
    /// The fine print stops short of the control column so it never runs under
    /// a switch or pill. It keeps the secondary colour and gets its hierarchy
    /// from size alone: anything dimmer falls below 4.5:1 at 10pt on the
    /// sidebar background.
    private func optionRow<Control: View>(
        _ title: String,
        titleStyle: AnyShapeStyle = AnyShapeStyle(.secondary),
        detail: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(titleStyle)
                Spacer()
                control()
                    .frame(width: Self.trailingControlWidth, alignment: .trailing)
            }
            Text(detail)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.trailing, Self.trailingControlWidth + 8)
        }
    }

}

struct NewFolderSheet: View {
    @Binding var isPresented: Bool
    var selectedFolder: Binding<DockFolder?>?
    @Environment(FolderStore.self) private var store
    @State private var name = ""
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 16) {
            Text("New DockFolder")
                .font(.headline)

            TextField("DockFolder name", text: $name)
                .textFieldStyle(.bordered)
                .textInputBorderShape(.roundedRectangle)
                .frame(width: 260)
                .onSubmit { create() }

            if let error = errorMessage {
                Text(error)
                    .foregroundStyle(AppColors.error)
                    .font(.caption)
            }

            HStack {
                Button("Cancel") { isPresented = false }
                    .keyboardShortcut(.cancelAction)
                Button("Create") { create() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
    }

    private func create() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // Return reaches here with the Create button disabled.
        guard !trimmed.isEmpty else { return }
        do {
            try store.createFolder(name: trimmed)
            selectedFolder?.wrappedValue = store.folders.first { $0.name == trimmed }
            isPresented = false
        } catch {
            errorMessage = "Could not create the DockFolder: \(error.localizedDescription)"
        }
    }
}

/// The icon and title of one of the sidebar's action rows: Add DockFolder, Options. Every
/// icon is fitted into the same square and the gap after it is one constant, so the
/// titles share a left edge (as in Imperator MenuBarFolders).
struct SidebarActionLabel: View {
    let systemImage: String
    let title: String

    /// The square every icon is fitted into.
    static let iconSize: CGFloat = 15
    /// From the icon to the title.
    static let gap: CGFloat = 6

    var body: some View {
        HStack(spacing: Self.gap) {
            Image(systemName: systemImage)
                .resizable()
                .scaledToFit()
                .frame(width: Self.iconSize, height: Self.iconSize)
            Text(title)
        }
        .font(.system(size: 13))
        .foregroundStyle(Color.secondary)
    }
}
