//
//  RemoteFileSearch.swift
//  TamioModule
//
//  Name filters for the Files panes: the in-memory filter field (with `*`
//  and `?` wildcards) and a recursive `find` over a remote folder.
//

import Foundation

public enum RemoteFileSearch {
    /// Case- and diacritic-insensitive name match. A query with `*` or `?`
    /// is a glob; otherwise it is a substring.
    public static func matches(name: String, query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }
        if needle.contains("*") || needle.contains("?") {
            return wildcardMatch(Array(name.lowercased()), Array(needle.lowercased()))
        }
        return name.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    public static func filter<T>(_ items: [T], query: String, name: (T) -> String) -> [T] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return items }
        return items.filter { matches(name: name($0), query: needle) }
    }

    /// Iterative glob match over lowercased characters.
    static func wildcardMatch(_ string: [Character], _ pattern: [Character]) -> Bool {
        var i = 0, j = 0
        var star = -1
        var mark = 0
        while i < string.count {
            if j < pattern.count, pattern[j] == "?" || pattern[j] == string[i] {
                i += 1
                j += 1
            } else if j < pattern.count, pattern[j] == "*" {
                star = j
                mark = i
                j += 1
            } else if star >= 0 {
                j = star + 1
                mark += 1
                i = mark
            } else {
                return false
            }
        }
        while j < pattern.count, pattern[j] == "*" { j += 1 }
        return j == pattern.count
    }

    /// Recursive remote name search under `root`, at most `maxDepth` levels
    /// deep (1...8). The query is stripped of glob metacharacters and quoted;
    /// nil when there is nothing left to search for.
    public static func findCommand(root: String, query: String, maxDepth: Int = 4) -> String? {
        let flattened = query.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        let safe = String(flattened.filter { !"*?[]\\".contains($0) }).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !safe.isEmpty else { return nil }
        let depth = min(max(maxDepth, 1), 8)
        return "find \(ShellQuote.single(root)) -maxdepth \(depth) -iname \(ShellQuote.single("*\(safe)*")) -print 2>/dev/null | head -n 200"
    }

    /// One path per line, trimmed, de-duplicated, in the order the host printed them.
    public static func parseFindOutput(_ output: String) -> [String] {
        var seen = Set<String>()
        var paths: [String] = []
        for line in output.split(whereSeparator: \.isNewline) {
            let path = line.trimmingCharacters(in: .whitespaces)
            guard !path.isEmpty, path.hasPrefix("/"), seen.insert(path).inserted else { continue }
            paths.append(path)
        }
        return paths
    }

    /// The folder part of a hit path ("/a/b/c.txt" → "/a/b").
    public static func parent(of path: String) -> String {
        let parent = (path as NSString).deletingLastPathComponent
        return parent.isEmpty ? "/" : parent
    }
}
