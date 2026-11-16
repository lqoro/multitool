import SwiftUI
import KitCore

/// Sheet for making a new signature: draw it, type it in a handwriting style, or use an image.
struct SignatureCreator: View {
    enum Mode: String, CaseIterable, Identifiable {
        case draw = "Draw", type = "Type", image = "Image"
        var id: String { rawValue }
    }

    let onDone: (CGImage, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var mode = Mode.draw
    @State private var strokes: [[CGPoint]] = []
    @State private var name = ""
    @State private var style = SignatureStyle.snell
    @State private var picked: CGImage?
    @State private var keep = true
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("", selection: $mode) {
                ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Group {
                switch mode {
                case .draw: drawPad
                case .type: typePane
                case .image: imagePane
                }
            }
            .frame(height: 220)

            if let error { ErrorBanner(error) }
            HStack {
                Toggle("Save for next time", isOn: $keep)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add Signature", action: finish).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560)
    }

    private var drawPad: some View {
        ZStack(alignment: .topTrailing) {
            Canvas { context, _ in
                for stroke in strokes where !stroke.isEmpty {
                    var path = Path()
                    path.addLines(stroke)
                    context.stroke(path, with: .color(Color(red: 0.05, green: 0.08, blue: 0.25)),
                                   style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                }
            }
            .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.gray.opacity(0.4)).frame(height: 1).padding(.horizontal, 30).padding(.bottom, 50)
            }
            .overlay {
                if strokes.isEmpty { Text("Sign here with your trackpad or mouse").foregroundStyle(.gray) }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if value.translation == .zero || strokes.isEmpty { strokes.append([value.location]) }
                        else { strokes[strokes.count - 1].append(value.location) }
                    }
                    .onEnded { _ in strokes.append([]) }
            )
            Button("Clear") { strokes = [] }.controlSize(.small).padding(8).disabled(strokes.isEmpty)
        }
    }

    private var typePane: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Your name", text: $name).textFieldStyle(.roundedBorder)
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(SignatureStyle.allCases) { option in
                        Text(name.isEmpty ? "Your Name" : name)
                            .font(.custom(option.rawValue, size: 30))
                            .foregroundStyle(Color(red: 0.05, green: 0.08, blue: 0.25))
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(style == option ? Color.accentColor : .clear, lineWidth: 2))
                            .contentShape(Rectangle())
                            .onTapGesture { style = option }
                    }
                }
            }
        }
    }

    private var imagePane: some View {
        VStack(spacing: 10) {
            if let picked {
                Image(decorative: picked, scale: 1).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 170)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
            } else {
                OptionNote("Use a photo or scan of your signature. A PNG with a transparent background looks best.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Button("Choose Image…") {
                guard let url = Files.pick(types: [.image], multiple: false).first else { return }
                do { picked = try PDFRender.loadImage(url, maxSide: 2000).image; error = nil }
                catch { self.error = error.localizedDescription }
            }
        }
    }

    private func finish() {
        do {
            let image: CGImage
            switch mode {
            case .draw: image = try PDFSign.drawn(strokes.filter { !$0.isEmpty })
            case .type: image = try PDFSign.typed(name, style: style)
            case .image:
                guard let picked else { throw ToolError("Choose an image first.") }
                image = picked
            }
            onDone(image, keep)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
