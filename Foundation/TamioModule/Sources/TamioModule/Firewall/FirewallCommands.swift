//
//  FirewallCommands.swift
//  TamioModule
//
//  Commands for the three firewall engines. Every user-supplied value (port,
//  protocol, address, rule key) is validated and quoted before it reaches a
//  shell; a value that fails validation yields nil, never a command.
//
//  A change is wrapped in `armed`: the undo runs 60 s later from a detached
//  `setsid` shell that does not depend on this SSH channel, unless `confirm`
//  deleted the rollback script first. So a rule that locks you out (or a
//  dropped connection) puts the previous state back by itself.
//

import Foundation

public enum FirewallCommands {
    public static let detect =
        "if command -v ufw >/dev/null 2>&1; then echo firewall:ufw; "
        + "elif command -v firewall-cmd >/dev/null 2>&1; then echo firewall:firewalld; "
        + "elif command -v nft >/dev/null 2>&1; then echo firewall:nftables; "
        + "else echo firewall:none; fi"

    /// "$SSH_CONNECTION" as the server sees it (client ip, client port,
    /// server ip, server port). Empty when this is not an SSH session.
    public static let sshConnection = "printf '%s' \"$SSH_CONNECTION\""

    public static func list(_ kind: FirewallKind) -> String {
        switch kind {
        case .ufw: return "LC_ALL=C ufw status numbered 2>&1"
        case .firewalld: return "LC_ALL=C firewall-cmd --list-all 2>&1"
        case .nftables: return "LC_ALL=C nft -a list ruleset 2>&1"
        }
    }

    /// A port rule, optionally limited to one source address / subnet.
    public static func rule(
        _ kind: FirewallKind,
        action: FirewallAction,
        port: Int,
        transport: TransportProtocol = .tcp,
        source: String? = nil,
        target: NFTTarget? = nil
    ) -> String? {
        guard (1 ... 65535).contains(port) else { return nil }
        if let source, !FirewallParser.isValidIPv4OrCIDR(source) { return nil }
        switch kind {
        case .ufw:
            if let source {
                return "LC_ALL=C ufw \(action.rawValue) proto \(transport.rawValue) from \(source) to any port \(port) 2>&1"
            }
            return "LC_ALL=C ufw \(action.rawValue) \(port)/\(transport.rawValue) 2>&1"
        case .firewalld:
            if let source {
                let rich = "rule family=\"ipv4\" source address=\"\(source)\" port port=\"\(port)\" protocol=\"\(transport.rawValue)\" \(action == .allow ? "accept" : "drop")"
                return "LC_ALL=C firewall-cmd --permanent --add-rich-rule=\(ShellQuote.single(rich)) 2>&1 && LC_ALL=C firewall-cmd --reload 2>&1"
            }
            if action == .allow {
                return "LC_ALL=C firewall-cmd --permanent --add-port=\(port)/\(transport.rawValue) 2>&1 && LC_ALL=C firewall-cmd --reload 2>&1"
            }
            let rich = "rule family=\"ipv4\" port port=\"\(port)\" protocol=\"\(transport.rawValue)\" drop"
            return "LC_ALL=C firewall-cmd --permanent --add-rich-rule=\(ShellQuote.single(rich)) 2>&1 && LC_ALL=C firewall-cmd --reload 2>&1"
        case .nftables:
            // nft needs the real family, table and chain; without them the
            // change is disabled rather than guessed.
            guard let target, isValidNFTIdentifier(target.family), isValidNFTIdentifier(target.table), isValidNFTIdentifier(target.chain) else { return nil }
            let match = (source.map { "ip saddr \($0) " } ?? "") + "\(transport.rawValue) dport \(port)"
            return "LC_ALL=C nft add rule \(target.family) \(target.table) \(target.chain) \(match) \(action == .allow ? "accept" : "drop") 2>&1"
        }
    }

    /// Removes one rule read from `parseRules`. ufw takes the rule number,
    /// firewalld the port / rich-rule key, nftables the handle.
    public static func removeRule(_ kind: FirewallKind, rule: FirewallRule) -> String? {
        switch kind {
        case .ufw:
            guard !rule.id.isEmpty, rule.id.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            return "LC_ALL=C ufw --force delete \(rule.id) 2>&1"
        case .firewalld:
            if rule.id.hasPrefix("port:") {
                let token = String(rule.id.dropFirst("port:".count))
                guard isValidPortToken(token) else { return nil }
                return "LC_ALL=C firewall-cmd --permanent --remove-port=\(token) 2>&1 && LC_ALL=C firewall-cmd --reload 2>&1"
            }
            if rule.id.hasPrefix("rich:") {
                let rich = String(rule.id.dropFirst("rich:".count))
                guard !rich.isEmpty, !rich.contains("\n") else { return nil }
                return "LC_ALL=C firewall-cmd --permanent --remove-rich-rule=\(ShellQuote.single(rich)) 2>&1 && LC_ALL=C firewall-cmd --reload 2>&1"
            }
            return nil
        case .nftables:
            guard !rule.id.isEmpty, rule.id.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let target = rule.nftTarget,
                  isValidNFTIdentifier(target.family), isValidNFTIdentifier(target.table), isValidNFTIdentifier(target.chain)
            else { return nil }
            return "LC_ALL=C nft delete rule \(target.family) \(target.table) \(target.chain) handle \(rule.id) 2>&1"
        }
    }

    /// nft identifiers: a letter or digit, then letters, digits, `_ - .`.
    public static func isValidNFTIdentifier(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 64, let first = value.first, first.isASCII, first.isLetter || first.isNumber else { return false }
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.-")
        return value.allSatisfy { allowed.contains($0) }
    }

    private static func isValidPortToken(_ token: String) -> Bool {
        // "22/tcp", "8080-8090/udp"
        let parts = token.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, ["tcp", "udp"].contains(parts[1]) else { return false }
        let allowed = Set("0123456789-")
        return !parts[0].isEmpty && parts[0].allSatisfy { allowed.contains($0) }
    }

    // MARK: - Snapshot and rollback

    public static func isValidToken(_ token: String) -> Bool {
        (8 ... 64).contains(token.count) && token.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    public static func rollbackPath(_ token: String) -> String { "/tmp/tamio-fw-\(token).sh" }

    public static func snapshotPath(_ token: String) -> String { "/tmp/tamio-fw-\(token).snap" }

    /// Saves the current rules to a file next to the rollback script, so the
    /// state before the change can be shown again.
    public static func snapshot(_ kind: FirewallKind, token: String) -> String? {
        guard isValidToken(token) else { return nil }
        return "umask 077; { \(list(kind)); } > \(snapshotPath(token)) 2>&1; echo firewall-snapshot-saved"
    }

    /// `apply` and `undo` as one script: the undo is written to a file and a
    /// detached `setsid` timer runs it after `seconds` unless `confirm`
    /// removed the file first. `setsid` detaches from this SSH channel, so
    /// the rollback still runs if the connection dies.
    public static func armed(_ apply: String, undo: String, token: String, seconds: Int = 60) -> String? {
        guard isValidToken(token), (5 ... 600).contains(seconds) else { return nil }
        guard !undo.contains("\n"), !apply.contains("\n") else { return nil }
        let path = rollbackPath(token)
        return "umask 077; printf '%s\\n' \(ShellQuote.single(undo)) > \(path); "
            + "setsid sh -c 'sleep \(seconds); [ -f \"$0\" ] && sh \"$0\"; rm -f \"$0\"' \(path) </dev/null >/dev/null 2>&1 & "
            + apply
    }

    /// Keeps the change: the timer finds no script to run.
    public static func confirm(_ token: String) -> String? {
        guard isValidToken(token) else { return nil }
        return "rm -f \(rollbackPath(token)) \(snapshotPath(token)) 2>&1"
    }
}
