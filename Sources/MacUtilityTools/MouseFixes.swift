import AppKit
import CoreGraphics

struct ScrollSettings: Codable, Equatable {
    var reverse = false
    var speed = 1.0
    var smooth = false

    var isActive: Bool { reverse || smooth || abs(speed - 1) > 0.001 }
}

/// Pure scroll maths used by the event tap.
enum ScrollMath {
    static let speedRange = 1.0...4.0
    /// Fraction of what is left that each animation frame scrolls.
    static let glideFraction = 0.2

    /// Multiplier for a wheel delta: the speed, negated when reversing.
    static func factor(_ settings: ScrollSettings) -> Double {
        (settings.reverse ? -1 : 1) * min(max(settings.speed, speedRange.lowerBound), speedRange.upperBound)
    }

    /// Scales a whole-line delta, never letting a real tick round away to nothing.
    static func scaledLines(_ lines: Int64, factor: Double) -> Int64 {
        guard lines != 0 else { return 0 }
        let scaled = Int64((Double(lines) * factor).rounded())
        if scaled != 0 { return scaled }
        return factor < 0 ? -lines.signum() : lines.signum()
    }

    /// Classic wheels send line-based (non-continuous) events; trackpads and the Magic Mouse do not.
    static func isMouseWheel(continuousField: Int64) -> Bool { continuousField == 0 }

    struct Glide: Equatable {
        var remaining = 0.0
        var carry = 0.0
        var isDone: Bool { remaining == 0 && abs(carry) < 0.5 }
    }

    /// Adds a new wheel tick to a running glide. Turning the wheel the other way cancels what is left.
    static func adding(_ amount: Double, to glide: Glide) -> Glide {
        if glide.remaining != 0 && (glide.remaining < 0) != (amount < 0) { return Glide(remaining: amount) }
        return Glide(remaining: glide.remaining + amount, carry: glide.carry)
    }

    /// One frame: returns the whole pixels to scroll now and the glide that is left.
    static func step(_ glide: Glide, fraction: Double = glideFraction) -> (pixels: Int32, glide: Glide) {
        let portion = abs(glide.remaining) < 2 ? glide.remaining : glide.remaining * fraction
        var exact = portion + glide.carry
        let remaining = glide.remaining - portion
        if remaining == 0 { exact = exact.rounded() }
        let pixels = exact.rounded(.towardZero)
        return (Int32(pixels), Glide(remaining: remaining, carry: exact - pixels))
    }
}

/// Rewrites mouse-wheel scroll events system-wide. Lives for the whole app run.
@MainActor
final class MouseFixesController: ObservableObject {
    static let shared = MouseFixesController()
    private static let settingsKey = "mac.mouse.settings"
    /// Marks the events we post ourselves so the tap lets them through.
    static let syntheticMarker: Int64 = 0x4D_54_4C_53

    @Published var settings: ScrollSettings {
        didSet {
            defaults.set(try? JSONEncoder().encode(settings), forKey: Self.settingsKey)
            apply()
        }
    }
    @Published private(set) var isTrusted = Accessibility.isTrusted
    @Published private(set) var isRunning = false
    @Published var error: String?

    private let defaults = UserDefaults.standard
    private var tap: EventTap?
    private var vertical = ScrollMath.Glide()
    private var horizontal = ScrollMath.Glide()
    private var glideTimer: Timer?
    private let source = CGEventSource(stateID: .hidSystemState)

    private init() {
        settings = defaults.data(forKey: Self.settingsKey).flatMap { try? JSONDecoder().decode(ScrollSettings.self, from: $0) } ?? ScrollSettings()
    }

    func recheckAccess() {
        isTrusted = Accessibility.isTrusted
        apply()
    }

    /// Installs the tap when something is switched on, removes it otherwise.
    func apply() {
        error = nil
        guard settings.isActive else { return stop() }
        isTrusted = Accessibility.isTrusted
        guard tap == nil else { return }
        guard isTrusted, let tap = EventTap(types: [.scrollWheel], handler: { [weak self] _, event in
            MainActor.assumeIsolated { self?.handle(event) ?? event }
        }) else {
            if isTrusted { error = "macOS would not let Multitool watch the scroll wheel." }
            return
        }
        self.tap = tap
        isRunning = true
    }

    func stop() {
        tap?.stop()
        tap = nil
        glideTimer?.invalidate()
        glideTimer = nil
        vertical = .init()
        horizontal = .init()
        isRunning = false
    }

    private func handle(_ event: CGEvent) -> CGEvent? {
        guard event.getIntegerValueField(.eventSourceUserData) != Self.syntheticMarker,
              ScrollMath.isMouseWheel(continuousField: event.getIntegerValueField(.scrollWheelEventIsContinuous)) else { return event }
        let factor = ScrollMath.factor(settings)
        if settings.smooth {
            let dy = pixels(event, line: .scrollWheelEventDeltaAxis1, point: .scrollWheelEventPointDeltaAxis1) * factor
            let dx = pixels(event, line: .scrollWheelEventDeltaAxis2, point: .scrollWheelEventPointDeltaAxis2) * factor
            if dy != 0 { vertical = ScrollMath.adding(dy, to: vertical) }
            if dx != 0 { horizontal = ScrollMath.adding(dx, to: horizontal) }
            startGlide()
            return nil
        }
        scale(event, line: .scrollWheelEventDeltaAxis1, fixed: .scrollWheelEventFixedPtDeltaAxis1, point: .scrollWheelEventPointDeltaAxis1, factor: factor)
        scale(event, line: .scrollWheelEventDeltaAxis2, fixed: .scrollWheelEventFixedPtDeltaAxis2, point: .scrollWheelEventPointDeltaAxis2, factor: factor)
        return event
    }

    private func pixels(_ event: CGEvent, line: CGEventField, point: CGEventField) -> Double {
        let points = event.getIntegerValueField(point)
        return Double(points != 0 ? points : event.getIntegerValueField(line) * 10)
    }

    /// Line delta first: setting it resets the other two fields.
    private func scale(_ event: CGEvent, line: CGEventField, fixed: CGEventField, point: CGEventField, factor: Double) {
        let lines = event.getIntegerValueField(line)
        let fixedValue = event.getDoubleValueField(fixed)
        let points = event.getIntegerValueField(point)
        event.setIntegerValueField(line, value: ScrollMath.scaledLines(lines, factor: factor))
        event.setDoubleValueField(fixed, value: fixedValue * factor)
        event.setIntegerValueField(point, value: Int64((Double(points) * factor).rounded()))
    }

    private func startGlide() {
        guard glideTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.glideFrame() }
        }
        RunLoop.main.add(timer, forMode: .common)
        glideTimer = timer
    }

    private func glideFrame() {
        let (dy, nextVertical) = ScrollMath.step(vertical)
        let (dx, nextHorizontal) = ScrollMath.step(horizontal)
        vertical = nextVertical
        horizontal = nextHorizontal
        if dy != 0 || dx != 0,
           let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0) {
            event.setIntegerValueField(.eventSourceUserData, value: Self.syntheticMarker)
            event.post(tap: .cgSessionEventTap)
        }
        if vertical.isDone && horizontal.isDone {
            glideTimer?.invalidate()
            glideTimer = nil
        }
    }
}
