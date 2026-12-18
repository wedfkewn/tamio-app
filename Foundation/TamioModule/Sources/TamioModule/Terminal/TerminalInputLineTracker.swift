//
//  TerminalInputLineTracker.swift
//  TamioModule
//
//  Rebuilds the command line from what the user types into a terminal, so
//  the client can keep its own command history without reading the remote
//  shell's. Handles the keys a line editor sends: Return, Backspace, Ctrl-C,
//  Ctrl-U and CSI escape sequences (arrow keys) are consumed, not recorded.
//

import Foundation

public struct TerminalInputLineTracker: Sendable, Equatable {
    private enum State: Sendable { case normal, escape, csi }

    private var line = ""
    private var state: State = .normal
    private var lastWasReturn = false

    public init() {}

    /// Feeds input as the terminal received it and returns the commands
    /// completed by a Return in `input` (usually zero or one).
    public mutating func feed(_ input: String) -> [String] {
        var completed: [String] = []
        for character in input {
            switch state {
            case .escape:
                state = character == "[" || character == "O" ? .csi : .normal
                continue
            case .csi:
                // A CSI sequence ends with a byte in @ … ~.
                if let ascii = character.asciiValue, (0x40 ... 0x7E).contains(ascii) { state = .normal }
                continue
            case .normal:
                break
            }
            switch character {
            case "\u{1B}":
                state = .escape
                lastWasReturn = false
            case "\r":
                if lastWasReturn { continue }
                lastWasReturn = true
                if let command = flush() { completed.append(command) }
            case "\n":
                if lastWasReturn {
                    lastWasReturn = false
                    continue
                }
                if let command = flush() { completed.append(command) }
            case "\u{7F}", "\u{08}":
                lastWasReturn = false
                if !line.isEmpty { line.removeLast() }
            case "\u{03}", "\u{15}":
                // Ctrl-C / Ctrl-U: the line is abandoned.
                lastWasReturn = false
                line = ""
            case "\u{17}":
                // Ctrl-W: delete the word before the cursor.
                lastWasReturn = false
                while line.last == " " { line.removeLast() }
                while let last = line.last, last != " " { line.removeLast() }
            default:
                lastWasReturn = false
                if let ascii = character.asciiValue, ascii < 0x20 || ascii == 0x7F { continue }
                line.append(character)
            }
        }
        return completed
    }

    private mutating func flush() -> String? {
        let command = line.trimmingCharacters(in: .whitespacesAndNewlines)
        line = ""
        return command.isEmpty ? nil : command
    }
}
