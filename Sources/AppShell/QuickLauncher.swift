import AppKit
import Carbon.HIToolbox
import SwiftUI
import KitCore

/// State of the quick-launcher panel: the typed text and the highlighted row.
@MainActor
final class LauncherModel: ObservableObject {
    static let resultLimit = 8

    @Published var query = "" { didSet { selection = 0 } }
    @Published var selection = 0
    /// Bumped each time the panel opens so the search field takes focus again.
    @Published private(set) var focusToken = 0

    private let shell: ShellModel
    let onOpen: (String) -> Void

    init(shell: ShellModel, onOpen: @escaping (String) -> Void) {
        self.shell = shell
        self.onOpen = onOpen
    }

    /// Best matches; with no text, the most recently used tools come first.
    var results: [Tool] {
        Array(ToolRanking.rank(shell.tools, query: query, recents: shell.shelf.recents).prefix(Self.resultLimit))
    }

    func reset() {
        query = ""
        selection = 0
        focusToken += 1
    }

    func move(_ delta: Int) {
        let count = results.count
        guard count > 0 else { return }
        selection = (selection + delta + count) % count
    }

    func openSelected() {
        let results = results
        guard results.indices.contains(selection) else { return }
        onOpen(results[selection].id)
    }
}

/// Floating panel that can take the keyboard without activating the app, like Spotlight.
private final class LauncherPanel: NSPanel {
    var onKey: ((NSEvent) -> Bool)?
    var onResign: (() -> Void)?

    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        // Arrow keys, Return and Esc are handled before the search field's editor sees them.
        if event.type == .keyDown, onKey?(event) == true { return }
        super.sendEvent(event)
    }

    override func resignKey() {
        super.resignKey()
        onResign?()
    }
}

/// Shows and hides the quick launcher.
@MainActor
final class LauncherPanelController {
    static let size = NSSize(width: 600, height: 420)

    private let model: LauncherModel
    private lazy var panel: LauncherPanel = makePanel()

    init(model shell: ShellModel, open: @escaping (String) -> Void) {
        var dismiss: () -> Void = {}
        model = LauncherModel(shell: shell) { id in
            dismiss()
            open(id)
        }
        dismiss = { [weak self] in self?.hide() }
    }

    var isVisible: Bool { panel.isVisible }

    func toggle() {
        isVisible ? hide() : show()
    }

    func show() {
        model.reset()
        position(panel)
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
    }

    private func makePanel() -> LauncherPanel {
        let panel = LauncherPanel(contentRect: NSRect(origin: .zero, size: Self.size),
                                  styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
                                  backing: .buffered, defer: true)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.title = "Quick Launcher"
        panel.setAccessibilityLabel("Quick Launcher")

        let host = NSHostingView(rootView: LauncherView(model: model))
        host.sizingOptions = []
        panel.contentView = host
        panel.onKey = { [weak self] event in self?.handle(event) ?? false }
        panel.onResign = { [weak self] in self?.hide() }
        return panel
    }

    private func handle(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard modifiers.isEmpty || modifiers == .shift else { return false }
        switch Int(event.keyCode) {
        case kVK_DownArrow: model.move(1)
        case kVK_UpArrow: model.move(-1)
        case kVK_Return, kVK_ANSI_KeypadEnter: model.openSelected()
        case kVK_Escape: hide()
        default: return false
        }
        return true
    }

    /// Centred horizontally, a little above the middle of the screen with the mouse on it.
    private func position(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        let origin = NSPoint(x: frame.midX - Self.size.width / 2,
                             y: frame.minY + frame.height * 0.62 - Self.size.height / 2)
        panel.setFrame(NSRect(origin: origin, size: Self.size), display: false)
    }
}

/// The launcher's content: a large search field over a short ranked list.
private struct LauncherView: View {
    @ObservedObject var model: LauncherModel
    @FocusState private var isFocused: Bool

    var body: some View {
        let results = model.results
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Open a tool…", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 22, weight: .regular))
                    .focused($isFocused)
                    .accessibilityLabel("Tool name")
                KeyHint("esc")
            }
            .padding(.horizontal, 18)
            .frame(height: 62)

            ShellStyle.hairline.frame(height: 1)

            if results.isEmpty {
                VStack(spacing: 6) {
                    Text("No tool matches “\(model.query)”").font(ShellStyle.display(16))
                    Text("Try another word, like “compress” or “pdf”.").font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 2) {
                            if model.query.isEmpty {
                                Text("Recently used first")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                            }
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, tool in
                                LauncherRow(tool: tool, isSelected: index == model.selection)
                                    .id(index)
                                    .onTapGesture {
                                        model.selection = index
                                        model.openSelected()
                                    }
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: model.selection) { proxy.scrollTo(model.selection) }
                }
            }

            ShellStyle.hairline.frame(height: 1)
            HStack(spacing: 14) {
                Label { Text("move") } icon: { KeyHint("↑↓") }
                Label { Text("open") } icon: { KeyHint("↩") }
                Spacer()
                Text(HotkeyService.displayName + " from anywhere")
            }
            .labelStyle(HintLabelStyle())
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .frame(height: 30)
        }
        .frame(width: LauncherPanelController.size.width, height: LauncherPanelController.size.height)
        .background(.regularMaterial)
        .background(ShellStyle.canvas.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(ShellStyle.hairline))
        .onChange(of: model.focusToken, initial: true) { isFocused = true }
    }
}

private struct HintLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) { configuration.icon; configuration.title }
    }
}

private struct LauncherRow: View {
    let tool: Tool
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            ToolGlyph(tool: tool, size: 32, isSolid: isSelected)
            VStack(alignment: .leading, spacing: 1) {
                Text(tool.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(tool.summary).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 10)
            Text(tool.category.title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(tool.category.tint)
            if isSelected { KeyHint("↩") }
        }
        .padding(.horizontal, 10)
        .frame(height: 46)
        .background(isSelected ? tool.category.tint.opacity(0.16) : .clear,
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(tool.name), \(tool.category.title). \(tool.summary)")
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }
}
