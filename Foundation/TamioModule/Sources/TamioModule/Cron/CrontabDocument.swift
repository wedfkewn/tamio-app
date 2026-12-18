//
//  CrontabDocument.swift
//  TamioModule
//
//  A user crontab as a list of lines that round-trips unchanged. Comments,
//  environment assignments (SHELL=, MAILTO=) and blank lines are kept
//  verbatim; schedule lines are recognised and can be added, replaced,
//  enabled, disabled or removed, while every line the user did not touch is
//  written back exactly as it was read — a save can never drop or rewrite an
//  unrelated entry.
//

import Foundation

public struct CrontabEntry: Equatable, Sendable {
    /// Index into `CrontabDocument.lines`.
    public let index: Int
    public let expression: CronExpression
    public let command: String
    public let enabled: Bool
    /// The schedule as the user wrote it (e.g. "*/5"), not re-rendered.
    public let scheduleText: String
}

public struct CrontabDocument: Equatable, Sendable {
    public struct Line: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            case entry(CronExpression, command: String, enabled: Bool, scheduleText: String)
            /// A comment, an environment line, a blank line or anything else.
            case passive
        }
        /// Exactly the text written back to the server.
        public let text: String
        public let kind: Kind
    }

    /// Prefix for an entry the user disabled from Tamio (cron has no other
    /// way to switch a line off).
    public static let disabledPrefix = "# tamio-disabled: "

    public let lines: [Line]

    public init(lines: [Line] = []) {
        self.lines = lines
    }

    // MARK: - Reading

    public init(text: String) {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        var parsed: [Line] = []
        for raw in normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            parsed.append(Self.parseLine(raw))
        }
        // A trailing newline produces one empty element; it is not a line.
        if let last = parsed.last, last.text.isEmpty, last.kind == .passive, normalized.hasSuffix("\n") {
            parsed.removeLast()
        }
        lines = parsed
    }

    private static func parseLine(_ raw: String) -> Line {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return Line(text: raw, kind: .passive) }
        if trimmed.hasPrefix("#") {
            if trimmed.hasPrefix(disabledPrefix) {
                let rest = String(trimmed.dropFirst(disabledPrefix.count))
                if let parsed = parseSchedule(rest) {
                    return Line(text: raw, kind: .entry(parsed.expression, command: parsed.command, enabled: false, scheduleText: parsed.scheduleText))
                }
            }
            return Line(text: raw, kind: .passive)
        }
        if let parsed = parseSchedule(trimmed) {
            return Line(text: raw, kind: .entry(parsed.expression, command: parsed.command, enabled: true, scheduleText: parsed.scheduleText))
        }
        return Line(text: raw, kind: .passive)
    }

    /// Splits "<schedule> <command>" where schedule is a macro or five fields.
    private static func parseSchedule(_ text: String) -> (expression: CronExpression, command: String, scheduleText: String)? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("@") {
            let pieces = trimmed.split(maxSplits: 1, whereSeparator: \.isWhitespace).map(String.init)
            guard pieces.count == 2 else { return nil }
            let command = pieces[1].trimmingCharacters(in: .whitespaces)
            guard !command.isEmpty, let expression = CronExpression(pieces[0]) else { return nil }
            return (expression, command, pieces[0])
        }
        var fields: [String] = []
        var rest = Substring(trimmed)
        for _ in 0 ..< 5 {
            guard let space = rest.firstIndex(where: \.isWhitespace) else { return nil }
            let field = rest[rest.startIndex ..< space]
            guard !field.isEmpty else { return nil }
            fields.append(String(field))
            rest = rest[space...].drop(while: \.isWhitespace)
        }
        let command = String(rest).trimmingCharacters(in: .whitespaces)
        guard !command.isEmpty else { return nil }
        let scheduleText = fields.joined(separator: " ")
        guard let expression = CronExpression(scheduleText) else { return nil }
        return (expression, command, scheduleText)
    }

    // MARK: - Listing

    public var entries: [CrontabEntry] {
        var result: [CrontabEntry] = []
        for (index, line) in lines.enumerated() {
            if case let .entry(expression, command, enabled, scheduleText) = line.kind {
                result.append(CrontabEntry(index: index, expression: expression, command: command, enabled: enabled, scheduleText: scheduleText))
            }
        }
        return result
    }

    public var isEmpty: Bool { lines.allSatisfy { $0.text.trimmingCharacters(in: .whitespaces).isEmpty } }

    // MARK: - Writing

    public var text: String {
        lines.map(\.text).joined(separator: "\n") + (lines.isEmpty ? "" : "\n")
    }

    // MARK: - Editing

    /// nil when the schedule does not parse, the command is empty or holds a
    /// newline (which would become a second crontab line).
    public func adding(schedule: String, command: String) -> CrontabDocument? {
        guard let expression = CronExpression(schedule) else { return nil }
        let cmd = command.trimmingCharacters(in: .whitespaces)
        guard !cmd.isEmpty, !cmd.contains("\n"), !cmd.contains("\r") else { return nil }
        let scheduleText = schedule.trimmingCharacters(in: .whitespacesAndNewlines)
        let line = Line(text: "\(scheduleText) \(cmd)", kind: .entry(expression, command: cmd, enabled: true, scheduleText: scheduleText))
        return CrontabDocument(lines: lines + [line])
    }

    public func replacing(at index: Int, schedule: String, command: String) -> CrontabDocument? {
        guard lines.indices.contains(index), case .entry = lines[index].kind else { return nil }
        let cmd = command.trimmingCharacters(in: .whitespaces)
        guard !cmd.isEmpty, !cmd.contains("\n"), !cmd.contains("\r") else { return nil }
        let scheduleText = schedule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let expression = CronExpression(scheduleText) else { return nil }
        var copy = lines
        copy[index] = Line(text: "\(scheduleText) \(cmd)", kind: .entry(expression, command: cmd, enabled: true, scheduleText: scheduleText))
        return CrontabDocument(lines: copy)
    }

    public func settingEnabled(_ enabled: Bool, at index: Int) -> CrontabDocument? {
        guard lines.indices.contains(index),
              case let .entry(expression, command, current, scheduleText) = lines[index].kind,
              current != enabled
        else { return nil }
        let text = enabled ? "\(scheduleText) \(command)" : "\(Self.disabledPrefix)\(scheduleText) \(command)"
        var copy = lines
        copy[index] = Line(text: text, kind: .entry(expression, command: command, enabled: enabled, scheduleText: scheduleText))
        return CrontabDocument(lines: copy)
    }

    public func removing(at index: Int) -> CrontabDocument? {
        guard lines.indices.contains(index), case .entry = lines[index].kind else { return nil }
        var copy = lines
        copy.remove(at: index)
        return CrontabDocument(lines: copy)
    }

    // MARK: - Next run

    /// The next time any enabled entry fires, in the server's time zone.
    public func nextRun(after date: Date, timeZone: TimeZone) -> (entry: CrontabEntry, date: Date)? {
        var best: (CrontabEntry, Date)?
        for entry in entries where entry.enabled {
            guard let next = entry.expression.nextDate(after: date, timeZone: timeZone) else { continue }
            if let current = best, current.1 <= next { continue }
            best = (entry, next)
        }
        return best
    }
}
