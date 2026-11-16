import SwiftUI
import KitCore

struct LoremView: View {
    @State private var unit = LoremUnit.paragraphs
    @State private var count = 3
    @State private var format = LoremFormat.plain
    @State private var startWithClassic = true
    @State private var output = ""

    var body: some View {
        ToolLayout {
            TextPane("Placeholder text", text: .constant(output), editable: false, monospaced: false) {
                Button("New") { regenerate() }.keyboardShortcut("r", modifiers: .command)
            }
        } sidebar: {
            OptionsPanel {
                OptionRow("Amount") {
                    HStack {
                        TextField("Amount", value: $count, format: .number).frame(width: 60).textFieldStyle(.roundedBorder)
                        Stepper("Amount", value: $count, in: 1...LoremLogic.maxCount)
                    }
                }
                Picker("Unit", selection: $unit) { ForEach(LoremUnit.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden()
                Picker("Format", selection: $format) { ForEach(LoremFormat.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden()
                OptionRow("Start with “Lorem ipsum”") { Toggle("Start with Lorem ipsum", isOn: $startWithClassic).toggleStyle(.switch) }
                OptionNote("HTML wraps each paragraph in p tags. Plain and Markdown separate paragraphs with a blank line.")
                Spacer(minLength: 0)
            }
        }
        .onAppear { regenerate() }
        .onChange(of: unit) { regenerate() }
        .onChange(of: count) { regenerate() }
        .onChange(of: format) { regenerate() }
        .onChange(of: startWithClassic) { regenerate() }
    }

    private func regenerate() {
        output = LoremLogic.generate(unit: unit, count: count, format: format, startWithClassic: startWithClassic)
    }
}
