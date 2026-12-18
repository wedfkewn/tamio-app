//
//  SystemdParser.swift
//  TamioModule
//
//  Reads what `systemctl` and `journalctl` print. Pure functions on strings,
//  so every shape below can be tested without a server.
//

import Foundation

public enum SystemdParser {
    /// `systemctl list-units --type=service --all --no-legend --no-pager --plain`
    ///
    /// Columns: UNIT LOAD ACTIVE SUB DESCRIPTION (the description is the rest
    /// of the line and may be empty). Footers and warnings are skipped.
    public static func parseUnits(_ output: String) -> [SystemdUnit] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            var tokens = line.split(whereSeparator: \.isWhitespace).map(String.init)
            // Older systemctl prints a bullet (● / ×) before a failed unit even
            // with --plain; it is not part of the name.
            if tokens.count >= 5, !looksLikeUnitName(tokens[0]) { tokens.removeFirst() }
            guard tokens.count >= 4, looksLikeUnitName(tokens[0]) else { return nil }
            return SystemdUnit(
                name: tokens[0],
                loadState: tokens[1],
                activeState: tokens[2],
                subState: tokens[3],
                summary: tokens.dropFirst(4).joined(separator: " ")
            )
        }
    }

    /// `systemctl list-unit-files --type=service --no-legend --no-pager --plain`
    /// → unit name → "enabled" / "disabled" / "static" / …
    public static func parseUnitFileStates(_ output: String) -> [String: String] {
        var states: [String: String] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.count >= 2 else { continue }
            let name = String(fields[0])
            guard looksLikeUnitName(name) else { continue }
            states[name] = String(fields[1])
        }
        return states
    }

    /// A unit name is `name.type` (a template may add `@instance`); anything
    /// else on the line is a legend, a warning or a truncated row.
    public static func looksLikeUnitName(_ value: String) -> Bool {
        guard let dot = value.lastIndex(of: "."), dot != value.startIndex else { return false }
        let name = value[..<dot]
        let type = value[value.index(after: dot)...]
        guard !type.isEmpty, type.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == "-" || $0 == "_") }) else { return false }
        return name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "@._:-".contains($0)) }
    }

    // MARK: - journalctl -o json

    /// One JSON object per line. A message that is not valid UTF-8 arrives as
    /// an array of bytes; it is shown with U+FFFD for the bad bytes rather
    /// than dropped.
    public static func parseJournalJSON(_ output: String) -> [JournalEntry] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return nil }
            let message = plainText(object["MESSAGE"]) ?? ""
            let identifier = (object["SYSLOG_IDENTIFIER"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let unit = (object["_SYSTEMD_UNIT"] as? String) ?? (object["UNIT"] as? String)
            return JournalEntry(
                unit: unit,
                identifier: identifier,
                pid: (object["_PID"] as? String).flatMap(Int.init) ?? (object["_PID"] as? Int),
                priority: (object["PRIORITY"] as? String).flatMap(JournalPriority.init(number:)),
                timestamp: (object["__REALTIME_TIMESTAMP"] as? String).flatMap(TimeInterval.init).map { Date(timeIntervalSince1970: $0 / 1_000_000) },
                message: message
            )
        }
    }

    /// A journal field is a string, or an array of bytes when it is not
    /// text. Arrays are decoded as UTF-8, replacing what does not decode.
    private static func plainText(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        if let bytes = value as? [Any] {
            let scalars = bytes.compactMap { ($0 as? NSNumber)?.uint8Value }
            guard scalars.count == bytes.count, !scalars.isEmpty else { return nil }
            return String(decoding: scalars, as: UTF8.self)
        }
        return nil
    }

    /// `systemctl --version` output: "systemd 255 (255.4-1ubuntu8)"; the
    /// detect command prints `systemd-missing` on a host without systemd
    /// (a container, macOS, WSL without systemd). Empty or unrecognised
    /// output is `unknown`, never `missing`.
    public static func parseAvailability(_ output: String) -> SystemdAvailability {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .unknown }
        if trimmed.contains("systemd-missing") { return .missing }
        let first = trimmed.split(whereSeparator: \.isNewline).first.map(String.init) ?? trimmed
        let tokens = first.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let head = tokens.first, head.lowercased().hasPrefix("systemd") else { return .unknown }
        let rest = tokens.dropFirst().filter { !$0.hasPrefix("(") }
        return .available(version: rest.first)
    }
}
