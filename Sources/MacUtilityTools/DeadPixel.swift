import SwiftUI
import KitCore

struct TestColor: Equatable {
    let name: String
    let red: Double, green: Double, blue: Double
    let tip: String

    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }
    /// Whether overlay text should be dark to stay readable.
    var isLight: Bool { 0.299 * red + 0.587 * green + 0.114 * blue > 0.5 }
}

enum DeadPixelLogic {
    static let colors: [TestColor] = [
        TestColor(name: "Black", red: 0, green: 0, blue: 0, tip: "Stuck pixels glow as coloured dots. Turn brightness up and check the edges for backlight bleed."),
        TestColor(name: "White", red: 1, green: 1, blue: 1, tip: "Dead pixels show as dark dots. Also look for uneven tint or dirt under the glass."),
        TestColor(name: "Red", red: 1, green: 0, blue: 0, tip: "A dark or off-colour dot means a red sub-pixel is not lighting."),
        TestColor(name: "Green", red: 0, green: 1, blue: 0, tip: "A dark or off-colour dot means a green sub-pixel is not lighting."),
        TestColor(name: "Blue", red: 0, green: 0, blue: 1, tip: "A dark or off-colour dot means a blue sub-pixel is not lighting."),
        TestColor(name: "Gray", red: 0.5, green: 0.5, blue: 0.5, tip: "Mid gray shows uneven brightness, banding and faint stains best."),
        TestColor(name: "Cyan", red: 0, green: 1, blue: 1, tip: "Red dots here are red sub-pixels stuck on."),
        TestColor(name: "Magenta", red: 1, green: 0, blue: 1, tip: "Green dots here are green sub-pixels stuck on."),
        TestColor(name: "Yellow", red: 1, green: 1, blue: 0, tip: "Blue dots here are blue sub-pixels stuck on."),
    ]

    /// Moves through the colours in either direction, wrapping at both ends.
    static func step(_ index: Int, by delta: Int, count: Int = colors.count) -> Int {
        guard count > 0 else { return 0 }
        return ((index + delta) % count + count) % count
    }

    enum Action: Equatable { case next, previous, toggleTip, exit }

    /// What a key press does during the test.
    static func action(keyCode: UInt16, characters: String?) -> Action? {
        switch keyCode {
        case 53: return .exit                 // Esc
        case 124, 125, 49, 36: return .next   // right, down, space, return
        case 123, 126: return .previous       // left, up
        default: return characters?.lowercased() == "h" ? .toggleTip : nil
        }
    }
}

@MainActor
final class DeadPixelController: ObservableObject {
    static let shared = DeadPixelController()

    @Published private(set) var index = 0
    @Published private(set) var showsTip = true
    @Published private(set) var isRunning = false
    private let cover = ScreenCover()
    private var keyMonitor: Any?

    func start() {
        guard !isRunning else { return }
        index = 0
        showsTip = true
        isRunning = true
        cover.show { _ in DeadPixelCover(controller: self) }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let action = DeadPixelLogic.action(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers) else { return event }
            self.perform(action)
            return nil
        }
    }

    func perform(_ action: DeadPixelLogic.Action) {
        switch action {
        case .next: index = DeadPixelLogic.step(index, by: 1)
        case .previous: index = DeadPixelLogic.step(index, by: -1)
        case .toggleTip: showsTip.toggle()
        case .exit: stop()
        }
    }

    func stop() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        cover.hide()
        isRunning = false
    }
}

private struct DeadPixelCover: View {
    @ObservedObject var controller: DeadPixelController

    var body: some View {
        let test = DeadPixelLogic.colors[controller.index]
        ZStack(alignment: .bottom) {
            test.color
            if controller.showsTip {
                VStack(spacing: 4) {
                    Text("\(test.name)  ·  \(controller.index + 1) of \(DeadPixelLogic.colors.count)").font(.headline)
                    Text(test.tip)
                    Text("Click or → next   ← back   H hide this   Esc exit").font(.caption)
                }
                .multilineTextAlignment(.center)
                .foregroundStyle(test.isLight ? Color.black.opacity(0.55) : Color.white.opacity(0.55))
                .padding(.bottom, 48)
            }
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { controller.perform(.next) }
    }
}

struct DeadPixelView: View {
    @ObservedObject private var controller = DeadPixelController.shared

    var body: some View {
        ToolLayout {
            VStack(spacing: 14) {
                HStack(spacing: 0) {
                    ForEach(DeadPixelLogic.colors, id: \.name) { $0.color.frame(width: 34, height: 34) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.stroke))
                .accessibilityHidden(true)
                Text("Fill every display with one colour at a time").font(.title2.weight(.semibold))
                Text("\(NSScreen.screens.count == 1 ? "1 display" : "\(NSScreen.screens.count) displays") connected. All show the same colour together.")
                    .foregroundStyle(.secondary)
                Button("Start Test") { controller.start() }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .card()
        } sidebar: {
            OptionsPanel("Before you start") {
                OptionNote("Clean the screen first. Dust looks a lot like a dead pixel.")
                OptionNote("Dead pixels are dark dots on white. Stuck pixels are coloured dots on black or on another colour.")
                OptionNote("This only finds faulty pixels; it can't repair them.")
            }
            OptionsPanel("Keys") {
                OptionRow("Next colour") { Text("Click, →, Space").foregroundStyle(.secondary) }
                OptionRow("Previous colour") { Text("←").foregroundStyle(.secondary) }
                OptionRow("Hide the tip") { Text("H").foregroundStyle(.secondary) }
                OptionRow("Exit") { Text("Esc").foregroundStyle(.secondary) }
            }
        }
    }
}
