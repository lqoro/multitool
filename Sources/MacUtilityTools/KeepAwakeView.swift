import SwiftUI
import KitCore

struct KeepAwakeView: View {
    private enum Choice: String, CaseIterable, Identifiable {
        case quarter = "15 Minutes", hour = "1 Hour", threeHours = "3 Hours", untilTime = "Until a Time", indefinitely = "Indefinitely"
        var id: String { rawValue }
    }

    @ObservedObject private var controller = KeepAwakeController.shared
    @AppStorage("mac.keepawake.choice") private var choice: Choice = .hour
    @State private var untilTime = Date().addingTimeInterval(3600)

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                if let error = controller.error { ErrorBanner(error) }
                status
            }
        } sidebar: {
            OptionsPanel("Stay awake for") {
                Picker("Duration", selection: $choice) {
                    ForEach(Choice.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.radioGroup).labelsHidden()
                if choice == .untilTime {
                    OptionRow("Until") { DatePicker("Until", selection: $untilTime, displayedComponents: .hourAndMinute) }
                }
                if controller.isActive { OptionNote("Press Restart to apply a new duration.") }
            }
            OptionsPanel("Options") {
                OptionRow("Keep the display on") { Toggle("Keep the display on", isOn: $controller.keepDisplayOn).toggleStyle(.switch) }
                OptionRow("Only on power adapter") { Toggle("Only on power adapter", isOn: $controller.onlyOnPower).toggleStyle(.switch) }
                OptionNote("Stops idle sleep only. Closing a MacBook lid still puts it to sleep. Stays on after you leave this screen, until Multitool quits.")
            }
        }
    }

    private var status: some View {
        VStack(spacing: 14) {
            Image(systemName: controller.isActive ? (controller.phase == .waitingForPower ? "powerplug" : "cup.and.saucer.fill") : "moon.zzz")
                .font(.system(size: 54, weight: .light))
                .foregroundStyle(controller.isActive && controller.phase == .holding ? Color.orange : Color.secondary)
            Text(headline).font(.title2.weight(.semibold))
            if controller.isActive {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(detail(now: context.date))
                        .font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                }
            } else {
                Text("Your Mac sleeps on its normal schedule.").foregroundStyle(.secondary)
            }
            HStack {
                if controller.isActive {
                    Button("Restart") { controller.start(duration) }
                    Button("Stop") { controller.stop() }.buttonStyle(.borderedProminent)
                } else {
                    Button("Keep Awake") { controller.start(duration) }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
            }
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
    }

    private var headline: String {
        guard controller.isActive else { return "Not keeping awake" }
        if controller.phase == .waitingForPower { return "Paused until the power adapter is connected" }
        return controller.keepDisplayOn ? "Mac and display are staying awake" : "Mac is staying awake, display may sleep"
    }

    private func detail(now: Date) -> String {
        guard let endsAt = controller.endsAt else { return "Until you stop it" }
        return Countdown.format(Countdown.remaining(until: endsAt, now: now))
    }

    private var duration: KeepAwakeDuration {
        switch choice {
        case .quarter: return .minutes(15)
        case .hour: return .minutes(60)
        case .threeHours: return .minutes(180)
        case .indefinitely: return .indefinitely
        case .untilTime:
            let parts = Calendar.current.dateComponents([.hour, .minute], from: untilTime)
            return .until(hour: parts.hour ?? 0, minute: parts.minute ?? 0)
        }
    }
}
