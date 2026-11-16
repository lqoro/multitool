import Testing
@testable import DevTools

@Test func registryHasUniqueIDs() async {
    let ids = await MainActor.run { DevTools.all.map(\.id) }
    #expect(Set(ids).count == ids.count)
}

@Test func registryHasTwelveToolsInOrder() async {
    let ids = await MainActor.run { DevTools.all.map(\.id) }
    #expect(ids == ["dev.json", "dev.base64", "dev.hash", "dev.uuid", "dev.jwt", "dev.timestamp",
                    "dev.diff", "dev.regex", "dev.cleanlinks", "dev.coordinates", "dev.unicode", "dev.lorem"])
}

@Test func registryToolsAreDeveloperCategoryWithSummaries() async {
    let tools = await MainActor.run { DevTools.all.map { ($0.category, $0.name, $0.summary, $0.symbol) } }
    #expect(tools.allSatisfy { $0.0 == .developer && !$0.1.isEmpty && !$0.2.isEmpty && !$0.3.isEmpty })
}
