import Foundation
import Testing
import KitCore
@testable import MacSystemTools

private let developerIDOutput = """
Executable=/Applications/Rectangle.app/Contents/MacOS/Rectangle
Identifier=com.knollsoft.Rectangle
Format=app bundle with Mach-O universal (x86_64 arm64)
Signature size=9010
Authority=Developer ID Application: Ryan Hanson (XSYZ3E4B7D)
Authority=Developer ID Certification Authority
Authority=Apple Root CA
Notarization Ticket=stapled
TeamIdentifier=XSYZ3E4B7D
"""

private let appleOutput = """
Identifier=com.apple.Safari
Authority=Software Signing
Authority=Apple Code Signing Certification Authority
Authority=Apple Root CA
TeamIdentifier=not set
"""

@Test func parsesSignatures() {
    let dev = CodeSign.parse(developerIDOutput)
    #expect(dev.kind == .developerID)
    #expect(dev.developer == "Ryan Hanson (XSYZ3E4B7D)")
    #expect(dev.teamID == "XSYZ3E4B7D")
    #expect(dev.hasStapledTicket)
    #expect(dev.isIdentified)

    let apple = CodeSign.parse(appleOutput)
    #expect(apple.kind == .apple)
    #expect(apple.teamID == nil)
    #expect(CodeSign.parse(appleOutput.replacingOccurrences(of: "=Software", with: "=macOS Software")).kind == .apple)

    let adhoc = CodeSign.parse("Identifier=foo\nSignature=adhoc\nTeamIdentifier=not set")
    #expect(adhoc.kind == .adHoc)
    #expect(!adhoc.isIdentified)

    let unsigned = CodeSign.parse("/tmp/x: code object is not signed at all")
    #expect(unsigned.kind == .unsigned)
    #expect(unsigned.developer == "Unsigned")
}

@Test func parsesGatekeeperVerdicts() {
    let ok = CodeSign.parseAssessment("/Applications/Rectangle.app: accepted\nsource=Notarized Developer ID\norigin=Developer ID Application: Ryan Hanson (XSYZ3E4B7D)")
    #expect(ok.accepted)
    #expect(ok.isNotarized)
    #expect(ok.origin?.hasPrefix("Developer ID") == true)

    let rejected = CodeSign.parseAssessment("/Applications/Foo.app: rejected\nsource=no usable signature")
    #expect(!rejected.accepted)
    #expect(rejected.source == "no usable signature")

    let unsigned = CodeSign.parseAssessment("/Applications/Foo.app: code object is not signed at all")
    #expect(unsigned.reason == "code object is not signed at all")
}

@Test func parsesQuarantineFlag() throws {
    let flag = try #require(CodeSign.parseQuarantine("0083;6720a1b2;Safari;0A1B2C3D-0000-0000-0000-000000000000\n"))
    #expect(flag.flags == "0083")
    #expect(flag.agent == "Safari")
    #expect(flag.date == Date(timeIntervalSince1970: TimeInterval(0x6720a1b2)))
    #expect(CodeSign.parseQuarantine("") == nil)
    #expect(CodeSign.parseQuarantine("0081;0;;")?.date == nil)
}

@Test func quarantineCommandsKeepThePathAsOneArgument() {
    let path = "/Applications/My \"App\"; rm -rf ~.app"
    #expect(CodeSign.clearQuarantineArguments(path: path) == ["-s", "-dr", "com.apple.quarantine", path])
    let admin = CodeSign.clearQuarantineAsAdminArguments(path: path)
    #expect(admin.last == path)
    #expect(admin[admin.count - 2] == "--")
    #expect(!admin.dropLast().joined().contains("rm -rf"))
}

@Test func quarantineIsClearedOnTempFixture() async throws {
    let temp = try TempDir()
    try temp.file("Fake.app/Contents/MacOS/fake")
    let app = temp.url.appendingPathComponent("Fake.app").path
    let inner = temp.url.appendingPathComponent("Fake.app/Contents/MacOS/fake").path
    for path in [app, inner] {
        try await Shell.runChecked(CodeSign.xattr, ["-w", CodeSign.quarantineAttribute, "0081;6720a1b2;Test;", path])
    }
    let before = try await Shell.run(CodeSign.xattr, CodeSign.readQuarantineArguments(path: app))
    #expect(CodeSign.parseQuarantine(before.stdout)?.agent == "Test")
    try await Shell.runChecked(CodeSign.xattr, CodeSign.clearQuarantineArguments(path: app))
    for path in [app, inner] {
        let after = try await Shell.run(CodeSign.xattr, CodeSign.readQuarantineArguments(path: path))
        #expect(!after.succeeded)
    }
}

@Test func realChecksOnASystemApp() async throws {
    let calculator = try #require(AppBundle(url: URL(fileURLWithPath: "/System/Applications/Calculator.app")))
    let check = await AppChecker.check(calculator)
    #expect(check.signature.kind == .apple)
    #expect(check.signatureValid)
    #expect(check.gatekeeper.accepted)
    #expect(check.quarantine == nil)
    let refusal = await MainActor.run { UninstallModel.refusal(for: calculator) }
    #expect(refusal != nil)
}
