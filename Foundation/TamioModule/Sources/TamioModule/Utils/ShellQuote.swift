//
//  ShellQuote.swift
//  TamioModule
//
//  One place to quote a value for a POSIX shell, so a remote command built
//  from user input (a tmux session name, a path, …) cannot inject commands.
//

import Foundation

public enum ShellQuote {
    /// Wraps `value` in single quotes, escaping any single quote it holds.
    public static func single(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
