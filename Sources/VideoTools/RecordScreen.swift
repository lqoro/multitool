import SwiftUI
import ScreenCaptureKit
import KitCore

struct RecordScreenView: View {
    @StateObject private var recorder = ScreenRecorder()
    @State private var target = RecordingTarget.display
    @State private var displayID: CGDirectDisplayID?
    @State private var windowID: CGWindowID?
    @State private var area: CGRect?
    @State private var options = RecordingOptions()

    private var display: SCDisplay? { recorder.displays.first { $0.displayID == displayID } ?? recorder.displays.first }
    private var window: SCWindow? { recorder.windows.first { $0.windowID == windowID } }
    private var canRecord: Bool {
        switch target {
        case .display: display != nil
        case .window: window != nil
        case .area: display != nil && area != nil
        }
    }

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                if recorder.needsPermission { permissionCard }
                sourceCard
                if let error = recorder.error { ErrorBanner(error) }
                if let url = recorder.savedURL, !recorder.isRecording { ResultBanner("Saved \(url.lastPathComponent)", urls: [url]) }
                Spacer(minLength: 0)
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                OptionsPanel {
                    OptionRow("System audio") { Toggle("System audio", isOn: $options.systemAudio).toggleStyle(.switch) }
                    OptionRow("Microphone") { Toggle("Microphone", isOn: $options.microphone).toggleStyle(.switch) }
                    OptionRow("Show pointer") { Toggle("Show pointer", isOn: $options.showPointer).toggleStyle(.switch) }
                    OptionRow("Highlight clicks") { Toggle("Highlight clicks", isOn: $options.highlightClicks).toggleStyle(.switch) }
                    if target != .window {
                        OptionRow("Hide this app") { Toggle("Hide this app", isOn: $options.hideThisApp).toggleStyle(.switch) }
                    }
                    OptionRow("Resolution") {
                        Picker("Resolution", selection: $options.resolution) {
                            Text("Native").tag(Int?.none)
                            Text("1440p").tag(Int?.some(1440))
                            Text("1080p").tag(Int?.some(1080))
                            Text("720p").tag(Int?.some(720))
                        }.fixedSize()
                    }
                    OptionRow("Frame rate") {
                        Picker("Frame rate", selection: $options.fps) {
                            Text("30 fps").tag(30)
                            Text("60 fps").tag(60)
                        }.pickerStyle(.segmented).fixedSize()
                    }
                    OptionRow("Format") {
                        Picker("Format", selection: $options.fileType) {
                            Text("MOV").tag("mov")
                            Text("MP4").tag("mp4")
                        }.pickerStyle(.segmented).fixedSize()
                    }
                    OptionNote("Recordings are H.264. Recording is never enlarged past the screen's own size.")
                }
                .disabled(recorder.isRecording)
                Spacer(minLength: 0)
                recordCard
            }
        }
        .task { await recorder.refresh() }
    }

    private var permissionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Screen recording is not allowed yet", systemImage: "lock.shield").font(.headline)
            OptionNote("Allow this app under System Settings › Privacy & Security › Screen & System Audio Recording, then reopen it.")
            HStack {
                Button("Open System Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Button("Check Again") { Task { await recorder.refresh() } }
            }.controlSize(.small)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var sourceCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Record", selection: $target) {
                ForEach(RecordingTarget.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            switch target {
            case .display, .area:
                OptionRow("Display") {
                    Picker("Display", selection: Binding(get: { display?.displayID }, set: { displayID = $0; area = nil })) {
                        ForEach(Array(recorder.displays.enumerated()), id: \.element.displayID) { index, item in
                            Text("Display \(index + 1) (\(item.width) × \(item.height))").tag(Optional(item.displayID))
                        }
                    }.fixedSize()
                }
                if target == .area {
                    HStack {
                        Text(area.map { "Area: \(Int($0.width)) × \(Int($0.height)) at \(Int($0.minX)), \(Int($0.minY))" } ?? "No area chosen yet")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button(area == nil ? "Choose Area…" : "Choose Again…") { chooseArea() }
                            .disabled(display == nil)
                    }
                }
            case .window:
                HStack {
                    Picker("Window", selection: $windowID) {
                        Text("Choose a window").tag(CGWindowID?.none)
                        ForEach(recorder.windows, id: \.windowID) { Text(ScreenRecorder.windowTitle($0)).tag(Optional($0.windowID)) }
                    }
                    Button("Refresh") { Task { await recorder.refresh() } }
                }
            }
        }
        .disabled(recorder.isRecording)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var recordCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if recorder.isRecording, let started = recorder.startedAt {
                TimelineView(.periodic(from: started, by: 1)) { context in
                    Label(VideoKit.formatTime(context.date.timeIntervalSince(started)).components(separatedBy: ".")[0], systemImage: "record.circle")
                        .font(.system(size: 26, weight: .semibold, design: .rounded)).foregroundStyle(.red)
                }
            } else {
                Text("Files are saved to a new folder in Downloads.").font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                if recorder.isRecording {
                    Button("Stop") { Task { await recorder.stop() } }
                        .buttonStyle(.borderedProminent).tint(.red)
                } else {
                    Button("Record") { record() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canRecord)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func chooseArea() {
        guard let display else { return }
        Task { if let picked = await AreaPicker.pick(displayID: display.displayID) { area = picked } }
    }

    private func record() {
        Task { await recorder.start(target: target, display: display, window: window, area: area, options: options) }
    }
}
