import Foundation

enum KeepAwakeDuration: Hashable {
    case minutes(Int)
    case until(hour: Int, minute: Int)
    case indefinitely
}

enum KeepAwakeLogic {
    enum Phase: Equatable {
        /// Hold the assertion.
        case holding
        /// Session is on but waiting for the power adapter.
        case waitingForPower
        /// The chosen time has passed; end the session.
        case expired
    }

    /// When a session started `now` should end. Nil means it runs until switched off.
    static func endDate(for duration: KeepAwakeDuration, from now: Date, calendar: Calendar = .current) -> Date? {
        switch duration {
        case .minutes(let minutes): now.addingTimeInterval(TimeInterval(max(minutes, 1)) * 60)
        case .until(let hour, let minute): Countdown.nextOccurrence(hour: hour, minute: minute, after: now, calendar: calendar)
        case .indefinitely: nil
        }
    }

    static func phase(now: Date, endsAt: Date?, onlyOnPower: Bool, onACPower: Bool) -> Phase {
        if let endsAt, now >= endsAt { return .expired }
        return onlyOnPower && !onACPower ? .waitingForPower : .holding
    }
}

/// Keeps the Mac awake for as long as the app runs, whichever screen is showing.
@MainActor
final class KeepAwakeController: ObservableObject {
    static let shared = KeepAwakeController()

    @Published private(set) var isActive = false
    @Published private(set) var endsAt: Date?
    @Published private(set) var phase: KeepAwakeLogic.Phase = .expired
    @Published private(set) var error: String?
    @Published var keepDisplayOn: Bool {
        didSet {
            defaults.set(keepDisplayOn, forKey: "mac.keepawake.display")
            if isActive { tick() }
        }
    }
    @Published var onlyOnPower: Bool {
        didSet {
            defaults.set(onlyOnPower, forKey: "mac.keepawake.onlyOnPower")
            if isActive { tick() }
        }
    }

    private let assertion = PowerAssertion()
    private let defaults = UserDefaults.standard
    private var timer: Timer?

    private init() {
        keepDisplayOn = defaults.object(forKey: "mac.keepawake.display") as? Bool ?? true
        onlyOnPower = defaults.bool(forKey: "mac.keepawake.onlyOnPower")
    }

    func start(_ duration: KeepAwakeDuration) {
        error = nil
        endsAt = KeepAwakeLogic.endDate(for: duration, from: Date())
        isActive = true
        timer?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        assertion.release()
        isActive = false
        endsAt = nil
        phase = .expired
    }

    private func tick() {
        guard isActive else { return }
        let next = KeepAwakeLogic.phase(now: Date(), endsAt: endsAt, onlyOnPower: onlyOnPower, onACPower: PowerAssertion.isOnACPower)
        switch next {
        case .expired:
            stop()
            return
        case .waitingForPower:
            assertion.release()
        case .holding:
            do {
                try assertion.hold(keepDisplayOn: keepDisplayOn, reason: "Multitool Keep Awake")
            } catch {
                stop()
                self.error = error.localizedDescription
                return
            }
        }
        if phase != next { phase = next }
    }
}
