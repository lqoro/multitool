import AppKit
import Carbon.HIToolbox
import KitCore

/// Long-lived app objects: the window model, the global shortcut and the quick launcher.
@MainActor
final class ShellRuntime {
    static var shared: ShellRuntime?

    let model: ShellModel
    let hotkey: HotkeyService
    private(set) var launcher: LauncherPanelController!
    private let onQuit: (() -> Void)?
    private var keyMonitor: Any?
    /// SwiftUI's action for reopening the main window after it was closed. Captured by the menu commands.
    var openMainWindowAction: (() -> Void)?

    init(tools: [Tool], onQuit: (() -> Void)?) {
        let model = ShellModel(tools: tools)
        self.model = model
        self.onQuit = onQuit
        var launcherRef: LauncherPanelController?
        hotkey = HotkeyService { launcherRef?.toggle() }
        launcher = LauncherPanelController(model: model) { [weak self] id in
            self?.model.open(id)
            self?.presentMainWindow()
        }
        launcherRef = launcher
        model.presentMainWindow = { [weak self] in self?.presentMainWindow() }
    }

    func start() {
        hotkey.apply()
        installEscapeMonitor()
    }

    func stop() {
        hotkey.shutdown()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        onQuit?()
    }

    func presentMainWindow() {
        if let window = mainWindow {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else {
            openMainWindowAction?()
        }
        NSApp.activate()
    }

    private var mainWindow: NSWindow? {
        NSApp.windows.first { isMainWindow($0) }
    }

    private func isMainWindow(_ window: NSWindow) -> Bool {
        window.identifier?.rawValue.hasPrefix(ShellApp.mainWindowID) == true
    }

    /// Esc on a tool screen goes back home, unless a text field, sheet or another window has the keyboard.
    private func installEscapeMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self,
                  event.keyCode == UInt16(kVK_Escape),
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty,
                  !self.model.isHome,
                  let window = NSApp.keyWindow, self.isMainWindow(window),
                  window.attachedSheet == nil,
                  !(window.firstResponder is NSText), !(window.firstResponder is NSTextField)
            else { return event }
            self.model.goHome()
            return nil
        }
    }
}
