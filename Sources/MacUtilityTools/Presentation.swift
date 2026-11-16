import Foundation
import KitCore

/// Reads and writes boolean preferences of other apps. Nil means "key not set".
protocol PreferenceStore {
    func bool(_ key: String, domain: String) -> Bool?
    func set(_ value: Bool?, key: String, domain: String)
}

struct SystemPreferenceStore: PreferenceStore {
    func bool(_ key: String, domain: String) -> Bool? {
        var exists: DarwinBoolean = false
        let value = CFPreferencesGetAppBooleanValue(key as CFString, domain as CFString, &exists)
        return exists.boolValue ? value : nil
    }

    func set(_ value: Bool?, key: String, domain: String) {
        CFPreferencesSetAppValue(key as CFString, value.map { $0 ? kCFBooleanTrue : kCFBooleanFalse }, domain as CFString)
        CFPreferencesAppSynchronize(domain as CFString)
    }
}

struct PresentationOptions: Codable, Equatable {
    var hideDesktopIcons = true
    var hideDock = true
    var keepAwake = true
    /// Names of Shortcuts to run when switching on / off. Empty means none.
    var onShortcut = ""
    var offShortcut = ""
}

/// What was changed when Presentation Mode went on, so exactly that can be undone.
struct PresentationSnapshot: Codable, Equatable {
    struct Change: Codable, Equatable {
        /// The value before we touched it. Nil means the key did not exist.
        var previous: Bool?
    }
    var desktopIcons: Change?
    var dock: Change?
    var keptAwake = false
    var offShortcut = ""
}

enum PresentationLogic {
    struct Setting {
        let domain: String
        let key: String
        /// App to restart so the change shows.
        let process: String
        /// Value while presenting.
        let presenting: Bool
        /// What macOS assumes when the key is missing.
        let fallback: Bool
    }

    static let desktopIcons = Setting(domain: "com.apple.finder", key: "CreateDesktop", process: "Finder", presenting: false, fallback: true)
    static let dock = Setting(domain: "com.apple.dock", key: "autohide", process: "Dock", presenting: true, fallback: false)

    /// Applies the options, touching only settings that are not already in the presenting state.
    /// Returns what to undo later and which apps need a restart now. `beforeChanging` gets the snapshot
    /// before the first write, so the caller can persist it first and a crash can still be undone.
    static func enter(
        _ options: PresentationOptions, store: PreferenceStore, beforeChanging: ((PresentationSnapshot) -> Void)? = nil
    ) -> (snapshot: PresentationSnapshot, restart: [String]) {
        var snapshot = PresentationSnapshot(keptAwake: options.keepAwake, offShortcut: options.offShortcut)
        var pending: [Setting] = []
        func plan(_ setting: Setting) -> PresentationSnapshot.Change? {
            let previous = store.bool(setting.key, domain: setting.domain)
            guard (previous ?? setting.fallback) != setting.presenting else { return nil }
            pending.append(setting)
            return .init(previous: previous)
        }
        if options.hideDesktopIcons { snapshot.desktopIcons = plan(desktopIcons) }
        if options.hideDock { snapshot.dock = plan(dock) }
        beforeChanging?(snapshot)
        for setting in pending { store.set(setting.presenting, key: setting.key, domain: setting.domain) }
        return (snapshot, pending.map(\.process))
    }

    /// Puts back every setting recorded in the snapshot. Returns the apps to restart.
    static func leave(_ snapshot: PresentationSnapshot, store: PreferenceStore) -> [String] {
        var restart: [String] = []
        func undo(_ change: PresentationSnapshot.Change?, _ setting: Setting) {
            guard let change else { return }
            store.set(change.previous, key: setting.key, domain: setting.domain)
            restart.append(setting.process)
        }
        undo(snapshot.desktopIcons, desktopIcons)
        undo(snapshot.dock, dock)
        return restart
    }

    /// Shortcut names from the output of `shortcuts list`.
    static func parseShortcutList(_ output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

@MainActor
final class PresentationController: ObservableObject {
    static let shared = PresentationController()
    private static let snapshotKey = "mac.presentation.snapshot"
    private static let optionsKey = "mac.presentation.options"
    private static let shortcutsTool = "/usr/bin/shortcuts"

    @Published private(set) var isOn = false
    @Published private(set) var error: String?
    @Published var options: PresentationOptions {
        didSet { defaults.set(try? JSONEncoder().encode(options), forKey: Self.optionsKey) }
    }

    private let defaults = UserDefaults.standard
    private let store: PreferenceStore = SystemPreferenceStore()
    private let assertion = PowerAssertion()
    private var snapshot: PresentationSnapshot?

    private init() {
        options = defaults.data(forKey: Self.optionsKey).flatMap { try? JSONDecoder().decode(PresentationOptions.self, from: $0) } ?? PresentationOptions()
        // A snapshot left behind means the app ended without restoring (crash, force quit);
        // `restoreIfInterrupted()` puts the Dock and desktop back at launch.
        snapshot = defaults.data(forKey: Self.snapshotKey).flatMap { try? JSONDecoder().decode(PresentationSnapshot.self, from: $0) }
    }

    /// The snapshot is written before any setting changes (it is the "dirty flag" and the undo data in one).
    /// If it is still there at launch, the last run ended mid-presentation: undo it now.
    func restoreIfInterrupted() {
        guard !isOn, let leftover = snapshot else { return }
        PresentationLogic.leave(leftover, store: store).forEach(restartApp)
        defaults.removeObject(forKey: Self.snapshotKey)
        snapshot = nil
    }

    func turnOn() {
        guard !isOn else { return }
        error = nil
        let (snapshot, restart) = PresentationLogic.enter(options, store: store) { [defaults] planned in
            defaults.set(try? JSONEncoder().encode(planned), forKey: Self.snapshotKey)
            defaults.synchronize()
        }
        self.snapshot = snapshot
        isOn = true
        restart.forEach(restartApp)
        if snapshot.keptAwake { holdAwake() }
        runShortcut(options.onShortcut)
    }

    /// Synchronous, so it is safe to call while the app is quitting.
    func turnOff() {
        guard isOn, let snapshot else { return }
        assertion.release()
        PresentationLogic.leave(snapshot, store: store).forEach(restartApp)
        defaults.removeObject(forKey: Self.snapshotKey)
        self.snapshot = nil
        isOn = false
        runShortcut(snapshot.offShortcut)
    }

    func availableShortcuts() async -> [String] {
        guard FileManager.default.isExecutableFile(atPath: Self.shortcutsTool),
              let result = try? await Shell.run(Self.shortcutsTool, ["list"]), result.succeeded else { return [] }
        return PresentationLogic.parseShortcutList(result.stdout).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private func holdAwake() {
        do {
            try assertion.hold(keepDisplayOn: true, reason: "Multitool Presentation Mode")
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Finder and the Dock relaunch themselves and pick up the changed setting.
    private func restartApp(_ name: String) {
        Task {
            do {
                try await Shell.run("/usr/bin/killall", [name])
            } catch {
                self.error = "Could not restart \(name): \(error.localizedDescription)"
            }
        }
    }

    /// Starts the Shortcut and does not wait for it.
    private func runShortcut(_ name: String) {
        guard !name.isEmpty else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Self.shortcutsTool)
        process.arguments = ["run", name]
        do {
            try process.run()
        } catch {
            self.error = "Could not run the Shortcut “\(name)”: \(error.localizedDescription)"
        }
    }
}
