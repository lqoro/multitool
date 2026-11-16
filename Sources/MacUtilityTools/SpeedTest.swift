import Foundation
import KitCore

/// One finished network test.
struct SpeedTestResult: Codable, Identifiable, Equatable {
    var id = UUID()
    var date: Date
    /// Bits per second. Nil when that direction was not measured.
    var downloadBps: Double?
    var uploadBps: Double?
    /// Round trips per minute under load.
    var responsiveness: Double?
    /// Idle round-trip time in milliseconds.
    var latencyMs: Double?
    var interface: String?
    var sequential: Bool

    var responsivenessGrade: String? { responsiveness.map(SpeedTest.grade(rpm:)) }
}

enum SpeedTest {
    static let executable = "/usr/bin/networkQuality"
    static let historyKey = "mac.speedtest.history"
    static let historyLimit = 200

    static func arguments(sequential: Bool) -> [String] {
        sequential ? ["-c", "-s"] : ["-c"]
    }

    /// Parses the JSON printed by `networkQuality -c`.
    static func parse(_ json: String, date: Date, sequential: Bool) throws -> SpeedTestResult {
        guard let start = json.firstIndex(of: "{"),
              let object = try? JSONSerialization.jsonObject(with: Data(json[start...].utf8)) as? [String: Any] else {
            throw ToolError("The network test returned something unreadable.")
        }
        func number(_ key: String) -> Double? {
            guard let value = (object[key] as? NSNumber)?.doubleValue, value.isFinite, value >= 0 else { return nil }
            return value
        }
        let result = SpeedTestResult(
            date: date,
            downloadBps: number("dl_throughput"),
            uploadBps: number("ul_throughput"),
            responsiveness: number("responsiveness"),
            latencyMs: number("base_rtt"),
            interface: object["interface_name"] as? String,
            sequential: sequential
        )
        guard result.downloadBps != nil || result.uploadBps != nil else {
            if let message = object["error_domain"] as? String { throw ToolError("The network test failed (\(message)).") }
            throw ToolError("The network test finished without a speed measurement. Check the connection and try again.")
        }
        return result
    }

    /// "145 Mbps", "22.0 Mbps", "850 Kbps", "1.25 Gbps".
    static func formatSpeed(_ bps: Double?) -> String {
        guard let bps else { return "–" }
        switch bps {
        case 1_000_000_000...: return String(format: "%.2f Gbps", bps / 1_000_000_000)
        case 100_000_000...: return String(format: "%.0f Mbps", bps / 1_000_000)
        case 1_000_000...: return String(format: "%.1f Mbps", bps / 1_000_000)
        default: return String(format: "%.0f Kbps", bps / 1_000)
        }
    }

    /// Apple's own bands for responsiveness.
    static func grade(rpm: Double) -> String {
        switch rpm {
        case ..<200: "Low"
        case ..<800: "Medium"
        default: "High"
        }
    }

    /// Newest first, capped.
    static func appending(_ result: SpeedTestResult, to history: [SpeedTestResult]) -> [SpeedTestResult] {
        Array(([result] + history).prefix(historyLimit))
    }

    static func decodeHistory(_ data: Data?) -> [SpeedTestResult] {
        guard let data else { return [] }
        return (try? JSONDecoder().decode([SpeedTestResult].self, from: data)) ?? []
    }

    static func encodeHistory(_ history: [SpeedTestResult]) -> Data? {
        try? JSONEncoder().encode(history)
    }
}

@MainActor
final class SpeedTestModel: ObservableObject {
    @Published private(set) var history: [SpeedTestResult]
    @Published private(set) var latest: SpeedTestResult?
    @Published private(set) var isRunning = false
    @Published var error: String?
    private var task: Task<Void, Never>?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        history = SpeedTest.decodeHistory(defaults.data(forKey: SpeedTest.historyKey))
        latest = history.first
    }

    func run(sequential: Bool) {
        guard !isRunning else { return }
        guard FileManager.default.isExecutableFile(atPath: SpeedTest.executable) else {
            error = "networkQuality is not available on this Mac."
            return
        }
        isRunning = true
        error = nil
        task = Task {
            defer { isRunning = false }
            do {
                let output = try await Shell.run(SpeedTest.executable, SpeedTest.arguments(sequential: sequential))
                guard output.succeeded || !output.stdout.isEmpty else {
                    throw ToolError(output.errorTail.isEmpty ? "The network test failed (exit \(output.status))." : output.errorTail)
                }
                let result = try SpeedTest.parse(output.stdout, date: Date(), sequential: sequential)
                latest = result
                history = SpeedTest.appending(result, to: history)
                save()
            } catch is CancellationError {
                return
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func cancel() { task?.cancel() }

    func clearHistory() {
        history = []
        save()
    }

    private func save() {
        defaults.set(SpeedTest.encodeHistory(history), forKey: SpeedTest.historyKey)
    }
}
