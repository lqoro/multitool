import Testing
import PDFKit
@testable import PDFTools

@Suite struct SecurityTests {
    @Test func redactedTextIsGoneAndMetadataStripped() throws {
        let document = try Fixtures.document(["Name John Smith 555-1234", "Nothing here", "Also John"], title: "Secret report")
        let found = PDFRedact.find("john", in: document)
        #expect(Set(found.map(\.pageIndex)) == [0, 2])
        let redacted = try Fixtures.roundTrip(try PDFRedact.apply(found, to: document, keepSearchable: false))
        let texts = Fixtures.texts(redacted)
        #expect(!texts[0].localizedCaseInsensitiveContains("john"))
        #expect(!texts[0].contains("Smith"))
        #expect(texts[1] == "Nothing here")
        #expect(redacted.findString("John", withOptions: .caseInsensitive).isEmpty)
        #expect(redacted.documentAttributes?[PDFDocumentAttribute.titleAttribute] == nil)
    }

    @Test func keepSearchableReadsTheVisibleText() throws {
        let document = try Fixtures.document(["Invoice TOTAL Secret"])
        let marks = PDFRedact.find("Secret", in: document)
        let redacted = try Fixtures.roundTrip(try PDFRedact.apply(marks, to: document, keepSearchable: true))
        let text = Fixtures.texts(redacted)[0]
        #expect(text.contains("Invoice"))
        #expect(!text.contains("Secret"))
    }

    @Test func handDrawnBoxCoversText() throws {
        let document = try Fixtures.document(["Top secret words"])
        let box = Redaction(pageIndex: 0, rect: CGRect(x: 0, y: 0, width: 1, height: 0.3))
        let redacted = try Fixtures.roundTrip(try PDFRedact.apply([box], to: document, keepSearchable: false))
        #expect(Fixtures.texts(redacted)[0].isEmpty)
        #expect(throws: (any Error).self) { try PDFRedact.apply([], to: document, keepSearchable: false) }
    }

    @Test func passwordRoundTrip() throws {
        let folder = try Fixtures.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("locked.pdf")
        try PDFOps.protect(try Fixtures.document(["Private"]), to: url, password: "hunter2", allowPrinting: true, allowCopying: true)

        let locked = PDFDocument(url: url)!
        #expect(locked.isLocked)
        #expect(!locked.unlock(withPassword: "wrong"))
        #expect(throws: (any Error).self) { try PDFOps.open(url) }
        #expect(throws: (any Error).self) { try PDFOps.unlocked(url, password: "wrong") }

        let opened = try PDFOps.open(url, password: "hunter2")
        #expect(!opened.allowsPrinting || opened.permissionsStatus == .owner)

        let unlocked = try Fixtures.roundTrip(try PDFOps.unlocked(url, password: "hunter2"))
        #expect(!unlocked.isEncrypted)
        #expect(Fixtures.texts(unlocked) == ["Private"])
    }

    @Test func protectNeedsPasswordAndUnlockNeedsEncryption() throws {
        let folder = try Fixtures.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let document = try Fixtures.document(["Open"])
        #expect(throws: (any Error).self) {
            try PDFOps.protect(document, to: folder.appendingPathComponent("x.pdf"), password: "", allowPrinting: true, allowCopying: true)
        }
        let plain = try Fixtures.write(document, name: "plain", in: folder)
        #expect(throws: (any Error).self) { try PDFOps.unlocked(plain, password: "anything") }
    }

    @Test func restrictionsCannotBeLiftedWithUserPassword() throws {
        let folder = try Fixtures.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("restricted.pdf")
        try PDFOps.protect(try Fixtures.document(["Private"]), to: url, password: "hunter2", allowPrinting: false, allowCopying: false)
        #expect(throws: (any Error).self) { try PDFOps.unlocked(url, password: "hunter2") }
    }

    @Test func permissionFlags() {
        let none = PDFOps.protectOptions(password: "p", allowPrinting: false, allowCopying: false)[.accessPermissionsOption] as? NSNumber
        let all = PDFOps.protectOptions(password: "p", allowPrinting: true, allowCopying: true)[.accessPermissionsOption] as? NSNumber
        let noneBits = none?.uintValue ?? 0, allBits = all?.uintValue ?? 0
        let printing = PDFAccessPermissions.allowsHighQualityPrinting.rawValue
        let copying = PDFAccessPermissions.allowsContentCopying.rawValue
        #expect(noneBits & printing == 0)
        #expect(noneBits & copying == 0)
        #expect(allBits & printing != 0)
        #expect(allBits & copying != 0)
    }
}
