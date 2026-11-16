import Foundation

/// Pure countdown maths shared by Keep Awake and Clean Keyboard.
enum Countdown {
    /// Whole seconds left until `deadline`, rounded up, never negative.
    static func remaining(until deadline: Date, now: Date) -> Int {
        max(Int(deadline.timeIntervalSince(now).rounded(.up)), 0)
    }

    /// "0:42", "12:05", "2:03:09".
    static func format(_ seconds: Int) -> String {
        let total = max(seconds, 0)
        let hours = total / 3600, minutes = (total % 3600) / 60, secs = total % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, secs) }
        return String(format: "%d:%02d", minutes, secs)
    }

    /// The next moment the clock shows `hour:minute`, strictly after `now`.
    static func nextOccurrence(hour: Int, minute: Int, after now: Date, calendar: Calendar = .current) -> Date? {
        guard (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        return calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: minute, second: 0), matchingPolicy: .nextTime)
    }
}
