import KitCore
import SwiftUI

struct CaseConvertView: View {
    @State private var input = ""
    @AppStorage("text.caseconvert.style") private var style = TextCase.title
    @State private var error: String?

    private var output: String { CaseConverter.convert(input, to: style) }

    var body: some View {
        ToolLayout {
            HStack(spacing: Theme.spacing) {
                DocumentTextPane(title: "Text", text: $input, error: $error, placeholder: "Type or paste text")
                TextPane("Result", text: .constant(output), editable: false, monospaced: false)
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Style").font(.headline)
                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(TextCase.allCases) { option in styleButton(option) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
                if let error { ErrorBanner(error) }
                HStack {
                    Spacer()
                    CopyButton(text: output).buttonStyle(.borderedProminent).disabled(input.isEmpty)
                }
            }
        }
    }

    /// Each style previews the first line of the user's own text (or its own name when empty).
    private func styleButton(_ option: TextCase) -> some View {
        let sample = input.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let preview = sample.isEmpty ? option.rawValue : CaseConverter.convert(String(sample.prefix(60)), to: option)
        return Button { style = option } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(option.rawValue).font(.caption).foregroundStyle(.secondary)
                Text(preview).lineLimit(1).truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(style == option ? Color.accentColor.opacity(0.18) : Theme.inset)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
