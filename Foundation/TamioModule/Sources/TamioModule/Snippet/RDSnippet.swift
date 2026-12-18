//
//  RDSnippet.swift
//  Tamio
//
//  Created by Lakr Aream on 2022/2/10.
//

import Foundation

public struct RDSnippet: Codable, Identifiable, Equatable, Sendable {
    public init(
        id: UUID = UUID(),
        name: String = "",
        group: String = "",
        code: String = "",
        comment: String = "",
        attachment: [String: String] = [:],
        isPinned: Bool = false
    ) {
        self.id = id
        self.name = name
        self.group = group
        self.code = code
        self.comment = comment
        self.attachment = attachment
        self.isPinned = isPinned
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, group, code, comment, attachment, isPinned
    }

    /// `isPinned` was added later: snippets saved before it decode as not pinned.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        group = try container.decodeIfPresent(String.self, forKey: .group) ?? ""
        code = try container.decodeIfPresent(String.self, forKey: .code) ?? ""
        comment = try container.decodeIfPresent(String.self, forKey: .comment) ?? ""
        attachment = try container.decodeIfPresent([String: String].self, forKey: .attachment) ?? [:]
        isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
    }

    public var id: UUID

    public var name: String
    public var group: String
    public var code: String
    public var comment: String

    public var attachment: [String: String]

    /// Starred: shown first in the snippet lists and pinned to the top of
    /// the terminal's snippet panel.
    public var isPinned: Bool = false

    public func isQualifiedForSearch(text: String) -> Bool {
        let searchText = text.lowercased()
        if name.lowercased().contains(searchText) {
            return true
        }
        if group.lowercased().contains(searchText) {
            return true
        }
        if code.lowercased().contains(searchText) {
            return true
        }
        if comment.lowercased().contains(searchText) {
            return true
        }
        return false
    }

    /// The `{{param}}` placeholders in `code`, in order.
    public var parameters: [SnippetParameter] {
        SnippetTemplate.parameters(in: code)
    }

    /// `code` with `values` substituted for its placeholders.
    public func rendered(with values: [String: String]) -> String {
        SnippetTemplate.render(code, values: values)
    }

    private enum AttachmentKey: String {
        case sfAvatar
    }

    public mutating func setSFAvatar(sfSymbol name: String) {
        attachment[AttachmentKey.sfAvatar.rawValue] = name
    }

    public mutating func clearSFAvatar() {
        attachment.removeValue(forKey: AttachmentKey.sfAvatar.rawValue)
    }

    public func getSFAvatar() -> String {
        if let avatar = attachment[AttachmentKey.sfAvatar.rawValue],
           !avatar.isEmpty
        {
            return avatar
        }
        return "terminal"
    }
}

extension RDSnippet: RDGroupItem, RDGroupSectionedItem {
    public init() { self.init(id: UUID()) }
}
