import SwiftUI
import KitCore

/// The main window's content: the home screen or one open tool.
struct RootView: View {
    @EnvironmentObject private var model: ShellModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            switch model.route {
            case .home:
                VStack(spacing: 0) {
                    HomeTopBar()
                    HomeView()
                }
                .transition(.opacity)
            case let .tool(id, visit):
                if let tool = model.currentTool, tool.id == id {
                    ToolScreen(tool: tool)
                        .id(visit)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(x: 18)))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ShellStyle.canvas)
        .ignoresSafeArea(.container, edges: .top)
        .animation(ShellStyle.motion(ShellStyle.routeDuration, reduce: reduceMotion), value: model.route)
        .environment(\.openTool) { id in model.open(id) }
    }
}

/// One tool: a header bar with back, title and favourite star, then the tool's own view.
struct ToolScreen: View {
    let tool: Tool

    var body: some View {
        VStack(spacing: 0) {
            ToolHeader(tool: tool)
            // Built once per visit: RootView gives each opening a new identity.
            tool.makeView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct ToolHeader: View {
    @EnvironmentObject private var model: ShellModel
    let tool: Tool

    var body: some View {
        HStack(spacing: 14) {
            BackButton { model.goHome() }
            ToolGlyph(tool: tool, size: 32, isSolid: true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 0) {
                    Text(tool.category.title)
                        .foregroundStyle(tool.category.tint)
                        .fontWeight(.semibold)
                    Text(" · " + tool.summary)
                        .foregroundStyle(.secondary)
                }
                .font(.system(size: 11.5))
                .lineLimit(1)
                Text(tool.name)
                    .font(ShellStyle.display(20))
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
            }
            StarButton(isOn: model.isFavourite(tool.id), toolName: tool.name, size: 14) {
                model.toggleFavourite(tool.id)
            }
            Spacer(minLength: 12)
            Button(action: { ShellRuntime.shared?.launcher.show() }) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                    Text("Switch tool")
                    KeyHint("⌘K")
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Open the quick launcher")
        }
        .padding(.leading, ShellStyle.trafficLightInset)
        .padding(.trailing, 18)
        .frame(height: ShellStyle.toolBarHeight)
        .background(WindowDragArea())
        .background(ShellStyle.bar)
        .overlay(alignment: .bottom) { tool.category.tint.opacity(0.55).frame(height: 1.5) }
    }
}

private struct BackButton: View {
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 28, height: 28)
                .background(isHovering ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .onHover { isHovering = $0 }
        .help("Back to all tools (⌘[ or Esc)")
        .accessibilityLabel("Back to all tools")
    }
}
