import AppKit
import KitCore

/// Apps that can turn office files into PDF.
enum OfficeEngine: String, CaseIterable, Identifiable {
    case pages = "Pages"
    case keynote = "Keynote"
    case numbers = "Numbers"
    case libreOffice = "LibreOffice"
    case builtIn = "Built-in"

    var id: String { rawValue }

    private var bundleID: String? {
        switch self {
        case .pages: "com.apple.iWork.Pages"
        case .keynote: "com.apple.iWork.Keynote"
        case .numbers: "com.apple.iWork.Numbers"
        case .libreOffice, .builtIn: nil
        }
    }

    var isAvailable: Bool {
        switch self {
        case .builtIn: true
        case .libreOffice: Self.sofficePath != nil
        default: bundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) } != nil
        }
    }

    static var sofficePath: String? {
        if let path = Shell.which("soffice") { return path }
        let bundled = "/Applications/LibreOffice.app/Contents/MacOS/soffice"
        return FileManager.default.isExecutableFile(atPath: bundled) ? bundled : nil
    }

    static func available(from candidates: [OfficeEngine]) -> [OfficeEngine] { candidates.filter(\.isAvailable) }

    // MARK: AppleScript

    static func quoted(_ path: String) -> String {
        "\"" + path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Script lines that open `input` in an iWork app and export it to `output` as PDF.
    static func exportScript(app: OfficeEngine, input: String, output: String, includeNotes: Bool = false) -> [String] {
        let exportLine: String
        switch app {
        case .keynote:
            let style = includeNotes ? "SlideWithNotes" : "IndividualSlides"
            exportLine = "export theDoc to POSIX file \(quoted(output)) as PDF with properties {export style:\(style), PDF image quality:Best}"
        default:
            exportLine = "export theDoc to POSIX file \(quoted(output)) as PDF"
        }
        return [
            "tell application \(quoted(app.rawValue))",
            "set theDoc to open POSIX file \(quoted(input))",
            "try",
            exportLine,
            "close theDoc saving no",
            "on error errorMessage",
            "try",
            "close theDoc saving no",
            "end try",
            "error errorMessage",
            "end try",
            "end tell",
        ]
    }

    static func sofficeArguments(input: String, outputFolder: String, profile: String, includeNotes: Bool) -> [String] {
        var filter = "pdf"
        if includeNotes { filter = "pdf:impress_pdf_Export:{\"ExportNotesPages\":{\"type\":\"boolean\",\"value\":\"true\"}}" }
        return ["-env:UserInstallation=file://\(profile)", "--headless", "--convert-to", filter, "--outdir", outputFolder, input]
    }

    // MARK: Running

    /// How long a conversion may take before the app is stopped. A hung app would otherwise block forever.
    static let conversionTimeout: TimeInterval = 120

    /// Runs the process, killing it (by cancelling `Shell.run`) and throwing if it outlives the time limit.
    static func runLimited(_ executable: String, _ args: [String], app: String, seconds: TimeInterval = conversionTimeout) async throws -> ProcessResult {
        try await withThrowingTaskGroup(of: ProcessResult?.self) { group in
            defer { group.cancelAll() }
            group.addTask { try await Shell.run(executable, args) }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                return nil
            }
            guard let first = try await group.next() else { throw CancellationError() }
            guard let result = first else {
                throw ToolError("\(app) did not finish within \(Int(seconds)) seconds and was stopped. Try again, or open the file in \(app) to check it.")
            }
            return result
        }
    }

    /// Converts `input` to a PDF in `folder` using an installed app. Returns the new PDF.
    static func convert(_ input: URL, engine: OfficeEngine, notes: Bool = false, in folder: URL) async throws -> URL {
        let target = Output.url(for: input, in: folder, ext: "pdf")
        switch engine {
        case .pages, .keynote, .numbers:
            guard engine.isAvailable else { throw ToolError("\(engine.rawValue) is not installed on this Mac.") }
            let lines = exportScript(app: engine, input: input.path, output: target.path, includeNotes: notes)
            let result = try await runLimited("/usr/bin/osascript", lines.flatMap { ["-e", $0] }, app: engine.rawValue)
            guard result.succeeded else { throw ToolError("\(engine.rawValue) could not export this file. \(result.errorTail)") }
        case .libreOffice:
            guard let soffice = sofficePath else { throw ToolError("LibreOffice is not installed on this Mac.") }
            let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("lo-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: scratch) }
            let profile = scratch.appendingPathComponent("profile").path
            let out = scratch.appendingPathComponent("out", isDirectory: true)
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            let result = try await runLimited(soffice, sofficeArguments(input: input.path, outputFolder: out.path, profile: profile, includeNotes: notes), app: engine.rawValue)
            let produced = out.appendingPathComponent(input.deletingPathExtension().lastPathComponent + ".pdf")
            guard result.succeeded, FileManager.default.fileExists(atPath: produced.path) else {
                throw ToolError("LibreOffice could not convert this file. \(result.errorTail)")
            }
            try FileManager.default.moveItem(at: produced, to: target)
        case .builtIn:
            throw ToolError("The built-in engine does not run through this path.")
        }
        guard FileManager.default.fileExists(atPath: target.path) else {
            throw ToolError("\(engine.rawValue) finished but no PDF was created.")
        }
        return target
    }
}
