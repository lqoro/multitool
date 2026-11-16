import SwiftUI
import KitCore

struct RecordAudioView: View {
    @StateObject private var model = RecorderModel()

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                recorderCard
                if let error = model.error { ErrorBanner(error) }
                recordingList
            }
        } sidebar: {
            OptionsPanel {
                OptionRow("Format") {
                    Picker("Format", selection: $model.format) {
                        ForEach(RecordFormat.allCases) { Text($0.label).tag($0) }
                    }
                    .fixedSize()
                }
                OptionRow("Channels") {
                    Picker("Channels", selection: $model.isStereo) {
                        Text("Mono").tag(false)
                        Text("Stereo").tag(true)
                    }
                    .fixedSize()
                }
                OptionNote("M4A keeps voice notes small. WAV is uncompressed, which is better if you plan to edit. Transcription runs on this Mac in your system language.")
            }
            .disabled(model.state != .idle)
        }
        .onDisappear { model.stop() }
    }

    private var recorderCard: some View {
        VStack(spacing: 14) {
            Text(RecorderSettings.clock(model.elapsed))
                .font(.system(size: 54, weight: .light, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(model.state == .idle ? .secondary : .primary)
            LevelMeter(level: model.level).frame(maxWidth: 360)
            HStack(spacing: 22) {
                if model.state != .idle {
                    Button {
                        model.togglePause()
                    } label: {
                        Label(model.state == .paused ? "Resume" : "Pause", systemImage: model.state == .paused ? "play.fill" : "pause.fill")
                    }
                    .controlSize(.large)
                }
                Button {
                    if model.state == .idle { model.record() } else { model.stop() }
                } label: {
                    ZStack {
                        Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 3).frame(width: 64, height: 64)
                        RoundedRectangle(cornerRadius: model.state == .idle ? 26 : 6, style: .continuous)
                            .fill(Color.red)
                            .frame(width: model.state == .idle ? 52 : 26, height: model.state == .idle ? 52 : 26)
                    }
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.state == .idle ? "Record" : "Stop")
                .help(model.state == .idle ? "Record" : "Stop and save")
            }
            Text(statusText).font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .card()
    }

    private var statusText: String {
        switch model.state {
        case .idle: "Click the red button to start"
        case .recording: "Recording"
        case .paused: "Paused"
        }
    }

    private var recordingList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Recordings").font(.headline)
            if model.recordings.isEmpty {
                Text("Recordings you make appear here.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(model.recordings) { recording in
                            RecordingRow(recording: recording) { model.transcribe(recording.id) }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card()
    }
}

private struct LevelMeter: View {
    let level: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.inset)
                Capsule().fill(level > 0.9 ? Color.red : Color.green)
                    .frame(width: proxy.size.width)
                    .scaleEffect(x: level, y: 1, anchor: .leading)
                    .animation(.linear(duration: 0.05), value: level)
            }
        }
        .frame(height: 8)
        .accessibilityElement()
        .accessibilityLabel("Input level")
        .accessibilityValue("\(Int(level * 100)) percent")
    }
}

private struct RecordingRow: View {
    let recording: Recording
    let transcribe: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "waveform").foregroundStyle(.secondary)
                Text(recording.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Text(RecorderSettings.clock(recording.duration)).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                if recording.isTranscribing {
                    ProgressView().controlSize(.small)
                } else if recording.transcript == nil {
                    Button("Transcribe", action: transcribe)
                }
                Button("Show in Finder") { Output.reveal([recording.url]) }
            }
            if let error = recording.error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let transcript = recording.transcript {
                Text(transcript).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                HStack {
                    CopyButton(text: transcript)
                    if let file = recording.transcriptURL {
                        Button("Show Text File") { Output.reveal([file]) }
                    }
                }
            }
        }
        .controlSize(.small)
        .padding(10)
        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
