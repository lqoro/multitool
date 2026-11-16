import SwiftUI
import KitCore

struct RemovePasswordTool: View {
    @State private var password = ""

    var body: some View {
        BatchToolView(toolName: "Remove Password", accepts: [.pdf], actionTitle: "Remove Password",
                      dropPrompt: "Drop protected PDFs", canRun: !password.isEmpty) {
            OptionsPanel("Password") {
                SecureField("Password", text: $password).textFieldStyle(.roundedBorder)
                OptionNote("The password is tried on every PDF in the list. Nothing is guessed or cracked.")
                OptionNote("For a PDF that only limits printing or copying, enter its owner password.")
            }
        } process: { job in
            let password = password
            let output = Output.url(for: job.input, in: job.outputFolder, ext: "pdf")
            try await offMain {
                try PDFOps.write(try PDFOps.unlocked(job.input, password: password), to: output)
            }
            return [output]
        }
    }
}
