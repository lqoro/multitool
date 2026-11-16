import Carbon.HIToolbox
import Foundation
import os

/// A system-wide keyboard shortcut registered through Carbon, which needs no Accessibility permission.
final class GlobalHotKey {
    private static let signature: OSType = 0x4D54_4C4B  // "MTLK"

    var onPress: (() -> Void)?
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    /// Registers the shortcut. Returns false if the system refused it.
    func register(keyCode: Int, modifiers: Int) -> Bool {
        guard hotKeyRef == nil else { return true }
        guard installHandlerIfNeeded() else { return false }
        let id = EventHotKeyID(signature: Self.signature, id: 1)
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), id, GetApplicationEventTarget(), 0, &hotKeyRef)
        return status == noErr && hotKeyRef != nil
    }

    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
    }

    private func installHandlerIfNeeded() -> Bool {
        guard handlerRef == nil else { return true }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return OSStatus(eventNotHandledErr) }
            let hotKey = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { hotKey.onPress?() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handlerRef)
        return status == noErr
    }
}

/// The quick-launcher shortcut (⌃⌥Space) and its on/off preference.
@MainActor
final class HotkeyService: ObservableObject {
    enum Status { case off, active, unavailable }

    static let displayName = "⌃⌥Space"
    private static let enabledKey = "shell.hotkeyEnabled"
    private static let log = Logger(subsystem: "Multitool", category: "hotkey")

    @Published var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.enabledKey)
            apply()
        }
    }
    @Published private(set) var status: Status = .off

    private let defaults: UserDefaults
    private let hotKey = GlobalHotKey()

    init(defaults: UserDefaults = .standard, onPress: @escaping () -> Void) {
        self.defaults = defaults
        isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        hotKey.onPress = onPress
    }

    /// Registers or releases the shortcut to match the preference.
    func apply() {
        guard isEnabled else {
            hotKey.unregister()
            status = .off
            return
        }
        if hotKey.register(keyCode: kVK_Space, modifiers: controlKey | optionKey) {
            status = .active
            Self.log.notice("Quick launcher shortcut registered")
        } else {
            status = .unavailable
            Self.log.error("Quick launcher shortcut could not be registered")
        }
    }

    func shutdown() {
        hotKey.unregister()
    }
}
