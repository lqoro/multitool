import SwiftUI

public enum ToolCategory: String, CaseIterable, Identifiable, Sendable {
    case video, audio, images, docs, text, files, mac, developer

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .video: "Video"
        case .audio: "Audio"
        case .images: "Images"
        case .docs: "Docs"
        case .text: "Text & Speech"
        case .files: "Files"
        case .mac: "Mac"
        case .developer: "Developer"
        }
    }

    public var symbol: String {
        switch self {
        case .video: "film"
        case .audio: "waveform"
        case .images: "photo"
        case .docs: "doc.text"
        case .text: "text.bubble"
        case .files: "folder"
        case .mac: "desktopcomputer"
        case .developer: "chevron.left.forwardslash.chevron.right"
        }
    }

    public var tint: Color {
        switch self {
        case .video: .purple
        case .audio: .pink
        case .images: .orange
        case .docs: .red
        case .text: .teal
        case .files: .blue
        case .mac: .gray
        case .developer: .green
        }
    }
}

/// One entry in the app. `id` is stable and namespaced, e.g. "video.compress".
public struct Tool: Identifiable {
    public let id: String
    public let name: String
    public let summary: String
    public let category: ToolCategory
    public let symbol: String
    public let keywords: [String]
    public let makeView: @MainActor () -> AnyView

    public init<V: View>(
        id: String,
        name: String,
        summary: String,
        category: ToolCategory,
        symbol: String,
        keywords: [String] = [],
        @ViewBuilder view: @escaping @MainActor () -> V
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.category = category
        self.symbol = symbol
        self.keywords = keywords
        self.makeView = { AnyView(view()) }
    }

    /// Case-insensitive match against name, summary and keywords. Empty query matches everything.
    public func matches(_ query: String) -> Bool {
        let words = query.lowercased().split(separator: " ")
        guard !words.isEmpty else { return true }
        let haystack = ([name, summary, category.title] + keywords).joined(separator: " ").lowercased()
        return words.allSatisfy { haystack.contains($0) }
    }
}

public struct ToolError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

// MARK: - Opening another tool from inside a tool

private struct OpenToolKey: EnvironmentKey {
    static let defaultValue: @MainActor (String) -> Void = { _ in }
}

public extension EnvironmentValues {
    /// Call with a tool id to navigate to it. Provided by the app shell.
    var openTool: @MainActor (String) -> Void {
        get { self[OpenToolKey.self] }
        set { self[OpenToolKey.self] = newValue }
    }
}
