import SwiftUI
import KitCore

struct AddPasswordTool: View {
    @State private var password = ""
    @State private var confirmation = ""
    @State private var allowPrinting = true
    @State private var allowCopying = true

    private var matches: Bool { !password.isEmpty && password == confirmation }

    var body: some View {
        BatchToolView(toolName: "Add Password", accepts: [.pdf], actionTitle: "Add Password", dropPrompt: "Drop PDFs", canRun: matches) {
            OptionsPanel("Password") {
                SecureField("Password", text: $password).textFieldStyle(.roundedBorder)
                SecureField("Confirm password", text: $confirmation).textFieldStyle(.roundedBorder)
                if !confirmation.isEmpty && !matches { OptionNote("The passwords do not match.") }
                OptionNote("There is no way to recover a forgotten password. Keep it somewhere safe.")
            }
            OptionsPanel("Permissions") {
                OptionRow("Allow printing") { Toggle("", isOn: $allowPrinting).toggleStyle(.switch) }
                OptionRow("Allow copying text and images") { Toggle("", isOn: $allowCopying).toggleStyle(.switch) }
                OptionNote("Apps that respect PDF permissions, like Preview, enforce these. The open password is the real protection.")
            }
        } process: { job in
            let password = password, printing = allowPrinting, copying = allowCopying
            let output = Output.url(for: job.input, in: job.outputFolder, ext: "pdf")
            try await offMain {
                let document = try PDFOps.open(job.input)
                try PDFOps.protect(document, to: output, password: password, allowPrinting: printing, allowCopying: copying)
            }
            return [output]
        }
    }
}
