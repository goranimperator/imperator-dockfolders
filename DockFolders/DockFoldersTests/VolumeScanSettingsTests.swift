// The same file in Imperator MenuBarFolders and Imperator DockFolders, as VolumeScanSettings.swift is.
import Foundation
import Testing
#if canImport(MenuBarFolders)
@testable import MenuBarFolders   // the DockFolders tests are built together with the code
#endif

struct ExternalDriveTests {
    private func drive(_ name: String, mountedAs folder: String? = nil) -> ExternalDrive {
        ExternalDrive(id: UUID().uuidString, name: name, url: URL(filePath: "/Volumes/\(folder ?? name)"))
    }

    @Test func aDriveIsListedByItsName() {
        let backup = drive("Backup"), games = drive("Games")
        #expect(backup.title(among: [backup, games]) == "Backup")
    }

    @Test func drivesWithOneNameShowTheirMountFolders() {
        let first = drive("Backup"), second = drive("Backup", mountedAs: "Backup 1"), games = drive("Games")
        let all = [first, second, games]
        #expect(all.map { $0.title(among: all) } == ["Backup (Backup)", "Backup (Backup 1)", "Games"])
    }

    @Test func theListIsInTheOrderOfItsTitles() {
        let all = [drive("games"), drive("Backup", mountedAs: "Backup 2"), drive("Archive"), drive("Backup", mountedAs: "Backup 1")]
        let listed = ExternalDrive.inOrder(all)
        #expect(listed.map { $0.title(among: listed) } == ["Archive", "Backup (Backup 1)", "Backup (Backup 2)", "games"])
    }

    /// The startup disk stands in for a drive: every Mac has one, and it has a UUID.
    @Test func aVolumeIsKnownByItsUUID() throws {
        let disk = ExternalDrive(volume: URL(filePath: "/"))
        #expect(UUID(uuidString: disk.id) != nil)
        #expect(disk.name == (try URL(filePath: "/").resourceValues(forKeys: [.volumeNameKey]).volumeName))
    }

    @Test func aVolumeWithoutAUUIDIsKnownByItsName() {
        let gone = ExternalDrive(volume: URL(filePath: "/Volumes/No such drive \(UUID().uuidString)"))
        #expect(gone.id == "name:" + gone.name)
        #expect(gone.name.hasPrefix("No such drive"))
    }
}

struct VolumeScanSettingsTests {
    private let defaults: UserDefaults
    private let settings: VolumeScanSettings
    private let backup = ExternalDrive(id: "A", name: "Backup", url: URL(filePath: "/Volumes/Backup"))
    /// Another disk with the same name.
    private let otherBackup = ExternalDrive(id: "B", name: "Backup", url: URL(filePath: "/Volumes/Backup 1"))

    init() throws {
        defaults = try #require(MemoryDefaults(suiteName: nil))
        settings = VolumeScanSettings(defaults: defaults)
    }

    @Test func drivesAreScannedUntilThatIsSwitchedOff() {
        #expect(settings.scanExternalDrives)
        settings.scanExternalDrives = false
        #expect(!settings.scanExternalDrives)
    }

    @Test func aDriveIsScannedUntilItIsSwitchedOff() {
        #expect(settings.isScanned(backup))
        settings.setScanned(false, for: backup)
        #expect(!settings.isScanned(backup))
        settings.setScanned(true, for: backup)
        #expect(settings.isScanned(backup))
    }

    @Test func theChoiceIsTheDrivesOwn() {
        settings.setScanned(false, for: backup)
        #expect(settings.isScanned(otherBackup), "another drive with the same name")
        #expect(!settings.isScanned(ExternalDrive(id: "A", name: "Archive", url: backup.url)), "the same drive, renamed")
    }

    @Test func switchingADriveOffLeavesTheOthersAsTheyWere() {
        settings.setScanned(false, for: backup)
        settings.setScanned(false, for: otherBackup)
        #expect(!settings.isScanned(backup))
        #expect(!settings.isScanned(otherBackup))
    }

    /// Choices were kept by name before 2026-12-21.
    @Test func aDriveWithoutAChoiceFollowsTheOldOneByName() {
        defaults.set(["Backup"], forKey: "excludedVolumeNames")
        #expect(!settings.isScanned(backup))
        #expect(!settings.isScanned(otherBackup))
        settings.setScanned(true, for: backup)
        #expect(settings.isScanned(backup), "its own choice wins")
        #expect(!settings.isScanned(otherBackup))
    }

    /// The names the choices are stored under in both apps' preferences.
    @Test func choicesAlreadyStoredAreRead() {
        defaults.set(false, forKey: "scanExternalDrives")
        defaults.set(["A": false], forKey: "volumeScanChoices")
        #expect(!settings.scanExternalDrives)
        #expect(!settings.isScanned(backup))
        #expect(settings.isScanned(otherBackup))
    }

    @Test func onlyTheDrivesSwitchedOnAreSearched() {
        let on = URL(filePath: "/Volumes/No such drive 1"), off = URL(filePath: "/Volumes/No such drive 2")
        settings.setScanned(false, for: ExternalDrive(volume: off))
        #expect(settings.volumesToScan { [on, off] } == [on])
    }

    /// Asking which drives there are can take as long as a sleeping drive does.
    @Test func noDriveIsAskedWhileTheScanIsOff() {
        settings.scanExternalDrives = false
        var asked = false
        #expect(settings.volumesToScan { asked = true; return [backup.url] } == [])
        #expect(!asked)
    }
}
