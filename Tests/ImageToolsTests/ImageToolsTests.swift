import Testing
@testable import ImageTools

@Test func registryListsToolsInOrder() async {
    let ids = await MainActor.run { ImageTools.all.map(\.id) }
    #expect(ids == [
        "images.blurfaces", "images.beautify", "images.removebg", "images.convert", "images.compress", "images.resize",
        "images.rotate", "images.metadata", "images.colorpicker", "images.redact", "images.annotate",
    ])
    let categories = await MainActor.run { Set(ImageTools.all.map(\.category)) }
    #expect(categories == [.images])
}
