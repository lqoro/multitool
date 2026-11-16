import AppKit
import KitCore

@MainActor
final class UninstallModel: ObservableObject {
    @Published private(set) var apps: [AppBundle] = []
    @Published private(set) var appSizes: [String: Int64] = [:]
    @Published var app: AppBundle?
    @Published private(set) var leftovers: [Leftover] = []
    @Published private(set) var appSize: Int64 = 0
    @Published private(set) var isMeasuring = false
    /// Paths of leftovers the user unticked.
    @Published var kept = Set<String>()
    @Published private(set) var orphans: [OrphanGroup] = []
    @Published private(set) var isScanningOrphans = false
    @Published private(set) var hasScannedOrphans = false
    @Published var orphanSelection = Set<String>()
    @Published var error: String?
    @Published var message: String?
    @Published var pending: PendingAction?
    private let home = FileManager.default.homeDirectoryForCurrentUser
    private var measureTask: Task<Void, Never>?

    static let quitTimeout: Duration = .seconds(6)

    func loadApps() {
        Task {
            let found = await Task.detached { AppBundle.installed() }.value
            apps = found
        }
    }

    // MARK: Uninstall one app

    func select(_ app: AppBundle) {
        if let reason = Self.refusal(for: app) {
            error = reason
            return
        }
        self.app = app
        error = nil
        message = nil
        leftovers = []
        kept = []
        appSize = 0
        measureTask?.cancel()
        isMeasuring = true
        let home = home
        measureTask = Task {
            let result = await Task.detached(priority: .userInitiated) { () -> (Int64, [Leftover]) in
                let size = DiskSize.of(app.url)
                let installedIDs = Set(AppBundle.installed().compactMap { $0.bundleID?.lowercased() })
                let items = Leftovers.find(bundleID: app.bundleID, appName: app.name, home: home, installedIDs: installedIDs).map { item -> Leftover in
                    var sized = item
                    sized.size = DiskSize.of(item.url)
                    return sized
                }
                return (size, items.sorted { $0.size > $1.size })
            }.value
            guard !Task.isCancelled, self.app == app else { return }
            appSize = result.0
            leftovers = result.1
            kept = Set(result.1.filter { !$0.selectedByDefault }.map(\.id))
            isMeasuring = false
        }
    }

    /// Apps this tool will not remove.
    static func refusal(for app: AppBundle) -> String? {
        let path = app.url.resolvingSymlinksInPath().path
        if path.hasPrefix("/System/") { return "\(app.name) is part of macOS and cannot be removed." }
        if path == Bundle.main.bundleURL.resolvingSymlinksInPath().path { return "Multitool cannot uninstall itself." }
        return nil
    }

    var selectedLeftovers: [Leftover] { leftovers.filter { !kept.contains($0.id) } }
    var totalToRemove: Int64 { appSize + selectedLeftovers.reduce(0) { $0 + $1.size } }

    func toggle(_ item: Leftover) {
        if kept.contains(item.id) { kept.remove(item.id) } else { kept.insert(item.id) }
    }

    func requestUninstall() {
        guard let app else { return }
        let items = selectedLeftovers
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID ?? "").isEmpty
        let quitNote = running ? "\(app.name) is running and will be asked to quit first.\n\n" : ""
        pending = PendingAction(
            title: "Move \(app.name) and \(items.count) related \(items.count == 1 ? "item" : "items") to the Trash?",
            message: "\(quitNote)\(Files.formatBytes(totalToRemove)) in total. You can put everything back from the Trash until you empty it.",
            confirmLabel: "Move to Trash"
        ) { [weak self] in self?.uninstall(app, items.map(\.url)) }
    }

    private func uninstall(_ app: AppBundle, _ leftoverURLs: [URL]) {
        Task {
            if let bundleID = app.bundleID, !(await quit(bundleID)) {
                error = "\(app.name) did not quit. Quit it yourself, then try again."
                return
            }
            var failures: [String] = []
            do {
                try Output.trash(app.url)
            } catch {
                failures.append("\(app.name): \(error.localizedDescription) If the app belongs to another user or the App Store, drag it to the Trash in Finder.")
            }
            let result = trashAll(leftoverURLs)
            failures += result.failures
            error = failures.isEmpty ? nil : failures.joined(separator: "\n")
            message = failures.isEmpty ? "\(app.name) moved to the Trash with \(result.trashed.count) related items." : nil
            self.app = nil
            leftovers = []
            loadApps()
        }
    }

    /// Asks every running instance to quit and waits for them. True when none is left.
    private func quit(_ bundleID: String) async -> Bool {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        guard !running.isEmpty else { return true }
        running.forEach { $0.terminate() }
        let deadline = ContinuousClock.now + Self.quitTimeout
        while ContinuousClock.now < deadline {
            if running.allSatisfy(\.isTerminated) { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return running.allSatisfy(\.isTerminated)
    }

    // MARK: Leftovers of apps already removed

    func scanOrphans() {
        guard !isScanningOrphans else { return }
        isScanningOrphans = true
        orphans = []
        orphanSelection = []
        error = nil
        let home = home
        Task {
            // A failed launchctl leaves the set empty, which only means fewer groups are skipped.
            let loaded = Leftovers.parseLoadedLabels((try? await Shell.run("/bin/launchctl", ["list"]).stdout) ?? "")
            let groups = await Task.detached(priority: .userInitiated) { () -> [OrphanGroup] in
                let installed = Set(AppBundle.installed().compactMap { $0.bundleID?.lowercased() })
                return Leftovers.orphans(home: home, installed: installed, loadedLabels: loaded)
                    // LaunchServices also knows apps outside the usual folders.
                    .filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleID) == nil }
                    .map { group in
                        var sized = group
                        sized.items = group.items.map { var item = $0; item.size = DiskSize.of($0.url); return item }
                        return sized
                    }
                    .sorted { $0.totalSize > $1.totalSize }
            }.value
            orphans = groups
            isScanningOrphans = false
            hasScannedOrphans = true
        }
    }

    var selectedOrphanItems: [Leftover] {
        orphans.flatMap(\.items).filter { orphanSelection.contains($0.id) }
    }

    func setGroup(_ group: OrphanGroup, selected: Bool) {
        // "Select All" never ticks items that carry a warning (launch items).
        let ids = group.items.filter { $0.warning == nil }.map(\.id)
        if selected { orphanSelection.formUnion(ids) } else { orphanSelection.subtract(ids) }
    }

    func toggleOrphan(_ item: Leftover) {
        if orphanSelection.contains(item.id) { orphanSelection.remove(item.id) } else { orphanSelection.insert(item.id) }
    }

    func requestTrashOrphans() {
        let items = selectedOrphanItems
        guard !items.isEmpty else { return }
        let total = Files.formatBytes(items.reduce(0) { $0 + $1.size })
        pending = PendingAction(
            title: "Move \(items.count) leftover \(items.count == 1 ? "item" : "items") (\(total)) to the Trash?",
            message: "These belong to apps that are no longer installed. You can put them back from the Trash until you empty it.",
            confirmLabel: "Move to Trash"
        ) { [weak self] in self?.trashOrphans(items.map(\.url)) }
    }

    private func trashOrphans(_ urls: [URL]) {
        let result = trashAll(urls)
        error = result.failures.isEmpty ? nil : "Could not move to the Trash:\n" + result.failures.joined(separator: "\n")
        let gone = Set(result.trashed.map(\.path))
        orphanSelection.subtract(gone)
        orphans = orphans.compactMap { group in
            var copy = group
            copy.items.removeAll { gone.contains($0.id) }
            return copy.items.isEmpty ? nil : copy
        }
    }
}
