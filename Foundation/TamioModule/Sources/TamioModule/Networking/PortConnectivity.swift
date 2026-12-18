//
//  PortConnectivity.swift
//  TamioModule
//
//  A TCP port test: connect, measure how long the handshake took, close.
//  It never signs in and cannot tell "refused" from "filtered" — the answer
//  says which of the two happened only as far as TCP can know.
//

import Foundation

public enum PortCheckOutcome: Equatable, Sendable {
    case open(milliseconds: Double)
    case closed(reason: String)
    case invalid(String)

    public var isOpen: Bool {
        if case .open = self { return true }
        return false
    }
}

public enum PortConnectivity {
    /// Parses a port from text: digits only, 1...65535.
    public static func parsePort(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.allSatisfy(\.isNumber), let value = Int(trimmed) else { return nil }
        return (1 ... 65535).contains(value) ? value : nil
    }

    public static func check(host raw: String, port: Int, timeout: TimeInterval = 3) -> PortCheckOutcome {
        let host = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else { return .invalid(String(localized: "Enter a host name or IP address.")) }
        guard (1 ... 65535).contains(port) else { return .invalid(String(localized: "Port must be between 1 and 65535.")) }
        if let milliseconds = TCPLatencyProbe.measure(host: host, port: port, timeout: timeout) {
            return .open(milliseconds: milliseconds)
        }
        return .closed(reason: String(format: String(localized: "No TCP answer within %lld s — the port is closed, filtered, or the host is down."), Int64(timeout)))
    }
}
