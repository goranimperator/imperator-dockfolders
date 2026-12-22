// The same file in Imperator MenuBarFolders and Imperator DockFolders. Change it in one and copy
// it to the other unchanged.
import AppKit
import Observation
import ServiceManagement

/// The login item behind every Open at Login switch in the app (brandbook 7.2).
@MainActor
@Observable
final class LaunchAtLogin {
    static let shared = LaunchAtLogin()

    private(set) var isEnabled = SMAppService.mainApp.status == .enabled
    /// Stored: the observation ends when its token is released.
    @ObservationIgnored private var observation: NotificationCenter.ObservationToken?
    /// Each read takes a ticket, and only the newest may write: a read started before a
    /// click could otherwise land after it and turn the switch back.
    @ObservationIgnored private var generation = 0

    /// One observer for the whole app: each switch used to refresh on every activation.
    private init() {
        observation = NotificationCenter.default.addObserver(
            of: NSApplication.self, for: .didBecomeActive
        ) { [weak self] _ in
            self?.refresh()
        }
    }

    /// Asks the login items service off the main thread; the answer lands on main. Each
    /// read blocked the panel's opening for a round trip to the service, longer while the
    /// service was busy, right after login say.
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
        } catch {
            // The switch turns back by itself below. This says why.
            NSLog("%@: could not change Open at Login: %@", AppIdentity.name, "\(error)")
        }
        // A login item switched off in System Settings needs the user's approval there.
        if enabled, service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        refresh()   // what macOS did, not what was asked
    }
}
