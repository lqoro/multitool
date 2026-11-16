import SwiftUI
import KitCore

enum CleanKeyboardLogic {
    static let durations = [30, 60, 120]
    /// Nothing may hold the keyboard longer than this, whatever is asked for.
    static let maximumSeconds = 120

    static func deadline(seconds: Int, from now: Date) -> Date {
        now.addingTimeInterval(TimeInterval(min(max(seconds, 1), maximumSeconds)))
    }

    /// Keys are dropped only strictly before the deadline, so a stalled timer can never
    /// leave the keyboard locked.
    static func shouldBlock(now: Date, deadline: Date) -> Bool {
        now < deadline
    }

    static func label(seconds: Int) -> String {
        seconds < 60 ? "\(seconds) seconds" : (seconds == 60 ? "1 minute" : "\(seconds / 60) minutes")
    }
}

@MainActor
final class CleanKeyboardController: ObservableObject {
    static let shared = CleanKeyboardController()
    /// keyDown, keyUp, flagsChanged and the system-defined type (14) that carries media keys.
    private static let blockedTypes: [CGEventType] = [.keyDown, .keyUp, .flagsChanged] + [CGEventType(rawValue: 14)].compactMap { $0 }

    @Published private(set) var deadline: Date?
    @Published var error: String?
    @Published private(set) var isTrusted = Accessibility.isTrusted

    private var tap: EventTap?
    private var timer: Timer?
    private let cover = ScreenCover()

    var isRunning: Bool { deadline != nil }

    func recheckAccess() { isTrusted = Accessibility.isTrusted }

    func start(seconds: Int, blackScreen: Bool) {
        guard !isRunning else { return }
        error = nil
        recheckAccess()
        let deadline = CleanKeyboardLogic.deadline(seconds: seconds, from: Date())
        guard let tap = EventTap(types: Self.blockedTypes, handler: { _, event in
            CleanKeyboardLogic.shouldBlock(now: Date(), deadline: deadline) ? nil : event
        }) else {
            isTrusted = false
            error = "macOS did not allow the keyboard to be paused. Give Multitool Accessibility access first."
            return
        }
        self.tap = tap
        self.deadline = deadline
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let deadline = self.deadline, Date() >= deadline else { return }
                self.stop()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        if blackScreen {
            cover.show { _ in CleanScreenCover(controller: self) }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        tap?.stop()
        tap = nil
        cover.hide()
        deadline = nil
    }
}

/// Solid black with a dim countdown; the Done button is the mouse escape.
private struct CleanScreenCover: View {
    @ObservedObject var controller: CleanKeyboardController

    var body: some View {
        ZStack {
            Color.black
            VStack(spacing: 18) {
                CleanCountdown(deadline: controller.deadline).font(.system(size: 64, weight: .thin, design: .rounded))
                Button("Done") { controller.stop() }.controlSize(.large)
            }
            .foregroundStyle(.white)
            .opacity(0.35)
        }
        .ignoresSafeArea()
    }
}

private struct CleanCountdown: View {
    let deadline: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            Text(Countdown.format(deadline.map { Countdown.remaining(until: $0, now: context.date) } ?? 0)).monospacedDigit()
        }
    }
}

struct CleanKeyboardView: View {
    @ObservedObject private var controller = CleanKeyboardController.shared
    @AppStorage("mac.cleankeyboard.seconds") private var seconds = 60
    @AppStorage("mac.cleankeyboard.black") private var blackScreen = false

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                if let error = controller.error { ErrorBanner(error) }
                if !controller.isTrusted {
                    AccessibilityNotice(reason: "macOS only lets an app ignore key presses when it has Accessibility access. It is used to drop keys during the timer and for nothing else.") {
                        controller.recheckAccess()
                    }
                }
                stage
            }
        } sidebar: {
            OptionsPanel("Pause the keyboard for") {
                Picker("Duration", selection: $seconds) {
                    ForEach(CleanKeyboardLogic.durations, id: \.self) { Text(CleanKeyboardLogic.label(seconds: $0)).tag($0) }
                }
                .pickerStyle(.radioGroup).labelsHidden()
                OptionRow("Black screen") { Toggle("Black screen", isOn: $blackScreen).toggleStyle(.switch) }
                OptionNote("Black screen turns every display black so dust and smudges stand out while you wipe.")
            }
            .disabled(controller.isRunning)
            OptionNote("The mouse and trackpad keep working, so you can always click Done. Typing comes back by itself when the timer ends. The power button and Touch ID can't be paused.")
        }
    }

    private var stage: some View {
        VStack(spacing: 14) {
            Image(systemName: controller.isRunning ? "keyboard.badge.ellipsis" : "keyboard")
                .font(.system(size: 54, weight: .light)).foregroundStyle(.secondary)
            if controller.isRunning {
                Text("Keyboard paused").font(.title2.weight(.semibold))
                CleanCountdown(deadline: controller.deadline).font(.system(size: 44, weight: .bold, design: .rounded))
                Button("Done") { controller.stop() }.buttonStyle(.borderedProminent).controlSize(.large)
            } else {
                Text("Wipe the keys without typing gibberish").font(.title2.weight(.semibold))
                Text("Use a soft, lint-free cloth, lightly damp. Never spray liquid onto the keyboard.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
                Button("Start Cleaning") { controller.start(seconds: seconds, blackScreen: blackScreen) }
                    .buttonStyle(.borderedProminent).controlSize(.large)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
    }
}
