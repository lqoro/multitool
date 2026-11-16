import SwiftUI
import KitCore

/// Menu bar: a Tools menu (navigation plus every tool by category) and a trimmed Help menu.
struct ShellCommands: Commands {
    @ObservedObject var model: ShellModel
    let runtime: ShellRuntime
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        // Lets the quick launcher and Dock reopen the window after it was closed.
        let _ = captureOpenWindow()

        CommandGroup(replacing: .newItem) {}

        CommandMenu("Tools") {
            Button("All Tools") { show { model.goHome() } }
                .keyboardShortcut("0", modifiers: .command)
            Button("Back") { model.goHome() }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(model.isHome)
            Divider()
            Button("Find Tool") { show { model.focusSearch() } }
                .keyboardShortcut("f", modifiers: .command)
            Button("Quick Launcher…") { runtime.launcher.show() }
                .keyboardShortcut("k", modifiers: .command)
            if let tool = model.currentTool {
                Button(model.isFavourite(tool.id) ? "Remove \(tool.name) from Favourites" : "Add \(tool.name) to Favourites") {
                    model.toggleFavourite(tool.id)
                }
                .keyboardShortcut("d", modifiers: .command)
            }
            Divider()
            ForEach(model.visibleCategoriesForMenu) { category in
                Menu(category.title) {
                    ForEach(model.tools(in: category)) { tool in
                        Button(tool.name) { show { model.open(tool.id) } }
                    }
                }
            }
        }

        CommandGroup(replacing: .help) {
            Button("Keyboard Shortcuts") { ShortcutsAlert.show() }
            Button("Open Output Folder") {
                let folder = AppSettings.shared.outputRoot.appendingPathComponent(Output.appFolderName, isDirectory: true)
                let target = FileManager.default.fileExists(atPath: folder.path) ? folder : AppSettings.shared.outputRoot
                NSWorkspace.shared.open(target)
            }
        }
    }

    private func captureOpenWindow() {
        let action = openWindow
        runtime.openMainWindowAction = { action(id: ShellApp.mainWindowID) }
    }

    private func show(_ change: () -> Void) {
        change()
        runtime.presentMainWindow()
    }
}

extension ShellModel {
    /// Every category that has at least one tool, in the standard order.
    var visibleCategoriesForMenu: [ToolCategory] {
        ToolCategory.allCases.filter { !tools(in: $0).isEmpty }
    }
}

private enum ShortcutsAlert {
    @MainActor
    static func show() {
        let alert = NSAlert()
        alert.messageText = "Keyboard Shortcuts"
        alert.informativeText = """
        \(HotkeyService.displayName)  Quick launcher from any app
        ⌘K  Quick launcher inside Multitool
        ⌘F  Search tools
        ⌘[ or Esc  Back to all tools
        ⌘D  Favourite the open tool
        ⌘0  Show all tools
        ⌘,  Settings
        """
        alert.runModal()
    }
}
