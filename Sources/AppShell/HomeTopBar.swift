import SwiftUI
import KitCore

/// Top of the home screen: category filter on the left, search on the right.
struct HomeTopBar: View {
    @EnvironmentObject private var model: ShellModel

    var body: some View {
        HStack(spacing: 14) {
            ViewThatFits(in: .horizontal) {
                CategoryFilter(isCompact: false)
                CategoryFilter(isCompact: true)
            }
            Spacer(minLength: 0)
            SearchField()
                .frame(width: 230)
        }
        .padding(.leading, ShellStyle.trafficLightInset)
        .padding(.trailing, 16)
        .frame(height: ShellStyle.homeBarHeight)
        .background(WindowDragArea())
        .background(ShellStyle.bar)
        .overlay(alignment: .bottom) { ShellStyle.hairline.frame(height: 1) }
    }
}

private struct CategoryFilter: View {
    @EnvironmentObject private var model: ShellModel
    let isCompact: Bool

    var body: some View {
        HStack(spacing: 3) {
            FilterChip(title: "All", symbol: "square.grid.2x2", tint: .primary, isCompact: isCompact, isSelected: model.category == nil) {
                model.category = nil
            }
            ForEach(ToolCategory.allCases) { category in
                FilterChip(title: category.title, symbol: category.symbol, tint: category.tint, isCompact: isCompact,
                           isSelected: model.category == category) {
                    model.category = category
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Category filter")
    }
}

private struct FilterChip: View {
    let title: String
    let symbol: String
    let tint: Color
    let isCompact: Bool
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isCompact {
                    Image(systemName: symbol)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isSelected ? AnyShapeStyle(tint) : AnyShapeStyle(.secondary))
                        .frame(width: 18)
                } else {
                    Circle()
                        .fill(tint.opacity(isSelected ? 1 : 0.55))
                        .frame(width: 6, height: 6)
                    Text(title)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .fixedSize()
                }
            }
            .padding(.horizontal, isCompact ? 7 : 9)
            .frame(height: 27)
            .background(background, in: Capsule())
            .overlay(Capsule().strokeBorder(isSelected ? tint.opacity(0.45) : .clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(ShellStyle.motion(ShellStyle.hoverDuration, reduce: reduceMotion), value: isSelected)
        .help(isCompact ? title : "")
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var background: Color {
        if isSelected { return tint.opacity(0.16) }
        return isHovering ? Color.primary.opacity(0.06) : .clear
    }
}

private struct SearchField: View {
    @EnvironmentObject private var model: ShellModel
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search tools", text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($isFocused)
                .onSubmit { model.openTopHit() }
                .onExitCommand(perform: dismiss)
            if model.query.isEmpty {
                KeyHint("⌘F")
            } else {
                Button(action: { model.query = "" }) {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
                .help("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(ShellStyle.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isFocused ? Color.accentColor.opacity(0.7) : ShellStyle.hairline, lineWidth: isFocused ? 1.5 : 1)
        }
        .onChange(of: model.searchFocusToken) { isFocused = true }
    }

    /// Esc clears the text first, then gives up focus.
    private func dismiss() {
        if model.query.isEmpty {
            isFocused = false
        } else {
            model.query = ""
        }
    }
}
