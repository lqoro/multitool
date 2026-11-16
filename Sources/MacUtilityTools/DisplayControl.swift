import AppKit
import CoreGraphics

/// Brightness of built-in and Apple displays through the private DisplayServices framework.
enum SystemBrightness {
    private typealias GetFunction = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFunction = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private static let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static let getter = dlsym(library, "DisplayServicesGetBrightness").map { unsafeBitCast($0, to: GetFunction.self) }
    private static let setter = dlsym(library, "DisplayServicesSetBrightness").map { unsafeBitCast($0, to: SetFunction.self) }

    static func get(_ display: CGDirectDisplayID) -> Double? {
        guard let getter else { return nil }
        var value: Float = 0
        guard getter(display, &value) == 0, value.isFinite else { return nil }
        return Double(min(max(value, 0), 1))
    }

    static func set(_ display: CGDirectDisplayID, _ value: Double) -> Bool {
        setter?(display, Float(min(max(value, 0), 1))) == 0
    }
}

/// Darkens the picture through the gamma table when the backlight can't be reached.
enum SoftwareDimmer {
    /// Never go fully black: the user must still be able to see the slider.
    static let minimumLevel = 0.15
    private(set) static var isDimming = false

    static func clamped(_ level: Double) -> Double { min(max(level, minimumLevel), 1) }

    static func apply(_ level: Double, to display: CGDirectDisplayID) -> Bool {
        let value = CGGammaValue(clamped(level))
        let ok = CGSetDisplayTransferByFormula(display, 0, value, 1, 0, value, 1, 0, value, 1) == .success
        if ok && level < 1 { isDimming = true }
        return ok
    }

    /// Puts every display's colour back to its ColorSync profile.
    static func restoreAll() {
        guard isDimming else { return }
        CGDisplayRestoreColorSyncSettings()
        isDimming = false
    }
}

struct DisplayEntry: Identifiable {
    enum Method: Equatable { case system, ddc, software }

    let id: CGDirectDisplayID
    let name: String
    let identity: DisplayIdentity
    let isBuiltIn: Bool
    var method: Method
    var brightness: Double
    var contrast: Double?
    var volume: Double?
    fileprivate var maxima: [VCPCode: UInt16] = [:]
    fileprivate var channel: DDCChannel?
}

@MainActor
final class DisplayController: ObservableObject {
    static let shared = DisplayController()
    private static let levelsKey = "mac.display.levels"
    private static let restoreKey = "mac.display.restoreOnLaunch"

    @Published private(set) var displays: [DisplayEntry] = []
    @Published private(set) var isRefreshing = false
    @Published var error: String?
    @Published var restoreOnLaunch: Bool {
        didSet { defaults.set(restoreOnLaunch, forKey: Self.restoreKey) }
    }

    private let defaults = UserDefaults.standard
    private var hasLoaded = false

    private init() {
        restoreOnLaunch = defaults.bool(forKey: Self.restoreKey)
    }

    /// Called at app launch: re-applies saved levels if the user asked for that.
    func restoreIfEnabled() {
        guard restoreOnLaunch else { return }
        refresh(applySaved: true)
    }

    func loadOnce() {
        guard !hasLoaded else { return }
        refresh()
    }

    func refresh(applySaved: Bool = false) {
        guard !isRefreshing else { return }
        hasLoaded = true
        isRefreshing = true
        error = nil
        let screens = Self.onlineDisplays()
        Task.detached(priority: .userInitiated) {
            let entries = Self.probe(screens)
            await MainActor.run {
                self.displays = entries
                self.isRefreshing = false
                for index in self.displays.indices {
                    self.displays[index].channel?.onWriteFailure = { [weak self] message in self?.error = message }
                }
                if applySaved { self.applySavedLevels() }
            }
        }
    }

    func setBrightness(_ value: Double, for id: CGDirectDisplayID) {
        guard let index = displays.firstIndex(where: { $0.id == id }) else { return }
        displays[index].brightness = displays[index].method == .software ? SoftwareDimmer.clamped(value) : value
        push(.brightness, of: displays[index])
        save(displays[index])
    }

    func setContrast(_ value: Double, for id: CGDirectDisplayID) {
        guard let index = displays.firstIndex(where: { $0.id == id }), displays[index].contrast != nil else { return }
        displays[index].contrast = value
        push(.contrast, of: displays[index])
        save(displays[index])
    }

    func setVolume(_ value: Double, for id: CGDirectDisplayID) {
        guard let index = displays.firstIndex(where: { $0.id == id }), displays[index].volume != nil else { return }
        displays[index].volume = value
        push(.volume, of: displays[index])
        save(displays[index])
    }

    /// Undoes software dimming. Hardware levels stay where the user put them.
    func shutdown() {
        SoftwareDimmer.restoreAll()
    }

    private func push(_ code: VCPCode, of display: DisplayEntry) {
        switch display.method {
        case .system:
            if !SystemBrightness.set(display.id, display.brightness) { error = "macOS did not accept the new brightness for \(display.name)." }
        case .software:
            if !SoftwareDimmer.apply(display.brightness, to: display.id) { error = "Could not dim \(display.name)." }
        case .ddc:
            let fraction: Double?
            switch code {
            case .brightness: fraction = display.brightness
            case .contrast: fraction = display.contrast
            case .volume: fraction = display.volume
            }
            guard let fraction, let maximum = display.maxima[code], let channel = display.channel else { return }
            channel.write(code, value: DDCPacket.value(fraction: fraction, maximum: maximum))
        }
    }

    // MARK: Persistence

    private func save(_ display: DisplayEntry) {
        var all = defaults.dictionary(forKey: Self.levelsKey) as? [String: [String: Double]] ?? [:]
        var levels = ["brightness": display.brightness]
        levels["contrast"] = display.contrast
        levels["volume"] = display.volume
        all[display.identity.key] = levels
        defaults.set(all, forKey: Self.levelsKey)
    }

    /// A saved level is only trusted if it is a real number; it is clamped to 0...1.
    nonisolated static func sanitized(_ level: Double?) -> Double? {
        guard let level, level.isFinite else { return nil }
        return min(max(level, 0), 1)
    }

    private func applySavedLevels() {
        let all = defaults.dictionary(forKey: Self.levelsKey) as? [String: [String: Double]] ?? [:]
        for display in displays {
            guard let levels = all[display.identity.key] else { continue }
            if let value = Self.sanitized(levels["brightness"]) { setBrightness(value, for: display.id) }
            if let value = Self.sanitized(levels["contrast"]) { setContrast(value, for: display.id) }
            if let value = Self.sanitized(levels["volume"]) { setVolume(value, for: display.id) }
        }
    }

    // MARK: Discovery

    struct OnlineDisplay: Sendable {
        let id: CGDirectDisplayID
        let name: String
    }

    private static func onlineDisplays() -> [OnlineDisplay] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
        let names = Dictionary(NSScreen.screens.compactMap { screen -> (CGDirectDisplayID, String)? in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return (number.uint32Value, screen.localizedName)
        }, uniquingKeysWith: { first, _ in first })
        // Mirrored displays share one picture; list only the primary of each mirror set.
        return ids.prefix(Int(count))
            .filter { CGDisplayMirrorsDisplay($0) == kCGNullDirectDisplay }
            .map { OnlineDisplay(id: $0, name: names[$0] ?? (CGDisplayIsBuiltin($0) != 0 ? "Built-in Display" : "Display \($0)")) }
    }

    /// Slow (DDC reads); runs off the main thread.
    nonisolated private static func probe(_ online: [OnlineDisplay]) -> [DisplayEntry] {
        let identities = online.map {
            DisplayIdentity(vendor: CGDisplayVendorNumber($0.id), product: CGDisplayModelNumber($0.id), serial: CGDisplaySerialNumber($0.id))
        }
        let externals = online.indices.filter { CGDisplayIsBuiltin(online[$0].id) == 0 }
        let channels = DDCChannel.externalChannels()
        let pairs = DDCMatching.pair(displays: externals.map { identities[$0] }, services: channels.map(\.identity))
        var channelFor: [Int: DDCChannel] = [:]
        for (externalIndex, serviceIndex) in pairs { channelFor[externals[externalIndex]] = channels[serviceIndex] }

        return online.indices.map { index in
            let display = online[index]
            var entry = DisplayEntry(id: display.id, name: display.name, identity: identities[index],
                                     isBuiltIn: CGDisplayIsBuiltin(display.id) != 0, method: .software, brightness: 1)
            if let level = SystemBrightness.get(display.id) {
                entry.method = .system
                entry.brightness = level
            } else if let channel = channelFor[index], let brightness = channel.read(.brightness) {
                entry.method = .ddc
                entry.channel = channel
                entry.brightness = DDCPacket.fraction(brightness)
                entry.maxima[.brightness] = brightness.maximum
                if let contrast = channel.read(.contrast) {
                    entry.contrast = DDCPacket.fraction(contrast)
                    entry.maxima[.contrast] = contrast.maximum
                }
                if let volume = channel.read(.volume) {
                    entry.volume = DDCPacket.fraction(volume)
                    entry.maxima[.volume] = volume.maximum
                }
            }
            return entry
        }
    }
}
