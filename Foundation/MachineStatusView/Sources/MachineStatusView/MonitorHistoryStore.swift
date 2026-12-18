//
//  MonitorHistoryStore.swift
//  MachineStatusView
//
//  Keeps the monitor's trend across launches. One JSON file per server in
//  Application Support; every write happens on a utility queue so the main
//  thread never waits for the disk.
//

import Foundation

public final class MonitorHistoryStore: @unchecked Sendable {
    public static let shared = MonitorHistoryStore()

    /// Where the files live. Overridable for tests.
    public let directory: URL
    private let queue = DispatchQueue(label: "sb.moe.tamio.monitor.history-store", qos: .utility)

    public init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.directory = base.appendingPathComponent("Tamio/MonitorHistory", isDirectory: true)
        }
    }

    private func fileURL(for machineID: UUID) -> URL {
        directory.appendingPathComponent("\(machineID.uuidString).json")
    }

    /// Reads the stored history and applies the age and capacity limits.
    /// Missing or unreadable files are an empty history, not an error.
    public func load(for machineID: UUID) -> MonitorHistory {
        let url = fileURL(for: machineID)
        guard let data = try? Data(contentsOf: url) else { return MonitorHistory() }
        // The default Date coding (timeIntervalSinceReferenceDate as a
        // Double) round-trips the sub-second precision the charts use;
        // whole-second strategies would make every reloaded point differ.
        guard var history = try? JSONDecoder().decode(MonitorHistory.self, from: data) else { return MonitorHistory() }
        history.prune(olderThan: Date().addingTimeInterval(-MonitorHistory.retention))
        return history
    }

    /// Encodes on the caller's thread? No: the whole write runs on the
    /// utility queue, and the value snapshot is a Sendable struct.
    public func save(_ history: MonitorHistory, for machineID: UUID) {
        let url = fileURL(for: machineID)
        let snapshot = history
        queue.async {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    public func remove(for machineID: UUID) {
        let url = fileURL(for: machineID)
        queue.async { try? FileManager.default.removeItem(at: url) }
    }

    /// Waits for the queued writes to finish (used by tests and before the
    /// app is suspended).
    public func flush() {
        queue.sync {}
    }
}
