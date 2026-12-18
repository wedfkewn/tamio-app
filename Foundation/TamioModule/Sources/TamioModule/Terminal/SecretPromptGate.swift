//
//  SecretPromptGate.swift
//  TamioModule
//
//  Keeps the client-side command history from recording secrets. The history
//  is rebuilt from what the user types, and what the user types at a
//  password prompt ("[sudo] password for kk:", "Enter passphrase for key
//  '…':") is not a command. The gate watches the tail of the terminal's
//  output; while it ends in a secret prompt, typed input is dropped instead
//  of being handed to TerminalInputLineTracker.
//
//  A heuristic, and only the second line of defence: the shared
//  CommandHistoryStore keeps nothing on disk.
//

import Foundation

public struct SecretPromptGate: Sendable, Equatable {
    /// How much visible output is remembered to look at the last line.
    private static let tailLimit = 160

    /// The tail of the terminal's visible output.
    private var tail = ""
    private var awaitingSecret = false

    public init() {}

    /// True between a password-style prompt and the Return (or Ctrl-C /
    /// Ctrl-U) that answers it.
    public var isAwaitingSecret: Bool { awaitingSecret }

    /// Feed a chunk of the terminal's output. Decides again whether the
    /// newest incomplete line asks for a secret.
    public mutating func noteOutput(_ text: String) {
        tail += Self.visible(text)
        if tail.count > Self.tailLimit { tail = String(tail.suffix(Self.tailLimit)) }
        awaitingSecret = Self.endsWithSecretPrompt(tail)
    }

    /// Feed what the user typed. Returns true when the input goes to a secret
    /// prompt (so it is not a command); Return, Ctrl-C and Ctrl-U end it.
    public mutating func noteInput(_ input: String) -> Bool {
        guard awaitingSecret else { return false }
        let ends = input.unicodeScalars.contains { scalar in
            scalar == "\r" || scalar == "\n" || scalar == "\u{03}" || scalar == "\u{15}"
        }
        if ends {
            awaitingSecret = false
            tail = ""
        }
        return true
    }

    // MARK: - What a secret prompt looks like

    private static let secretWords = [
        "password", "passphrase", "passwort", "contraseña", "mot de passe",
        "passcode", "secret", "token", "one-time", "verification code",
        "口令", "密码", "密碼", "パスワード", "비밀번호",
    ]

    /// Only the last incomplete line counts: output that already ended in a
    /// newline is finished text, not a prompt.
    static func endsWithSecretPrompt(_ text: String) -> Bool {
        guard let line = lastLine(of: text) else { return false }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        guard let last = trimmed.unicodeScalars.last,
              last == ":" || last == "：" || last == "?" || last == "？"
        else { return false }
        let lower = trimmed.lowercased()
        return secretWords.contains { lower.contains($0) }
    }

    /// The text after the last CR or LF; nil when the output ends in one
    /// (a finished line is output, not a prompt).
    private static func lastLine(of text: String) -> String? {
        let scalars = text.unicodeScalars
        guard let last = scalars.last, last != "\n", last != "\r" else { return nil }
        var start = scalars.startIndex
        var index = scalars.endIndex
        while index > scalars.startIndex {
            index = scalars.index(before: index)
            if scalars[index] == "\n" || scalars[index] == "\r" {
                start = scalars.index(after: index)
                break
            }
        }
        return String(scalars[start...])
    }

    /// Drops ANSI escape sequences (colours and cursor moves around a prompt,
    /// OSC titles) so the prompt text itself can be read.
    static func visible(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        var state = 0 // 0 normal, 1 after ESC, 2 CSI, 3 OSC
        for scalar in text.unicodeScalars {
            switch state {
            case 0:
                if scalar == "\u{1B}" { state = 1 } else { out.append(scalar) }
            case 1:
                if scalar == "[" { state = 2 }
                else if scalar == "]" { state = 3 }
                else { state = 0 }
            case 2:
                if scalar.value >= 0x40, scalar.value <= 0x7E { state = 0 }
            case 3:
                if scalar == "\u{07}" { state = 0 }
                else if scalar == "\u{1B}" { state = 4 }
            case 4:
                state = scalar == "\\" ? 0 : 3
            default:
                state = 0
            }
        }
        return String(out)
    }
}
