import SwiftUI
import ServiceManagement

struct SettingsView: View {
    @AppStorage("showMainWindow") private var showMainWindow: Bool = true
    @AppStorage(PopupBackground.storageKey) private var popupBackground: String = PopupBackground.default.rawValue
    @AppStorage(PopupIconSize.storageKey) private var popupIconSize: String = PopupIconSize.default.rawValue
    @AppStorage(VolumeScanSettings.scanEnabledKey) private var scanExternalDrives: Bool = true
    @AppStorage(UpdateChecker.enabledKey) private var checkForUpdates: Bool = true
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var externalVolumeNames: [String] = []
    @State private var excludedVolumeNames = VolumeScanSettings.excludedVolumeNames

    /// The window is as tall as the form, so no scrollbar shows. The cap keeps a
    /// long list of mounted drives from making it taller than the screen: past
    /// it, the content scrolls.
    private static let maxHeight: CGFloat = 640
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        ScrollView {
            form
                .scrollDisabled(true)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .frame(width: 400, height: contentHeight > 0 ? min(contentHeight, Self.maxHeight) : nil)
        .tint(AppColors.brand)
        .onAppear { reloadVolumes() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
            reloadVolumes()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
            reloadVolumes()
        }
    }

    /// A grouped form insets its section titles from the section's rounded
    /// background. Pulled back so the title starts exactly at the background's
    /// left edge.
    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .padding(.leading, -Self.headerInset)
    }

    private static let headerInset: CGFloat = 10

    private var form: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: $openAtLogin)
                    .toggleStyle(.switch)
                    .tint(AppColors.brand)
                    .onChange(of: openAtLogin) { _, enabled in
                        do {
                            if enabled {
                                try SMAppService.mainApp.register()
                            } else {
                                try SMAppService.mainApp.unregister()
                            }
                        } catch {
                            openAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }

                Toggle("Show main window on launch", isOn: $showMainWindow)
                    .toggleStyle(.switch)
                    .tint(AppColors.brand)
            } header: {
                sectionHeader("General")
            }

            Section {
                // Own buttons, not a radio-group Picker: the Picker wrote a
                // different value into the stored setting when the window opened.
                ChoiceButtons(
                    title: "Background",
                    choices: PopupBackground.allCases.map { ($0.rawValue, $0.title) },
                    selection: $popupBackground
                )

                ChoiceButtons(
                    title: "Icon sizes",
                    choices: PopupIconSize.allCases.map { ($0.rawValue, $0.title) },
                    selection: $popupIconSize
                )
            } header: {
                sectionHeader("Folder panel")
            }

            Section {
                Toggle("Scan external drives", isOn: $scanExternalDrives)
                    .toggleStyle(.switch)
                    .tint(AppColors.brand)

                if scanExternalDrives {
                    if externalVolumeNames.isEmpty {
                        Text("No external drives connected")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(externalVolumeNames, id: \.self) { name in
                            Toggle(name, isOn: scanBinding(for: name))
                                .toggleStyle(.switch)
                                .tint(AppColors.brand)
                        }
                    }
                }
            } header: {
                sectionHeader("External Drives")
            } footer: {
                Text("Apps are found on the drive itself and up to three folders down. Anything deeper is added with Choose Apps in the app picker.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Check for updates", isOn: $checkForUpdates)
                    .toggleStyle(.switch)
                    .tint(AppColors.brand)
                    .onChange(of: checkForUpdates) { _, on in
                        if on { UpdateChecker.shared.checkIfDue() }
                    }

                HStack {
                    Text(settingsStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let update = UpdateChecker.shared.available {
                        Button("Download") { UpdateChecker.open(update.page) }
                            .tint(.white)
                    }
                    HoverButton(action: { Task { await UpdateChecker.shared.check() } }) {
                        Text("Check Now")
                            .font(.caption)
                    }
                    .disabled(UpdateChecker.shared.status == .checking)
                }
            } header: {
                sectionHeader("Updates")
            }
        }
        .formStyle(.grouped)
        .contentMargins(.horizontal, 6, for: .scrollContent)
        .contentMargins(.vertical, 0, for: .scrollContent)
    }

    /// The shared status text, plus the running version when an update is
    /// out, which the sidebar has no room for.
    private var settingsStatus: String {
        let text = UpdateChecker.shared.statusText
        return UpdateChecker.shared.available == nil ? text : "\(text), you have \(UpdateChecker.currentVersion)"
    }

    private func reloadVolumes() {
        externalVolumeNames = AppDiscovery.externalVolumes()
            .map { AppDiscovery.volumeName(for: $0) }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// The switch reads as "scan this drive", so it is the inverse of the
    /// stored exclusion. Excluding by name keeps the choice when the drive is
    /// unplugged, which is the only time its row disappears from the list.
    private func scanBinding(for volumeName: String) -> Binding<Bool> {
        Binding(
            get: { !excludedVolumeNames.contains(volumeName) },
            set: { include in
                VolumeScanSettings.setExcluded(!include, for: volumeName)
                excludedVolumeNames = VolumeScanSettings.excludedVolumeNames
            }
        )
    }
}

/// A row of buttons where one is selected, in the brand red. Stands in for a
/// radio group.
private struct ChoiceButtons: View {
    let title: String
    let choices: [(id: String, title: String)]
    @Binding var selection: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
            HStack(spacing: 6) {
                ForEach(choices, id: \.id) { choice in
                    let selected = selection == choice.id
                    Button {
                        selection = choice.id
                    } label: {
                        Text(choice.title)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(selected ? AppColors.brand : Color.white.opacity(0.08))
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .cursor(.pointingHand)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }
}
