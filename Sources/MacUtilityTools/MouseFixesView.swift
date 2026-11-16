import SwiftUI
import KitCore

struct MouseFixesView: View {
    @ObservedObject private var controller = MouseFixesController.shared
    @State private var lastDevice = "Scroll here to try it"
    @State private var monitor: Any?

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                if let error = controller.error { ErrorBanner(error) }
                if !controller.isTrusted && controller.settings.isActive {
                    AccessibilityNotice(reason: "macOS only lets an app change scroll events when it has Accessibility access. It is used to adjust the mouse wheel and for nothing else.") {
                        controller.recheckAccess()
                    }
                }
                tryIt
            }
        } sidebar: {
            OptionsPanel("Mouse wheel") {
                OptionRow("Reverse scroll direction") {
                    Toggle("Reverse scroll direction", isOn: $controller.settings.reverse).toggleStyle(.switch)
                }
                OptionRow("Speed  \(String(format: "%.1f×", controller.settings.speed))") {
                    Slider(value: $controller.settings.speed, in: ScrollMath.speedRange, step: 0.25).frame(width: 120)
                }
                OptionRow("Smooth scrolling") {
                    Toggle("Smooth scrolling", isOn: $controller.settings.smooth).toggleStyle(.switch)
                }
                OptionNote("Only wheel mice are changed. Trackpads and the Magic Mouse keep the system settings.")
            }
            OptionsPanel("Status") {
                Label(statusText, systemImage: controller.isRunning ? "checkmark.circle.fill" : "circle")
                    .font(.callout)
                    .foregroundStyle(controller.isRunning ? Color.green : Color.secondary)
                OptionNote("Settings are remembered and stay on after you leave this screen, until Multitool quits.")
            }
        }
        .onAppear {
            controller.recheckAccess()
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
                lastDevice = Self.describe(event)
                return event
            }
        }
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }

    private var statusText: String {
        if !controller.settings.isActive { return "Nothing switched on" }
        return controller.isRunning ? "Active" : "Waiting for Accessibility access"
    }

    static func describe(_ event: NSEvent) -> String {
        if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == MouseFixesController.syntheticMarker {
            return "Mouse wheel (smoothed)"
        }
        return event.hasPreciseScrollingDeltas ? "Trackpad or Magic Mouse (unchanged)" : "Mouse wheel"
    }

    private var tryIt: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Try it").font(.headline)
                Spacer()
                Text(lastDevice).font(.callout).foregroundStyle(.secondary)
            }
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(1...120, id: \.self) { row in
                        Text("Line \(row)  " + String(repeating: "· ", count: 60))
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(row % 10 == 0 ? Color.primary : Color.secondary)
                    }
                }
                .padding(8)
            }
            .background(Theme.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
    }
}
