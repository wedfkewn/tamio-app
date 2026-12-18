//
//  ServerProcess.swift
//  TamioModule
//
//  A server's processes from `ps`, as values: parsed rows, a tree built from
//  parent PIDs, search that keeps a match's ancestors, and a readable uptime.
//  Pure functions on the text `ps` prints, so the shapes can be tested
//  without a server.
//
//  Every row carries the process's start time (`lstart`) as a start tag.
//  PIDs are reused, so the kill command checks the tag again right before it
//  signals: a PID that now belongs to another process is left alone.
//

import Foundation

public struct ServerProcess: Identifiable, Equatable, Sendable {
    public let pid: Int
    public let ppid: Int
    public let user: String
    public let cpuPercent: Double
    public let memoryPercent: Double
    /// Resident set size in KiB, as `ps` reports it.
    public let residentKB: Int
    /// Seconds since the process started (`etimes`, or parsed `etime`).
    public let elapsedSeconds: Int
    /// The one-letter state from `ps` (R, S, D, Z, T, I …), with modifiers.
    public let state: String
    /// `lstart` with runs of spaces collapsed: "Mon Dec 1 10:00:00 2026".
    public let startTag: String
    public let command: String

    public var id: Int { pid }

    public init(
        pid: Int,
        ppid: Int,
        user: String,
        cpuPercent: Double,
        memoryPercent: Double,
        residentKB: Int,
        elapsedSeconds: Int,
        state: String,
        startTag: String,
        command: String
    ) {
        self.pid = pid
        self.ppid = ppid
        self.user = user
        self.cpuPercent = cpuPercent
        self.memoryPercent = memoryPercent
        self.residentKB = residentKB
        self.elapsedSeconds = elapsedSeconds
        self.state = state
        self.startTag = startTag
        self.command = command
    }

    public var isZombie: Bool { state.hasPrefix("Z") }
    public var isStopped: Bool { state.hasPrefix("T") }
}

public enum ProcessListParser {
    /// Linux first (`etimes` in seconds, `args`); BSD/macOS `ps` does not know
    /// `etimes`, so the fallback asks for `etime` and `command` instead.
    /// `LC_ALL=C` keeps the decimal point and `lstart` in the C locale, so a
    /// server whose users read "1,5" or a translated weekday still parses.
    public static let listCommand =
        "LC_ALL=C ps -eo pid=,ppid=,user=,pcpu=,pmem=,rss=,etimes=,stat=,lstart=,args= 2>/dev/null || LC_ALL=C ps -axo pid=,ppid=,user=,%cpu=,%mem=,rss=,etime=,stat=,lstart=,command="

    private static let headFields = 8 // pid ppid user %cpu %mem rss etimes stat
    private static let startFields = 5 // lstart: "Mon Dec 1 10:00:00 2026"

    public static func parse(_ output: String) -> [ServerProcess] {
        output.split(whereSeparator: \.isNewline).compactMap(parseLine)
    }

    static func parseLine(_ line: Substring) -> ServerProcess? {
        let tokens = line.split(whereSeparator: \.isWhitespace).map(String.init)
        guard tokens.count > headFields + startFields else { return nil }
        guard let pid = Int(tokens[0]), let ppid = Int(tokens[1]), pid > 0,
              let cpu = Double(tokens[3]), let memory = Double(tokens[4]),
              let rss = Int(tokens[5]), let elapsed = parseElapsed(tokens[6])
        else { return nil }
        let startTag = tokens[headFields ..< headFields + startFields].joined(separator: " ")
        let command = tokens[(headFields + startFields)...].joined(separator: " ")
        return ServerProcess(
            pid: pid,
            ppid: ppid,
            user: tokens[2],
            cpuPercent: cpu,
            memoryPercent: memory,
            residentKB: rss,
            elapsedSeconds: elapsed,
            state: tokens[7],
            startTag: startTag,
            command: command
        )
    }

    /// `etimes` is plain seconds; `etime` is `[[dd-]hh:]mm:ss`.
    public static func parseElapsed(_ text: String) -> Int? {
        if let seconds = Int(text) { return seconds }
        let daySplit = text.split(separator: "-", maxSplits: 1)
        var days = 0
        var clock = text
        if daySplit.count == 2 {
            guard let value = Int(daySplit[0]) else { return nil }
            days = value
            clock = String(daySplit[1])
        }
        let parts = clock.split(separator: ":").map(String.init)
        guard !parts.isEmpty, parts.count <= 3 else { return nil }
        var seconds = 0
        for part in parts {
            guard let value = Int(part), value >= 0 else { return nil }
            seconds = seconds * 60 + value
        }
        return days * 86400 + seconds
    }
}

/// A process as one row of the tree view.
public struct ProcessTreeRow: Identifiable, Equatable, Sendable {
    public let process: ServerProcess
    public let depth: Int
    public let hasChildren: Bool

    public var id: Int { process.pid }

    public init(process: ServerProcess, depth: Int, hasChildren: Bool) {
        self.process = process
        self.depth = depth
        self.hasChildren = hasChildren
    }
}

public enum ProcessTree {
    /// Pre-order rows: each process followed by its children (sorted by PID).
    /// Roots are processes whose parent is not in the list (the kernel's
    /// children, PID 1, or a parent that exited). A cycle cannot loop: a
    /// process is listed once.
    ///
    /// With a `query`, matching processes are kept with all their ancestors
    /// (so a match stays reachable in its branch); the rest is hidden.
    public static func rows(for processes: [ServerProcess], matching query: String = "") -> [ProcessTreeRow] {
        guard !processes.isEmpty else { return [] }
        var byPID: [Int: ServerProcess] = [:]
        for process in processes where byPID[process.pid] == nil { byPID[process.pid] = process }

        var children: [Int: [ServerProcess]] = [:]
        for process in byPID.values where process.ppid != process.pid && byPID[process.ppid] != nil {
            children[process.ppid, default: []].append(process)
        }
        for key in children.keys { children[key]?.sort { $0.pid < $1.pid } }

        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        var keep: Set<Int>? = nil
        if !needle.isEmpty {
            var kept: Set<Int> = []
            for process in byPID.values where matches(process, needle: needle) {
                var current: ServerProcess? = process
                var steps = 0
                while let node = current, kept.insert(node.pid).inserted, steps < byPID.count {
                    current = node.ppid != node.pid ? byPID[node.ppid] : nil
                    steps += 1
                }
            }
            if kept.isEmpty { return [] }
            keep = kept
        }

        let roots = byPID.values
            .filter { $0.ppid == $0.pid || byPID[$0.ppid] == nil }
            .sorted { $0.pid < $1.pid }

        var result: [ProcessTreeRow] = []
        result.reserveCapacity(byPID.count)
        var visited: Set<Int> = []
        var stack: [(ServerProcess, Int)] = roots.reversed().map { ($0, 0) }

        func drain() {
            while let (process, depth) = stack.popLast() {
                guard visited.insert(process.pid).inserted else { continue }
                if let keep, !keep.contains(process.pid) { continue }
                let kids = (children[process.pid] ?? []).filter {
                    !visited.contains($0.pid) && (keep?.contains($0.pid) ?? true)
                }
                result.append(ProcessTreeRow(process: process, depth: depth, hasChildren: !kids.isEmpty))
                for kid in kids.reversed() { stack.append((kid, depth + 1)) }
            }
        }

        drain()
        // A parent cycle has no root at all; list what is left from its
        // smallest PID so nothing disappears from the table.
        while let next = byPID.values.filter({ !visited.contains($0.pid) }).min(by: { $0.pid < $1.pid }) {
            stack.append((next, 0))
            drain()
        }
        return result
    }

    private static func matches(_ process: ServerProcess, needle: String) -> Bool {
        process.command.lowercased().contains(needle)
            || process.user.lowercased().contains(needle)
            || String(process.pid).contains(needle)
    }
}

public enum ProcessFormat {
    /// "3d 4h", "2h 5m", "45s": at most two units, most significant first.
    public static func uptime(_ seconds: Int) -> String {
        let total = max(0, seconds)
        let days = total / 86400
        let hours = (total % 86400) / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if days > 0 { return hours > 0 ? "\(days)d \(hours)h" : "\(days)d" }
        if hours > 0 { return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h" }
        if minutes > 0 { return "\(minutes)m" }
        return "\(secs)s"
    }
}
