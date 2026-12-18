//
//  AddressSelection.swift
//  TamioModule
//
//  Auto-selects the reachable address for a server that has several: all
//  candidates are probed concurrently with a TCP connect and the fastest
//  answer wins. The pick is remembered (briefly) and the SSH layer dials it.
//

import Foundation

public struct AddressSelection: Equatable, Sendable {
    public let candidate: MachineEndpointCandidate
    public let milliseconds: Double
    public let measuredAt: Date

    public init(candidate: MachineEndpointCandidate, milliseconds: Double, measuredAt: Date = Date()) {
        self.candidate = candidate
        self.milliseconds = milliseconds
        self.measuredAt = measuredAt
    }
}

private final class ProbeResults: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [(index: Int, milliseconds: Double)] = []

    func add(index: Int, milliseconds: Double?) {
        guard let milliseconds else { return }
        lock.lock()
        values.append((index, milliseconds))
        lock.unlock()
    }

    func snapshot() -> [(index: Int, milliseconds: Double)] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

public enum AddressAutoSelector {
    /// Probes every candidate at once (TCP connect only, no sign-in) and
    /// returns the fastest reachable one. nil when none answers.
    public static func select(candidates: [MachineEndpointCandidate], timeout: TimeInterval = 1.5) -> AddressSelection? {
        guard !candidates.isEmpty else { return nil }
        let results = ProbeResults()
        let group = DispatchGroup()
        for (index, candidate) in candidates.enumerated() {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                let milliseconds = TCPLatencyProbe.measure(host: candidate.host, port: candidate.port, timeout: timeout)
                results.add(index: index, milliseconds: milliseconds)
                group.leave()
            }
        }
        group.wait()
        let best = results.snapshot().min { left, right in
            if left.milliseconds != right.milliseconds { return left.milliseconds < right.milliseconds }
            return left.index < right.index
        }
        guard let best else { return nil }
        return AddressSelection(candidate: candidates[best.index], milliseconds: best.milliseconds, measuredAt: Date())
    }

    public static func select(machine: RDMachine, timeout: TimeInterval = 1.5) -> AddressSelection? {
        select(candidates: machine.endpointCandidates(), timeout: timeout)
    }
}

/// Remembers the address auto-selection picked for a server. Thread safe:
/// the SSH layer reads it from its connection threads.
public final class AddressSelectionStore: @unchecked Sendable {
    public static let shared = AddressSelectionStore()

    private let lock = NSLock()
    private var entries: [RDMachine.ID: AddressSelection] = [:]
    private let maxAge: TimeInterval

    public init(maxAge: TimeInterval = 300) {
        self.maxAge = maxAge
    }

    public func record(_ selection: AddressSelection, for machineID: RDMachine.ID) {
        lock.lock()
        entries[machineID] = selection
        lock.unlock()
    }

    /// The fresh pick for `machineID`, if it is still young enough to trust.
    public func selection(for machineID: RDMachine.ID, now: Date = Date()) -> AddressSelection? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[machineID] else { return nil }
        let age = now.timeIntervalSince(entry.measuredAt)
        guard age >= -60, age <= maxAge else { return nil }
        return entry
    }

    public func clear(for machineID: RDMachine.ID? = nil) {
        lock.lock()
        if let machineID { entries.removeValue(forKey: machineID) } else { entries.removeAll() }
        lock.unlock()
    }
}

public enum MachineEndpointResolver {
    /// Where a connection should go: the address auto-selection last picked
    /// for this server (when it still belongs to the server's endpoints and
    /// is fresh), else the server's main address.
    public static func dialTarget(for machine: RDMachine) -> (host: String, port: String) {
        if let selection = AddressSelectionStore.shared.selection(for: machine.id) {
            let stillConfigured = machine.endpointCandidates().contains {
                $0.port == selection.candidate.port
                    && $0.host.caseInsensitiveCompare(selection.candidate.host) == .orderedSame
            }
            if stillConfigured {
                return (selection.candidate.host, String(selection.candidate.port))
            }
        }
        return (machine.remoteAddress, machine.remotePort)
    }
}
