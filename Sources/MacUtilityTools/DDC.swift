import Foundation
import IOKit

/// VCP feature codes from the MCCS standard.
enum VCPCode: UInt8, CaseIterable {
    case brightness = 0x10
    case contrast = 0x12
    case volume = 0x62
}

/// DDC/CI packets, built and parsed without touching hardware.
enum DDCPacket {
    static let chipAddress: UInt32 = 0x37
    static let dataAddress: UInt32 = 0x51
    static let replyLength = 11

    struct Reading: Equatable {
        let current: UInt16
        let maximum: UInt16
    }

    static func checksum<S: Sequence>(seed: UInt8, _ bytes: S) -> UInt8 where S.Element == UInt8 {
        bytes.reduce(seed, ^)
    }

    /// "Set VCP feature": length, opcode, code, value high, value low, checksum.
    static func setRequest(_ code: UInt8, value: UInt16) -> [UInt8] {
        let body: [UInt8] = [0x84, 0x03, code, UInt8(value >> 8), UInt8(value & 0xFF)]
        return body + [checksum(seed: 0x6E ^ 0x51, body)]
    }

    /// "Get VCP feature". Seeded with the display address only, as the Apple-silicon I2C path expects
    /// (the same packet m1ddc and MonitorControl send).
    static func getRequest(_ code: UInt8) -> [UInt8] {
        let body: [UInt8] = [0x82, 0x01, code]
        return body + [checksum(seed: 0x6E, body)]
    }

    /// Parses an 11-byte "VCP feature reply". Nil when the checksum, opcode or code do not match,
    /// or the display reports the feature as unsupported.
    static func parseReply(_ reply: [UInt8], code: UInt8) -> Reading? {
        guard reply.count >= replyLength,
              checksum(seed: 0x50, reply[0..<(replyLength - 1)]) == reply[replyLength - 1],
              reply[2] == 0x02, reply[3] == 0x00, reply[4] == code else { return nil }
        let maximum = UInt16(reply[6]) << 8 | UInt16(reply[7])
        let current = UInt16(reply[8]) << 8 | UInt16(reply[9])
        guard maximum > 0 else { return nil }
        return Reading(current: min(current, maximum), maximum: maximum)
    }

    /// 0...1 slider position to a raw value, and back.
    static func value(fraction: Double, maximum: UInt16) -> UInt16 {
        guard fraction.isFinite else { return 0 }  // NaN would trap in the UInt16 conversion
        return UInt16((min(max(fraction, 0), 1) * Double(maximum)).rounded())
    }

    static func fraction(_ reading: Reading) -> Double {
        Double(reading.current) / Double(reading.maximum)
    }
}

/// Identity of a monitor as both CoreGraphics and the I/O Registry describe it.
struct DisplayIdentity: Equatable {
    var vendor: UInt32
    var product: UInt32
    var serial: UInt32

    var key: String { "\(vendor)-\(product)-\(serial)" }
}

enum DDCMatching {
    /// 0 = not the same monitor. Vendor and product must agree; a matching serial ranks higher.
    static func score(display: DisplayIdentity, service: DisplayIdentity) -> Int {
        guard display.vendor == service.vendor, display.product == service.product else { return 0 }
        return display.serial != 0 && display.serial == service.serial ? 3 : 2
    }

    /// Pairs displays with DDC services (index → index). Best scores win; when exactly one display and
    /// one service are left unpaired, they are paired anyway (adapters often hide the EDID details).
    static func pair(displays: [DisplayIdentity], services: [DisplayIdentity]) -> [Int: Int] {
        var candidates: [(score: Int, display: Int, service: Int)] = []
        for (d, display) in displays.enumerated() {
            for (s, service) in services.enumerated() {
                let value = score(display: display, service: service)
                if value > 0 { candidates.append((value, d, s)) }
            }
        }
        var result: [Int: Int] = [:]
        var usedServices = Set<Int>()
        for candidate in candidates.sorted(by: { $0.score > $1.score }) where result[candidate.display] == nil && !usedServices.contains(candidate.service) {
            result[candidate.display] = candidate.service
            usedServices.insert(candidate.service)
        }
        let freeDisplays = displays.indices.filter { result[$0] == nil }
        let freeServices = services.indices.filter { !usedServices.contains($0) }
        if freeDisplays.count == 1, freeServices.count == 1 { result[freeDisplays[0]] = freeServices[0] }
        return result
    }
}

/// One external monitor's I2C channel (Apple silicon). Writes are coalesced so a dragged slider
/// only ever sends the latest value. All I/O happens on a private serial queue.
final class DDCChannel: @unchecked Sendable {
    private typealias CreateFunction = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    private typealias I2CFunction = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn

    private static let library = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW)
    private static let create = dlsym(library, "IOAVServiceCreateWithService").map { unsafeBitCast($0, to: CreateFunction.self) }
    private static let readI2C = dlsym(library, "IOAVServiceReadI2C").map { unsafeBitCast($0, to: I2CFunction.self) }
    private static let writeI2C = dlsym(library, "IOAVServiceWriteI2C").map { unsafeBitCast($0, to: I2CFunction.self) }

    let identity: DisplayIdentity
    private let service: CFTypeRef
    private let queue = DispatchQueue(label: "Multitool.DDC")
    private let lock = NSLock()
    private var pending: [UInt8: UInt16] = [:]
    private var flushScheduled = false
    /// Called on the main thread when a write keeps failing.
    var onWriteFailure: ((String) -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return storedWriteFailure }
        set { lock.lock(); defer { lock.unlock() }; storedWriteFailure = newValue }
    }
    private var storedWriteFailure: ((String) -> Void)?

    private init(service: CFTypeRef, identity: DisplayIdentity) {
        self.service = service
        self.identity = identity
    }

    /// Every external display service in the I/O Registry, with the identity of the framebuffer
    /// that precedes it. Empty on Intel Macs or when the private API is missing.
    static func externalChannels() -> [DDCChannel] {
        guard let create else { return [] }
        var iterator = io_iterator_t()
        guard IORegistryEntryCreateIterator(IORegistryGetRootEntry(kIOMainPortDefault), kIOServicePlane,
                                            IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var channels: [DDCChannel] = []
        var lastIdentity = DisplayIdentity(vendor: 0, product: 0, serial: 0)
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            var nameBuffer = [CChar](repeating: 0, count: 128)
            IORegistryEntryGetName(entry, &nameBuffer)
            let name = String(cString: nameBuffer)
            if name == "AppleCLCD2" || name == "IOMobileFramebufferShim" {
                lastIdentity = identity(of: entry)
            } else if name == "DCPAVServiceProxy",
                      property(entry, "Location") as? String == "External",
                      let service = create(kCFAllocatorDefault, entry)?.takeRetainedValue() {
                channels.append(DDCChannel(service: service, identity: lastIdentity))
            }
        }
        return channels
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private static func identity(of entry: io_registry_entry_t) -> DisplayIdentity {
        let attributes = (property(entry, "DisplayAttributes") as? [String: Any])?["ProductAttributes"] as? [String: Any] ?? [:]
        func number(_ key: String) -> UInt32 { (attributes[key] as? NSNumber)?.uint32Value ?? 0 }
        return DisplayIdentity(vendor: number("LegacyManufacturerID"), product: number("ProductID"), serial: number("SerialNumber"))
    }

    /// Reads one feature. Blocks for up to ~200 ms; call off the main thread.
    func read(_ code: VCPCode) -> DDCPacket.Reading? {
        queue.sync {
            guard let readI2C = Self.readI2C, let writeI2C = Self.writeI2C else { return nil }
            for _ in 0..<3 {
                var request = DDCPacket.getRequest(code.rawValue)
                guard writeI2C(service, DDCPacket.chipAddress, DDCPacket.dataAddress, &request, UInt32(request.count)) == kIOReturnSuccess else {
                    usleep(20_000)
                    continue
                }
                usleep(50_000)
                var reply = [UInt8](repeating: 0, count: DDCPacket.replyLength)
                if readI2C(service, DDCPacket.chipAddress, 0, &reply, UInt32(reply.count)) == kIOReturnSuccess,
                   let reading = DDCPacket.parseReply(reply, code: code.rawValue) {
                    return reading
                }
                usleep(20_000)
            }
            return nil
        }
    }

    /// Queues a write; returns at once.
    func write(_ code: VCPCode, value: UInt16) {
        lock.lock()
        pending[code.rawValue] = value
        let shouldSchedule = !flushScheduled
        flushScheduled = true
        lock.unlock()
        if shouldSchedule { queue.async { self.flush() } }
    }

    private func flush() {
        while true {
            lock.lock()
            let batch = pending
            pending = [:]
            if batch.isEmpty { flushScheduled = false }
            lock.unlock()
            guard !batch.isEmpty else { return }
            for (code, value) in batch where !send(code: code, value: value) {
                let callback = onWriteFailure
                DispatchQueue.main.async { callback?("The monitor did not accept the change. Its DDC/CI setting may be off, or the cable or dock may not pass it through.") }
            }
        }
    }

    private func send(code: UInt8, value: UInt16) -> Bool {
        guard let writeI2C = Self.writeI2C else { return false }
        for _ in 0..<3 {
            var packet = DDCPacket.setRequest(code, value: value)
            let status = writeI2C(service, DDCPacket.chipAddress, DDCPacket.dataAddress, &packet, UInt32(packet.count))
            usleep(10_000)
            if status == kIOReturnSuccess { return true }
        }
        return false
    }
}
