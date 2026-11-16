import Testing
@testable import MacUtilityTools

// MARK: DDC

@Test func ddcSetPacketAndChecksum() {
    let packet = DDCPacket.setRequest(VCPCode.brightness.rawValue, value: 0x0150)
    #expect(Array(packet.prefix(5)) == [0x84, 0x03, 0x10, 0x01, 0x50])
    // 0x6E ^ 0x51 ^ 0x84 ^ 0x03 ^ 0x10 ^ 0x01 ^ 0x50
    #expect(packet[5] == 0xF9)
    // 0x6E ^ 0x51 ^ 0x84 ^ 0x03 ^ 0x62 ^ 0x00 ^ 0x32
    #expect(DDCPacket.setRequest(0x62, value: 50) == [0x84, 0x03, 0x62, 0x00, 0x32, 0xE8])
}

@Test func ddcGetRequest() {
    // 0x6E ^ 0x82 ^ 0x01 ^ 0x12
    #expect(DDCPacket.getRequest(0x12) == [0x82, 0x01, 0x12, 0xFF])
}

private func reply(code: UInt8, result: UInt8 = 0, max: UInt16, current: UInt16) -> [UInt8] {
    var bytes: [UInt8] = [0x6E, 0x88, 0x02, result, code, 0x00, UInt8(max >> 8), UInt8(max & 0xFF), UInt8(current >> 8), UInt8(current & 0xFF)]
    bytes.append(bytes.reduce(0x50, ^))
    return bytes
}

@Test func ddcParsesReplies() {
    #expect(DDCPacket.parseReply(reply(code: 0x10, max: 100, current: 70), code: 0x10) == .init(current: 70, maximum: 100))
    var corrupt = reply(code: 0x10, max: 100, current: 70)
    corrupt[10] ^= 0xFF
    #expect(DDCPacket.parseReply(corrupt, code: 0x10) == nil)
    #expect(DDCPacket.parseReply(reply(code: 0x12, max: 100, current: 5), code: 0x10) == nil)       // wrong code
    #expect(DDCPacket.parseReply(reply(code: 0x10, result: 1, max: 100, current: 5), code: 0x10) == nil) // unsupported
    #expect(DDCPacket.parseReply(reply(code: 0x10, max: 0, current: 0), code: 0x10) == nil)
    #expect(DDCPacket.parseReply([0x6E, 0x88], code: 0x10) == nil)
    #expect(DDCPacket.parseReply(reply(code: 0x10, max: 100, current: 250), code: 0x10)?.current == 100) // clamped
}

@Test func ddcScaling() {
    #expect(DDCPacket.value(fraction: 0.5, maximum: 100) == 50)
    #expect(DDCPacket.value(fraction: 2, maximum: 100) == 100)
    #expect(DDCPacket.value(fraction: -1, maximum: 100) == 0)
    #expect(DDCPacket.value(fraction: .nan, maximum: 100) == 0)
    #expect(DDCPacket.value(fraction: .infinity, maximum: 100) == 0)
    #expect(DisplayController.sanitized(.nan) == nil && DisplayController.sanitized(nil) == nil)
    #expect(DisplayController.sanitized(7) == 1 && DisplayController.sanitized(-3) == 0 && DisplayController.sanitized(0.4) == 0.4)
    #expect(DDCPacket.fraction(.init(current: 25, maximum: 50)) == 0.5)
}

@Test func ddcPairsDisplaysWithServices() {
    let dell = DisplayIdentity(vendor: 4268, product: 41_234, serial: 7)
    let lg = DisplayIdentity(vendor: 7789, product: 30_000, serial: 0)
    let services = [lg, DisplayIdentity(vendor: 4268, product: 41_234, serial: 7)]
    #expect(DDCMatching.pair(displays: [dell, lg], services: services) == [0: 1, 1: 0])
    // One unidentified service left over pairs with the one display left over.
    let unknown = DisplayIdentity(vendor: 0, product: 0, serial: 0)
    #expect(DDCMatching.pair(displays: [dell], services: [unknown]) == [0: 0])
    #expect(DDCMatching.pair(displays: [dell, lg], services: [unknown, unknown]).isEmpty)
    // Same model twice: serial decides.
    let dell2 = DisplayIdentity(vendor: 4268, product: 41_234, serial: 9)
    #expect(DDCMatching.pair(displays: [dell2, dell], services: [dell, dell2]) == [0: 1, 1: 0])
    #expect(DDCMatching.score(display: dell, service: lg) == 0)
}

@Test func softwareDimmingNeverGoesBlack() {
    #expect(SoftwareDimmer.clamped(0) == SoftwareDimmer.minimumLevel)
    #expect(SoftwareDimmer.clamped(3) == 1)
}

// MARK: Scroll maths

@Test func scrollFactor() {
    #expect(ScrollMath.factor(ScrollSettings()) == 1)
    #expect(ScrollMath.factor(ScrollSettings(reverse: true, speed: 2)) == -2)
    #expect(ScrollMath.factor(ScrollSettings(speed: 9)) == 4)
    #expect(!ScrollSettings().isActive)
    #expect(ScrollSettings(speed: 1.5).isActive)
    #expect(ScrollMath.isMouseWheel(continuousField: 0))
    #expect(!ScrollMath.isMouseWheel(continuousField: 1))
}

@Test func scrollLineScaling() {
    #expect(ScrollMath.scaledLines(1, factor: -1) == -1)
    #expect(ScrollMath.scaledLines(3, factor: 1.5) == 5)
    #expect(ScrollMath.scaledLines(0, factor: 4) == 0)
    #expect(ScrollMath.scaledLines(1, factor: 0.2) == 1)
    #expect(ScrollMath.scaledLines(-1, factor: -0.2) == 1)
}

private func runGlide(_ start: ScrollMath.Glide) -> (total: Int, frames: Int) {
    var glide = start, total = 0, frames = 0
    while !glide.isDone && frames < 500 {
        let (pixels, next) = ScrollMath.step(glide)
        total += Int(pixels)
        glide = next
        frames += 1
    }
    return (total, frames)
}

@Test func glideDeliversWholeDistanceQuickly() {
    for distance in [1.0, 7.0, 40.0, -123.4, 600.0] {
        let (total, frames) = runGlide(ScrollMath.Glide(remaining: distance))
        #expect(total == Int(distance.rounded()))
        #expect(frames < 60)
    }
}

@Test func glideImpulses() {
    let running = ScrollMath.Glide(remaining: 30, carry: 0.3)
    #expect(ScrollMath.adding(10, to: running) == .init(remaining: 40, carry: 0.3))
    #expect(ScrollMath.adding(-10, to: running) == .init(remaining: -10))
    #expect(ScrollMath.adding(5, to: ScrollMath.Glide()) == .init(remaining: 5))
}
