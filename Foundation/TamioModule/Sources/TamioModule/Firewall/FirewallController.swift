//
//  FirewallController.swift
//  TamioModule
//
//  Talks to ufw / firewalld / nft over an already connected NSRemoteShell.
//  Synchronous, like the other ops controllers.
//
//  Reading rules has three answers: the rules, `noPermission` (the CLI is
//  there but this user may not drive it), or a failure message — a refused
//  read is never shown as "no rules".
//

import Foundation
import NSRemoteShell

public enum FirewallRulesRead: Equatable, Sendable {
    case rules([FirewallRule])
    case noPermission
    case failed(String)
}

public final class FirewallController {
    public let shell: NSRemoteShell
    public let actionTimeout: TimeInterval

    public init(shell: NSRemoteShell, actionTimeout: TimeInterval = 60) {
        self.shell = shell
        self.actionTimeout = actionTimeout
    }

    @discardableResult
    public func run(_ command: String, timeout: TimeInterval = 15) -> String {
        guard shell.isConnected, shell.isAuthenticated else { return "" }
        var output = ""
        shell.beginExecute(
            withCommand: command,
            withTimeout: NSNumber(value: timeout),
            withOnCreate: {},
            withOutput: { output.append($0) },
            withContinuationHandler: nil
        )
        return output
    }

    private var reachable: Bool {
        shell.isConnected && shell.isAuthenticated
    }

    public func availability() -> FirewallAvailability {
        guard reachable else { return .unknown }
        return FirewallParser.parseAvailability(run(FirewallCommands.detect, timeout: 15))
    }

    public func rules(_ kind: FirewallKind) -> FirewallRulesRead {
        guard reachable else { return .failed("not connected") }
        let output = run(FirewallCommands.list(kind), timeout: 20)
        if FirewallParser.permissionDenied(in: output) { return .noPermission }
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .failed("no answer") }
        let parsed = FirewallParser.parseRules(kind, output)
        if parsed.isEmpty {
            // ufw says "Status: inactive" in plain words; that is an empty
            // table, not a failure. Anything else that parsed to nothing is.
            let lower = trimmed.lowercased()
            if lower.contains("status: inactive") || lower.contains("no rules") || lower.hasSuffix("policy accept;") || lower.contains("chain input") {
                return .rules([])
            }
            return .failed(trimmed.split(whereSeparator: \.isNewline).first.map(String.init) ?? trimmed)
        }
        return .rules(parsed)
    }

    /// The server port of this SSH session ($SSH_CONNECTION), nil when the
    /// shell cannot tell.
    public func sshPort() -> Int? {
        guard reachable else { return nil }
        return FirewallParser.sshPort(fromSSHConnection: run(FirewallCommands.sshConnection, timeout: 10))
    }

    /// Runs one armed change (snapshot → apply → undo after `seconds`).
    public func apply(apply applyCommand: String, undo: String, token: String, seconds: Int = 60) -> String? {
        guard reachable, let command = FirewallCommands.armed(applyCommand, undo: undo, token: token, seconds: seconds) else { return nil }
        return run(command, timeout: actionTimeout)
    }

    @discardableResult
    public func confirm(token: String) -> String? {
        guard reachable, let command = FirewallCommands.confirm(token) else { return nil }
        return run(command, timeout: 15)
    }

    @discardableResult
    public func snapshot(_ kind: FirewallKind, token: String) -> String? {
        guard reachable, let command = FirewallCommands.snapshot(kind, token: token) else { return nil }
        return run(command, timeout: 15)
    }
}
