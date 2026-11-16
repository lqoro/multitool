import SwiftUI
import UniformTypeIdentifiers

public enum Theme {
    public static let cornerRadius: CGFloat = 12
    public static let spacing: CGFloat = 14
    public static let sidebarWidth: CGFloat = 290
    public static var card: Color { Color(nsColor: .controlBackgroundColor) }
    public static var inset: Color { Color(nsColor: .underPageBackgroundColor).opacity(0.5) }
    public static var stroke: Color { Color.primary.opacity(0.08) }
}

public extension View {
    /// Standard rounded panel used for every block of a tool screen.
    func card(padding: CGFloat = 14) -> some View {
        self.padding(padding)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous).strokeBorder(Theme.stroke))
    }
}

/// Main area on the left, fixed-width column on the right. The standard tool screen shape.
public struct ToolLayout<Main: View, Sidebar: View>: View {
    private let main: Main
    private let sidebar: Sidebar

    public init(@ViewBuilder main: () -> Main, @ViewBuilder sidebar: () -> Sidebar) {
        self.main = main()
        self.sidebar = sidebar()
    }

    public var body: some View {
        HStack(alignment: .top, spacing: Theme.spacing) {
            main.frame(maxWidth: .infinity, maxHeight: .infinity)
            sidebar.frame(width: Theme.sidebarWidth).frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(Theme.spacing)
    }
}

/// Titled card holding `OptionRow`s.
public struct OptionsPanel<Content: View>: View {
    private let title: String
    private let subtitle: String?
    private let content: Content

    public init(_ title: String = "Options", subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

/// "Label ........ control" row.
public struct OptionRow<Control: View>: View {
    private let label: String
    private let control: Control

    public init(_ label: String, @ViewBuilder control: () -> Control) {
        self.label = label
        self.control = control()
    }

    public var body: some View {
        HStack {
            Text(label)
            Spacer(minLength: 8)
            control.labelsHidden()
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// Small grey explanatory text under options.
public struct OptionNote: View {
    private let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// Dashed drop target that also opens a file picker on click.
public struct DropZone: View {
    private let types: [UTType]
    private let allowsFolders: Bool
    private let multiple: Bool
    private let prompt: String
    private let symbol: String
    private let onDrop: ([URL]) -> Void
    @State private var isTargeted = false

    /// `onDrop` receives files already expanded from folders and filtered to `types`.
    public init(
        types: [UTType] = [],
        allowsFolders: Bool = true,
        multiple: Bool = true,
        prompt: String = "Drop files here",
        symbol: String = "arrow.down.doc",
        onDrop: @escaping ([URL]) -> Void
    ) {
        self.types = types
        self.allowsFolders = allowsFolders
        self.multiple = multiple
        self.prompt = prompt
        self.symbol = symbol
        self.onDrop = onDrop
    }

    public var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 34, weight: .light)).foregroundStyle(.secondary)
            Text(prompt).font(.title3.weight(.medium))
            Text(allowsFolders ? "or click to choose files or a folder" : "or click to choose")
                .font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .fill(isTargeted ? Color.accentColor.opacity(0.12) : Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .strokeBorder(isTargeted ? Color.accentColor : Color.primary.opacity(0.18), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
        )
        .contentShape(Rectangle())
        .onTapGesture { deliver(Files.pick(types: types, multiple: multiple, folders: allowsFolders)) }
        .fileDrop(isTargeted: $isTargeted, perform: deliver)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(prompt)
    }

    private func deliver(_ urls: [URL]) {
        let files = Files.expand(urls, types: types)
        guard !files.isEmpty else { return }
        onDrop(multiple ? files : Array(files.prefix(1)))
    }
}

public extension View {
    /// Accepts file URLs dropped from Finder. URLs are delivered raw (folders not expanded).
    func fileDrop(isTargeted: Binding<Bool>? = nil, perform: @escaping ([URL]) -> Void) -> some View {
        onDrop(of: [.fileURL], isTargeted: isTargeted) { providers in
            let group = DispatchGroup()
            var urls = [URL?](repeating: nil, count: providers.count)
            for (index, provider) in providers.enumerated() {
                group.enter()
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    DispatchQueue.main.async {
                        urls[index] = url
                        group.leave()
                    }
                }
            }
            group.notify(queue: .main) { perform(urls.compactMap { $0 }) }
            return true
        }
    }
}

public struct CopyButton: View {
    private let title: String
    private let text: () -> String
    @State private var copied = false

    public init(_ title: String = "Copy", text: @escaping @autoclosure () -> String) {
        self.title = title
        self.text = text
    }

    public var body: some View {
        Button {
            Output.copy(text())
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
        } label: {
            Label(copied ? "Copied" : title, systemImage: copied ? "checkmark" : "doc.on.doc")
        }
    }
}

/// Monospaced text area with a title bar, for text-in/text-out tools.
public struct TextPane<Accessory: View>: View {
    private let title: String
    @Binding private var text: String
    private let editable: Bool
    private let monospaced: Bool
    private let placeholder: String
    private let accessory: Accessory

    public init(
        _ title: String,
        text: Binding<String>,
        editable: Bool = true,
        monospaced: Bool = true,
        placeholder: String = "",
        @ViewBuilder accessory: () -> Accessory = { EmptyView() }
    ) {
        self.title = title
        self._text = text
        self.editable = editable
        self.monospaced = monospaced
        self.placeholder = placeholder
        self.accessory = accessory()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                accessory
                if editable {
                    Button("Paste") { text = NSPasteboard.general.string(forType: .string) ?? text }
                    Button("Clear") { text = "" }.disabled(text.isEmpty)
                }
                CopyButton(text: text).disabled(text.isEmpty)
            }
            .controlSize(.small)
            ZStack(alignment: .topLeading) {
                if editable {
                    TextEditor(text: $text)
                        .font(monospaced ? .system(.body, design: .monospaced) : .body)
                        .scrollContentBackground(.hidden)
                } else {
                    ScrollView {
                        Text(text)
                            .font(monospaced ? .system(.body, design: .monospaced) : .body)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 5)
                    }
                }
                if text.isEmpty && !placeholder.isEmpty {
                    Text(placeholder).foregroundStyle(.tertiary).padding(.horizontal, 5).allowsHitTesting(false)
                }
            }
            .padding(6)
            .background(Theme.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
    }
}

/// Green "saved" strip with a Show in Finder button.
public struct ResultBanner: View {
    private let message: String
    private let urls: [URL]

    public init(_ message: String, urls: [URL]) {
        self.message = message
        self.urls = urls
    }

    public var body: some View {
        HStack {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            Text(message).lineLimit(2)
            Spacer()
            if !urls.isEmpty { Button("Show in Finder") { Output.reveal(urls) } }
        }
        .card(padding: 10)
    }
}

/// Red strip for a failure message.
public struct ErrorBanner: View {
    private let message: String
    public init(_ message: String) { self.message = message }
    public var body: some View {
        HStack(alignment: .top) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .card(padding: 10)
    }
}

/// Wraps tools that need FFmpeg. Shows a one-click Homebrew install if it is missing.
public struct FFmpegGate<Content: View>: View {
    private let content: () -> Content
    @State private var installed = FFmpeg.isInstalled
    @State private var installing = false
    @State private var log = ""
    @State private var error: String?
    @State private var installTask: Task<Void, Never>?

    public init(@ViewBuilder content: @escaping () -> Content) { self.content = content }

    public var body: some View {
        if installed {
            content()
        } else {
            VStack(spacing: 12) {
                Image(systemName: "shippingbox").font(.system(size: 40, weight: .light)).foregroundStyle(.secondary)
                Text("This tool needs FFmpeg").font(.title2.weight(.semibold))
                Text("FFmpeg is a free, open-source video engine. It installs once with Homebrew and runs on this Mac.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 420)
                if installing {
                    ProgressView().controlSize(.small)
                    Text(log).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: 480)
                } else if Shell.which("brew") != nil {
                    Button("Install FFmpeg") { install() }.buttonStyle(.borderedProminent)
                } else {
                    Text("Homebrew is not installed. Get it from brew.sh, then run: brew install ffmpeg")
                        .font(.callout).textSelection(.enabled)
                }
                Button("Check Again") { installed = FFmpeg.isInstalled }.controlSize(.small)
                if let error { ErrorBanner(error).frame(maxWidth: 480) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding()
            .onDisappear { installTask?.cancel(); installTask = nil }
        }
    }

    private func install() {
        guard let brew = Shell.which("brew") else { return }
        installing = true
        error = nil
        installTask = Task {
            do {
                let result = try await Shell.run(brew, ["install", "ffmpeg"]) { line in
                    Task { @MainActor in log = line }
                }
                if !result.succeeded { error = result.errorTail }
            } catch is CancellationError {
                installing = false
                return
            } catch {
                self.error = error.localizedDescription
            }
            installing = false
            installed = FFmpeg.isInstalled
            installTask = nil
        }
    }
}
