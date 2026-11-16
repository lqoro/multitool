import Foundation

/// A value stored with `defaults write`.
enum PrefValue: Equatable, Hashable {
    case bool(Bool), float(Double), string(String)

    /// Reads a value from a decoded preferences plist. Numbers stored as 0/1 count as booleans
    /// when `asBool` is set.
    static func from(_ object: Any?, asBool: Bool) -> PrefValue? {
        switch object {
        case let number as NSNumber:
            if asBool || CFGetTypeID(number) == CFBooleanGetTypeID() { return .bool(number.boolValue) }
            return .float(number.doubleValue)
        case let text as String:
            if asBool { return ["1", "yes", "true"].contains(text.lowercased()) ? .bool(true) : .bool(false) }
            return .string(text)
        default:
            return nil
        }
    }

    var writeArguments: [String] {
        switch self {
        case .bool(let value): ["-bool", value ? "true" : "false"]
        case .float(let value): ["-float", String(value)]
        case .string(let value): ["-string", value]
        }
    }
}

struct HiddenSetting: Identifiable {
    enum Restart: String { case dock = "Dock", finder = "Finder", systemUIServer = "SystemUIServer" }

    enum Control {
        /// A switch. `invert` shows ON when the stored value is false.
        case toggle(defaultValue: Bool, invert: Bool)
        case choice([(label: String, value: PrefValue)], defaultValue: PrefValue)
        case folder
    }

    let group: String
    let title: String
    let note: String
    let domain: String
    let key: String
    let control: Control
    let restart: Restart?
    var id: String { "\(domain)/\(key)" }

    var isBool: Bool { if case .toggle = control { true } else { false } }
}

/// What applying a change does: write a value or delete the key to return to the macOS default.
enum SettingChange: Equatable {
    case write(PrefValue)
    case restoreDefault
}

enum HiddenSettings {
    static let defaults = "/usr/bin/defaults"
    static let killall = "/usr/bin/killall"
    static let groups = ["Dock", "Finder", "Screenshots", "Files", "TextEdit"]

    static let catalog: [HiddenSetting] = [
        HiddenSetting(group: "Dock", title: "Delay before a hidden Dock appears", note: "Shorter feels snappier.",
                      domain: "com.apple.dock", key: "autohide-delay",
                      control: .choice([("None", .float(0)), ("Short", .float(0.1)), ("Standard", .float(0.5)), ("Long", .float(1))], defaultValue: .float(0.5)),
                      restart: .dock),
        HiddenSetting(group: "Dock", title: "Dock slide animation", note: "How long showing and hiding the Dock takes.",
                      domain: "com.apple.dock", key: "autohide-time-modifier",
                      control: .choice([("Instant", .float(0)), ("Fast", .float(0.25)), ("Standard", .float(0.5)), ("Slow", .float(1))], defaultValue: .float(0.5)),
                      restart: .dock),
        HiddenSetting(group: "Dock", title: "Show only open apps", note: "Hides pinned apps that are not running.",
                      domain: "com.apple.dock", key: "static-only", control: .toggle(defaultValue: false, invert: false), restart: .dock),
        HiddenSetting(group: "Dock", title: "Dim icons of hidden apps", note: "Apps hidden with ⌘H look translucent.",
                      domain: "com.apple.dock", key: "showhidden", control: .toggle(defaultValue: false, invert: false), restart: .dock),
        HiddenSetting(group: "Dock", title: "Scroll on an icon to show its windows", note: "Scroll up on a Dock icon for its windows.",
                      domain: "com.apple.dock", key: "scroll-to-open", control: .toggle(defaultValue: false, invert: false), restart: .dock),
        HiddenSetting(group: "Dock", title: "Minimize effect", note: "Suck is only available here.",
                      domain: "com.apple.dock", key: "mineffect",
                      control: .choice([("Genie", .string("genie")), ("Scale", .string("scale")), ("Suck", .string("suck"))], defaultValue: .string("genie")),
                      restart: .dock),

        HiddenSetting(group: "Finder", title: "Show hidden files", note: "Same as ⌘⇧. but stays on.",
                      domain: "com.apple.finder", key: "AppleShowAllFiles", control: .toggle(defaultValue: false, invert: false), restart: .finder),
        HiddenSetting(group: "Finder", title: "Show full path in window title", note: "",
                      domain: "com.apple.finder", key: "_FXShowPosixPathInTitle", control: .toggle(defaultValue: false, invert: false), restart: .finder),
        HiddenSetting(group: "Finder", title: "Show path bar", note: "",
                      domain: "com.apple.finder", key: "ShowPathbar", control: .toggle(defaultValue: false, invert: false), restart: .finder),
        HiddenSetting(group: "Finder", title: "Show status bar", note: "",
                      domain: "com.apple.finder", key: "ShowStatusBar", control: .toggle(defaultValue: false, invert: false), restart: .finder),
        HiddenSetting(group: "Finder", title: "Add a Quit Finder menu item", note: "",
                      domain: "com.apple.finder", key: "QuitMenuItem", control: .toggle(defaultValue: false, invert: false), restart: .finder),
        HiddenSetting(group: "Finder", title: "Warn when changing a file extension", note: "",
                      domain: "com.apple.finder", key: "FXEnableExtensionChangeWarning", control: .toggle(defaultValue: true, invert: false), restart: .finder),
        HiddenSetting(group: "Finder", title: "Hide desktop icons", note: "Files stay in the Desktop folder.",
                      domain: "com.apple.finder", key: "CreateDesktop", control: .toggle(defaultValue: true, invert: true), restart: .finder),

        HiddenSetting(group: "Screenshots", title: "File format", note: "",
                      domain: "com.apple.screencapture", key: "type",
                      control: .choice([("PNG", .string("png")), ("JPEG", .string("jpg")), ("HEIC", .string("heic")), ("PDF", .string("pdf")), ("TIFF", .string("tiff"))], defaultValue: .string("png")),
                      restart: .systemUIServer),
        HiddenSetting(group: "Screenshots", title: "Save location", note: "Default is the Desktop.",
                      domain: "com.apple.screencapture", key: "location", control: .folder, restart: .systemUIServer),
        HiddenSetting(group: "Screenshots", title: "Window shadow", note: "Shadow around window screenshots.",
                      domain: "com.apple.screencapture", key: "disable-shadow", control: .toggle(defaultValue: false, invert: true), restart: .systemUIServer),
        HiddenSetting(group: "Screenshots", title: "Floating thumbnail", note: "Preview in the corner after a capture.",
                      domain: "com.apple.screencapture", key: "show-thumbnail", control: .toggle(defaultValue: true, invert: false), restart: .systemUIServer),
        HiddenSetting(group: "Screenshots", title: "Date and time in file names", note: "",
                      domain: "com.apple.screencapture", key: "include-date", control: .toggle(defaultValue: true, invert: false), restart: .systemUIServer),

        HiddenSetting(group: "Files", title: "No .DS_Store on network drives", note: "",
                      domain: "com.apple.desktopservices", key: "DSDontWriteNetworkStores", control: .toggle(defaultValue: false, invert: false), restart: .finder),
        HiddenSetting(group: "Files", title: "No .DS_Store on USB drives", note: "",
                      domain: "com.apple.desktopservices", key: "DSDontWriteUSBStores", control: .toggle(defaultValue: false, invert: false), restart: .finder),
        HiddenSetting(group: "Files", title: "Show all file extensions", note: "",
                      domain: "NSGlobalDomain", key: "AppleShowAllExtensions", control: .toggle(defaultValue: false, invert: false), restart: .finder),
        HiddenSetting(group: "Files", title: "Save new documents to this Mac, not iCloud", note: "Applies to apps opened afterwards.",
                      domain: "NSGlobalDomain", key: "NSDocumentSaveNewDocumentsToCloud", control: .toggle(defaultValue: true, invert: true), restart: nil),
        HiddenSetting(group: "Files", title: "Expanded save dialogs", note: "Applies to apps opened afterwards.",
                      domain: "NSGlobalDomain", key: "NSNavPanelExpandedStateForSaveMode", control: .toggle(defaultValue: false, invert: false), restart: nil),
        HiddenSetting(group: "Files", title: "Don't offer new disks for Time Machine", note: "",
                      domain: "com.apple.TimeMachine", key: "DoNotOfferNewDisksForBackup", control: .toggle(defaultValue: false, invert: false), restart: nil),

        HiddenSetting(group: "TextEdit", title: "New documents as plain text", note: "Takes effect the next time TextEdit opens.",
                      domain: "com.apple.TextEdit", key: "RichText", control: .toggle(defaultValue: true, invert: true), restart: nil),
        HiddenSetting(group: "TextEdit", title: "Start with a blank document", note: "Instead of the open dialog.",
                      domain: "com.apple.TextEdit", key: "NSShowAppCentricOpenPanelInsteadOfUntitledFile", control: .toggle(defaultValue: true, invert: true), restart: nil),
    ]

    static func exportArguments(domain: String) -> [String] { ["export", domain, "-"] }

    static func arguments(for setting: HiddenSetting, change: SettingChange) -> [String] {
        switch change {
        case .write(let value): ["write", setting.domain, setting.key] + value.writeArguments
        case .restoreDefault: ["delete", setting.domain, setting.key]
        }
    }

    static func killallArguments(_ restart: HiddenSetting.Restart) -> [String] { [restart.rawValue] }

    /// Decodes `defaults export <domain> -` output.
    static func parseExport(_ data: Data) -> [String: Any] {
        (try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]) ?? [:]
    }

    /// The stored value of `setting`, or nil when the key is not set (macOS default).
    static func storedValue(_ setting: HiddenSetting, in domain: [String: Any]) -> PrefValue? {
        PrefValue.from(domain[setting.key], asBool: setting.isBool)
    }

    /// Whether the switch for a toggle setting shows ON.
    static func isOn(_ setting: HiddenSetting, stored: PrefValue?) -> Bool {
        guard case let .toggle(defaultValue, invert) = setting.control else { return false }
        let value: Bool
        if case let .bool(stored)? = stored { value = stored } else { value = defaultValue }
        return value != invert
    }

    /// The change that makes a toggle show `on`. Matching the default deletes the key.
    static func change(for setting: HiddenSetting, on: Bool) -> SettingChange {
        guard case let .toggle(defaultValue, invert) = setting.control else { return .restoreDefault }
        let value = on != invert
        return value == defaultValue ? .restoreDefault : .write(.bool(value))
    }

    /// The change that selects `value` for a choice setting. Choosing the default deletes the key.
    static func change(for setting: HiddenSetting, choice value: PrefValue) -> SettingChange {
        guard case let .choice(_, defaultValue) = setting.control else { return .write(value) }
        return value == defaultValue ? .restoreDefault : .write(value)
    }

    /// Processes to restart after applying `settings`, each once, in a stable order.
    static func restarts(for settings: [HiddenSetting]) -> [HiddenSetting.Restart] {
        let needed = Set(settings.compactMap(\.restart))
        return [.dock, .finder, .systemUIServer].filter(needed.contains)
    }
}
