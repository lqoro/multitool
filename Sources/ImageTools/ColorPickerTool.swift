import AppKit
import KitCore
import SwiftUI

struct ColorPickerTool: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case pick = "Pick", palette = "Palette from Image", contrast = "Contrast"
        var id: String { rawValue }
    }

    @AppStorage("images.colorpicker.history") private var storedHistory = ""
    @State private var mode: Mode = .pick
    @State private var current = RGBA(hex: "#3B82F6")!
    @State private var hexInput = "#3B82F6"
    @State private var includeAlpha = false
    @State private var paletteCount = 6
    @State private var palette: [RGBA] = []
    @State private var paletteImage: CGImage?
    @State private var paletteError: String?
    @State private var textColor = RGBA(hex: "#1F2937")!
    @State private var backgroundColor = RGBA.white

    private var history: [String] { storedHistory.split(separator: ",").map(String.init) }

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                Picker("Mode", selection: $mode) { ForEach(Mode.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden()
                switch mode {
                case .pick: pickView
                case .palette: paletteView
                case .contrast: ContrastView(text: $textColor, background: $backgroundColor, history: history, remember: remember)
                }
            }
        } sidebar: {
            historyPanel
        }
        .background {
            Button("Pick Color from Screen", action: sample).keyboardShortcut("c", modifiers: [.command, .shift]).hidden()
        }
    }

    // MARK: Pick

    private var pickView: some View {
        VStack(alignment: .leading, spacing: Theme.spacing) {
            HStack(spacing: Theme.spacing) {
                RoundedRectangle(cornerRadius: 10).fill(current.color).frame(width: 110, height: 110)
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.stroke))
                VStack(alignment: .leading, spacing: 10) {
                    Button { sample() } label: { Label("Pick Color from Screen", systemImage: "eyedropper") }
                        .buttonStyle(.borderedProminent)
                    Text("⇧⌘C while this tool is open. Esc cancels.").font(.caption).foregroundStyle(.secondary)
                    HStack {
                        TextField("#RRGGBB", text: $hexInput).textFieldStyle(.roundedBorder).frame(width: 120)
                            .onSubmit(applyTyped)
                        Button("Use", action: applyTyped)
                        Toggle("Include alpha", isOn: $includeAlpha)
                    }
                    if RGBA(hex: hexInput) == nil && !hexInput.isEmpty {
                        Text("Type a colour like #FF8800 or #FF880080.").font(.caption).foregroundStyle(.orange)
                    }
                }
                Spacer()
            }
            .card()
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(rows, id: \.name) { row in formatRow(row.name, row.value) }
                }
            }
            .card()
        }
    }

    private var rows: [(name: String, value: String)] {
        let tailwind = Tailwind.nearest(to: current)
        return current.formats(includeAlpha: includeAlpha) + [("Tailwind", "\(tailwind.name) (\(tailwind.color.hex()))")]
    }

    private func formatRow(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name).foregroundStyle(.secondary).frame(width: 70, alignment: .leading)
            Text(value).font(.system(.body, design: .monospaced)).textSelection(.enabled).lineLimit(1)
            Spacer()
            CopyButton(text: name == "Tailwind" ? Tailwind.nearest(to: current).name : value).controlSize(.small)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 8))
    }

    private func sample() {
        NSColorSampler().show { color in
            guard let color else { return }
            setCurrent(RGBA(color))
        }
    }

    private func applyTyped() {
        guard let color = RGBA(hex: hexInput) else { return }
        setCurrent(color)
    }

    private func setCurrent(_ color: RGBA) {
        current = color
        hexInput = color.hex(includeAlpha: color.a < 1)
        if color.a < 1 { includeAlpha = true }
        remember(color)
    }

    private func remember(_ color: RGBA) {
        storedHistory = ColorHistory.adding(color.hex(includeAlpha: color.a < 1), to: history).joined(separator: ",")
    }

    // MARK: Palette

    private var paletteView: some View {
        VStack(spacing: Theme.spacing) {
            if let paletteImage {
                Image(decorative: paletteImage, scale: 1).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity).card()
                    .fileDrop { urls in loadPalette(Files.expand(urls, types: [.image]).first) }
            } else {
                DropZone(types: [.image], multiple: false, prompt: "Drop an image") { loadPalette($0.first) }
            }
            if let paletteError { ErrorBanner(paletteError) }
            HStack {
                Stepper("Colours: \(paletteCount)", value: $paletteCount, in: 5...8)
                Spacer()
                if paletteImage != nil { Button("Choose Another…") { loadPalette(Files.pick(types: [.image], multiple: false).first) } }
            }
            HStack(spacing: 8) {
                ForEach(palette, id: \.self) { color in
                    Button { setCurrent(color); mode = .pick } label: {
                        VStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 8).fill(color.color).frame(height: 56)
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.stroke))
                            Text(color.hex()).font(.caption.monospaced())
                        }
                    }
                    .buttonStyle(.plain)
                    .help("Use this colour")
                }
            }
        }
        .onChange(of: paletteCount) { computePalette() }
    }

    private func loadPalette(_ url: URL?) {
        guard let url else { return }
        do {
            paletteImage = try ImageCodec.loadThumbnail(url, maxPixel: 1200)
            paletteError = nil
            computePalette()
        } catch {
            paletteError = error.localizedDescription
        }
    }

    private func computePalette() {
        guard let paletteImage else { return }
        palette = Palette.dominant(in: paletteImage, count: paletteCount)
        if palette.count < paletteCount && !palette.isEmpty {
            paletteError = "This image only has \(palette.count) clearly different colours."
        }
    }

    // MARK: History

    private var historyPanel: some View {
        OptionsPanel("History", subtitle: "Last \(ColorHistory.limit) colours") {
            if history.isEmpty {
                OptionNote("Colours you pick or type appear here.")
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
                    ForEach(history, id: \.self) { hex in
                        if let color = RGBA(hex: hex) {
                            Button { current = color; hexInput = hex; mode = mode == .palette ? .pick : mode } label: {
                                RoundedRectangle(cornerRadius: 6).fill(color.color).frame(height: 34)
                                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.stroke))
                            }
                            .buttonStyle(.plain).help(hex)
                        }
                    }
                }
                Button("Clear History") { storedHistory = "" }.controlSize(.small)
            }
        }
    }
}

/// Text and background pair checked against WCAG 2.
private struct ContrastView: View {
    @Binding var text: RGBA
    @Binding var background: RGBA
    let history: [String]
    let remember: (RGBA) -> Void

    var body: some View {
        let ratio = text.contrastRatio(with: background)
        VStack(spacing: Theme.spacing) {
            HStack(spacing: Theme.spacing) {
                ColorField(title: "Text", color: $text, history: history, remember: remember)
                ColorField(title: "Background", color: $background, history: history, remember: remember)
            }
            VStack(spacing: 6) {
                Text("The quick brown fox").font(.system(size: 28, weight: .semibold))
                Text("Small body text looks like this.").font(.body)
            }
            .foregroundStyle(text.color)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(background.color, in: RoundedRectangle(cornerRadius: Theme.cornerRadius))
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading) {
                    Text(String(format: "%.2f : 1", ratio)).font(.system(size: 30, weight: .bold, design: .rounded))
                    Text("Contrast ratio").foregroundStyle(.secondary)
                }
                Grid(alignment: .leading, verticalSpacing: 4) {
                    ForEach(ContrastGrade.results(for: ratio), id: \.label) { result in
                        GridRow {
                            Image(systemName: result.passes ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(result.passes ? .green : .red)
                            Text(result.label)
                            Text(result.passes ? "Pass" : "Fail").foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer()
            }
            .card()
        }
    }
}

private struct ColorField: View {
    let title: String
    @Binding var color: RGBA
    let history: [String]
    let remember: (RGBA) -> Void
    @State private var input = ""

    var body: some View {
        HStack {
            RoundedRectangle(cornerRadius: 6).fill(color.color).frame(width: 34, height: 34)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.stroke))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                HStack {
                    TextField("#RRGGBB", text: $input).textFieldStyle(.roundedBorder).frame(width: 96)
                        .onSubmit { if let typed = RGBA(hex: input) { set(typed) } }
                    Button { NSColorSampler().show { if let picked = $0 { set(RGBA(picked)) } } } label: { Image(systemName: "eyedropper") }
                        .help("Pick from screen")
                    Menu {
                        ForEach(history, id: \.self) { hex in Button(hex) { if let c = RGBA(hex: hex) { set(c) } } }
                    } label: { Image(systemName: "clock") }
                    .menuIndicator(.hidden).fixedSize().disabled(history.isEmpty).help("From history")
                }
            }
            Spacer()
        }
        .card()
        .onAppear { input = color.hex() }
    }

    private func set(_ value: RGBA) {
        color = value
        input = value.hex()
        remember(value)
    }
}
