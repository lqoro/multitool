import SwiftUI

/// Waveform with a draggable start and end handle. Times are in seconds.
struct WaveformView: View {
    let peaks: [Float]
    let duration: Double
    @Binding var start: Double
    @Binding var end: Double
    let playhead: Double?
    let minimumLength: Double

    private enum Handle { case start, end }
    @State private var dragging: Handle?

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            ZStack(alignment: .topLeading) {
                Canvas { context, size in draw(in: &context, size: size) }
                handle(at: x(for: start, width: width), height: proxy.size.height)
                handle(at: x(for: end, width: width), height: proxy.size.height)
                if let playhead {
                    Rectangle().fill(Color.primary).frame(width: 1.5, height: proxy.size.height)
                        .offset(x: x(for: playhead, width: width))
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let time = Double(min(max(value.location.x, 0), width) / width) * duration
                        let active = dragging ?? nearestHandle(to: Double(value.startLocation.x / width) * duration)
                        dragging = active
                        switch active {
                        case .start: start = min(max(time, 0), end - minimumLength)
                        case .end: end = max(min(time, duration), start + minimumLength)
                        }
                    }
                    .onEnded { _ in dragging = nil }
            )
        }
        .accessibilityElement()
        .accessibilityLabel("Waveform")
        .accessibilityValue("Selection from \(TimeCode.format(start)) to \(TimeCode.format(end))")
    }

    private func x(for time: Double, width: CGFloat) -> CGFloat {
        duration > 0 ? CGFloat(time / duration) * width : 0
    }

    private func nearestHandle(to time: Double) -> Handle {
        abs(time - start) <= abs(time - end) ? .start : .end
    }

    private func handle(at x: CGFloat, height: CGFloat) -> some View {
        Capsule().fill(Color.accentColor).frame(width: 4, height: height).offset(x: x - 2)
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        guard !peaks.isEmpty, duration > 0 else { return }
        let from = CGFloat(start / duration) * size.width
        let to = CGFloat(end / duration) * size.width
        context.fill(
            Path(roundedRect: CGRect(x: from, y: 0, width: max(to - from, 0), height: size.height), cornerRadius: 4),
            with: .color(Color.accentColor.opacity(0.14))
        )
        let step = size.width / CGFloat(peaks.count)
        let barWidth = max(step * 0.7, 1)
        var selected = Path(), outside = Path()
        for (index, peak) in peaks.enumerated() {
            let barHeight = max(CGFloat(peak) * (size.height - 8), 1.5)
            let rect = CGRect(x: CGFloat(index) * step, y: (size.height - barHeight) / 2, width: barWidth, height: barHeight)
            if rect.midX >= from && rect.midX <= to { selected.addRect(rect) } else { outside.addRect(rect) }
        }
        context.fill(outside, with: .color(Color.secondary.opacity(0.45)))
        context.fill(selected, with: .color(Color.accentColor))
    }
}

/// Text field for a time such as 1:05.3, clamped to `range` when committed.
struct TimeField: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(label, text: $text)
            .textFieldStyle(.roundedBorder)
            .monospacedDigit()
            .frame(width: 86)
            .focused($isFocused)
            .onSubmit(commit)
            .onChange(of: isFocused) { _, focused in if !focused { commit() } }
            .onChange(of: value, initial: true) { _, newValue in text = TimeCode.format(newValue) }
            .accessibilityLabel(label)
    }

    private func commit() {
        if let parsed = TimeCode.parse(text) { value = min(max(parsed, range.lowerBound), range.upperBound) }
        text = TimeCode.format(value)
    }
}
