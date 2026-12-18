//
//  MonitorCadence.swift
//  MachineStatusView
//
//  How often the slow monitor probes run. The base sample stays on
//  `TamioStore.monitorInterval`; temperatures, frequency, users and hardware
//  are read on their own, slower clock, and SMART on a slower one still.
//

import Foundation

public enum MonitorCadence {
    public static let extendedIntervalKey = "sb.moe.tamio.monitor.extendedInterval"
    public static let smartIntervalKey = "sb.moe.tamio.monitor.smartInterval"

    public static let defaultExtendedInterval: TimeInterval = 30
    public static let defaultSmartInterval: TimeInterval = 300
    public static let extendedRange: ClosedRange<TimeInterval> = 5 ... 3600
    public static let smartRange: ClosedRange<TimeInterval> = 30 ... 86400

    public static func clampedExtended(_ value: TimeInterval) -> TimeInterval {
        min(max(value, extendedRange.lowerBound), extendedRange.upperBound)
    }

    public static func clampedSmart(_ value: TimeInterval) -> TimeInterval {
        min(max(value, smartRange.lowerBound), smartRange.upperBound)
    }

    /// Seconds between extended probes; values outside the range are clamped.
    public static func extendedInterval(defaults: UserDefaults = .standard) -> TimeInterval {
        guard defaults.object(forKey: extendedIntervalKey) != nil else { return defaultExtendedInterval }
        return clampedExtended(defaults.double(forKey: extendedIntervalKey))
    }

    public static func smartInterval(defaults: UserDefaults = .standard) -> TimeInterval {
        guard defaults.object(forKey: smartIntervalKey) != nil else { return defaultSmartInterval }
        return clampedSmart(defaults.double(forKey: smartIntervalKey))
    }

    public static func setExtendedInterval(_ value: TimeInterval, defaults: UserDefaults = .standard) {
        defaults.set(clampedExtended(value), forKey: extendedIntervalKey)
    }

    public static func setSmartInterval(_ value: TimeInterval, defaults: UserDefaults = .standard) {
        defaults.set(clampedSmart(value), forKey: smartIntervalKey)
    }

    /// How long to wait before repeating a slow probe that could not run
    /// (no output): 5 s, 10 s, … capped at the probe's own interval, so a
    /// dropped connection is retried with a backoff instead of every tick.
    public static func retryDelay(failures: Int, interval: TimeInterval) -> TimeInterval {
        let step = min(max(1, failures), 12)
        return min(interval, 5 * Double(step))
    }

    /// Whether a probe last run at `last` is due again at `now`. nil (never
    /// run) is always due.
    public static func isDue(last: Date?, now: Date, interval: TimeInterval) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= interval
    }
}
