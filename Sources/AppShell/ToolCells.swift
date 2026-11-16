import SwiftUI
import KitCore

/// One tool in a category grid: glyph, name and a one-line summary.
struct ToolCell: View {
    @EnvironmentObject private var model: ShellModel
    let tool: Tool
    var isTopHit = false

    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isFavourite: Bool { model.isFavourite(tool.id) }

    var body: some View {
        Button(action: { model.open(tool.id) }) {
            HStack(spacing: 10) {
                ToolGlyph(tool: tool, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(tool.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(tool.summary)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 26)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background, in: RoundedRectangle(cornerRadius: ShellStyle.cellRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: ShellStyle.cellRadius, style: .continuous)
                    .strokeBorder(isTopHit ? tool.category.tint.opacity(0.5) : (isHovering ? ShellStyle.hairline : .clear))
            }
            .contentShape(RoundedRectangle(cornerRadius: ShellStyle.cellRadius, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .overlay(alignment: .trailing) { trailingAccessory.padding(.trailing, 5) }
        .onHover { isHovering = $0 }
        .animation(ShellStyle.motion(ShellStyle.hoverDuration, reduce: reduceMotion), value: isHovering)
        .help(tool.summary)
        .toolContextMenu(tool)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(tool.name). \(tool.summary)")
        .accessibilityAction(named: isFavourite ? "Remove from favourites" : "Add to favourites") {
            model.toggleFavourite(tool.id)
        }
    }

    @ViewBuilder
    private var trailingAccessory: some View {
        if isHovering || isFavourite {
            StarButton(isOn: isFavourite, toolName: tool.name, size: 11) { model.toggleFavourite(tool.id) }
        } else if isTopHit {
            KeyHint("↩").padding(.trailing, 4)
        }
    }

    private var background: Color {
        if isTopHit { return tool.category.tint.opacity(isHovering ? 0.16 : 0.10) }
        return isHovering ? ShellStyle.surface : .clear
    }
}

/// A favourite, shown larger than the grid cells so the pinned row reads first.
struct PinnedTile: View {
    @EnvironmentObject private var model: ShellModel
    let tool: Tool

    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: ShellStyle.tileRadius, style: .continuous) }

    var body: some View {
        Button(action: { model.open(tool.id) }) {
            VStack(alignment: .leading, spacing: 0) {
                ToolGlyph(tool: tool, size: 30, isSolid: true)
                Spacer(minLength: 8)
                Text(tool.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(tool.category.title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(tool.category.tint)
                    .lineLimit(1)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 94, maxHeight: 94, alignment: .leading)
            .background {
                shape.fill(ShellStyle.surface)
                shape.fill(LinearGradient(colors: [tool.category.tint.opacity(0.20), tool.category.tint.opacity(0.02)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay(shape.strokeBorder(isHovering ? tool.category.tint.opacity(0.55) : ShellStyle.hairline))
            .shadow(color: .black.opacity(isHovering ? 0.14 : 0.05), radius: isHovering ? 9 : 2, y: isHovering ? 4 : 1)
            .contentShape(shape)
        }
        .buttonStyle(PressableStyle())
        .overlay(alignment: .topTrailing) {
            StarButton(isOn: true, toolName: tool.name, size: 11) { model.toggleFavourite(tool.id) }
                .padding(6)
                .opacity(isHovering ? 1 : 0.55)
        }
        .onHover { isHovering = $0 }
        .animation(ShellStyle.motion(ShellStyle.hoverDuration, reduce: reduceMotion), value: isHovering)
        .help(tool.summary)
        .toolContextMenu(tool)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(tool.name). \(tool.summary)")
    }
}

/// A recently used tool: just enough to jump back in.
struct RecentPill: View {
    @EnvironmentObject private var model: ShellModel
    let tool: Tool

    @State private var isHovering = false

    var body: some View {
        Button(action: { model.open(tool.id) }) {
            HStack(spacing: 6) {
                Image(systemName: "circle.fill")
                    .font(.system(size: 6))
                    .foregroundStyle(tool.category.tint)
                    .accessibilityHidden(true)
                Text(tool.name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(isHovering ? ShellStyle.surface : Color.primary.opacity(0.045), in: Capsule())
            .overlay(Capsule().strokeBorder(isHovering ? tool.category.tint.opacity(0.5) : ShellStyle.hairline))
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .onHover { isHovering = $0 }
        .help(tool.summary)
        .toolContextMenu(tool)
    }
}

/// Dims and very slightly shrinks while pressed.
struct PressableStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
    }
}

private struct ToolContextMenu: ViewModifier {
    @EnvironmentObject private var model: ShellModel
    let tool: Tool

    func body(content: Content) -> some View {
        content.contextMenu {
            Button("Open") { model.open(tool.id) }
            Button(model.isFavourite(tool.id) ? "Remove from Favourites" : "Add to Favourites") {
                model.toggleFavourite(tool.id)
            }
        }
    }
}

extension View {
    func toolContextMenu(_ tool: Tool) -> some View {
        modifier(ToolContextMenu(tool: tool))
    }
}
