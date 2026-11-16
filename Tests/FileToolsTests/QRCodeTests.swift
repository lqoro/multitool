import Testing
import Foundation
@testable import FileTools

@Suite struct QRCodeTests {
    @Test func wifiPayloadEscapesSpecialCharacters() {
        let network = WiFiNetwork(ssid: #"My;Net:"1""#, password: #"pa\ss,word"#, security: .wpa, hidden: true)
        #expect(QRCode.wifiPayload(network) == #"WIFI:T:WPA;S:My\;Net\:\"1\";P:pa\\ss\,word;H:true;;"#)
    }

    @Test func openNetworkHasNoPassword() {
        let payload = QRCode.wifiPayload(WiFiNetwork(ssid: "Cafe", password: "ignored", security: .open, hidden: false))
        #expect(payload == "WIFI:T:nopass;S:Cafe;;")
    }

    @Test func wifiRoundTrips() {
        let network = WiFiNetwork(ssid: #"a;b:c\d"#, password: #"x,y;z"#, security: .wep, hidden: true)
        #expect(QRCode.parseWiFi(QRCode.wifiPayload(network)) == network)
        #expect(QRCode.parseWiFi("https://example.com") == nil)
    }

    @Test func linksGetAScheme() {
        #expect(QRCode.normalizedLink("example.com/a") == "https://example.com/a")
        #expect(QRCode.normalizedLink("mailto:a@b.c") == "mailto:a@b.c")
        #expect(QRCode.normalizedLink("  ") == "")
        #expect(QRCode.webURL("javascript:alert(1)") == nil)
        #expect(QRCode.webURL("https://example.com") != nil)
    }

    @Test func emptyTextIsRejected() {
        #expect(throws: (any Error).self) { try QRCode.matrix(for: "", correction: .medium) }
    }

    @Test func generatedCodeIsReadBackByVision() throws {
        let text = "https://example.com/path?q=1"
        let matrix = try QRCode.matrix(for: text, correction: .quartile)
        let image = try #require(QRCode.image(matrix, side: 600, foreground: .black, background: .white))
        let codes = try QRCode.detect(in: image)
        #expect(codes.map(\.payload) == [text])
    }

    @Test func coloursAndSVG() throws {
        let matrix = try QRCode.matrix(for: "hello", correction: .low)
        let svg = QRCode.svg(matrix, side: 300, foreground: QRColor(red: 1, green: 0, blue: 0), background: .white)
        #expect(svg.contains("#FF0000") && svg.contains("#FFFFFF") && svg.contains("viewBox"))
        #expect(QRColor.black.contrast(with: .white) > 20)
        #expect(QRColor.white.contrast(with: .white) == 1)
    }

    @Test func pngDataHasSignature() throws {
        let matrix = try QRCode.matrix(for: "hello", correction: .low)
        let image = try #require(QRCode.image(matrix, side: 100, foreground: .black, background: .white))
        #expect(try QRCode.pngData(image).prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]))
    }

    @Test func symbologyNames() {
        #expect(QRCode.symbologyName("VNBarcodeSymbologyEAN13") == "EAN13")
    }
}
