import Testing
@testable import PDFTools

@Test func registryHasUniqueIDs() async {
    let ids = await MainActor.run { PDFTools.all.map(\.id) }
    #expect(Set(ids).count == ids.count)
}

@Test func registryOrderMatchesTheTask() async {
    let ids = await MainActor.run { PDFTools.all.map(\.id) }
    #expect(ids == [
        "docs.scan", "docs.redact", "docs.fillforms", "docs.searchable", "docs.sign", "docs.merge", "docs.split",
        "docs.organize", "docs.deletepages", "docs.extractpages", "docs.crop", "docs.compress",
        "docs.addpassword", "docs.removepassword",
    ])
    let categories = await MainActor.run { Set(PDFTools.all.map(\.category)) }
    #expect(categories == [.docs])
}
