import SwiftUI
import KitCore

struct DiffView: View {
    private enum Layout: String, CaseIterable, Identifiable {
        case sideBySide = "Side by Side", inline = "Inline"
        var id: String { rawValue }
    }

    @State private var original = ""
    @State private var changed = ""
    @State private var layout = Layout.sideBySide
    @State private var ignoreWhitespace = false
    @State private var ignoreCase = false
    @State private var hideUnchanged = false
    @State private var result: DiffResult?
    @State private var loadError: String?
    @State private var tooLong: String?

    private var options: DiffOptions { DiffOptions(ignoreWhitespace: ignoreWhitespace, ignoreCase: ignoreCase) }

    private struct Inputs: Equatable {
        let original: String, changed: String, options: DiffOptions, hide: Bool
    }

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                HStack(spacing: Theme.spacing) {
                    DevInputCard(title: "Original", text: $original, placeholder: "Paste or drop the original", loadError: $loadError)
                    DevInputCard(title: "Changed", text: $changed, placeholder: "Paste or drop the changed text", loadError: $loadError)
                }
                .frame(height: 170)
                resultArea
            }
            .fileDrop { urls in
                guard urls.count == 2 else { return }
                do {
                    original = try DevFiles.readText(urls[0])
                    changed = try DevFiles.readText(urls[1])
                    loadError = nil
                } catch { loadError = error.localizedDescription }
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                OptionsPanel {
                    Picker("Layout", selection: $layout) { ForEach(Layout.allCases) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden()
                    OptionRow("Ignore whitespace") { Toggle("Ignore whitespace", isOn: $ignoreWhitespace).toggleStyle(.switch) }
                    OptionRow("Ignore case") { Toggle("Ignore case", isOn: $ignoreCase).toggleStyle(.switch) }
                    OptionRow("Hide unchanged") { Toggle("Hide unchanged", isOn: $hideUnchanged).toggleStyle(.switch) }
                    HStack {
                        Button("Swap") { swap(&original, &changed) }
                        Button("Copy Diff") { Output.copy(DiffLogic.unified(original, changed, options: options)) }
                            .disabled(result?.hasChanges != true)
                    }
                    OptionNote("Drop two files together to compare them. Each side can have up to \(DiffLogic.maxLines.formatted()) lines.")
                }
                if let loadError { ErrorBanner(loadError) }
                if let tooLong { ErrorBanner(tooLong) }
                summary
                Spacer(minLength: 0)
            }
        }
        .task(id: Inputs(original: original, changed: changed, options: options, hide: hideUnchanged)) { await recompute() }
    }

    private func recompute() async {
        try? await Task.sleep(nanoseconds: 150_000_000)
        guard !Task.isCancelled else { return }
        let (a, b, opts, hide) = (original, changed, options, hideUnchanged)
        let count = max(DiffLogic.lines(a).count, DiffLogic.lines(b).count)
        guard count <= DiffLogic.maxLines else {
            tooLong = "A side has more than \(DiffLogic.maxLines.formatted()) lines. Split the text and compare in parts."
            result = nil
            return
        }
        tooLong = nil
        let computed = await Task.detached(priority: .userInitiated) { DiffLogic.compare(a, b, options: opts, hideUnchanged: hide) }.value
        if !Task.isCancelled { result = computed }
    }

    @ViewBuilder private var summary: some View {
        if let result {
            VStack(alignment: .leading, spacing: 4) {
                if result.hasChanges {
                    Label("\(result.added) added", systemImage: "plus.circle.fill").foregroundStyle(.green)
                    Label("\(result.removed) removed", systemImage: "minus.circle.fill").foregroundStyle(.red)
                } else {
                    Label("The texts match", systemImage: "equal.circle.fill").foregroundStyle(.green)
                }
                if result.isApproximate { OptionNote("The texts differ a lot, so part of the result shows whole blocks as replaced.") }
            }
            .frame(maxWidth: .infinity, alignment: .leading).card()
        }
    }

    // MARK: Rendering

    @ViewBuilder private var resultArea: some View {
        if let result {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rows(result).enumerated()), id: \.offset) { _, row in rowView(row) }
                }
                .padding(.vertical, 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous).strokeBorder(Theme.stroke))
        } else {
            Spacer()
        }
    }

    /// Inline view shows each changed pair as the removed line followed by the added line.
    private func rows(_ result: DiffResult) -> [DiffRow] {
        guard layout == .inline else { return result.rows }
        return result.rows.flatMap { row -> [DiffRow] in
            guard case .line(let left, let right) = row, left?.kind != .equal else { return [row] }
            return [left.map { .line(left: $0, right: nil) }, right.map { .line(left: nil, right: $0) }].compactMap { $0 }
        }
    }

    @ViewBuilder private func rowView(_ row: DiffRow) -> some View {
        switch row {
        case .fold(let count):
            Text("\(count) unchanged line\(count == 1 ? "" : "s")")
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity).padding(.vertical, 3).background(Theme.inset)
        case .line(let left, let right):
            if layout == .inline {
                // In inline mode each row has exactly one side, except unchanged lines.
                let cell = left?.kind == .equal ? right : (left ?? right)
                if let cell { CellView(cell: cell) }
            } else {
                HStack(spacing: 1) {
                    if let left { CellView(cell: left) } else { Color.clear.frame(maxWidth: .infinity) }
                    if let right { CellView(cell: right) } else { Color.clear.frame(maxWidth: .infinity) }
                }
            }
        }
    }
}

private struct CellView: View {
    let cell: DiffCell

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Text(String(cell.number))
                .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
            Text(marker).font(.system(.body, design: .monospaced)).foregroundStyle(tint).frame(width: 10)
            Text(attributed).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 1)
        .background(tint.opacity(cell.kind == .equal ? 0 : 0.12))
    }

    private var tint: Color {
        switch cell.kind {
        case .equal: .secondary
        case .removed: .red
        case .added: .green
        }
    }

    private var marker: String {
        switch cell.kind {
        case .equal: " "
        case .removed: "-"
        case .added: "+"
        }
    }

    private var attributed: AttributedString {
        var text = AttributedString(cell.text.isEmpty ? " " : cell.text)
        guard !cell.highlights.isEmpty else { return text }
        let characters = text.characters
        for range in cell.highlights {
            guard range.upperBound <= characters.count else { continue }
            let start = characters.index(characters.startIndex, offsetBy: range.lowerBound)
            let end = characters.index(start, offsetBy: range.count)
            text[start..<end].backgroundColor = tint.opacity(0.4)
        }
        return text
    }
}
