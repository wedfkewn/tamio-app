//
//  SnippetTemplate.swift
//  TamioModule
//
//  Command templates in a snippet: `{{name}}` is filled in by the user and
//  `{{name:default}}` offers a default. Values are inserted shell-quoted
//  (single quotes), so a placeholder standing where a shell word belongs
//  cannot turn a value like `a; rm -rf ~` into a second command.
//

import Foundation

public struct SnippetParameter: Equatable, Sendable, Identifiable {
    public let name: String
    public let defaultValue: String?

    public var id: String { name }

    public init(name: String, defaultValue: String? = nil) {
        self.name = name
        self.defaultValue = defaultValue
    }
}

public enum SnippetTemplate {
    /// The placeholders a snippet uses, unique, in the order they appear.
    public static func parameters(in code: String) -> [SnippetParameter] {
        var seen = Set<String>()
        var result: [SnippetParameter] = []
        for match in matches(in: code) where !seen.contains(match.name) {
            seen.insert(match.name)
            result.append(SnippetParameter(name: match.name, defaultValue: match.defaultValue))
        }
        return result
    }

    public static func hasParameters(_ code: String) -> Bool {
        !matches(in: code).isEmpty
    }

    /// Replaces every placeholder with `values[name]` (or its default, or,
    /// when neither exists, leaves the placeholder as written so the caller
    /// can ask for the missing value).
    /// - Parameter escape: shell-quote the substituted value (default true).
    public static func render(_ code: String, values: [String: String], escape: Bool = true) -> String {
        var output = ""
        var cursor = code.startIndex
        for match in matches(in: code) {
            output += code[cursor ..< match.range.lowerBound]
            if let value = values[match.name] ?? match.defaultValue {
                output += escape ? ShellQuote.single(value) : value
            } else {
                output += code[match.range]
            }
            cursor = match.range.upperBound
        }
        output += code[cursor...]
        return output
    }

    /// A placeholder that still has no value after `render` — used to ask
    /// the user for it before the command is run.
    public static func missingNames(in code: String, values: [String: String]) -> [String] {
        parameters(in: code).compactMap { parameter in
            if values[parameter.name] != nil || parameter.defaultValue != nil { return nil }
            return parameter.name
        }
    }

    // MARK: - Scanning

    private struct Match {
        let range: Range<String.Index>
        let name: String
        let defaultValue: String?
    }

    private static func matches(in code: String) -> [Match] {
        var result: [Match] = []
        var cursor = code.startIndex
        while cursor < code.endIndex, let open = code[cursor...].range(of: "{{") {
            guard let close = code[open.upperBound...].range(of: "}}") else { break }
            if let parsed = parse(body: code[open.upperBound ..< close.lowerBound]) {
                result.append(Match(range: open.lowerBound ..< close.upperBound, name: parsed.name, defaultValue: parsed.defaultValue))
            }
            cursor = close.upperBound
        }
        return result
    }

    private static func parse(body: Substring) -> (name: String, defaultValue: String?)? {
        let trimmed = body.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let name = parts[0].trimmingCharacters(in: .whitespaces)
        guard isValidName(name) else { return nil }
        if parts.count == 2 {
            return (name, parts[1].trimmingCharacters(in: .whitespaces))
        }
        return (name, nil)
    }

    static func isValidName(_ name: String) -> Bool {
        guard let first = name.first, first == "_" || first.isLetter else { return false }
        return name.allSatisfy { $0 == "_" || $0.isLetter || $0.isNumber }
    }
}
