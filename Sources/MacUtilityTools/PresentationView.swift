import SwiftUI
import KitCore

struct PresentationView: View {
    @ObservedObject private var controller = PresentationController.shared
    @State private var shortcuts: [String] = []

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                if let error = controller.error { ErrorBanner(error) }
                switchCard
            }
        } sidebar: {
            OptionsPanel("When it's on") {
                OptionRow("Hide desktop icons") { Toggle("Hide desktop icons", isOn: $controller.options.hideDesktopIcons).toggleStyle(.switch) }
                OptionRow("Hide the Dock") { Toggle("Hide the Dock", isOn: $controller.options.hideDock).toggleStyle(.switch) }
                OptionRow("Keep Mac and display awake") { Toggle("Keep awake", isOn: $controller.options.keepAwake).toggleStyle(.switch) }
                OptionNote("Finder and the Dock restart briefly to apply this. Open Finder windows close and reopen.")
            }
            .disabled(controller.isOn)
            OptionsPanel("Shortcuts", subtitle: "Optional, for example one that sets a Focus") {
                OptionRow("When turning on") { shortcutPicker($controller.options.onShortcut) }
                OptionRow("When turning off") { shortcutPicker($controller.options.offShortcut) }
            }
            .disabled(controller.isOn)
        }
        .task { shortcuts = await controller.availableShortcuts() }
    }

    private var switchCard: some View {
        VStack(spacing: 14) {
            Image(systemName: controller.isOn ? "rectangle.inset.filled.and.person.filled" : "rectangle.on.rectangle")
                .font(.system(size: 54, weight: .light))
                .foregroundStyle(controller.isOn ? Color.accentColor : Color.secondary)
            Text(controller.isOn ? "Presentation Mode is on" : "Presentation Mode is off").font(.title2.weight(.semibold))
            Text(controller.isOn
                 ? "Switch it off to put your icons, Dock and sleep behaviour back exactly as they were. Quitting Multitool does the same."
                 : "One switch before you share your screen.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
            Toggle("Presentation Mode", isOn: Binding(
                get: { controller.isOn },
                set: { $0 ? controller.turnOn() : controller.turnOff() }
            ))
            .toggleStyle(.switch).controlSize(.large).labelsHidden()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
    }

    private func shortcutPicker(_ selection: Binding<String>) -> some View {
        Picker("Shortcut", selection: selection) {
            Text("None").tag("")
            // Keep a saved name selectable even if the list has not loaded or it was renamed.
            ForEach(Array(Set(shortcuts + [selection.wrappedValue])).filter { !$0.isEmpty }.sorted(), id: \.self) { Text($0).tag($0) }
        }
        .frame(maxWidth: 150)
    }
}
