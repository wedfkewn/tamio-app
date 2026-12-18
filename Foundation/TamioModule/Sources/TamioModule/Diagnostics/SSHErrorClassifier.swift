//
//  SSHErrorClassifier.swift
//  TamioModule
//
//  Turns the error text libssh2 / NSRemoteShell produced into a category a
//  person can act on: name resolution, timeout, refusal, unreachable host,
//  rejected host key, failed sign-in, ProxyCommand failure, failed SSH
//  handshake, bad settings, or a connection that simply went away.
//

import Foundation

/// What kind of failure a connection error message describes.
public enum SSHErrorCategory: String, Sendable, CaseIterable, Codable {
    case hostResolution
    case timedOut
    case connectionRefused
    case unreachable
    case hostKeyRejected
    case authentication
    case proxyCommand
    case handshake
    case invalidConfiguration
    case disconnected
    case unknown
}

/// A categorized error: the category, a one-line cause, and what to try next.
public struct SSHErrorDiagnosis: Equatable, Sendable {
    public let category: SSHErrorCategory
    public let summary: String
    public let suggestion: String
    public let rawMessage: String

    public init(category: SSHErrorCategory, summary: String, suggestion: String, rawMessage: String) {
        self.category = category
        self.summary = summary
        self.suggestion = suggestion
        self.rawMessage = rawMessage
    }
}

public enum SSHErrorClassifier {
    /// The category a message belongs to. `nil` or empty is `.unknown`.
    public static func categorize(_ message: String?) -> SSHErrorCategory {
        guard let raw = message?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return .unknown
        }
        let text = raw.lowercased()

        // The host key check happens right after the handshake and must be
        // reported as its own problem, not as a generic handshake failure.
        if text.contains("host key") || text.contains("hostkey") || text.contains("host key verification") {
            return .hostKeyRejected
        }
        if text.contains("could not resolve") || text.contains("name or service not known")
            || text.contains("nodename nor servname") || text.contains("temporary failure in name resolution")
            || text.contains("no such host") || text.contains("unknown host")
        {
            return .hostResolution
        }
        if text.contains("connection refused") || text.contains(" refused by ") {
            return .connectionRefused
        }
        if text.contains("timed out") || text.contains("timeout") || text.contains("timedout") {
            return .timedOut
        }
        if text.contains("network is unreachable") || text.contains("no route to host")
            || text.contains("could not reach") || text.contains("host is down")
            || text.contains("network down") || text.contains("destination unreachable")
        {
            return .unreachable
        }
        if text.contains("proxy command") || text.contains("proxycommand") || text.contains("proxy command did not start")
            || text.contains("proxy command stopped")
        {
            return .proxyCommand
        }
        if text.contains("authenticat") || text.contains("permission denied") || text.contains("publickey")
            || text.contains("password") || text.contains("credentials for")
            || text.contains("no more authentication methods") || text.contains("auth failed")
            || text.contains("access denied") || text.contains("invalid user")
        {
            return .authentication
        }
        if text.contains("handshake") || text.contains("key exchange") || text.contains("kex")
            || text.contains("banner") || text.contains("identification")
        {
            return .handshake
        }
        if text.contains("port is not valid") || text.contains("not a valid hostname")
            || text.contains("invalid hostname") || text.contains("invalid port")
        {
            return .invalidConfiguration
        }
        if text.contains("transport read") || text.contains("connection reset") || text.contains("broken pipe")
            || text.contains("socket") || text.contains("eof") || text.contains("closed")
            || text.contains("disconnect")
        {
            return .disconnected
        }
        return .unknown
    }

    /// The category plus a human-readable cause and suggestion for it.
    public static func diagnose(_ message: String?) -> SSHErrorDiagnosis {
        let raw = message ?? ""
        let category = categorize(message)
        let summary: String
        let suggestion: String
        switch category {
        case .hostResolution:
            summary = String(localized: "The server name could not be resolved.")
            suggestion = String(localized: "Check the address for typos, and that DNS is reachable from this device (a VPN or Tailscale exit node can block it).")
        case .timedOut:
            summary = String(localized: "The connection timed out.")
            suggestion = String(localized: "The server did not answer in time. Check the network, the port and the firewall, and whether the host is awake.")
        case .connectionRefused:
            summary = String(localized: "The server refused the connection.")
            suggestion = String(localized: "Nothing is listening on that port. Check the port number and that sshd is running on the server.")
        case .unreachable:
            summary = String(localized: "The server could not be reached.")
            suggestion = String(localized: "There is no network path to the host. Check Wi-Fi / the VPN, the address, and the routing.")
        case .hostKeyRejected:
            summary = String(localized: "The server's host key was not accepted.")
            suggestion = String(localized: "The key the server presented is not the trusted one. Compare the fingerprint in Known Hosts before trusting it again.")
        case .authentication:
            summary = String(localized: "The server refused the sign-in.")
            suggestion = String(localized: "Check the username, the key or password, and that the server allows this authentication method.")
        case .proxyCommand:
            summary = String(localized: "The proxy command failed.")
            suggestion = String(localized: "Make sure the ProxyCommand program exists on this device and can reach the server.")
        case .handshake:
            summary = String(localized: "The SSH handshake did not complete.")
            suggestion = String(localized: "The port answered but not as an SSH server, or the connection dropped mid-handshake. Check the port and any middlebox in between.")
        case .invalidConfiguration:
            summary = String(localized: "The server's settings are not valid.")
            suggestion = String(localized: "Check the host name and the port number saved for this server.")
        case .disconnected:
            summary = String(localized: "The connection was closed.")
            suggestion = String(localized: "The network or the server closed the connection. Reconnect; if it keeps happening, check the network.")
        case .unknown:
            summary = String(localized: "The connection failed.")
            suggestion = String(localized: "See the full message for details.")
        }
        return SSHErrorDiagnosis(category: category, summary: summary, suggestion: suggestion, rawMessage: raw)
    }
}
