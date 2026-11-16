import SwiftUI
import KitCore

struct TimestampView: View {
    @State private var input = ""
    @State private var unit: TimeUnit?
    @State private var otherZoneID = "America/New_York"
    @State private var pickedDate = Date()

    private let zoneIDs = TimeZone.knownTimeZoneIdentifiers.sorted()

    private var otherZone: TimeZone { TimeZone(identifier: otherZoneID) ?? .gmt }
    private var parsed: TimestampLogic.Parsed? { TimestampLogic.parse(input, unit: unit) }
    private var hasInput: Bool { !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        ToolLayout {
            ScrollView {
                VStack(spacing: Theme.spacing) {
                    nowCard
                    inputCard
                    if let parsed {
                        resultCard(parsed)
                    } else if hasInput {
                        ErrorBanner("That is not a timestamp or a date I can read. Try 1714564800, 2024-05-01T12:00:00Z or May 1, 2024.")
                    }
                }
            }
        } sidebar: {
            OptionsPanel {
                OptionRow("Unit") {
                    Picker("Unit", selection: $unit) {
                        Text("Detect").tag(TimeUnit?.none)
                        ForEach(TimeUnit.allCases) { Text($0.rawValue).tag(TimeUnit?.some($0)) }
                    }
                }
                OptionRow("Compare zone") {
                    Picker("Compare zone", selection: $otherZoneID) { ForEach(zoneIDs, id: \.self) { Text($0).tag($0) } }
                }
                DatePicker("Pick a date", selection: $pickedDate).datePickerStyle(.graphical)
                    .onChange(of: pickedDate) {
                        unit = .seconds
                        input = String(Int64(pickedDate.timeIntervalSince1970.rounded(.down)))
                    }
                OptionNote("Ten digits are read as seconds, 13 as milliseconds, 16 as microseconds, 19 as nanoseconds. A date with no time zone is read as local time.")
                Spacer(minLength: 0)
            }
        }
    }

    private var nowCard: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = Instant(context.date)
            DevCard(title: "Now") {
                ValueRow(label: "Seconds", value: String(now.seconds))
                ValueRow(label: "Milliseconds", value: String(now.epoch(in: .milliseconds) ?? 0))
                ValueRow(label: "ISO 8601", value: TimestampLogic.iso8601(now))
            }
        }
    }

    private var inputCard: some View {
        DevCard(title: "Timestamp or date") {
            HStack {
                TextField("1714564800 or 2024-05-01T12:00:00Z", text: $input).textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                Button("Paste") { input = NSPasteboard.general.string(forType: .string) ?? input }
                Button("Clear") { input = "" }.disabled(input.isEmpty)
            }
        }
    }

    private func resultCard(_ parsed: TimestampLogic.Parsed) -> some View {
        let instant = parsed.instant
        return DevCard(title: "Result") {
            if let used = parsed.unit {
                OptionNote("Read as \(used.rawValue.lowercased()).")
            } else if parsed.assumedLocal {
                OptionNote("No time zone was given, so this was read as local time (\(TimeZone.current.identifier)).")
            }
            ValueRow(label: "Local", value: TimestampLogic.readable(instant, zone: .current), monospaced: false)
            ValueRow(label: "UTC", value: TimestampLogic.readable(instant, zone: TimestampLogic.utc), monospaced: false)
            ValueRow(label: otherZoneID, value: TimestampLogic.readable(instant, zone: otherZone), monospaced: false)
            ValueRow(label: "ISO 8601", value: TimestampLogic.iso8601(instant))
            ValueRow(label: "ISO (local)", value: TimestampLogic.iso8601(instant, zone: .current))
            ValueRow(label: "RFC 2822", value: TimestampLogic.rfc2822(instant))
            ValueRow(label: "HTTP date", value: TimestampLogic.httpDate(instant))
            ValueRow(label: "Relative", value: TimestampLogic.relative(instant), monospaced: false)
            ForEach(TimeUnit.allCases) { unit in
                if let value = instant.epoch(in: unit) { ValueRow(label: unit.rawValue, value: String(value)) }
            }
        }
    }
}
