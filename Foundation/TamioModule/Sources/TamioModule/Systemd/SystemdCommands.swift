//
//  SystemdCommands.swift
//  TamioModule
//
//  The commands the services view runs over the existing SSH channel. Unit
//  names come from the host's own list; every value is still validated
//  against the unit-name alphabet and quoted, so a name can never become a
//  shell word or an option.
//

import Foundation

public enum SystemdCommands {
    /// Prints the systemd version when this host boots with systemd,
    /// `systemd-missing` otherwise. On a container or macOS `systemctl` may
    /// exist and still talk to nothing, so the running-systemd directory is
    /// checked too.
    public static let detect =
        "if [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; then systemctl --version 2>&1 | head -n 1; else echo systemd-missing; fi"

    /// Characters a unit name may contain. Templates (`a@b.service`),
    /// escaped paths (`dev-disk-by\\x2duuid-….device`) and slices are covered.
    public static func isValidUnitName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 256, !name.hasPrefix("-"), !name.hasPrefix(".") else { return false }
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
        let allowedName = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789@._:\\-")
        return name.unicodeScalars.allSatisfy { allowedName.contains($0) }
    }

    /// A validated, quoted unit argument. nil when the name is not a unit name.
    private static func unit(_ name: String) -> String? {
        guard isValidUnitName(name) else { return nil }
        return ShellQuote.single(name)
    }

    public static let listUnits =
        "systemctl list-units --type=service --all --no-legend --no-pager --plain 2>&1"

    public static let listUnitFiles =
        "systemctl list-unit-files --type=service --no-legend --no-pager --plain 2>&1"

    public static func isEnabled(_ name: String) -> String? {
        guard let unit = unit(name) else { return nil }
        return "systemctl is-enabled \(unit) 2>&1"
    }

    public static func start(_ name: String) -> String? {
        guard let unit = unit(name) else { return nil }
        return "systemctl start \(unit) 2>&1"
    }

    public static func stop(_ name: String) -> String? {
        guard let unit = unit(name) else { return nil }
        return "systemctl stop \(unit) 2>&1"
    }

    public static func restart(_ name: String) -> String? {
        guard let unit = unit(name) else { return nil }
        return "systemctl restart \(unit) 2>&1"
    }

    /// Reloads the unit's configuration without stopping it (`systemctl
    /// reload`), which only a unit that supports reload accepts.
    public static func reload(_ name: String) -> String? {
        guard let unit = unit(name) else { return nil }
        return "systemctl reload \(unit) 2>&1"
    }

    public static func enable(_ name: String) -> String? {
        guard let unit = unit(name) else { return nil }
        return "systemctl enable \(unit) 2>&1"
    }

    public static func disable(_ name: String) -> String? {
        guard let unit = unit(name) else { return nil }
        return "systemctl disable \(unit) 2>&1"
    }

    /// A short status text: state, main PID, memory, recent lines.
    public static func status(_ name: String) -> String? {
        guard let unit = unit(name) else { return nil }
        return "systemctl status --no-pager --lines=0 \(unit) 2>&1"
    }

    /// The journal of one unit as JSON lines (one object per line).
    /// - Parameters:
    ///   - lines: the newest N entries, 1...5000.
    ///   - minimumPriority: only this severity and worse.
    ///   - since: a journalctl time expression such as "1 hour ago".
    ///   - grep: a plain substring; matched by journalctl, not by a shell.
    public static func journal(
        unit name: String,
        lines: Int = 200,
        minimumPriority: JournalPriority? = nil,
        since: String? = nil,
        grep: String? = nil
    ) -> String? {
        guard let unit = unit(name) else { return nil }
        let count = min(max(1, lines), 5000)
        var parts = ["journalctl", "-u", unit, "-n", String(count), "--no-pager", "-o", "json"]
        if let minimumPriority { parts += ["-p", minimumPriority.name] }
        if let since, !since.isEmpty { parts += ["--since", ShellQuote.single(since)] }
        if let grep, !grep.isEmpty { parts += ["--grep", ShellQuote.single(grep)] }
        return parts.joined(separator: " ") + " 2>&1"
    }
}
