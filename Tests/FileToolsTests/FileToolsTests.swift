import Testing
@testable import FileTools

@Test func registryHasFiveToolsInOrderWithUniqueIDs() async {
    let ids = await MainActor.run { FileTools.all.map(\.id) }
    #expect(ids == ["files.qrcode", "files.rename", "files.duplicates", "files.zip", "files.organizedownloads"])
}
