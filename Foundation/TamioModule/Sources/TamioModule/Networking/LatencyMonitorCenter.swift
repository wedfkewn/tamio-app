//
//  LatencyMonitorCenter.swift
//  TamioModule
//
//  Network latency monitoring: probes a server's SSH port with a TCP
//  connect on a fixed interval and records each answer in
//  ConnectionLatencyStore, whose history the UI charts.
//

import Combine
import Foundation

@MainActor
public final class LatencyMonitorCenter: ObservableObject {
    public static let shared = LatencyMonitorCenter()

    /// Servers currently being watched.
    @Published public private(set) var running: Set<RDMachine.ID> = []
    private var tasks: [RDMachine.ID: Task<Void, Never>] = [:]
    /// Identifies the task that owns a server's slot. A stop → start
    /// replaces the token, so the old task's cleanup can no longer clear
    /// the new run's bookkeeping.
    private(set) var tokens: [RDMachine.ID: UUID] = [:]

    init() {}

    public func isRunning(_ machineID: RDMachine.ID) -> Bool { tasks[machineID] != nil }

    /// Starts watching the server's current dial target (the auto-selected
    /// address when there is one).
    public func start(machine: RDMachine, interval: TimeInterval = 3) {
        let target = MachineEndpointResolver.dialTarget(for: machine)
        start(machineID: machine.id, host: target.host, port: Int(target.port) ?? 22, interval: interval)
    }

    public func start(machineID: RDMachine.ID, host: String, port: Int, interval: TimeInterval = 3) {
        guard tasks[machineID] == nil, !host.isEmpty, (1 ... 65535).contains(port) else { return }
        running.insert(machineID)
        let probeInterval = max(1, interval)
        let token = UUID()
        tokens[machineID] = token
        tasks[machineID] = Task { [weak self] in
            while !Task.isCancelled {
                let milliseconds = await Task.detached(priority: .userInitiated) {
                    TCPLatencyProbe.measure(host: host, port: port, timeout: 2)
                }.value
                if Task.isCancelled { break }
                if let milliseconds {
                    ConnectionLatencyStore.shared.record(machine: machineID, milliseconds: milliseconds, kind: .tcp)
                }
                try? await Task.sleep(for: .seconds(probeInterval))
            }
            self?.taskDidEnd(machineID: machineID, token: token)
        }
    }

    public func stop(machineID: RDMachine.ID) {
        tasks[machineID]?.cancel()
        tasks[machineID] = nil
        tokens[machineID] = nil
        running.remove(machineID)
    }

    public func stopAll() {
        for id in Array(tasks.keys) { stop(machineID: id) }
    }

    /// Called by a monitoring task when its loop has ended. Only the task
    /// that still owns the slot (same token) may clear it: after a stop →
    /// start the old task's delayed cleanup must leave the new run alone.
    func taskDidEnd(machineID: RDMachine.ID, token: UUID) {
        guard tokens[machineID] == token else { return }
        tokens[machineID] = nil
        tasks[machineID] = nil
        running.remove(machineID)
    }
}
