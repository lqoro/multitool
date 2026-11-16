import SwiftUI
import KitCore

/// Design tokens for the window chrome: a warm paper canvas in light mode, a cool near-black in dark,
/// serif display type for headings, and category tints carrying the colour.
enum ShellStyle {
    static let homeBarHeight: CGFloat = 52
    static let toolBarHeight: CGFloat = 58
    /// Room left for the window's close/minimise/zoom buttons.
    static let trafficLightInset: CGFloat = 84
    static let gutter: CGFloat = 30
    static let railWidth: CGFloat = 138
    static let railGap: CGFloat = 22
    static let sectionGap: CGFloat = 30
    static let cellMinWidth: CGFloat = 226
    static let cellRadius: CGFloat = 9
    static let tileRadius: CGFloat = 13
    static let hoverDuration: Double = 0.12
    static let routeDuration: Double = 0.2

    static let canvas = dynamic(light: NSColor(srgbRed: 0.957, green: 0.949, blue: 0.933, alpha: 1),
                                dark: NSColor(srgbRed: 0.078, green: 0.080, blue: 0.092, alpha: 1))
    static let surface = dynamic(light: NSColor(srgbRed: 1, green: 0.998, blue: 0.992, alpha: 1),
                                 dark: NSColor(srgbRed: 0.135, green: 0.138, blue: 0.155, alpha: 1))
    static let bar = dynamic(light: NSColor(srgbRed: 0.937, green: 0.927, blue: 0.906, alpha: 1),
                             dark: NSColor(srgbRed: 0.106, green: 0.108, blue: 0.122, alpha: 1))
    static let star = dynamic(light: NSColor(srgbRed: 0.84, green: 0.56, blue: 0.04, alpha: 1),
                              dark: NSColor(srgbRed: 1, green: 0.80, blue: 0.27, alpha: 1))
    static var hairline: Color { Color.primary.opacity(0.09) }

    static func display(_ size: CGFloat) -> Font {
        .system(size: size, weight: .bold, design: .serif)
    }

    /// Animation for state changes, or none when the user asked for reduced motion.
    static func motion(_ duration: Double, reduce: Bool) -> Animation? {
        reduce ? nil : .easeOut(duration: duration)
    }

    private static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }
}

/// A tool's (or category's) symbol on a tinted rounded square.
struct ToolGlyph: View {
    let symbol: String
    let fallback: String
    let tint: Color
    var size: CGFloat = 30
    var isSolid = false

    init(tool: Tool, size: CGFloat = 30, isSolid: Bool = false) {
        self.init(symbol: tool.symbol, fallback: tool.category.symbol, tint: tool.category.tint, size: size, isSolid: isSolid)
    }

    init(symbol: String, fallback: String, tint: Color, size: CGFloat = 30, isSolid: Bool = false) {
        self.symbol = symbol
        self.fallback = fallback
        self.tint = tint
        self.size = size
        self.isSolid = isSolid
    }

    /// A tool may name a symbol this macOS version does not have; show its category symbol instead.
    private var resolvedSymbol: String {
        NSImage(systemSymbolName: symbol, accessibilityDescription: nil) == nil ? fallback : symbol
    }

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(isSolid ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(tint.opacity(0.16)))
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: resolvedSymbol)
                    .font(.system(size: size * 0.46, weight: .medium))
                    .foregroundStyle(isSolid ? AnyShapeStyle(.white) : AnyShapeStyle(tint))
            }
            .accessibilityHidden(true)
    }
}

/// Favourite toggle. Icon-only, so it carries its own label and tooltip.
struct StarButton: View {
    let isOn: Bool
    let toolName: String
    var size: CGFloat = 13
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isOn ? "star.fill" : "star")
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(isOn ? AnyShapeStyle(ShellStyle.star) : AnyShapeStyle(.secondary))
                .frame(width: size + 14, height: size + 14)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isOn ? "Remove from favourites" : "Add to favourites")
        .accessibilityLabel(isOn ? "Remove \(toolName) from favourites" : "Add \(toolName) to favourites")
    }
}

/// Small keyboard-key label, e.g. "⌘F".
struct KeyHint: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Lets the user drag the window by empty parts of the top bar (the title bar is hidden).
struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}
}
