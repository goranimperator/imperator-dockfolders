// The same file in Imperator MenuBarFolders and Imperator DockFolders. Change it in one and copy
// it to the other unchanged.
import Foundation

/// A mounted drive the settings offer a switch for.
nonisolated struct ExternalDrive: Identifiable, Equatable {
    /// The volume's UUID, which stays when the drive is renamed and tells two drives with one
    /// name apart. "name:" and the name for a volume without one.
    let id: String
    let name: String
    let url: URL

    init(id: String, name: String, url: URL) {
        self.id = id
        self.name = name
        self.url = url
    }

    /// Reads the disk.
    init(volume: URL) {
        let name = AppScan.volumeName(for: volume)
        let uuid = try? volume.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
        self.init(id: uuid ?? "name:" + name, name: name, url: volume)
    }

    /// The name in a list of `drives`: with its mount folder when another one has the same name,
    /// "Backup (Backup 1)".
    func title(among drives: [ExternalDrive]) -> String {
        drives.filter { $0.name == name }.count > 1 ? "\(name) (\(url.lastPathComponent))" : name
    }

    static func inOrder(_ drives: [ExternalDrive]) -> [ExternalDrive] {
        drives.sorted {
            $0.title(among: drives).localizedCaseInsensitiveCompare($1.title(among: drives)) == .orderedAscending
        }
    }

    /// Every drive there is a switch for, off the main thread: a server that stopped answering
    /// holds the question for as long as it takes.
    @concurrent static func mounted() async -> [ExternalDrive] {
        inOrder(AppScan.externalVolumes().map(ExternalDrive.init(volume:)))
    }
}

/// Which mounted drives are searched for apps. Kept in the preferences, so the settings and the
/// search read the same values.
nonisolated struct VolumeScanSettings {
    static let scanEnabledKey = "scanExternalDrives"
    /// Each drive's own switch, by its id: true searches it.
    private static let choicesKey = "volumeScanChoices"
    /// Names switched off before the choices were kept by id (2026-12-21).
    private static let excludedNamesKey = "excludedVolumeNames"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// On by default: the picker cannot list an app on a drive otherwise, and `AppScan` goes only
    /// three levels down. `bool(forKey:)` reads a key that was never set as false.
    var scanExternalDrives: Bool {
        get { defaults.object(forKey: Self.scanEnabledKey) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Self.scanEnabledKey) }
    }

    /// The drive's switch. A drive without a choice of its own follows the one its name had before.
    func isScanned(_ drive: ExternalDrive) -> Bool {
        choices[drive.id] ?? !(defaults.stringArray(forKey: Self.excludedNamesKey) ?? []).contains(drive.name)
    }

    /// Kept by the drive's id, so the choice stays while it is unplugged.
    func setScanned(_ scan: Bool, for drive: ExternalDrive) {
        var choices = choices
        choices[drive.id] = scan
        defaults.set(choices, forKey: Self.choicesKey)
    }

    /// The drives to look for apps on, none while the search is off. Reads the disk.
    func volumesToScan(among mounted: () -> [URL] = AppScan.externalVolumes) -> [URL] {
        guard scanExternalDrives else { return [] }
        return mounted().filter { isScanned(ExternalDrive(volume: $0)) }
    }

    private var choices: [String: Bool] {
        defaults.dictionary(forKey: Self.choicesKey) as? [String: Bool] ?? [:]
    }
}
