import Foundation

enum LoremUnit: String, CaseIterable, Identifiable {
    case words = "Words", sentences = "Sentences", paragraphs = "Paragraphs"
    var id: String { rawValue }
}

enum LoremFormat: String, CaseIterable, Identifiable {
    case plain = "Plain", html = "HTML", markdown = "Markdown"
    var id: String { rawValue }
}

enum LoremLogic {
    static let maxCount = 1_000
    static let classicStart = "Lorem ipsum dolor sit amet, consectetur adipiscing elit"

    static let vocabulary: [String] = """
    lorem ipsum dolor sit amet consectetur adipiscing elit sed do eiusmod tempor incididunt ut labore et dolore magna \
    aliqua enim ad minim veniam quis nostrud exercitation ullamco laboris nisi aliquip ex ea commodo consequat duis aute \
    irure in reprehenderit voluptate velit esse cillum fugiat nulla pariatur excepteur sint occaecat cupidatat non \
    proident sunt culpa qui officia deserunt mollit anim id est laborum curabitur pretium tincidunt lacus nunc porta \
    vitae vestibulum ante primis faucibus orci luctus ultrices posuere cubilia curae donec velit neque auctor sit amet \
    aliquam vel ullamcorper sit amet ligula praesent sapien massa convallis a pellentesque nec egestas non nisi \
    vivamus magna justo lacinia eget consectetur sed convallis at tellus mauris blandit aliquet elit eget tincidunt \
    nibh pulvinar a quisque velit nisi pretium ut lacinia in elementum id enim
    """.split(separator: " ").map(String.init)

    /// Plain words, one per entry. With `classic`, the text starts with "Lorem ipsum dolor sit amet…".
    static func words<G: RandomNumberGenerator>(_ count: Int, classic: Bool, using generator: inout G) -> [String] {
        var result: [String] = classic ? classicStart.lowercased().replacingOccurrences(of: ",", with: "").split(separator: " ").map(String.init) : []
        while result.count < count { result.append(vocabulary.randomElement(using: &generator) ?? "lorem") }
        return Array(result.prefix(count))
    }

    private static func sentence<G: RandomNumberGenerator>(classic: Bool, using generator: inout G) -> String {
        if classic { return classicStart + "." }
        let length = Int.random(in: 6...14, using: &generator)
        var parts = words(length, classic: false, using: &generator)
        if length > 8 { parts[Int.random(in: 3..<(length - 2), using: &generator)] += "," }
        return capitalized(parts.joined(separator: " ")) + "."
    }

    private static func capitalized(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    private static func paragraph<G: RandomNumberGenerator>(classic: Bool, using generator: inout G) -> String {
        let count = Int.random(in: 4...7, using: &generator)
        return (0..<count).map { sentence(classic: classic && $0 == 0, using: &generator) }.joined(separator: " ")
    }

    static func generate<G: RandomNumberGenerator>(unit: LoremUnit, count: Int, format: LoremFormat, startWithClassic: Bool, using generator: inout G) -> String {
        let n = min(max(count, 1), unit == .words ? 20 * maxCount : maxCount)
        let blocks: [String]
        switch unit {
        case .words:
            let text = words(n, classic: startWithClassic, using: &generator).joined(separator: " ")
            blocks = [capitalized(text) + "."]
        case .sentences:
            blocks = [(0..<n).map { sentence(classic: startWithClassic && $0 == 0, using: &generator) }.joined(separator: " ")]
        case .paragraphs:
            blocks = (0..<n).map { paragraph(classic: startWithClassic && $0 == 0, using: &generator) }
        }
        switch format {
        case .html: return blocks.map { "<p>\($0)</p>" }.joined(separator: "\n")
        case .plain, .markdown: return blocks.joined(separator: "\n\n")
        }
    }

    static func generate(unit: LoremUnit, count: Int, format: LoremFormat, startWithClassic: Bool) -> String {
        var generator = SystemRandomNumberGenerator()
        return generate(unit: unit, count: count, format: format, startWithClassic: startWithClassic, using: &generator)
    }
}
