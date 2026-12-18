//
//  WidgetSnapshotPublisher.swift
//  TamioMobile
//
//  Keeps the App Group widget snapshot in step with the live server list:
//  every 15 s while the app is up (and immediately when it goes inactive),
//  a redacted copy of what the server cards show is written for the
//  WidgetKit extension and its timelines are reloaded when it changed.
//

import Combine
import Foundation
import MachineStatusView
import TamioModule
import TamioNative
import UIKit
import WidgetKit

@MainActor
final class WidgetSnapshotPublisher {
    static let shared = WidgetSnapshotPublisher()
    /// Must match `TamioServerStatusWidget.kind` in the widget extension.
    static let widgetKind = "TamioServerStatusWidget"
    static let refreshInterval: TimeInterval = 15

    private var loop: Task<Void, Never>?
    private var lastSnapshot: TamioWidgetSnapshot?

    private init() {}

    func start() {
        guard loop == nil else { return }
        publish(force: true)
        loop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.refreshInterval))
                guard let self else { return }
                if UIApplication.shared.applicationState != .background {
                    self.publish()
                }
            }
        }
    }

    /// Writes the snapshot only when something changed, then asks WidgetKit
    /// to reload the server status widget.
    func publish(force: Bool = false) {
        let snapshot = Self.makeSnapshot()
        if !force, let last = lastSnapshot, Self.sameContent(last, snapshot) { return }
        lastSnapshot = snapshot
        TamioWidgetSnapshotStore.save(snapshot)
        WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind)
    }

    /// Compares what the widget actually shows. `generatedAt` and each
    /// server's `lastUpdated` change on every sample and must not make an
    /// otherwise identical snapshot rewrite the shared store every 15 s.
    static func sameContent(_ lhs: TamioWidgetSnapshot, _ rhs: TamioWidgetSnapshot) -> Bool {
        guard lhs.version == rhs.version,
              lhs.recentServerIDs == rhs.recentServerIDs,
              lhs.servers.count == rhs.servers.count
        else { return false }
        return zip(lhs.servers, rhs.servers).allSatisfy { left, right in
            left.id == right.id
                && left.name == right.name
                && left.address == right.address
                && left.isOnline == right.isOnline
                && left.cpuPercent == right.cpuPercent
                && left.memoryPercent == right.memoryPercent
                && left.diskPercent == right.diskPercent
        }
    }

    /// The redacted snapshot: name, host:port, online state and the three
    /// usage percentages. No username, credential, key or path is included.
    static func makeSnapshot(now: Date = Date()) -> TamioWidgetSnapshot {
        let store = TamioStore.shared
        let live = LiveStatusCenter.shared
        let machines = store.machineGroup.machines.filter { $0.isNotPlaceholder() }

        let servers = machines.map { machine -> TamioWidgetServer in
            let session = live.session(for: machine.id)
            let online: Bool = {
                guard let session, session.phase == .connected else { return false }
                return session.status.hasData
            }()
            let status = session?.status
            return TamioWidgetServer(
                id: machine.id,
                name: machine.name.isEmpty ? machine.remoteAddress : machine.name,
                address: "\(machine.remoteAddress):\(machine.remotePort)",
                isOnline: online,
                cpuPercent: online ? percent(status.map { Double($0.processor.summary.sumUsed) }) : nil,
                memoryPercent: online ? percent(status?.memoryUsedPercent) : nil,
                diskPercent: online ? percent(status?.primaryDiskUsedPercent) : nil,
                lastUpdated: session?.lastUpdate
            )
        }

        let recent = store.recentRecord.compactMap { record -> UUID? in
            if case let .machine(id) = record { return id }
            return nil
        }.filter { id in machines.contains { $0.id == id } }

        return TamioWidgetSnapshot(generatedAt: now, servers: servers, recentServerIDs: recent)
    }

    private static func percent(_ value: Double?) -> Int? {
        guard let value, value.isFinite else { return nil }
        return min(100, max(0, Int(value.rounded())))
    }
}
