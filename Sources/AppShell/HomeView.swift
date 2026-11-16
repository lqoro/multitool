import SwiftUI
import KitCore

/// The tool index: pinned and recent tools, then one section per category.
struct HomeView: View {
    @EnvironmentObject private var model: ShellModel

    private let gridColumns = [GridItem(.adaptive(minimum: ShellStyle.cellMinWidth), spacing: 6, alignment: .leading)]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: ShellStyle.sectionGap) {
                Masthead()
                if model.isSearching {
                    searchResults
                } else if model.tools.isEmpty {
                    EmptyMessage(symbol: "tray", title: "No tools installed",
                                 detail: "This build does not include any tools yet.")
                } else {
                    if model.category == nil { shelfSections }
                    ForEach(model.visibleCategories) { category in
                        categorySection(category)
                    }
                }
            }
            .padding(.horizontal, ShellStyle.gutter)
            .padding(.top, 24)
            .padding(.bottom, 40)
        }
    }

    @ViewBuilder
    private var shelfSections: some View {
        let favourites = model.favourites
        let recents = model.recents
        if !favourites.isEmpty {
            RailSection(title: "Pinned", caption: "Your favourites", tint: ShellStyle.star) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 210), spacing: 10, alignment: .leading)],
                          alignment: .leading, spacing: 10) {
                    ForEach(favourites) { PinnedTile(tool: $0) }
                }
            }
        }
        if !recents.isEmpty {
            RailSection(title: "Recent", caption: "Last \(recents.count) opened", tint: .secondary) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(recents) { RecentPill(tool: $0) }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func categorySection(_ category: ToolCategory) -> some View {
        let tools = model.tools(in: category)
        return RailSection(title: category.title, caption: Self.countLabel(tools.count), tint: category.tint, symbol: category.symbol) {
            if tools.isEmpty {
                Text("No tools in this category yet.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
            } else {
                LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 2) {
                    ForEach(tools) { ToolCell(tool: $0) }
                }
            }
        }
    }

    @ViewBuilder
    private var searchResults: some View {
        let results = model.searchResults
        if results.isEmpty {
            EmptyMessage(symbol: "magnifyingglass", title: "Nothing matches “\(model.query)”",
                         detail: model.category == nil ? "Try a shorter or different word." : "Nothing in \(model.category?.title ?? "") fits.") {
                if model.category != nil {
                    Button("Search All Categories") { model.category = nil }
                }
                Button("Clear Search") { model.query = "" }
            }
        } else {
            LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 2) {
                ForEach(Array(results.enumerated()), id: \.element.id) { index, tool in
                    ToolCell(tool: tool, isTopHit: index == 0)
                }
            }
        }
    }

    static func countLabel(_ count: Int) -> String {
        count == 1 ? "1 tool" : "\(count) tools"
    }
}

/// Page heading with the tool count and the running savings total.
private struct Masthead: View {
    @EnvironmentObject private var model: ShellModel
    @ObservedObject private var stats = Stats.shared

    private var title: String {
        if model.isSearching { return "Results" }
        return model.category?.title ?? "All tools"
    }

    private var count: Int {
        if model.isSearching { return model.searchResults.count }
        return model.category.map { model.tools(in: $0).count } ?? model.tools.count
    }

    var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: 12) {
            Text(title)
                .font(ShellStyle.display(32))
                .accessibilityAddTraits(.isHeader)
            Text(model.isSearching ? (count == 1 ? "1 match" : "\(count) matches") : HomeView.countLabel(count))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            savings
        }
    }

    @ViewBuilder
    private var savings: some View {
        if stats.filesProcessed == 0 {
            Text("Space you save will add up here")
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
        } else {
            HStack(spacing: 14) {
                StatFigure(value: Files.formatBytes(stats.bytesSaved), label: "saved")
                ShellStyle.hairline.frame(width: 1, height: 22)
                StatFigure(value: stats.filesProcessed.formatted(), label: stats.filesProcessed == 1 ? "file processed" : "files processed")
            }
            .accessibilityElement(children: .combine)
        }
    }
}

private struct StatFigure: View {
    let value: String
    let label: String

    var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: 5) {
            Text(value)
                .font(.system(size: 17, weight: .bold, design: .serif))
                .monospacedDigit()
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
    }
}

/// A section with its heading in a fixed left rail, so headings line up down the page.
private struct RailSection<Content: View>: View {
    let title: String
    let caption: String
    let tint: Color
    var symbol: String?
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: ShellStyle.railGap) {
            VStack(alignment: .leading, spacing: 3) {
                Capsule()
                    .fill(tint)
                    .frame(width: 22, height: 3)
                    .padding(.bottom, 7)
                HStack(spacing: 6) {
                    if let symbol {
                        Image(systemName: symbol)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(tint)
                            .accessibilityHidden(true)
                    }
                    Text(title)
                        .font(ShellStyle.display(17))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Text(caption)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            .frame(width: ShellStyle.railWidth, alignment: .leading)
            .padding(.top, 5)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            content.frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay(alignment: .top) {
            ShellStyle.hairline.frame(height: 1).offset(y: -ShellStyle.sectionGap / 2 + 4)
        }
    }
}

private struct EmptyMessage<Actions: View>: View {
    let symbol: String
    let title: String
    let detail: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text(title).font(ShellStyle.display(20)).multilineTextAlignment(.center)
            Text(detail).font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 8) { actions }.padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 70)
    }
}

extension EmptyMessage where Actions == EmptyView {
    init(symbol: String, title: String, detail: String) {
        self.init(symbol: symbol, title: title, detail: detail) { EmptyView() }
    }
}
