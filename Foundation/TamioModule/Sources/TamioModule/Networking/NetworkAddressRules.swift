//
//  NetworkAddressRules.swift
//  TamioModule
//
//  Small pure helpers for the network tools: a strict dotted-quad IPv4
//  parser, host name rules, and the Tailscale address space
//  (100.64.0.0/10) plus MagicDNS names (*.ts.net).
//

import Foundation

public enum IPv4Address {
    /// The four octets of a dotted-quad IPv4 literal, or nil. Leading zeros
    /// are rejected so "010.0.0.1" cannot mean something other than it looks.
    public static func octets(_ text: String) -> [UInt8]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var result: [UInt8] = []
        for part in parts {
            guard !part.isEmpty, part.count <= 3, part.allSatisfy(\.isNumber),
                  let value = Int(part), value >= 0, value <= 255
            else { return nil }
            if part.count > 1, part.first == "0" { return nil }
            result.append(UInt8(value))
        }
        return result
    }

    public static func isValid(_ text: String) -> Bool { octets(text) != nil }

    /// 100.64.0.0/10 — the carrier-grade NAT range Tailscale assigns.
    public static func isTailscale(_ text: String) -> Bool {
        guard let octets = octets(text) else { return false }
        return octets[0] == 100 && (64 ... 127).contains(octets[1])
    }

    /// RFC 1918 private ranges plus loopback and link-local.
    public static func isPrivate(_ text: String) -> Bool {
        guard let octets = octets(text) else { return false }
        switch (octets[0], octets[1]) {
        case (10, _), (127, _), (169, 254): return true
        case (172, 16 ... 31): return true
        case (192, 168): return true
        default: return false
        }
    }

    public static func isLoopback(_ text: String) -> Bool {
        octets(text)?.first == 127
    }
}

public enum HostnameRules {
    /// RFC 1123 host name: dot-separated labels of ASCII letters, digits,
    /// hyphens and (for internal names) underscores, 1...63 characters each
    /// and at most 253 in total. One trailing dot (an absolute name) is ok.
    public static func isValid(_ text: String) -> Bool {
        var name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.hasSuffix(".") { name.removeLast() }
        guard !name.isEmpty, name.count <= 253 else { return false }
        for label in name.split(separator: ".", omittingEmptySubsequences: false) {
            guard !label.isEmpty, label.count <= 63 else { return false }
            guard label.first != "-", label.last != "-" else { return false }
            for scalar in label.unicodeScalars {
                let v = scalar.value
                let isLetter = (65 ... 90).contains(v) || (97 ... 122).contains(v)
                let isDigit = (48 ... 57).contains(v)
                guard isLetter || isDigit || v == 45 || v == 95 else { return false }
            }
        }
        return true
    }
}

public enum TailscaleAddress {
    /// A Tailscale IPv4 address from 100.64.0.0/10.
    public static func isTailscaleIPv4(_ text: String) -> Bool { IPv4Address.isTailscale(text) }

    /// A MagicDNS name: a valid host name under the tailnet's `*.ts.net` suffix.
    public static func isMagicDNSName(_ text: String) -> Bool { normalizedMagicDNSName(text) != nil }

    public static func isTailscaleHost(_ text: String) -> Bool {
        isTailscaleIPv4(text) || isMagicDNSName(text)
    }

    /// The lower-cased, trailing-dot-free MagicDNS name, or nil when the text
    /// is not a name under `*.ts.net`.
    public static func normalizedMagicDNSName(_ text: String) -> String? {
        var name = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if name.hasSuffix(".") { name.removeLast() }
        guard name.hasSuffix(".ts.net"), name.count > ".ts.net".count else { return nil }
        guard HostnameRules.isValid(name) else { return nil }
        return name
    }
}
