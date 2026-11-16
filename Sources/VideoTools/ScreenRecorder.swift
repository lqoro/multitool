import AVFoundation
import ScreenCaptureKit
import KitCore

enum RecordingTarget: String, CaseIterable, Identifiable {
    case display, window, area
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

struct RecordingOptions: Equatable {
    var systemAudio = true
    var microphone = false
    var showPointer = true
    var highlightClicks = false
    var hideThisApp = true
    /// Cap on the shorter side (1440, 1080, 720), nil for native.
    var resolution: Int?
    var fps = 30
    var fileType = "mov"
}

enum RecordingSize {
    /// Pixel size for a recording of `width` x `height` native pixels, with the shorter side capped at
    /// `cap`. Never enlarges; always even.
    static func output(width: Int, height: Int, cap: Int?) -> (width: Int, height: Int) {
        guard width > 0, height > 0 else { return (2, 2) }
        let short = min(width, height)
        guard let cap, cap < short else { return (VideoKit.even(width), VideoKit.even(height)) }
        let scale = Double(cap) / Double(short)
        return (VideoKit.even(Int((Double(width) * scale).rounded())), VideoKit.even(Int((Double(height) * scale).rounded())))
    }

    static func fileName(at date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Screen Recording \(formatter.string(from: date))"
    }
}

/// Records with ScreenCaptureKit straight to a movie file (SCRecordingOutput, macOS 15).
@MainActor
final class ScreenRecorder: NSObject, ObservableObject {
    @Published private(set) var displays: [SCDisplay] = []
    @Published private(set) var windows: [SCWindow] = []
    @Published private(set) var isRecording = false
    @Published private(set) var startedAt: Date?
    @Published private(set) var savedURL: URL?
    @Published var error: String?
    @Published private(set) var needsPermission = false

    private var ownApp: SCRunningApplication?
    private var stream: SCStream?
    private var recordingOutput: SCRecordingOutput?
    private var outputURL: URL?

    func refresh() async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            needsPermission = false
            displays = content.displays
            ownApp = content.applications.first { $0.processID == ProcessInfo.processInfo.processIdentifier }
            windows = content.windows.filter {
                $0.isOnScreen && $0.windowLayer == 0 && $0.frame.width > 40 && $0.frame.height > 40
                    && $0.owningApplication?.processID != ProcessInfo.processInfo.processIdentifier
            }
        } catch {
            needsPermission = !CGPreflightScreenCaptureAccess()
            if needsPermission { CGRequestScreenCaptureAccess() } else { self.error = error.localizedDescription }
        }
    }

    static func windowTitle(_ window: SCWindow) -> String {
        let app = window.owningApplication?.applicationName ?? "Window"
        guard let title = window.title, !title.isEmpty else { return app }
        return "\(app) – \(title)"
    }

    /// `area` is in points, top-left origin, relative to `display`.
    func start(target: RecordingTarget, display: SCDisplay?, window: SCWindow?, area: CGRect?, options: RecordingOptions) async {
        guard !isRecording else { return }
        error = nil
        savedURL = nil
        do {
            if options.microphone { try await Self.authorizeMicrophone() }
            let filter: SCContentFilter
            switch target {
            case .window:
                guard let window else { throw ToolError("Choose a window to record.") }
                filter = SCContentFilter(desktopIndependentWindow: window)
            case .display, .area:
                guard let display else { throw ToolError("Choose a display to record.") }
                let hidden = options.hideThisApp ? [ownApp].compactMap { $0 } : []
                filter = SCContentFilter(display: display, excludingApplications: hidden, exceptingWindows: [])
            }
            let config = SCStreamConfiguration()
            let scale = CGFloat(filter.pointPixelScale)
            var source = filter.contentRect.size
            if target == .area {
                guard let area, area.width >= 16, area.height >= 16 else { throw ToolError("Drag out an area to record first.") }
                config.sourceRect = area
                source = area.size
            }
            let size = RecordingSize.output(width: Int(source.width * scale), height: Int(source.height * scale), cap: options.resolution)
            config.width = size.width
            config.height = size.height
            config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(options.fps))
            config.queueDepth = 6
            config.showsCursor = options.showPointer
            config.showMouseClicks = options.highlightClicks
            config.capturesAudio = options.systemAudio
            config.excludesCurrentProcessAudio = true
            config.captureMicrophone = options.microphone

            let folder = try Output.runFolder(for: "Record Screen")
            let url = Output.uniqueURL(in: folder, name: RecordingSize.fileName(at: Date()), ext: options.fileType)
            let recordingConfig = SCRecordingOutputConfiguration()
            recordingConfig.outputURL = url
            recordingConfig.outputFileType = options.fileType == "mp4" ? .mp4 : .mov
            recordingConfig.videoCodecType = .h264
            let output = SCRecordingOutput(configuration: recordingConfig, delegate: self)

            let stream = SCStream(filter: filter, configuration: config, delegate: self)
            try stream.addRecordingOutput(output)
            self.stream = stream
            recordingOutput = output
            outputURL = url
            do {
                try await stream.startCapture()
            } catch {
                cleanUp(removeEmptyFolder: true)
                throw error
            }
            isRecording = true
            startedAt = Date()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func stop() async {
        guard let stream, isRecording else { return }
        do {
            try await stream.stopCapture()
        } catch {
            self.error = error.localizedDescription
            finish()
        }
    }

    private static func authorizeMicrophone() async throws {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return
        case .notDetermined:
            // Asking without the usage text in Info.plist terminates the process, so check first.
            guard Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil else {
                throw ToolError("This build of the app is missing its microphone permission text, so it cannot record the microphone.")
            }
            if await AVCaptureDevice.requestAccess(for: .audio) { return }
        default: break
        }
        throw ToolError("Microphone access is off. Turn it on for this app in System Settings › Privacy & Security › Microphone.")
    }

    /// Called once the file is closed (or the stream died).
    private func finish() {
        let url = outputURL
        cleanUp(removeEmptyFolder: true)
        if let url, FileManager.default.fileExists(atPath: url.path), Files.size(url) > 0 {
            savedURL = url
            if AppSettings.shared.revealWhenDone { Output.reveal([url]) }
        }
    }

    private func cleanUp(removeEmptyFolder: Bool) {
        if removeEmptyFolder, let folder = outputURL?.deletingLastPathComponent(),
           (try? FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty) == true {
            try? FileManager.default.removeItem(at: folder)
        }
        stream = nil
        recordingOutput = nil
        outputURL = nil
        isRecording = false
        startedAt = nil
    }
}

extension ScreenRecorder: SCStreamDelegate, SCRecordingOutputDelegate {
    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            self.error = error.localizedDescription
            self.finish()
        }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        Task { @MainActor in
            self.error = error.localizedDescription
            try? await self.stream?.stopCapture()
            self.finish()
        }
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in self.finish() }
    }
}
