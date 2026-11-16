import SwiftUI
import KitCore

struct SpeedTestView: View {
    @StateObject private var model = SpeedTestModel()
    @AppStorage("mac.speedtest.sequential") private var sequential = false
    @State private var startedAt: Date?

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                if let error = model.error { ErrorBanner(error) }
                gauges
                historyList
            }
        } sidebar: {
            OptionsPanel("Test") {
                Picker("Mode", selection: $sequential) {
                    Text("Together").tag(false)
                    Text("One after the other").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden()
                OptionNote(sequential
                    ? "Measures the top speed in each direction. Takes about twice as long."
                    : "Download and upload at once, like a video call.")
                HStack {
                    if model.isRunning {
                        ProgressView().controlSize(.small)
                        if let startedAt {
                            TimelineView(.periodic(from: startedAt, by: 1)) { context in
                                Text("Testing… \(Int(context.date.timeIntervalSince(startedAt)))s").foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button("Cancel") { model.cancel() }
                    } else {
                        Spacer()
                        Button("Start Test") {
                            startedAt = Date()
                            model.run(sequential: sequential)
                        }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                    }
                }
                .font(.callout)
            }
            OptionNote("Uses the network test built into macOS. A run takes about 20 to 40 seconds and moves a few hundred megabytes.")
        }
    }

    private var gauges: some View {
        HStack(spacing: Theme.spacing) {
            gauge("Download", symbol: "arrow.down.circle.fill", tint: .blue, value: SpeedTest.formatSpeed(model.latest?.downloadBps), detail: nil)
            gauge("Upload", symbol: "arrow.up.circle.fill", tint: .purple, value: SpeedTest.formatSpeed(model.latest?.uploadBps), detail: nil)
            gauge("Responsiveness", symbol: "bolt.circle.fill", tint: .orange,
                  value: model.latest?.responsiveness.map { String(format: "%.0f RPM", $0) } ?? "–",
                  detail: model.latest?.responsivenessGrade)
            gauge("Latency", symbol: "clock.fill", tint: .green,
                  value: model.latest?.latencyMs.map { String(format: "%.0f ms", $0) } ?? "–", detail: "idle")
        }
        .opacity(model.isRunning ? 0.45 : 1)
    }

    private func gauge(_ title: String, symbol: String, tint: Color, value: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol).font(.callout).foregroundStyle(tint)
            Text(value).font(.system(size: 24, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.6)
            Text(detail ?? " ").font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var historyList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("History").font(.headline)
                Text("\(model.history.count)").foregroundStyle(.secondary)
                Spacer()
                Button("Clear") { model.clearHistory() }.controlSize(.small).disabled(model.history.isEmpty)
            }
            if model.history.isEmpty {
                Text("No tests yet.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(model.history) {
                    TableColumn("When") { Text($0.date.formatted(date: .abbreviated, time: .shortened)) }
                    TableColumn("Download") { Text(SpeedTest.formatSpeed($0.downloadBps)).monospacedDigit() }
                    TableColumn("Upload") { Text(SpeedTest.formatSpeed($0.uploadBps)).monospacedDigit() }
                    TableColumn("RPM") { Text($0.responsiveness.map { String(format: "%.0f", $0) } ?? "–").monospacedDigit() }
                    TableColumn("Latency") { Text($0.latencyMs.map { String(format: "%.0f ms", $0) } ?? "–").monospacedDigit() }
                    TableColumn("Mode") { Text($0.sequential ? "Separate" : "Together").foregroundStyle(.secondary) }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
    }
}
