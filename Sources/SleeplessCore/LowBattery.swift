import Foundation
import IOKit.ps

/// The internal battery's charge, and whether the Mac is running on it.
public struct BatteryReading: Equatable, Sendable {
    /// The charge, from 0 to 100.
    public var percent: Int

    /// Whether the Mac is drawing from the battery rather than a power adapter.
    public var isOnBattery: Bool

    public init(percent: Int, isOnBattery: Bool) {
        self.percent = percent
        self.isOnBattery = isOnBattery
    }

    /// The internal battery right now, or `nil` on a Mac without one or if it can't be read.
    public static func current() -> BatteryReading? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else {
            return nil
        }

        let descriptions = sources.compactMap { source in
            IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]
        }

        return reading(from: descriptions)
    }

    /// Picks the internal battery out of IOKit's power source descriptions. UPSes
    /// and accessory batteries don't count.
    static func reading(from descriptions: [[String: Any]]) -> BatteryReading? {
        for description in descriptions {
            guard description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  description[kIOPSIsPresentKey] as? Bool != false,
                  let current = description[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = description[kIOPSMaxCapacityKey] as? Int, maximum > 0,
                  let state = description[kIOPSPowerSourceStateKey] as? String
            else {
                continue
            }

            let percent = (Double(current) * 100 / Double(maximum)).rounded()

            return BatteryReading(percent: min(max(Int(percent), 0), 100), isOnBattery: state == kIOPSBatteryPowerValue)
        }

        return nil
    }
}

/// Decides when to let the Mac sleep because its battery is running low.
///
/// It acts once, when the Mac is on battery power at or below the threshold
/// while sleep is prevented. Turning prevention on when the battery is already
/// that low is the user's own choice, so after that, and after acting, the guard
/// waits until the Mac is plugged in or charges back up before it acts again.
public struct LowBatteryGuard: Equatable, Sendable {
    /// The levels the menu offers.
    public static let thresholds = [10, 20, 30, 40, 50]

    /// How far past the threshold the battery has to charge before the guard acts
    /// again, so a reading that wobbles around the threshold can't act twice.
    public static let rearmMargin = 3

    /// Whether the guard acts when the battery reaches the threshold. Until it has
    /// seen the battery, it is: a Mac left low with sleep prevented is let sleep.
    public private(set) var isArmed = true

    public init() {}

    /// A saved threshold, or `nil` for off or anything the menu doesn't offer.
    public static func threshold(saved: Int) -> Int? {
        thresholds.contains(saved) ? saved : nil
    }

    /// Whether the Mac is on battery power at or below `threshold`.
    public static func isLow(_ battery: BatteryReading?, threshold: Int?) -> Bool {
        guard let battery, let threshold, battery.isOnBattery else {
            return false
        }

        return battery.percent <= threshold
    }

    /// Call whenever the battery, the threshold or the setting may have changed.
    /// Returns `true` when it's time to allow sleep; the guard then disarms.
    /// - Parameter sleepPrevented: the live setting, or `nil` if it can't be read.
    public mutating func update(battery: BatteryReading?, threshold: Int?, sleepPrevented: Bool?) -> Bool {
        guard Self.isLow(battery, threshold: threshold) else {
            if Self.canRearm(battery, threshold: threshold) {
                isArmed = true
            }

            return false
        }

        // Unknown: try again once the setting can be read.
        guard isArmed, let sleepPrevented else {
            return false
        }

        // If the Mac already sleeps normally, turning prevention on from here is
        // the user's choice, so the guard leaves it alone.
        isArmed = false
        return sleepPrevented
    }

    /// Starts afresh, as at launch. Choosing a level is a new decision, so a battery
    /// that has already reached it counts, whatever the guard did before.
    public mutating func reset() {
        isArmed = true
    }

    /// The user asked for prevention. If the battery is already low, that's deliberate.
    public mutating func userPreventedSleep(battery: BatteryReading?, threshold: Int?) {
        if Self.isLow(battery, threshold: threshold) {
            isArmed = false
        }
    }

    /// Off, plugged in, or charged well past the threshold. An unreadable battery
    /// changes nothing, so a passing read failure can't re-arm it.
    private static func canRearm(_ battery: BatteryReading?, threshold: Int?) -> Bool {
        guard let threshold else {
            return true
        }

        guard let battery else {
            return false
        }

        return !battery.isOnBattery || battery.percent >= threshold + rearmMargin
    }
}
