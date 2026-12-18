//
//  SystemdModels.swift
//  TamioModule
//
//  What a systemd host reports about its service units and their journal,
//  as plain values. Nothing here talks to a server; SystemdParser turns the
//  text systemctl and journalctl print into these, and SystemdCommands
//  builds the commands.
//

import Foundation

/// One line of `systemctl list-units --type=service --all`.
public struct SystemdUnit: Identifiable, Equatable, Sendable, Codable {
    /// e.g. "ssh.service".
    public let name: String
    /// "loaded", "not-found", "masked", "error", …
    public let loadState: String
    /// "active", "inactive", "failed", "activating", …
    public let activeState: String
    /// "running", "exited", "dead", "waiting", "auto-restart", …
    public let subState: String
    public let summary: String

    public var id: String { name }

    public init(name: String, loadState: String, activeState: String, subState: String, summary: String = "") {
        self.name = name
        self.loadState = loadState
        self.activeState = activeState
        self.subState = subState
        self.summary = summary
    }

    public var isRunning: Bool {
        activeState == "active" || activeState == "reloading"
    }

    public var isFailed: Bool {
        activeState == "failed"
    }

    /// Units the host could not find are listed but cannot be acted on.
    public var isLoaded: Bool {
        loadState == "loaded"
    }
}

/// An entry of `journalctl -o json`, reduced to what a log view shows.
public struct JournalEntry: Equatable, Sendable, Codable {
    /// `_SYSTEMD_UNIT` / `UNIT` when the journal names one.
    public let unit: String?
    /// `SYSLOG_IDENTIFIER`, e.g. "sshd".
    public let identifier: String?
    public let pid: Int?
    public let priority: JournalPriority?
    public let timestamp: Date?
    public let message: String

    public init(
        unit: String? = nil,
        identifier: String? = nil,
        pid: Int? = nil,
        priority: JournalPriority? = nil,
        timestamp: Date? = nil,
        message: String
    ) {
        self.unit = unit
        self.identifier = identifier
        self.pid = pid
        self.priority = priority
        self.timestamp = timestamp
        self.message = message
    }
}

/// syslog severities as the journal numbers them (0 most severe).
public enum JournalPriority: Int, CaseIterable, Sendable, Codable {
    case emergency = 0
    case alert = 1
    case critical = 2
    case error = 3
    case warning = 4
    case notice = 5
    case info = 6
    case debug = 7

    public init?(number: String) {
        guard let value = Int(number), let priority = JournalPriority(rawValue: value) else { return nil }
        self = priority
    }

    /// Only the levels a person acts on.
    public var isProblem: Bool {
        rawValue <= JournalPriority.error.rawValue
    }

    /// The `-p` argument journalctl takes for "this level and worse".
    public var name: String {
        switch self {
        case .emergency: "emerg"
        case .alert: "alert"
        case .critical: "crit"
        case .error: "err"
        case .warning: "warning"
        case .notice: "notice"
        case .info: "info"
        case .debug: "debug"
        }
    }
}

/// Whether the host runs systemd, and which version. `unknown` is an
/// unanswered question (not connected, empty output), never "missing".
public enum SystemdAvailability: Equatable, Sendable {
    case available(version: String?)
    case missing
    case unknown

    public var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    public var version: String? {
        if case let .available(version) = self { return version }
        return nil
    }
}
