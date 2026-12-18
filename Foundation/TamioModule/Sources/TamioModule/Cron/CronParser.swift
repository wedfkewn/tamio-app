//
//  CronParser.swift
//  TamioModule
//
//  Pure functions over what the cron and timer commands print.
//

import Foundation

/// What `crontab -l` gave us: the text, "there is no crontab yet", or a
/// failure message. A failure is never turned into an empty crontab (which
/// a later save would then install over the real one).
public enum CrontabRead: Equatable, Sendable {
    case content(String, checksum: String?)
    case none(checksum: String?)
    case failed(String)
}

public enum CronWriteResult: Equatable, Sendable {
    case ok
    /// The server's crontab changed since it was read; nothing was written.
    case changed
    case failed(String)
    case unknown
}

public struct TimerSummary: Equatable, Sendable, Identifiable {
    public let unit: String
    public let activates: String?
    /// Next elapse in the server's time zone; nil when the timer is not
    /// scheduled (`-` in list-timers).
    public let next: Date?
    public let last: Date?

    public var id: String { unit }
}

public enum CronParser {
    // MARK: - crontab -l

    public static func parseCrontabRead(_ output: String) -> CrontabRead {
        let header = firstLine(output)
        if output.hasPrefix("crontab-none") { return .none(checksum: checksum(inHeader: header)) }
        if output.hasPrefix("crontab-content") {
            let body = body(afterHeaderOf: output)
            return .content(body, checksum: checksum(inHeader: header))
        }
        if output.hasPrefix("crontab-error") {
            let rest = output.dropFirst("crontab-error".count)
            let detail = rest.trimmingCharacters(in: .whitespacesAndNewlines)
            return .failed(detail)
        }
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return .failed(trimmed.isEmpty ? "no answer from crontab" : trimmed)
    }

    private static func firstLine(_ text: String) -> String {
        if let newline = text.firstIndex(of: "\n") { return String(text[text.startIndex ..< newline]) }
        return text
    }

    /// Everything after the header line ("crontab-content cksum:1\n<text>").
    private static func body(afterHeaderOf text: String) -> String {
        guard let newline = text.firstIndex(of: "\n") else { return "" }
        return String(text[text.index(after: newline)...])
    }

    /// The checksum travels in the same answer as the text it belongs to.
    private static func checksum(inHeader header: String) -> String? {
        for token in header.split(separator: " ") where token.hasPrefix("cksum:") {
            let value = String(token.dropFirst("cksum:".count))
            return CronCommands.isValidChecksum(value) ? value : nil
        }
        return nil
    }

    // MARK: - crontab <file>

    public static func parseWriteResult(_ output: String) -> CronWriteResult {
        var failure: [String] = []
        var ok = false
        var changed = false
        for raw in output.split(whereSeparator: \.isNewline).map(String.init) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line == "cron-ok" { ok = true; continue }
            if line == "cron-changed" { changed = true; continue }
            if line.hasPrefix("cron-said: ") {
                let said = String(line.dropFirst("cron-said: ".count)).trimmingCharacters(in: .whitespaces)
                if !said.isEmpty { failure.append(said) }
                continue
            }
            if line.hasPrefix("cron-error") {
                let reason = line.dropFirst("cron-error".count).trimmingCharacters(in: CharacterSet(charactersIn: ": "))
                if !reason.isEmpty { failure.append(String(reason)) }
            }
        }
        if changed { return .changed }
        if ok { return .ok }
        if !failure.isEmpty { return .failed(failure.joined(separator: "\n")) }
        return .unknown
    }

    // MARK: - Time zone

    /// "date +%z" → "+0800", "-0530", "+0000".
    public static func parseUTCOffset(_ output: String) -> TimeZone? {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count == 5, let sign = text.first, sign == "+" || sign == "-" else { return nil }
        let digits = text.dropFirst()
        guard digits.count == 4, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              let hours = Int(digits.prefix(2)), let minutes = Int(digits.suffix(2)),
              hours <= 14, minutes < 60
        else { return nil }
        let seconds = (hours * 3600 + minutes * 60) * (sign == "-" ? -1 : 1)
        return TimeZone(secondsFromGMT: seconds)
    }

    // MARK: - systemctl list-timers

    /// Rows of `systemctl list-timers --all --no-legend --no-pager`:
    /// `Thu 2026-12-18 10:00:00 CST  1h 20min left  Thu 2026-12-18 09:00:00 CST  20min ago  logrotate.timer  logrotate.service`
    /// A timer without a next elapse shows `-` in the date columns.
    public static func parseTimers(_ output: String, timeZone: TimeZone) -> [TimerSummary] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"

        var result: [TimerSummary] = []
        for raw in output.split(whereSeparator: \.isNewline).map(String.init) {
            let tokens = raw.split(whereSeparator: \.isWhitespace).map(String.init)
            guard tokens.count >= 2 else { continue }
            let unit = tokens[tokens.count - 2]
            let activates = tokens[tokens.count - 1]
            guard unit.hasSuffix(".timer") else { continue }
            let head = Array(tokens.dropLast(2))
            let dates = dates(in: head, formatter: formatter)
            result.append(TimerSummary(
                unit: unit,
                activates: activates == "-" ? nil : activates,
                next: dates.count > 0 ? dates[0] : nil,
                last: dates.count > 1 ? dates[1] : nil
            ))
        }
        return result
    }

    private static func dates(in tokens: [String], formatter: DateFormatter) -> [Date] {
        var dates: [Date] = []
        var index = 0
        while index + 1 < tokens.count {
            let day = tokens[index]
            let time = tokens[index + 1]
            if isDay(day), isTime(time), let parsed = formatter.date(from: "\(day) \(time)") {
                dates.append(parsed)
                index += 2
                continue
            }
            index += 1
        }
        return dates
    }

    private static func isDay(_ token: String) -> Bool {
        let parts = token.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2 else { return false }
        return parts.allSatisfy { $0.allSatisfy { $0.isASCII && $0.isNumber } }
    }

    private static func isTime(_ token: String) -> Bool {
        let parts = token.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ $0.count == 2 }), parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return false }
        guard let hour = Int(parts[0]), let minute = Int(parts[1]), let second = Int(parts[2]) else { return false }
        return hour < 24 && minute < 60 && second < 60
    }
}
