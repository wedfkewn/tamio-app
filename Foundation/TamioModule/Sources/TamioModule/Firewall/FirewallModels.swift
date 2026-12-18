//
//  FirewallModels.swift
//  TamioModule
//
//  What the firewall views show: which engine the host runs (or that it
//  could not be asked), one rule, and how risky a change is for the SSH
//  session that is making it. No I/O here.
//

import Foundation

public enum FirewallKind: String, CaseIterable, Sendable, Codable {
    case ufw
    case firewalld
    case nftables
}

/// Four states, not two: a host without a firewall CLI is `missing`, a CLI
/// the current user may not drive (EPERM / "you need to be root") is
/// `noPermission`, and no answer at all is `unknown`.
public enum FirewallAvailability: Equatable, Sendable {
    case available(FirewallKind)
    case missing
    case noPermission
    case unknown

    public var kind: FirewallKind? {
        if case let .available(kind) = self { return kind }
        return nil
    }
}

public enum TransportProtocol: String, CaseIterable, Sendable {
    case tcp
    case udp
}

public enum FirewallAction: String, Sendable {
    case allow
    case deny
}

/// One rule as the engine printed it. `id` is what `removeRule` takes: a
/// ufw rule number, a firewalld port / rich-rule key, an nftables handle.
public struct FirewallRule: Identifiable, Equatable, Sendable {
    public let id: String
    /// Lowercased: "allow", "deny", "reject" (ufw / firewalld rich rule) or
    /// "accept" / "drop" from nftables.
    public let action: String
    public let port: Int?
    public let transport: String?
    public let source: String?
    /// The line the rule was read from.
    public let raw: String

    public init(id: String, action: String, port: Int? = nil, transport: String? = nil, source: String? = nil, raw: String = "") {
        self.id = id
        self.action = action
        self.port = port
        self.transport = transport
        self.source = source
        self.raw = raw
    }

    public var isAllow: Bool { action == "allow" || action == "accept" }
}

/// Would this change cut the SSH session that is making it?
public enum FirewallRisk: Equatable, Sendable {
    case safe
    /// The change denies or removes the allow rule of the port this very
    /// SSH connection is on.
    case closesCurrentSSH(port: Int)
    /// $SSH_CONNECTION was empty (not an SSH session, or not a POSIX shell):
    /// the caller has to tell the user the check could not be made.
    case unknownCurrentPort
}
