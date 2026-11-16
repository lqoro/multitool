import SwiftUI
import KitCore

@MainActor
private final class HiddenSettingsModel: ObservableObject {
    @Published var stored: [String: PrefValue] = [:]
    /// Changes the user made but has not applied yet.
    @Published var drafts: [String: SettingChange] = [:]
    @Published var isApplying = false
    @Published var error: String?
    @Published var message: String?
    @Published var pending: PendingAction?

    func reload() {
        Task {
            var values: [String: PrefValue] = [:]
            var failures: [String] = []
            for domain in Set(HiddenSettings.catalog.map(\.domain)) {
                do {
                    let result = try await Shell.run(HiddenSettings.defaults, HiddenSettings.exportArguments(domain: domain))
                    // A domain that was never written exports as an empty plist or fails; both mean "all defaults".
                    let plist = result.succeeded ? HiddenSettings.parseExport(Data(result.stdout.utf8)) : [:]
                    for setting in HiddenSettings.catalog where setting.domain == domain {
                        values[setting.id] = HiddenSettings.storedValue(setting, in: plist)
                    }
                } catch {
                    failures.append("\(domain): \(error.localizedDescription)")
                }
            }
            stored = values
            error = failures.isEmpty ? nil : "Could not read some settings:\n" + failures.joined(separator: "\n")
        }
    }

    /// Value as it will be after pending changes.
    func effective(_ setting: HiddenSetting) -> PrefValue? {
        switch drafts[setting.id] {
        case .write(let value)?: value
        case .restoreDefault?: nil
        case nil: stored[setting.id]
        }
    }

    func set(_ setting: HiddenSetting, _ change: SettingChange) {
        let current: SettingChange = stored[setting.id].map { .write($0) } ?? .restoreDefault
        if change == current { drafts[setting.id] = nil } else { drafts[setting.id] = change }
        message = nil
    }

    var changedSettings: [HiddenSetting] { HiddenSettings.catalog.filter { drafts[$0.id] != nil } }

    func requestApply() {
        let settings = changedSettings
        guard !settings.isEmpty else { return }
        let restarts = HiddenSettings.restarts(for: settings)
        let lines = settings.map { setting -> String in
            let args = HiddenSettings.arguments(for: setting, change: drafts[setting.id]!)
            return "defaults " + args.joined(separator: " ")
        }
        let restartNote = restarts.isEmpty ? "" : "\n\nThen restarts \(restarts.map(\.rawValue).joined(separator: ", ")) so the change shows. Open Finder windows reopen."
        pending = PendingAction(
            title: "Apply \(settings.count) \(settings.count == 1 ? "change" : "changes")?",
            message: lines.joined(separator: "\n") + restartNote + "\n\nUse Restore Default to undo any of them.",
            confirmLabel: "Apply",
            isDestructive: false
        ) { [weak self] in self?.apply(settings) }
    }

    func discard() { drafts = [:] }

    private func apply(_ settings: [HiddenSetting]) {
        isApplying = true
        error = nil
        Task {
            var failures: [String] = []
            var applied: [HiddenSetting] = []
            for setting in settings {
                guard let change = drafts[setting.id] else { continue }
                do {
                    let result = try await Shell.run(HiddenSettings.defaults, HiddenSettings.arguments(for: setting, change: change))
                    // Deleting a key that is not there is not an error for us.
                    if !result.succeeded && change != .restoreDefault { throw ToolError(result.errorTail) }
                    applied.append(setting)
                    drafts[setting.id] = nil
                } catch {
                    failures.append("\(setting.title): \(error.localizedDescription)")
                }
            }
            for process in HiddenSettings.restarts(for: applied) {
                _ = try? await Shell.run(HiddenSettings.killall, HiddenSettings.killallArguments(process))
            }
            error = failures.isEmpty ? nil : failures.joined(separator: "\n")
            if !applied.isEmpty { message = "Applied \(applied.count) \(applied.count == 1 ? "change" : "changes")." }
            isApplying = false
            reload()
        }
    }
}

struct HiddenSettingsView: View {
    @StateObject private var model = HiddenSettingsModel()
    @State private var group = HiddenSettings.groups[0]

    var body: some View {
        ToolLayout {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Group", selection: $group) {
                    ForEach(HiddenSettings.groups, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(HiddenSettings.catalog.filter { $0.group == group }) { SettingRow(setting: $0, model: model) }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .card()
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(model.drafts.count)").font(.system(size: 30, weight: .bold, design: .rounded))
                        Text(model.drafts.count == 1 ? "change to apply" : "changes to apply").foregroundStyle(.secondary)
                    }
                    ForEach(model.changedSettings) { Text("• \($0.title)").font(.caption).lineLimit(1) }
                    HStack {
                        Button("Discard") { model.discard() }.disabled(model.drafts.isEmpty || model.isApplying)
                        Spacer()
                        Button("Apply…") { model.requestApply() }
                            .buttonStyle(.borderedProminent).disabled(model.drafts.isEmpty || model.isApplying)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
                if let message = model.message { ResultBanner(message, urls: []) }
                if let error = model.error { ErrorBanner(error) }
                OptionNote("Changes are written with the defaults command. Restore Default removes the setting so macOS uses its own value again.")
                Spacer(minLength: 0)
            }
        }
        .confirms($model.pending)
        .onAppear { model.reload() }
    }
}

private struct SettingRow: View {
    let setting: HiddenSetting
    @ObservedObject var model: HiddenSettingsModel

    var body: some View {
        let value = model.effective(setting)
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(setting.title)
                    if model.drafts[setting.id] != nil {
                        Text("Pending").font(.caption2.weight(.semibold)).foregroundStyle(Color.accentColor)
                    }
                }
                if !setting.note.isEmpty { Text(setting.note).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 8)
            control(value)
            Menu {
                Button("Restore Default") { model.set(setting, .restoreDefault) }.disabled(value == nil)
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize()
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder private func control(_ value: PrefValue?) -> some View {
        switch setting.control {
        case .toggle:
            Toggle(setting.title, isOn: Binding(
                get: { HiddenSettings.isOn(setting, stored: value) },
                set: { model.set(setting, HiddenSettings.change(for: setting, on: $0)) }
            ))
            .toggleStyle(.switch).labelsHidden()
        case let .choice(options, defaultValue):
            let current = value ?? defaultValue
            Picker(setting.title, selection: Binding(
                get: { current },
                set: { model.set(setting, HiddenSettings.change(for: setting, choice: $0)) }
            )) {
                ForEach(options, id: \.value) { Text($0.label).tag($0.value) }
                if !options.contains(where: { $0.value == current }) { Text("Custom").tag(current) }
            }
            .labelsHidden().fixedSize()
        case .folder:
            Button(folderTitle(value)) {
                if let url = Files.pick(multiple: false, folders: true, files: false).first {
                    model.set(setting, .write(.string(url.path)))
                }
            }
            .lineLimit(1)
        }
    }

    private func folderTitle(_ value: PrefValue?) -> String {
        if case let .string(path)? = value { return URL(fileURLWithPath: (path as NSString).expandingTildeInPath).lastPathComponent }
        return "Desktop"
    }
}
