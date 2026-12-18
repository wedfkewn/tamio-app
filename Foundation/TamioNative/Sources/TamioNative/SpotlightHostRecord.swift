//
//  SpotlightHostRecord.swift
//  TamioNative
//
//  The pure description of a server's Spotlight entry. CoreSpotlight needs a
//  CSSearchableItem; the app builds that from this record and the test suite
//  checks the record itself (identifier, title, description, keywords).
//

import Foundation

public struct SpotlightHostInput: Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let address: String
    public let group: String

    public init(id: UUID, name: String, address: String, group: String = "") {
        self.id = id
        self.name = name
        self.address = address
        self.group = group
    }
}

public struct SpotlightHostRecord: Equatable, Sendable, Identifiable {
    public static let identifierPrefix = "sb.moe.tamio.host."

    public let id: UUID
    public let title: String
    public let address: String
    public let group: String
    public let keywords: [String]

    public init(id: UUID, title: String, address: String, group: String = "", keywords: [String]? = nil) {
        self.id = id
        self.title = title
        self.address = address
        self.group = group
        self.keywords = keywords ?? Self.defaultKeywords(title: title, group: group)
    }

    public var uniqueIdentifier: String { Self.identifierPrefix + id.uuidString }

    public var contentDescription: String {
        group.isEmpty ? address : "\(group) · \(address)"
    }

    /// Reverses `uniqueIdentifier` for the Spotlight tap handler.
    public static func hostID(fromUniqueIdentifier identifier: String) -> UUID? {
        guard identifier.hasPrefix(identifierPrefix) else { return nil }
        return UUID(uuidString: String(identifier.dropFirst(identifierPrefix.count)))
    }

    public static func defaultKeywords(title: String, group: String) -> [String] {
        var words: [String] = ["ssh", "server", "tamio"]
        if !group.isEmpty { words.append(group) }
        words.append(title)
        for part in title.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" }) {
            words.append(String(part))
        }
        var seen = Set<String>()
        return words.filter { word in
            let key = word.lowercased()
            guard !key.isEmpty, !seen.contains(key) else { return false }
            seen.insert(key)
            return true
        }
    }

    /// One record per named server; unnamed or placeholder hosts are left out.
    public static func records(for inputs: [SpotlightHostInput]) -> [SpotlightHostRecord] {
        inputs.compactMap { input in
            let title = input.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let address = input.address.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, !address.isEmpty else { return nil }
            return SpotlightHostRecord(id: input.id, title: title, address: address, group: input.group)
        }
    }
}
