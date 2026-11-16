import Testing
@testable import ImageTools

@Test func parsesHexForms() {
    #expect(RGBA(hex: "#fff") == .white)
    #expect(RGBA(hex: "000000") == .black)
    #expect(RGBA(hex: "#FF000080")?.a ?? 0 > 0.49)
    #expect(RGBA(hex: "#12345") == nil)
    #expect(RGBA(hex: "zzzzzz") == nil)
}

@Test func formatsColour() {
    let orange = RGBA(hex: "#FF8800")!
    #expect(orange.hex() == "#FF8800")
    #expect(orange.cssRGB() == "rgb(255, 136, 0)")
    #expect(orange.cssHSL() == "hsl(32, 100%, 50%)")
    #expect(RGBA(hex: "#FF000080")!.cssRGB(includeAlpha: true) == "rgba(255, 0, 0, 0.5)")
    #expect(RGBA.white.swiftUICode() == "Color(red: 1, green: 1, blue: 1)")
    #expect(orange.formats(includeAlpha: false).map(\.name) == ["HEX", "RGB", "HSL", "OKLCH", "SwiftUI", "NSColor", "UIColor"])
}

@Test func oklchOfKnownColours() {
    let white = RGBA.white.oklch
    #expect(abs(white.l - 1) < 0.001 && white.c < 0.001)
    let red = RGBA(hex: "#FF0000")!.oklch
    #expect(abs(red.l - 0.628) < 0.002)
    #expect(abs(red.c - 0.2577) < 0.002)
    #expect(abs(red.h - 29.23) < 0.2)
}

@Test func contrastRatios() {
    #expect(abs(RGBA.black.contrastRatio(with: .white) - 21) < 0.01)
    #expect(RGBA.white.contrastRatio(with: .white) == 1)
    let grades = ContrastGrade.results(for: 4.6)
    #expect(grades.map(\.passes) == [true, true, false, true])
}

@Test func historyIsNewestFirstUniqueAndCapped() {
    var history: [String] = []
    for i in 0..<25 { history = ColorHistory.adding("#\(i)", to: history) }
    #expect(history.count == ColorHistory.limit)
    #expect(history.first == "#24")
    history = ColorHistory.adding("#20", to: history)
    #expect(history.first == "#20")
    #expect(history.filter { $0 == "#20" }.count == 1)
}

@Test func nearestTailwindColour() {
    #expect(Tailwind.colors.count == 22 * 11 + 2)
    #expect(Tailwind.nearest(to: RGBA(hex: "#3B82F6")!).name == "blue-500")
    #expect(Tailwind.nearest(to: RGBA(hex: "#3C83F5")!).name == "blue-500")
    #expect(Tailwind.nearest(to: .white).name == "white")
}

@Test func dominantColoursOfTwoToneImage() {
    let image = TestImages.make(width: 64, height: 64, color: RGBA(hex: "#0000FF")!, marker: RGBA(hex: "#FF0000")!)
    let palette = Palette.dominant(in: image, count: 5)
    #expect(palette.count == 2)
    #expect(palette[0].hex() == "#0000FF")
    #expect(palette[1].hex() == "#FF0000")
}
