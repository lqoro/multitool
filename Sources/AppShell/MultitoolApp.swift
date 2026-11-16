import SwiftUI
import KitCore

/// Entry point used by the executable target: `MultitoolApp.launch { allTools }`.
public enum MultitoolApp {
    /// Builds the tool list, starts the app and never returns. `onQuit` runs when the app terminates.
    public static func launch(tools: @escaping @MainActor () -> [Tool], onQuit: (() -> Void)? = nil) {
        MainActor.assumeIsolated {
            var list = tools()
            #if DEBUG
            if list.isEmpty { list = SampleTools.all }
            #endif
            ShellRuntime.shared = ShellRuntime(tools: list, onQuit: onQuit)
            ShellApp.main()
        }
    }
}

struct ShellApp: App {
    static let mainWindowID = "main"

    @NSApplicationDelegateAdaptor(ShellAppDelegate.self) private var delegate
    private let runtime = ShellRuntime.shared!

    var body: some Scene {
        Window("Multitool", id: Self.mainWindowID) {
            RootView()
                .environmentObject(runtime.model)
                .frame(minWidth: 960, minHeight: 640)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1180, height: 780)
        .commands { ShellCommands(model: runtime.model, runtime: runtime) }

        Settings {
            SettingsView(hotkey: runtime.hotkey)
        }
    }
}

final class ShellAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when the binary runs outside an .app bundle (swift run); harmless inside one.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        ShellRuntime.shared?.start()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { ShellRuntime.shared?.presentMainWindow() }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard Shell.hasLiveProcesses else { return .terminateNow }
        // Stop child processes (SIGTERM, SIGKILL after 3 s) and give them a moment before quitting.
        Shell.terminateAll()
        Task { @MainActor in
            for _ in 0..<80 where Shell.hasLiveProcesses { try? await Task.sleep(for: .milliseconds(50)) }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        ShellRuntime.shared?.stop()
    }
}
