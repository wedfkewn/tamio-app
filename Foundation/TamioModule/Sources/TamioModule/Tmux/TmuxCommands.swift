//
//  TmuxCommands.swift
//  TamioModule
//
//  The shell commands the tmux browser runs over the existing SSH channel.
//  Every user-controlled value (session name, window name, path, pane id)
//  goes through ShellQuote, so a session named `x; rm -rf ~` is just a name.
//

import Foundation

public enum TmuxCommands {
    // `\t` is a real tab: tmux formats do not interpret escapes, and a tab
    // cannot appear in a session name, a window name or a pane id.
    static let sessionFormat = "#{session_name}\t#{session_windows}\t#{session_attached}\t#{session_created}\t#{session_activity}"
    static let windowFormat = "#{session_name}\t#{window_index}\t#{window_name}\t#{window_active}\t#{window_panes}"
    static let paneFormat = "#{session_name}\t#{window_index}\t#{pane_index}\t#{pane_id}\t#{pane_title}\t#{pane_current_command}\t#{pane_current_path}\t#{pane_active}\t#{pane_width}\t#{pane_height}\t#{pane_pid}"

    /// Prints `tmux -V` when tmux exists, `tmux-missing` otherwise.
    public static let detect = "command -v tmux >/dev/null 2>&1 && tmux -V 2>&1 || echo tmux-missing"

    public static func listSessions() -> String {
        "tmux list-sessions -F '\(sessionFormat)' 2>&1"
    }

    public static func listWindows() -> String {
        "tmux list-windows -a -F '\(windowFormat)' 2>&1"
    }

    public static func listPanes() -> String {
        "tmux list-panes -a -F '\(paneFormat)' 2>&1"
    }

    /// `=name` makes tmux match the session name exactly, not as a prefix.
    public static func hasSession(_ name: String) -> String {
        "tmux has-session -t \(ShellQuote.single("=" + name)) 2>/dev/null && echo yes || echo no"
    }

    public static func newSession(
        name: String,
        windowName: String? = nil,
        startDirectory: String? = nil,
        command: String? = nil
    ) -> String {
        var parts = ["tmux", "new-session", "-d", "-s", ShellQuote.single(name)]
        if let windowName, !windowName.isEmpty { parts += ["-n", ShellQuote.single(windowName)] }
        if let startDirectory, !startDirectory.isEmpty { parts += ["-c", ShellQuote.single(startDirectory)] }
        if let command, !command.isEmpty { parts.append(ShellQuote.single(command)) }
        return parts.joined(separator: " ") + " 2>&1"
    }

    public static func killSession(_ name: String) -> String {
        "tmux kill-session -t \(ShellQuote.single("=" + name)) 2>&1"
    }

    public static func renameSession(from old: String, to new: String) -> String {
        "tmux rename-session -t \(ShellQuote.single("=" + old)) \(ShellQuote.single(new)) 2>&1"
    }

    public static func killWindow(target: String) -> String {
        "tmux kill-window -t \(ShellQuote.single(target)) 2>&1"
    }

    public static func killPane(paneID: String) -> String {
        "tmux kill-pane -t \(ShellQuote.single(paneID)) 2>&1"
    }

    public static func selectWindow(target: String) -> String {
        "tmux select-window -t \(ShellQuote.single(target)) 2>&1"
    }

    public static func selectPane(paneID: String) -> String {
        "tmux select-pane -t \(ShellQuote.single(paneID)) 2>&1"
    }

    /// Attach to an existing session; fails when it does not exist.
    public static func attach(session: String) -> String {
        "tmux attach-session -t \(ShellQuote.single("=" + session))"
    }

    /// Create the session if missing, then attach: the persistent-session
    /// mode a terminal starts with so a dropped connection can re-attach.
    public static func newSessionOrAttach(session: String) -> String {
        "tmux new-session -A -s \(ShellQuote.single(session))"
    }

    /// Switch the client to another session from inside tmux.
    public static func switchClient(session: String) -> String {
        "tmux switch-client -t \(ShellQuote.single("=" + session))"
    }
}
