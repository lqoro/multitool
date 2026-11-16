import Testing
@testable import TextTools

@Test func registryHasUniqueIDs() async {
    let ids = await MainActor.run { TextTools.all.map(\.id) }
    #expect(Set(ids).count == ids.count)
}
