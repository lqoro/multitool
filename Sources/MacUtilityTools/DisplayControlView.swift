import SwiftUI
import KitCore

struct DisplayControlView: View {
    @ObservedObject private var controller = DisplayController.shared

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                if let error = controller.error { ErrorBanner(error) }
                if controller.displays.isEmpty {
                    VStack(spacing: 10) {
                        if controller.isRefreshing {
                            ProgressView()
                            Text("Looking for displays…").foregroundStyle(.secondary)
                        } else {
                            Image(systemName: "display").font(.system(size: 44, weight: .light)).foregroundStyle(.secondary)
                            Text("No displays found").foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .card()
                } else {
                    ScrollView {
                        VStack(spacing: Theme.spacing) {
                            ForEach(controller.displays) { DisplayCard(display: $0, controller: controller) }
                        }
                    }
                }
            }
        } sidebar: {
            OptionsPanel("Displays") {
                HStack {
                    Button("Refresh") { controller.refresh() }.disabled(controller.isRefreshing)
                    if controller.isRefreshing { ProgressView().controlSize(.small) }
                    Spacer()
                }
                .controlSize(.small)
                OptionRow("Restore levels at launch") {
                    Toggle("Restore levels at launch", isOn: $controller.restoreOnLaunch).toggleStyle(.switch)
                }
                OptionNote("Click Refresh after plugging in a monitor.")
            }
            OptionsPanel("How it works") {
                OptionNote("External monitors are adjusted over DDC/CI through the video cable. Some monitors ship with DDC/CI switched off in their own menu, and some docks and adapters don't pass it through.")
                OptionNote("Monitors without DDC get software dimming instead: the picture is darkened, the backlight is not. It is undone when Multitool quits.")
            }
        }
        .onAppear { controller.loadOnce() }
    }
}

private struct DisplayCard: View {
    let display: DisplayEntry
    let controller: DisplayController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: display.isBuiltIn ? "laptopcomputer" : "display").foregroundStyle(.secondary)
                Text(display.name).font(.headline)
                Spacer()
                Text(methodLabel).font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Theme.inset, in: Capsule())
            }
            slider("Brightness", symbol: "sun.max", value: display.brightness,
                   range: display.method == .software ? SoftwareDimmer.minimumLevel...1 : 0...1) {
                controller.setBrightness($0, for: display.id)
            }
            if let contrast = display.contrast {
                slider("Contrast", symbol: "circle.lefthalf.filled", value: contrast, range: 0...1) { controller.setContrast($0, for: display.id) }
            }
            if let volume = display.volume {
                slider("Volume", symbol: "speaker.wave.2", value: volume, range: 0...1) { controller.setVolume($0, for: display.id) }
            }
            if display.method == .software {
                OptionNote("This monitor didn't answer DDC/CI, so brightness is dimmed in software. Contrast and volume aren't available.")
            } else if display.method == .ddc && (display.contrast == nil || display.volume == nil) {
                OptionNote("Controls the monitor doesn't report are hidden.")
            }
        }
        .card()
    }

    private var methodLabel: String {
        switch display.method {
        case .system: "Built-in control"
        case .ddc: "DDC/CI"
        case .software: "Software dimming"
        }
    }

    private func slider(_ title: String, symbol: String, value: Double, range: ClosedRange<Double>, set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 10) {
            Label(title, systemImage: symbol).frame(width: 120, alignment: .leading)
            Slider(value: Binding(get: { value }, set: set), in: range)
            Text("\(Int((value * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
        }
        .font(.callout)
    }
}
