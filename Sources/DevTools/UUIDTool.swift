import SwiftUI
import KitCore

struct UUIDView: View {
    @State private var version = UUIDVersion.v4
    @State private var count = 5
    @State private var uppercase = false
    @State private var hyphens = true
    @State private var generated: [String] = []
    @State private var inspectText = ""

    private var output: String { generated.joined(separator: "\n") }

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                TextPane("UUIDs", text: .constant(output), editable: false) {
                    Button("New") { regenerate() }.keyboardShortcut("r", modifiers: .command)
                }
                inspectCard
            }
        } sidebar: {
            OptionsPanel {
                OptionRow("Version") {
                    Picker("Version", selection: $version) { ForEach(UUIDVersion.allCases) { Text($0.rawValue).tag($0) } }
                }
                OptionRow("Count") {
                    HStack {
                        TextField("Count", value: $count, format: .number).frame(width: 60).textFieldStyle(.roundedBorder)
                        Stepper("Count", value: $count, in: 1...UUIDLogic.maxCount)
                    }
                }
                OptionRow("Uppercase") { Toggle("Uppercase", isOn: $uppercase).toggleStyle(.switch) }
                OptionRow("Hyphens") { Toggle("Hyphens", isOn: $hyphens).toggleStyle(.switch) }
                OptionNote("v7 starts with the time, so new IDs sort after older ones. Up to \(UUIDLogic.maxCount) at a time.")
                Spacer(minLength: 0)
            }
        }
        .onAppear { regenerate() }
        .onChange(of: version) { regenerate() }
        .onChange(of: count) { regenerate() }
        .onChange(of: uppercase) { regenerate() }
        .onChange(of: hyphens) { regenerate() }
    }

    private func regenerate() {
        generated = UUIDLogic.generate(version, count: count, uppercase: uppercase, hyphens: hyphens)
    }

    private var inspectCard: some View {
        DevCard(title: "Inspect a UUID") {
            TextField("Paste a UUID or GUID", text: $inspectText).textFieldStyle(.roundedBorder).font(.system(.body, design: .monospaced))
            if !inspectText.trimmingCharacters(in: .whitespaces).isEmpty {
                if let info = UUIDLogic.inspect(inspectText) {
                    ValueRow(label: "Canonical", value: info.canonical)
                    ValueRow(label: "Version", value: info.versionName, monospaced: false)
                    ValueRow(label: "Variant", value: info.variant, monospaced: false)
                    if let date = info.timestamp {
                        ValueRow(label: "Created", value: TimestampLogic.iso8601(Instant(date)))
                    } else if info.version != nil {
                        OptionNote("This version carries no timestamp.")
                    }
                } else {
                    Label("That is not a UUID", systemImage: "xmark.circle.fill").foregroundStyle(.red).font(.callout)
                }
            }
        }
        .frame(maxHeight: 250)
    }
}
