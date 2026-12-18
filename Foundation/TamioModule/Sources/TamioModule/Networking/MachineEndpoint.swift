//
//  MachineEndpoint.swift
//  TamioModule
//
//  A server can be reached over more than one address: a public address,
//  a LAN address and a Tailscale (100.64.0.0/10 or MagicDNS) address. The
//  primary address stays in `remoteAddress` / `remotePort`; the others are
//  saved in `attachment["network.endpoints"]` so they travel with sync.
//

import Foundation

public enum MachineEndpointKind: String, Codable, CaseIterable, Sendable {
    case publicNetwork = "public"
    case lan
    case tailscale
}

public struct MachineEndpoint: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var kind: MachineEndpointKind
    public var host: String
    /// nil means "the server's main SSH port".
    public var port: Int?

    public init(id: UUID = UUID(), kind: MachineEndpointKind, host: String, port: Int? = nil) {
        self.id = id
        self.kind = kind
        self.host = host
        self.port = port
    }

    public var trimmedHost: String { host.trimmingCharacters(in: .whitespacesAndNewlines) }

    public var isValid: Bool {
        let host = trimmedHost
        guard !host.isEmpty else { return false }
        guard HostnameRules.isValid(host) || IPv4Address.isValid(host) else { return false }
        if let port, !(1 ... 65535).contains(port) { return false }
        return true
    }
}

/// One address to try for a server: its main address or a saved alternate.
public struct MachineEndpointCandidate: Equatable, Hashable, Sendable, Identifiable {
    public let kind: MachineEndpointKind
    public let host: String
    public let port: Int
    public let isPrimary: Bool

    public init(kind: MachineEndpointKind, host: String, port: Int, isPrimary: Bool) {
        self.kind = kind
        self.host = host
        self.port = port
        self.isPrimary = isPrimary
    }

    public var id: String { "\(kind.rawValue)|\(host.lowercased())|\(port)|\(isPrimary)" }
    public var label: String { "\(host):\(port)" }
}

public extension RDMachine {
    /// Extra addresses saved for this server (LAN / Tailscale / public).
    var alternateEndpoints: [MachineEndpoint] {
        get {
            guard let raw = attachment["network.endpoints"], let data = raw.data(using: .utf8),
                  let list = try? JSONDecoder().decode([MachineEndpoint].self, from: data)
            else { return [] }
            return list
        }
        set {
            let cleaned = newValue.filter(\.isValid)
            guard !cleaned.isEmpty else {
                attachment.removeValue(forKey: "network.endpoints")
                return
            }
            if let data = try? JSONEncoder().encode(cleaned), let text = String(data: data, encoding: .utf8) {
                attachment["network.endpoints"] = text
            }
        }
    }

    /// What kind of address `remoteAddress` is, as far as we can tell.
    var primaryEndpointKind: MachineEndpointKind {
        let host = remoteAddress.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if TailscaleAddress.isTailscaleHost(host) { return .tailscale }
        if IPv4Address.isPrivate(host) || host.hasSuffix(".local") || host.hasSuffix(".lan") || host.hasSuffix(".home.arpa") {
            return .lan
        }
        return .publicNetwork
    }

    /// Main address first, then the saved alternates, without duplicates.
    func endpointCandidates() -> [MachineEndpointCandidate] {
        let primaryPort = Int(remotePort.trimmingCharacters(in: .whitespaces)) ?? 22
        let safePrimaryPort = (1 ... 65535).contains(primaryPort) ? primaryPort : 22
        var result: [MachineEndpointCandidate] = []
        var seen = Set<String>()

        let primaryHost = remoteAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        if !primaryHost.isEmpty {
            let key = "\(primaryHost.lowercased())|\(safePrimaryPort)"
            if seen.insert(key).inserted {
                result.append(MachineEndpointCandidate(kind: primaryEndpointKind, host: primaryHost, port: safePrimaryPort, isPrimary: true))
            }
        }
        for endpoint in alternateEndpoints {
            let host = endpoint.trimmedHost
            guard !host.isEmpty else { continue }
            let port = endpoint.port ?? safePrimaryPort
            guard (1 ... 65535).contains(port) else { continue }
            let key = "\(host.lowercased())|\(port)"
            guard seen.insert(key).inserted else { continue }
            result.append(MachineEndpointCandidate(kind: endpoint.kind, host: host, port: port, isPrimary: false))
        }
        return result
    }
}
