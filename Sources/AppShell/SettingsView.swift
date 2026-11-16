import SwiftUI
import ServiceManagement
import KitCore

/// Settings window (⌘,).
struct SettingsView: View {
    @ObservedObject var hotkey: HotkeyService
    @ObservedObject private var settings = AppSettings.shared
    @StateObject private var login = LoginItem()

    var body: some View {
        Form {
            Section("Results") {
                LabeledContent("Save results in") {
                    HStack(spacing: 8) {
                        Text(settings.outputRoot.path(percentEncoded: false))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                            .help(settings.outputRoot.path(percentEncoded: false))
                        Button("Choose…", action: chooseFolder)
                        Button("Show") { NSWorkspace.shared.open(settings.outputRoot) }
                    }
                }
                Text("Each run gets its own dated folder inside “\(Output.appFolderName)”. Originals are never changed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Show in Finder when done", isOn: $settings.revealWhenDone)
            }

            Section("General") {
                Toggle("Open at login", isOn: Binding(get: { login.isEnabled }, set: { login.set($0) }))
                    .disabled(!login.isAvailable)
                if let note = login.note {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Quick launcher shortcut (\(HotkeyService.displayName))", isOn: $hotkey.isEnabled)
                if hotkey.status == .unavailable {
                    Text("Another app is already using \(HotkeyService.displayName). ⌘K still opens the launcher inside Multitool.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Section("Helper tools") {
                HelperRow(name: "FFmpeg", purpose: "Video and audio tools", path: FFmpeg.ffmpegPath, install: "brew install ffmpeg")
                HelperRow(name: "FFprobe", purpose: "Reading media details (comes with FFmpeg)", path: FFmpeg.ffprobePath, install: "brew install ffmpeg")
                HelperRow(name: "yt-dlp", purpose: "Downloading videos", path: Shell.which("yt-dlp"), install: "brew install yt-dlp")
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func chooseFolder() {
        if let folder = Files.pick(multiple: false, folders: true, files: false).first {
            settings.outputRoot = folder
        }
    }
}

private struct HelperRow: View {
    let name: String
    let purpose: String
    let path: String?
    let install: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: path == nil ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(path == nil ? Color.orange : Color.green)
                .accessibilityLabel(path == nil ? "Missing" : "Installed")
            VStack(alignment: .leading, spacing: 2) {
                Text(name).fontWeight(.medium)
                Text(purpose).font(.caption).foregroundStyle(.secondary)
                if let path {
                    Text(path).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                } else {
                    Text("Not found. Install with Homebrew in Terminal:").font(.caption).foregroundStyle(.secondary)
                    Text(install).font(.caption.monospaced()).textSelection(.enabled)
                }
            }
            Spacer()
            if path == nil { CopyButton("Copy", text: install) }
        }
    }
}

/// Launch-at-login through SMAppService. Only works when running from an .app bundle.
@MainActor
private final class LoginItem: ObservableObject {
    @Published private(set) var isEnabled = false
    @Published private(set) var note: String?
    let isAvailable: Bool

    init() {
        isAvailable = Bundle.main.bundleURL.pathExtension == "app"
        refresh()
        if !isAvailable { note = "Available when Multitool runs from its app bundle." }
    }

    func set(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            note = nil
        } catch {
            note = "Could not change this: \(error.localizedDescription)"
        }
        refresh()
    }

    private func refresh() {
        let status = SMAppService.mainApp.status
        isEnabled = status == .enabled
        if status == .requiresApproval {
            note = "Allow Multitool in System Settings › General › Login Items."
        }
    }
}
