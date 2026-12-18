//
//  TmuxController.swift
//  TamioModule
//
//  Talks to tmux over an already connected and authenticated NSRemoteShell
//  (the monitor session's warm shell, or any other). Synchronous: drive it
//  from a background queue / task, like SnippetExecSession.
//
//  tmux is never required: availability() tells whether the server has it
//  and the caller simply hides the browser when it does not. When the shell
//  is not connected and signed in, or the answer says nothing, it is nil
//  (unknown) rather than "Not installed".
//

import Foundation
import NSRemoteShell

public final class TmuxController {
    public let shell: NSRemoteShell

    public init(shell: NSRemoteShell) {
        self.shell = shell
    }

    /// Runs one command on the remote host and returns everything it wrote.
    @discardableResult
    public func run(_ command: String, timeout: TimeInterval = 15) -> String {
        guard shell.isConnected, shell.isAuthenticated else { return "" }
        var output = ""
        shell.beginExecute(
            withCommand: command,
            withTimeout: NSNumber(value: timeout),
            withOnCreate: {},
            withOutput: { output.append($0) },
            withContinuationHandler: nil
        )
        return output
    }

    // MARK: - Detection

    /// nil when the shell is not connected and signed in, or the output does
    /// not answer: unknown, not "Not installed".
    public func availability() -> TmuxAvailability? {
        guard shell.isConnected, shell.isAuthenticated else { return nil }
        return TmuxParser.parseAvailability(run(TmuxCommands.detect, timeout: 10))
    }

    public func hasSession(_ name: String) -> Bool {
        TmuxParser.parseYesNo(run(TmuxCommands.hasSession(name), timeout: 10))
    }

    // MARK: - Reading

    public func sessions() -> [TmuxSession] {
        TmuxParser.parseSessions(run(TmuxCommands.listSessions()))
    }

    public func windows() -> [TmuxWindow] {
        TmuxParser.parseWindows(run(TmuxCommands.listWindows()))
    }

    public func panes() -> [TmuxPane] {
        TmuxParser.parsePanes(run(TmuxCommands.listPanes()))
    }

    // MARK: - Changing (the caller confirms before calling these)

    @discardableResult
    public func createSession(name: String, windowName: String? = nil, startDirectory: String? = nil, command: String? = nil) -> String {
        run(TmuxCommands.newSession(name: name, windowName: windowName, startDirectory: startDirectory, command: command))
    }

    @discardableResult
    public func killSession(_ name: String) -> String {
        run(TmuxCommands.killSession(name))
    }

    @discardableResult
    public func renameSession(from old: String, to new: String) -> String {
        run(TmuxCommands.renameSession(from: old, to: new))
    }

    @discardableResult
    public func killWindow(target: String) -> String {
        run(TmuxCommands.killWindow(target: target))
    }

    @discardableResult
    public func killPane(paneID: String) -> String {
        run(TmuxCommands.killPane(paneID: paneID))
    }

    @discardableResult
    public func selectWindow(target: String) -> String {
        run(TmuxCommands.selectWindow(target: target))
    }

    @discardableResult
    public func selectPane(paneID: String) -> String {
        run(TmuxCommands.selectPane(paneID: paneID))
    }
}
