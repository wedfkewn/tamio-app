//
//  SystemdController.swift
//  TamioModule
//
//  Reads and changes systemd services over an already connected and
//  authenticated NSRemoteShell (the monitor session's warm shell). Like
//  TmuxController it is synchronous: drive it from a background queue.
//
//  systemd is never required. `availability()` answers `.unknown` when the
//  shell is not there or the host did not answer, so a UI can say "unknown"
//  instead of claiming the host has no systemd.
//

import Foundation
import NSRemoteShell

public final class SystemdController {
    public let shell: NSRemoteShell
    /// How long a state change (start, stop, restart) may take.
    public let actionTimeout: TimeInterval

    public init(shell: NSRemoteShell, actionTimeout: TimeInterval = 30) {
        self.shell = shell
        self.actionTimeout = actionTimeout
    }

    /// Runs one command on the remote host and returns everything it wrote.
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

    // MARK: - Detection

    public func availability() -> SystemdAvailability {
        guard reachable else { return .unknown }
        return SystemdParser.parseAvailability(run(SystemdCommands.detect, timeout: 10))
    }

    // MARK: - Reading

    public func units() -> [SystemdUnit] {
        guard reachable else { return [] }
        return SystemdParser.parseUnits(run(SystemdCommands.listUnits, timeout: 15))
    }

    public func unitFileStates() -> [String: String] {
        guard reachable else { return [:] }
        return SystemdParser.parseUnitFileStates(run(SystemdCommands.listUnitFiles, timeout: 15))
    }

    /// `nil` when the unit name is not a unit name or the shell is gone.
    public func isEnabled(_ name: String) -> String? {
        guard reachable, let command = SystemdCommands.isEnabled(name) else { return nil }
        return run(command, timeout: 10).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func status(_ name: String) -> String? {
        guard reachable, let command = SystemdCommands.status(name) else { return nil }
        return run(command, timeout: 15)
    }

    /// nil when the shell is not there or the unit name is not a unit name
    /// (unknown); an empty array means the journal answered with nothing.
    public func journal(
        unit name: String,
        lines: Int = 200,
        minimumPriority: JournalPriority? = nil,
        since: String? = nil,
        grep: String? = nil
    ) -> [JournalEntry]? {
        guard reachable,
              let command = SystemdCommands.journal(
                  unit: name,
                  lines: lines,
                  minimumPriority: minimumPriority,
                  since: since,
                  grep: grep
              )
        else { return nil }
        return SystemdParser.parseJournalJSON(run(command, timeout: 30))
    }

    // MARK: - Changing (the caller confirms before calling these)

    /// The command output, or nil when the name is not a unit name or the
    /// shell is gone.
    @discardableResult
    public func start(_ name: String) -> String? {
        perform(SystemdCommands.start(name), timeout: actionTimeout)
    }

    @discardableResult
    public func stop(_ name: String) -> String? {
        perform(SystemdCommands.stop(name), timeout: actionTimeout)
    }

    @discardableResult
    public func restart(_ name: String) -> String? {
        perform(SystemdCommands.restart(name), timeout: actionTimeout)
    }

    @discardableResult
    public func reload(_ name: String) -> String? {
        perform(SystemdCommands.reload(name), timeout: actionTimeout)
    }

    @discardableResult
    public func enable(_ name: String) -> String? {
        perform(SystemdCommands.enable(name), timeout: actionTimeout)
    }

    @discardableResult
    public func disable(_ name: String) -> String? {
        perform(SystemdCommands.disable(name), timeout: actionTimeout)
    }

    private func perform(_ command: String?, timeout: TimeInterval) -> String? {
        guard reachable, let command else { return nil }
        return run(command, timeout: timeout)
    }
}
