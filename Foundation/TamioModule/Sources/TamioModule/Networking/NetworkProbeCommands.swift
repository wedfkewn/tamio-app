//
//  NetworkProbeCommands.swift
//  TamioModule
//
//  Ping and traceroute as *remote* commands: iOS cannot send ICMP from the
//  sandbox, so these run on the server inside the SSH session. The target
//  is validated first and always shell-quoted.
//

import Darwin
import Foundation

public enum NetworkProbeCommands {
    /// A host name, an IPv4 literal or an IPv6 literal — nothing else.
    public static func isValidTarget(_ raw: String) -> Bool {
        let target = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty, target.count <= 253 else { return false }
        if HostnameRules.isValid(target) { return true }
        if IPv4Address.isValid(target) { return true }
        var address = in6_addr()
        return target.withCString { inet_pton(AF_INET6, $0, &address) } == 1
    }

    public static func ping(host raw: String, count: Int = 4) -> String? {
        let host = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidTarget(host) else { return nil }
        let packets = min(max(count, 1), 20)
        return "LC_ALL=C ping -c \(packets) \(ShellQuote.single(host)) 2>&1"
    }

    public static func traceroute(host raw: String, maxHops: Int = 16) -> String? {
        let host = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidTarget(host) else { return nil }
        let hops = min(max(maxHops, 1), 40)
        return "LC_ALL=C traceroute -m \(hops) -w 3 \(ShellQuote.single(host)) 2>&1"
    }
}
