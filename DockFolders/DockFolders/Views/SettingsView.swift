import SwiftUI
import ServiceManagement

/// The Settings window: titled sections, each one rounded card of rows (brandbook 6.4).
/// The app's own sections come first, then General with Open at Login, then Updates.
struct SettingsView: View {
    @AppStorage("showMainWindow") private var showMainWindow: Bool = true
    @AppStorage(PopupBackground.storageKey) private var popupBackground: String = PopupBackground.default.rawValue
    @AppStorage(PopupIconSize.storageKey) private var popupIconSize: String = PopupIconSize.default.rawValue
    @AppStorage(VolumeScanSettings.scanEnabledKey) private var scanExternalDrives: Bool = true
    @AppStorage(UpdateChecker.enabledKey) private var checkForUpdates: Bool = true
    @AppStorage(DefaultFolder.key) private var defaultFolder: String = ""
    @Environment(FolderStore.self) private var store
    @State private var externalVolumes: [ExternalDrive] = []
    /// Bumped by a drive's switch, so its row reads the stored choice again.
    @State private var volumeChoicesRevision = 0

    /// The window is as tall as its content, so no scrollbar shows. The cap keeps a
    /// long list of mounted drives from making it taller than the screen: past it,
    /// the content scrolls.
    private static let maxHeight: CGFloat = 640
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        ScrollView {
            content
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .frame(width: 420, height: contentHeight > 0 ? min(contentHeight, Self.maxHeight) : nil)
        .tint(AppColors.brand)
        .onAppear { reloadVolumes() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
            reloadVolumes()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
            reloadVolumes()
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 22) {
            section("Folder panel") {
                // Own buttons, not a radio-group Picker: the Picker wrote a different
                // value into the stored setting when the window opened (7.20).
                choiceRow("Background", choices: PopupBackground.allCases.map { ($0.rawValue, $0.title) },
                          selection: $popupBackground)
                rowDivider
                choiceRow("Icon sizes", choices: PopupIconSize.allCases.map { ($0.rawValue, $0.title) },
                          selection: $popupIconSize)
            }

            // Goran's order (2026-12-20): the default folder, the main window, Open at Login.
            section("General") {
                // A menu Picker: measured safe over stored state, it writes nothing when
                // the window opens (7.20). A radio group would.
                HStack(spacing: 8) {
                    Text("Default DockFolder").font(.system(size: 13))
                    Spacer()
                    Picker("Default DockFolder", selection: $defaultFolder) {
                        Text("Choose a DockFolder").tag("")
                        ForEach(store.folders) { folder in
                            Text(folder.name).tag(folder.name)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(.primary)
                    .fixedSize()
                }
                .padding(.vertical, 7)
                rowDivider
                toggleRow("Show main window on launch", $showMainWindow)
                rowDivider
                LoginItemRow()
            }

            section("External drives",
                    footer: "Apps are found on the drive itself and up to three folders down. Anything deeper is added with Choose Apps in the app picker.") {
                toggleRow("Scan external drives", $scanExternalDrives)
                if scanExternalDrives {
                    if externalVolumes.isEmpty {
                        rowDivider
                        Text("No external drives connected")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 10)
                    } else {
                        ForEach(externalVolumes) { drive in
                            rowDivider
                            toggleRow(drive.title, scanBinding(for: drive))
                        }
                    }
                }
            }

            section("Updates") {
                toggleRow("Check for updates", $checkForUpdates)
                    .onChange(of: checkForUpdates) { _, on in
                        if on { UpdateChecker.shared.checkIfDue() }
                    }
                rowDivider
                HStack(spacing: 8) {
                    // .secondary, not .tertiary: this line carries the answer the user
                    // came for, and tertiary is too faint at this size (3.2).
                    Text(settingsStatus)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let update = UpdateChecker.shared.available {
                        Button(action: { UpdateChecker.open(update.page) }) {
                            Text("Download").font(.caption)
                        }
                        .buttonStyle(PressedButtonStyle())
                    }
                    // Runs even with the switch off: asking is explicit.
                    Button(action: { Task { await UpdateChecker.shared.check() } }) {
                        Text("Check Now").font(.caption)
                    }
                    .buttonStyle(PressedButtonStyle())
                    .disabled(UpdateChecker.shared.status == .checking)
                }
                .padding(.vertical, 10)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: The card layout (brandbook 6.4)

    private var rowDivider: some View {
        Divider().opacity(0.5)
    }

    /// A title above one rounded card of rows; an optional note under the card.
    private func section(_ title: String, footer: String? = nil,
                         @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(0.06))
            }
            if let footer {
                Text(footer)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }

    /// A 13pt name on the left and the book's switch on the right, scaled from its
    /// trailing edge, in a row held to 16pt with 10pt above and below (7.2).
    private func toggleRow(_ label: String, _ isOn: Binding<Bool>) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 13))
            Spacer()
            // Named for VoiceOver; the visible name is the Text beside it.
            Toggle(label, isOn: isOn)
                .toggleStyle(.switch)
                .scaleEffect(0.55, anchor: .trailing)
                .tint(AppColors.brand)
                .labelsHidden()
        }
        .frame(height: 16)
        .padding(.vertical, 10)
    }

    /// The row's name above its choice buttons, 8pt apart (6.4, 7.20).
    private func choiceRow(_ title: String, choices: [(id: String, title: String)],
                           selection: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 13))
            SegmentRow {
                ForEach(choices, id: \.id) { choice in
                    SegmentButton(label: choice.title, selected: selection.wrappedValue == choice.id) {
                        selection.wrappedValue = choice.id
                    }
                }
            }
        }
        .padding(.vertical, 10)
    }

    /// The shared status text, plus the running version when an update is out.
    private var settingsStatus: String {
        let text = UpdateChecker.shared.statusText
        return UpdateChecker.shared.available == nil ? text : "\(text), you have \(UpdateChecker.currentVersion)"
    }

    private func reloadVolumes() {
        let volumes = AppDiscovery.externalVolumes()
        let names = volumes.map { AppDiscovery.volumeName(for: $0) }
        externalVolumes = zip(volumes, names).map { volume, name in
            // Two drives with one name get their mount folder too ("Backup 1").
            let shared = names.filter { $0 == name }.count > 1
            return ExternalDrive(id: VolumeScanSettings.id(for: volume), url: volume,
                                 title: shared ? "\(name) (\(volume.lastPathComponent))" : name)
        }
        .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    /// The switch reads as "scan this drive", so it is the inverse of the stored
    /// exclusion. Kept by the drive's id, so the choice stays while it is unplugged,
    /// the only time its row disappears from the list.
    private func scanBinding(for drive: ExternalDrive) -> Binding<Bool> {
        Binding(
            get: {
                _ = volumeChoicesRevision
                return !VolumeScanSettings.isExcluded(drive.url)
            },
            set: { scan in
                VolumeScanSettings.setScanned(scan, for: drive.url)
                volumeChoicesRevision += 1
            }
        )
    }
}

/// The General section's Open at Login: the login item, read again whenever the
/// window shows it (brandbook 6.4, 7.2).
private struct LoginItemRow: View {
    private let login = LaunchAtLogin.shared

    var body: some View {
        let isOn = login.isEnabled
        HStack(spacing: 8) {
            Text("Open at Login").font(.system(size: 13))
            Spacer()
            // A binding with an action, never onChange: only a click writes.
            Toggle("Open at Login", isOn: Binding(get: { isOn }, set: { login.set($0) }))
                .toggleStyle(.switch)
                .scaleEffect(0.55, anchor: .trailing)
                .tint(AppColors.brand)
                .labelsHidden()
        }
        .frame(height: 16)
        .padding(.vertical, 10)
        .onAppear { login.refresh() }
    }
}

/// The login item behind the Open at Login switch (brandbook 7.2).
@MainActor
@Observable
final class LaunchAtLogin {
    static let shared = LaunchAtLogin()

    private(set) var isEnabled = SMAppService.mainApp.status == .enabled
    /// Stored: an observation ends when its token is released.
    @ObservationIgnored private var observation: NotificationCenter.ObservationToken?
    /// Each read takes a ticket, and only the newest may write: a read started before a
    /// click could otherwise land after it and turn the switch back.
    @ObservationIgnored private var generation = 0

    /// One observer for the whole app.
    private init() {
        observation = NotificationCenter.default.addObserver(
            of: NSApplication.self, for: .didBecomeActive
        ) { [weak self] _ in
            self?.refresh()
        }
    }

    /// Asks the login items service off the main thread; the answer lands on main.
    func refresh() {
        generation += 1
        let ticket = generation
        Task {
            let enabled = await Self.readStatus()
            guard ticket == generation, isEnabled != enabled else { return }
            isEnabled = enabled
        }
    }

    @concurrent
    nonisolated private static func readStatus() async -> Bool {
        return SMAppService.mainApp.status == .enabled
    }

    /// The click, and the only path that writes.
    func set(_ enabled: Bool) {
        isEnabled = enabled   // the switch follows the click at once
        let service = SMAppService.mainApp
        do {
            if enabled { try service.register() } else { try service.unregister() }
        } catch {}
        // A login item switched off in System Settings needs the user's approval there.
        if enabled, service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        refresh()   // what macOS did, not what was asked
    }
}

// MARK: Choice buttons (brandbook 7.20)

struct SegmentRow<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { HStack(spacing: 6) { content() } }
}

struct SegmentButton: View {
    let label: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(SegmentStyle(selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct SegmentStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        let fill: Color = selected
            ? AppColors.brand
            : Color.white.opacity(configuration.isPressed ? 0.20 : 0.10)
        configuration.label
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(fill) }
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// A mounted external drive as Settings lists it.
private struct ExternalDrive: Identifiable {
    let id: String
    let url: URL
    let title: String
}
