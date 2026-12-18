//
//  ConnectionLatencyStore.swift
//  TamioModule
//
//  Last measured connection latency per server: TCP round trip from
//  TCPLatencyProbe and the time a terminal needed to connect and sign in.
//  Kept in memory only; the value is a live reading, not history.
//

import Combine
import Foundation

public enum ConnectionLatencyKind: String, Codable, Sendable {
    /// Time to establish the TCP connection (TCPLatencyProbe).
    case tcp
    /// Time from starting to connect until the SSH session is authenticated.
    case sshHandshake = "ssh"
}

public struct ConnectionLatencySample: Codable, Equatable, Sendable {
    public let milliseconds: Double
    public let measuredAt: Date
    public let kind: ConnectionLatencyKind

    public init(milliseconds: Double, measuredAt: Date = Date(), kind: ConnectionLatencyKind) {
        self.milliseconds = milliseconds
        self.measuredAt = measuredAt
        self.kind = kind
    }
}

@MainActor
public final class ConnectionLatencyStore: ObservableObject {
    public static let shared = ConnectionLatencyStore()

    /// Samples per server, oldest first. At most `capacity` are kept.
    @Published public private(set) var samples: [RDMachine.ID: [ConnectionLatencySample]] = [:]

    public let capacity = 20

    private init() {}

    public func record(machine: RDMachine.ID, milliseconds: Double, kind: ConnectionLatencyKind, at date: Date = Date()) {
        guard milliseconds.isFinite, milliseconds >= 0 else { return }
        var list = samples[machine] ?? []
        list.append(ConnectionLatencySample(milliseconds: milliseconds, measuredAt: date, kind: kind))
        if list.count > capacity { list.removeFirst(list.count - capacity) }
        samples[machine] = list
    }

    /// The newest sample for the server (optionally of one kind).
    public func latest(for machine: RDMachine.ID, kind: ConnectionLatencyKind? = nil) -> ConnectionLatencySample? {
        samples[machine]?.last { kind == nil || $0.kind == kind }
    }

    /// Mean of the newest `count` samples, in milliseconds.
    public func average(for machine: RDMachine.ID, kind: ConnectionLatencyKind? = nil, last count: Int = 5) -> Double? {
        let recent = (samples[machine] ?? []).filter { kind == nil || $0.kind == kind }.suffix(max(1, count))
        guard !recent.isEmpty else { return nil }
        return recent.reduce(0) { $0 + $1.milliseconds } / Double(recent.count)
    }

    public func clear(for machine: RDMachine.ID? = nil) {
        if let machine { samples.removeValue(forKey: machine) } else { samples.removeAll() }
    }
}
