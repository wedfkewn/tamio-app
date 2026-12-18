//
//  TextFindReplace.swift
//  TamioModule
//
//  Literal find and replace for the mobile editor's find bar.
//

import Foundation

public enum TextFindReplace {
    /// Number of non-overlapping occurrences of `needle` in `text`.
    public static func count(of needle: String, in text: String, caseSensitive: Bool = false) -> Int {
        guard !needle.isEmpty else { return 0 }
        let options: String.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
        var found = 0
        var range = text.startIndex ..< text.endIndex
        while let hit = text.range(of: needle, options: options, range: range) {
            found += 1
            range = hit.upperBound ..< text.endIndex
        }
        return found
    }

    /// Replaces every non-overlapping occurrence (literal, not a regex).
    public static func replaceAll(in text: String, find: String, with replacement: String, caseSensitive: Bool = false) -> (text: String, count: Int) {
        guard !find.isEmpty else { return (text, 0) }
        let found = count(of: find, in: text, caseSensitive: caseSensitive)
        guard found > 0 else { return (text, 0) }
        let options: String.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
        return (text.replacingOccurrences(of: find, with: replacement, options: options), found)
    }
}
