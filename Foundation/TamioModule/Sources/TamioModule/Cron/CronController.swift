//
//  CronController.swift
//  TamioModule
//
//  Reads and writes the user's crontab and lists / drives systemd timers
//  over an already connected, authenticated NSRemoteShell. Synchronous, like
//  SystemdController and ContainerController.
//
//  A crontab is only ever written from a document that was read first and
//  carries the checksum of what was read: if the server's crontab changed in
//  between, `write` answers `.changed` and nothing is installed.
//

import Foundation
import NSRemoteShell

public struct CrontabSnapshot: Equatable, Sendable {
    public let document: CrontabDocument
    /// Checksum of the server's crontab this document was parsed from.
    public let checksum: String?
}

public final class CronController {
    public let shell: NSRemoteShell
    public let actionTimeout: TimeInterval

    public init(shell: NSRemoteShell, actionTimeout: TimeInterval = 30) {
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

    // MARK: - crontab

    /// nil when the crontab could not be read (no shell, or crontab refused):
    /// the view must not offer to edit what it could not read.
    public func crontab() -> CrontabSnapshot? {
        guard reachable else { return nil }
        switch CronParser.parseCrontabRead(run(CronCommands.readCrontab, timeout: 15)) {
        case let .content(text):
            let rawChecksum = run(CronCommands.crontabChecksum, timeout: 15).trimmingCharacters(in: .whitespacesAndNewlines)
            return CrontabSnapshot(document: CrontabDocument(text: text), checksum: CronCommands.isValidChecksum(rawChecksum) ? rawChecksum : nil)
        case .none:
            let rawChecksum = run(CronCommands.crontabChecksum, timeout: 15).trimmingCharacters(in: .whitespacesAndNewlines)
            return CrontabSnapshot(document: CrontabDocument(), checksum: CronCommands.isValidChecksum(rawChecksum) ? rawChecksum : nil)
        case .failed:
            return nil
        }
    }

    /// Installs `document` as the whole crontab. Pass the `checksum` of the
    /// snapshot the edit started from so a concurrent change is not lost.
    public func write(_ document: CrontabDocument, expecting checksum: String?) -> CronWriteResult {
        guard reachable else { return .unknown }
        let output = run(CronCommands.write(document.text, expecting: checksum), timeout: actionTimeout)
        return CronParser.parseWriteResult(output)
    }

    // MARK: - Time zone

    /// The server's UTC offset as a TimeZone, so next-run times are shown in
    /// the server's clock rather than the phone's.
    public func serverTimeZone() -> TimeZone? {
        guard reachable else { return nil }
        return CronParser.parseUTCOffset(run(CronCommands.utcOffset, timeout: 10))
    }

    // MARK: - systemd timers

    /// nil when the shell is gone or the output holds no timer rows and is
    /// not a plain empty answer (e.g. an error message).
    public func timers(timeZone: TimeZone) -> [TimerSummary]? {
        guard reachable else { return nil }
        let output = run(CronCommands.listTimers, timeout: 20)
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return [] }
        let parsed = CronParser.parseTimers(output, timeZone: timeZone)
        return parsed.isEmpty ? nil : parsed
    }

    @discardableResult
    public func startTimer(_ unit: String) -> String? {
        perform(SystemdCommands.start(unit))
    }

    @discardableResult
    public func stopTimer(_ unit: String) -> String? {
        perform(SystemdCommands.stop(unit))
    }

    @discardableResult
    public func enableTimer(_ unit: String) -> String? {
        perform(SystemdCommands.enable(unit))
    }

    @discardableResult
    public func disableTimer(_ unit: String) -> String? {
        perform(SystemdCommands.disable(unit))
    }

    private func perform(_ command: String?) -> String? {
        guard reachable, let command else { return nil }
        return run(command, timeout: actionTimeout)
    }
}
