//
//  ProcessCommands.swift
//  TamioModule
//
//  Commands for the process list: a signal that re-checks the process's
//  start time first (PIDs are reused — a stale row must not kill whatever
//  inherited the number), and renice inside the range the kernel accepts.
//

import Foundation

public enum ProcessSignal: String, CaseIterable, Sendable {
    case term = "TERM"
    case kill = "KILL"
    case int = "INT"
    case hup = "HUP"
    case quit = "QUIT"
    case stop = "STOP"
    case cont = "CONT"
    case usr1 = "USR1"
    case usr2 = "USR2"

    public var displayName: String { "SIG" + rawValue }

    /// Signals a process cannot catch or ignore: worth a second thought.
    public var cannotBeCaught: Bool { self == .kill || self == .stop }
}

/// What came back from `ProcessCommands.kill`.
public enum ProcessCommandOutcome: Equatable, Sendable {
    /// The signal was delivered.
    case killed
    /// The PID no longer exists.
    case gone
    /// The PID now belongs to a process that started at another time; nothing was signalled.
    case changed
    case failed(String)
}

public enum ProcessCommands {
    /// The kernel accepts nice values from -20 (most favourable) to 19.
    public static let niceRange = -20 ... 19

    private static let okMarker = "TAMIO:SIGNALLED"
    private static let goneMarker = "TAMIO:GONE"
    private static let changedMarker = "TAMIO:CHANGED"
    private static let failedMarker = "TAMIO:SIGNAL_FAILED"

    /// Signals a process only if it is still the one the row described.
    ///
    /// `expectingStart` is the row's `startTag` (`lstart` with runs of
    /// spaces collapsed). The command reads `lstart` again for that PID right
    /// before signalling; when it differs the process is gone and the PID was
    /// reused, so nothing is sent. PIDs 0 and 1 are refused outright.
    /// Returns nil for a PID that cannot be signalled or an unknown start tag
    /// that would make a shell word.
    public static func kill(pid: Int, signal: ProcessSignal, expectingStart: String?) -> String? {
        guard pid > 1 else { return nil }
        var lines: [String] = [
            "pid=\(pid)",
            "have=$(LC_ALL=C ps -o lstart= -p \"$pid\" 2>/dev/null | tr -s '[:space:]' ' ' | sed 's/^ //; s/ $//')",
            "if [ -z \"$have\" ]; then echo \(goneMarker)",
        ]
        if let want = normalizeStart(expectingStart), isValidStartTag(want) {
            lines.append("elif [ \"$have\" != \(ShellQuote.single(want)) ]; then echo \(changedMarker)")
        }
        lines.append("elif kill -\(signal.rawValue) \"$pid\" 2>&1; then echo \(okMarker)")
        lines.append("else echo \(failedMarker)")
        lines.append("fi")
        return lines.joined(separator: "\n")
    }

    public static func parseKillOutcome(_ output: String) -> ProcessCommandOutcome {
        if output.contains(okMarker) { return .killed }
        if output.contains(goneMarker) { return .gone }
        if output.contains(changedMarker) { return .changed }
        let lines = output
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.contains(failedMarker) }
        return .failed(lines.joined(separator: " "))
    }

    /// `renice -n <nice> -p <pid>`; nil outside -20...19 or for PID 0.
    public static func renice(pid: Int, nice: Int) -> String? {
        guard pid > 1, niceRange.contains(nice) else { return nil }
        // -- is not portable for renice on every BSD; the numeric pid cannot
        // be read as an option.
        return "renice -n \(nice) -p \(pid) 2>&1"
    }

    /// "Mon Dec  1 10:00:00 2026" → "Mon Dec 1 10:00:00 2026".
    public static func normalizeStart(_ tag: String?) -> String? {
        guard let tag else { return nil }
        let parts = tag.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: " ")
    }

    /// A start tag is `ps`'s lstart text: letters, digits, spaces, colons,
    /// date punctuation. Anything that could change the shell word is not.
    static func isValidStartTag(_ tag: String) -> Bool {
        guard !tag.isEmpty, tag.count <= 64 else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 :.,+-/")
        return tag.unicodeScalars.allSatisfy { allowed.contains($0) }
    }
}
