//
//  RemoteFilePermissions.swift
//  TamioModule
//
//  POSIX mode parsing, the rwx checklist model, and the chmod / chown
//  command builders. Values are validated before they reach a shell.
//

import Foundation

public struct RemotePermissionBit: OptionSet, Hashable, Sendable {
    public let rawValue: UInt16
    public init(rawValue: UInt16) { self.rawValue = rawValue }

    public static let ownerRead = RemotePermissionBit(rawValue: 0o400)
    public static let ownerWrite = RemotePermissionBit(rawValue: 0o200)
    public static let ownerExecute = RemotePermissionBit(rawValue: 0o100)
    public static let groupRead = RemotePermissionBit(rawValue: 0o040)
    public static let groupWrite = RemotePermissionBit(rawValue: 0o020)
    public static let groupExecute = RemotePermissionBit(rawValue: 0o010)
    public static let otherRead = RemotePermissionBit(rawValue: 0o004)
    public static let otherWrite = RemotePermissionBit(rawValue: 0o002)
    public static let otherExecute = RemotePermissionBit(rawValue: 0o001)

    public static let all: [RemotePermissionBit] = [
        .ownerRead, .ownerWrite, .ownerExecute,
        .groupRead, .groupWrite, .groupExecute,
        .otherRead, .otherWrite, .otherExecute,
    ]
}

public enum RemoteFilePermissions {
    /// Parses an octal mode text ("644", "0644", "0o755"). Returns nil for
    /// anything that is not 1–4 octal digits in 0...07777.
    public static func parse(_ text: String) -> UInt16? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.hasPrefix("0o") { trimmed.removeFirst(2) }
        guard (1 ... 4).contains(trimmed.count), trimmed.allSatisfy({ $0 >= "0" && $0 <= "7" }) else { return nil }
        guard let value = UInt16(trimmed, radix: 8), value <= 0o7777 else { return nil }
        return value
    }

    public static func isValid(_ mode: UInt16) -> Bool { mode <= 0o7777 }

    /// Always four digits: 0o644 → "0644".
    public static func octal(_ mode: UInt16) -> String { String(format: "%04o", mode & 0o7777) }

    /// The nine rwx letters ("rw-r--r--" → "rwxr-xr-x").
    public static func symbolic(_ mode: UInt16) -> String {
        var out = ""
        for bit in RemotePermissionBit.all {
            out.append(mode & bit.rawValue != 0 ? glyph(bit) : "-")
        }
        return out
    }

    /// Reads the nine rwx letters from an `ls -l`-style string ("drwxr-xr-x"
    /// → 0o755). Special bits (s, S, t, T) count as their execute bit.
    public static func parseSymbolic(_ text: String) -> UInt16? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.count == 9 || trimmed.count == 10 else { return nil }
        let letters = Array(trimmed.suffix(9))
        let order: [RemotePermissionBit] = [
            .ownerRead, .ownerWrite, .ownerExecute,
            .groupRead, .groupWrite, .groupExecute,
            .otherRead, .otherWrite, .otherExecute,
        ]
        var mode: UInt16 = 0
        for (index, character) in letters.enumerated() where character != "-" {
            mode |= order[index].rawValue
        }
        return mode
    }

    private static func glyph(_ bit: RemotePermissionBit) -> String {
        switch bit {
        case .ownerRead, .groupRead, .otherRead: return "r"
        case .ownerWrite, .groupWrite, .otherWrite: return "w"
        default: return "x"
        }
    }

    public static func contains(_ mode: UInt16, _ bit: RemotePermissionBit) -> Bool {
        mode & bit.rawValue != 0
    }

    public static func set(_ mode: UInt16, bit: RemotePermissionBit, on: Bool) -> UInt16 {
        on ? (mode | bit.rawValue) : (mode & ~bit.rawValue)
    }
}

public enum RemoteFileAttributeCommands {
    /// Validates a user or group name: 1...32 characters of letters, digits,
    /// `_`, `.`, `-`, never starting with `-` (so it cannot be read as an
    /// option), or a plain numeric id.
    public static func isValidAccount(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1 ... 32).contains(trimmed.count), trimmed.first != "-" else { return false }
        return trimmed.allSatisfy { $0.isLetter && $0.isASCII || $0.isNumber && $0.isASCII || "_.".contains($0) || $0 == "-" }
    }

    public static func chmod(path: String, mode: UInt16) -> String? {
        guard RemoteFilePermissions.isValid(mode) else { return nil }
        return "chmod \(RemoteFilePermissions.octal(mode)) -- \(ShellQuote.single(path))"
    }

    public static func chown(path: String, owner: String, group: String? = nil) -> String? {
        let ownerName = owner.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidAccount(ownerName) else { return nil }
        var spec = ownerName
        if let group {
            let groupName = group.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !groupName.isEmpty, isValidAccount(groupName) else { return nil }
            spec += ":" + groupName
        }
        return "chown -- \(ShellQuote.single(spec)) \(ShellQuote.single(path))"
    }

    /// Copies the current contents of `path` to a sibling ".bak" file,
    /// keeping times and mode.
    public static func backup(path: String) -> String {
        "cp -p -- \(ShellQuote.single(path)) \(ShellQuote.single(path + ".bak"))"
    }
}
