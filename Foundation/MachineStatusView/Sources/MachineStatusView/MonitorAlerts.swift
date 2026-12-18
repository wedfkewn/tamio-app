//
//  MonitorAlerts.swift
//  MachineStatusView
//
//  Per-server monitor thresholds (CPU, memory, disk, CPU temperature) and
//  the evaluation that turns the latest reading into alert rows.
//

import Combine
import Foundation
import MachineStatus

public struct MonitorThresholds: Codable, Equatable, Sendable {
    public var cpuPercent: Double?
    public var memoryPercent: Double?
    public var diskPercent: Double?
    public var cpuTemperatureCelsius: Double?

    public init(cpuPercent: Double? = nil, memoryPercent: Double? = nil,
                diskPercent: Double? = nil, cpuTemperatureCelsius: Double? = nil) {
        self.cpuPercent = cpuPercent
        self.memoryPercent = memoryPercent
        self.diskPercent = diskPercent
        self.cpuTemperatureCelsius = cpuTemperatureCelsius
    }

    public var isEnabled: Bool {
        cpuPercent != nil || memoryPercent != nil || diskPercent != nil || cpuTemperatureCelsius != nil
    }
}

public struct MonitorAlert: Identifiable, Equatable, Sendable {
    public enum Metric: String, Sendable, CaseIterable, Hashable {
        case cpu
        case memory
        case disk
        case temperature
    }

    public let metric: Metric
    public let value: Double
    public let threshold: Double
    public var id: String { metric.rawValue }

    public init(metric: Metric, value: Double, threshold: Double) {
        self.metric = metric
        self.value = value
        self.threshold = threshold
    }
}

public enum MonitorAlertEvaluator {
    /// Returns one alert per configured metric whose latest reading is above
    /// the threshold. A metric the server does not report (e.g. no CPU
    /// temperature) produces no alert instead of a made-up zero.
    public static func evaluate(status: ServerStatus, thresholds: MonitorThresholds) -> [MonitorAlert] {
        var alerts: [MonitorAlert] = []
        if let threshold = thresholds.cpuPercent, status.hasData {
            let value = Double(status.processor.summary.sumUsed)
            if value > threshold { alerts.append(.init(metric: .cpu, value: value, threshold: threshold)) }
        }
        if let threshold = thresholds.memoryPercent, status.hasData {
            let value = status.memoryUsedPercent
            if value > threshold { alerts.append(.init(metric: .memory, value: value, threshold: threshold)) }
        }
        if let threshold = thresholds.diskPercent, status.hasData {
            let value = status.primaryDiskUsedPercent
            if value > threshold { alerts.append(.init(metric: .disk, value: value, threshold: threshold)) }
        }
        if let threshold = thresholds.cpuTemperatureCelsius, let value = status.extended?.cpuTemperatureCelsius {
            if value > threshold { alerts.append(.init(metric: .temperature, value: value, threshold: threshold)) }
        }
        return alerts
    }
}

/// Per-server thresholds in UserDefaults, keyed by the machine's UUID.
public enum MonitorThresholdStore {
    public static func key(for machineID: UUID) -> String {
        "sb.moe.tamio.monitor.thresholds.\(machineID.uuidString)"
    }

    public static func load(for machineID: UUID, defaults: UserDefaults = .standard) -> MonitorThresholds {
        guard let data = defaults.data(forKey: key(for: machineID)),
              let thresholds = try? JSONDecoder().decode(MonitorThresholds.self, from: data)
        else { return MonitorThresholds() }
        return thresholds
    }

    public static func save(_ thresholds: MonitorThresholds, for machineID: UUID, defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(thresholds) else { return }
        defaults.set(data, forKey: key(for: machineID))
    }
}


/// Lets the monitor page and the fleet overview see threshold changes as
/// soon as they are saved, without polling UserDefaults.
@MainActor
public final class MonitorThresholdCenter: ObservableObject {
    public static let shared = MonitorThresholdCenter()
    /// Bumped on every save; views read it to invalidate their alert rows.
    @Published public private(set) var revision = 0

    public init() {}

    public func thresholds(for machineID: UUID) -> MonitorThresholds {
        _ = revision
        return MonitorThresholdStore.load(for: machineID)
    }

    public func save(_ thresholds: MonitorThresholds, for machineID: UUID) {
        MonitorThresholdStore.save(thresholds, for: machineID)
        revision += 1
    }
}
