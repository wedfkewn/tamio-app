//
//  TmuxParser.swift
//  TamioModule
//
//  Parses the tab-separated output of the `tmux list-*` format strings in
//  TmuxCommands. Lines that are not data (tmux errors, "no server running",
//  shell noise) are skipped rather than shown as sessions.
//

import Foundation

public enum TmuxParser {
    static let separator: Character = "\t"

    /// Reads `tmux -V` output (or the `tmux-missing` sentinel the detect
    /// command prints when tmux is not on the host). `nil` means the output
    /// does not answer the question — an empty answer from a shell that is
    /// not connected, or something unrecognised — and must be shown as
    /// unknown, never as "Not installed".
    public static func parseAvailability(_ output: String) -> TmuxAvailability? {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains("tmux-missing") { return .missing }
        let lower = trimmed.lowercased()
        if lower.contains("command not found") || lower.contains("no such file") { return .missing }
        if lower.hasPrefix("tmux ") {
            let version = trimmed.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
            return TmuxAvailability(isInstalled: true, version: version.isEmpty ? nil : version)
        }
        // `tmux -V` is the only thing the detect command prints; anything else
        // with a sane version-looking last word is treated as installed.
        let tokens = trimmed.split(whereSeparator: \.isWhitespace)
        if let last = tokens.last, last.first?.isNumber == true {
            return TmuxAvailability(isInstalled: true, version: String(last))
        }
        return nil
    }

    public static func parseSessions(_ output: String) -> [TmuxSession] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 5,
                  let windows = Int(fields[1]), let attached = Int(fields[2])
            else { return nil }
            let name = fields[0]
            guard !name.isEmpty else { return nil }
            let created = TimeInterval(fields[3]).map { Date(timeIntervalSince1970: $0) }
            let activity = TimeInterval(fields[4]).map { Date(timeIntervalSince1970: $0) }
            return TmuxSession(
                name: name,
                windowCount: windows,
                attachedCount: attached,
                created: created,
                lastActivity: activity
            )
        }
    }

    public static func parseWindows(_ output: String) -> [TmuxWindow] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 5,
                  let index = Int(fields[1]), let panes = Int(fields[4])
            else { return nil }
            let session = fields[0]
            guard !session.isEmpty else { return nil }
            return TmuxWindow(
                sessionName: session,
                index: index,
                name: fields[2],
                isActive: fields[3] == "1",
                paneCount: panes
            )
        }
    }

    public static func parsePanes(_ output: String) -> [TmuxPane] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 11,
                  let windowIndex = Int(fields[1]),
                  let index = Int(fields[2]),
                  let width = Int(fields[8]),
                  let height = Int(fields[9]),
                  let pid = Int(fields[10])
            else { return nil }
            let session = fields[0]
            guard !session.isEmpty, !fields[3].isEmpty else { return nil }
            return TmuxPane(
                sessionName: session,
                windowIndex: windowIndex,
                index: index,
                paneID: fields[3],
                title: fields[4],
                currentCommand: fields[5],
                currentPath: fields[6],
                isActive: fields[7] == "1",
                width: width,
                height: height,
                pid: pid
            )
        }
    }

    /// `tmux has-session` wrapper output: "yes" or "no".
    public static func parseYesNo(_ output: String) -> Bool {
        output.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "yes"
    }
}
