import Foundation

/// How long to keep the Mac awake before Sleepless allows sleep again.
public struct TimerDuration: Hashable, Comparable, Sendable {
    public let minutes: Int

    /// The longest timer: a day. Longer than that, the switch's "until I turn it
    /// off" is the honest choice.
    public static let maximumMinutes = 24 * 60

    public init?(minutes: Int) {
        guard (1...Self.maximumMinutes).contains(minutes) else {
            return nil
        }

        self.minutes = minutes
    }

    /// A duration typed as hours and minutes, or `nil` if either part is out of
    /// range (hours 0–24, minutes 0–59) or the total is outside 1 minute to 24 hours.
    /// The ranges are checked first, so no input can overflow.
    public init?(hours: Int, minutes: Int) {
        guard (0...Self.maximumMinutes / 60).contains(hours), (0...59).contains(minutes) else {
            return nil
        }

        self.init(minutes: hours * 60 + minutes)
    }

    public var seconds: TimeInterval {
        TimeInterval(minutes * 60)
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.minutes < rhs.minutes
    }

    /// The title for a menu item, in title case: "15 Minutes", "1 Hour", "1 Hour 30 Minutes".
    public var title: String {
        let hours = minutes / 60
        let rest = minutes % 60

        var parts: [String] = []

        if hours > 0 {
            parts.append(hours == 1 ? "1 Hour" : "\(hours) Hours")
        }

        if rest > 0 || hours == 0 {
            parts.append(rest == 1 ? "1 Minute" : "\(rest) Minutes")
        }

        return parts.joined(separator: " ")
    }
}

/// When a running timer ends. It counts elapsed time, so changing the clock
/// doesn't shorten or stretch it: `date` follows the time left, for display and
/// for picking the timer up again after a relaunch, when only the date carries over.
public struct TimerDeadline: Equatable, Sendable {
    public private(set) var date: Date
    private var instant: ContinuousClock.Instant

    public init(after duration: TimerDuration, now: Date = .now, clock: ContinuousClock.Instant = .now) {
        date = now + duration.seconds
        instant = clock + .seconds(duration.seconds)
    }

    /// A deadline saved by an earlier launch.
    public init(restoring date: Date, now: Date = .now, clock: ContinuousClock.Instant = .now) {
        self.date = date
        instant = clock + .seconds(date.timeIntervalSince(now))
    }

    public func isDue(clock: ContinuousClock.Instant = .now) -> Bool {
        clock >= instant
    }

    /// After the wall clock changes, moves `date` so the time left stays the same.
    public mutating func clockChanged(now: Date = .now, clock: ContinuousClock.Instant = .now) {
        let left = clock.duration(to: instant).components
        date = now + Double(left.seconds) + Double(left.attoseconds) / 1e18
    }
}

/// The durations listed in the menu, which the user can change.
public enum TimerPresets {
    /// How many presets the menu lists at most.
    public static let limit = 5

    public static let defaults: [TimerDuration] = [30, 60, 120, 240, 480].compactMap(TimerDuration.init(minutes:))

    /// What the preset editor offers for each slot.
    public static let choices: [TimerDuration] = [
        5, 10, 15, 20, 30, 45,
        60, 90, 120, 180, 240, 300, 360, 480, 600, 720, 960, 1200, 1440,
    ].compactMap(TimerDuration.init(minutes:))

    /// Turns saved minutes into the menu's list: valid durations only, shortest
    /// first, no repeats, at most `limit`. Falls back to the defaults if nothing
    /// usable is saved, so the menu always has something to offer.
    public static func normalized(_ minutes: [Int]?) -> [TimerDuration] {
        guard let minutes else {
            return defaults
        }

        let durations = Set(minutes.compactMap(TimerDuration.init(minutes:)))
            .sorted()
            .prefix(limit)

        return durations.isEmpty ? defaults : Array(durations)
    }
}

/// Text that describes a running timer.
public enum TimerText {
    /// When the timer ends, for a sentence such as "Stays awake until 3:45 PM.":
    /// the time alone today, "tomorrow at 9:00 AM", a weekday within the week,
    /// otherwise a short date. Timers are at most a day, but the clock can change.
    public static func deadline(_ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let time = formatted(date, template: "jmm", calendar: calendar, locale: locale)

        let today = calendar.startOfDay(for: now)
        let day = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: today, to: day).day ?? 0

        switch days {
        case ...0:
            return time
        case 1:
            return "tomorrow at \(time)"
        case 2...6:
            return "\(formatted(date, template: "EEEE", calendar: calendar, locale: locale)) at \(time)"
        default:
            return "\(formatted(date, template: "MMMd", calendar: calendar, locale: locale)) at \(time)"
        }
    }

    private static func formatted(_ date: Date, template: String, calendar: Calendar, locale: Locale) -> String {
        let formatter = DateFormatter()

        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate(template)

        return formatter.string(from: date)
    }
}
