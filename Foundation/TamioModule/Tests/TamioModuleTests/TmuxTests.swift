//
//  TmuxTests.swift
//  TamioModuleTests
//
//  tmux output parsing and command building. No tmux, no SSH: these are the
//  exact strings the remote side prints and accepts.
//

import XCTest
import NSRemoteShell
@testable import TamioModule

final class TmuxTests: XCTestCase {
    func testAvailabilityFromVersionAndSentinel() {
        XCTAssertEqual(TmuxParser.parseAvailability("tmux 3.4\n"), TmuxAvailability(isInstalled: true, version: "3.4"))
        XCTAssertEqual(TmuxParser.parseAvailability("tmux 3.3a"), TmuxAvailability(isInstalled: true, version: "3.3a"))
        XCTAssertEqual(TmuxParser.parseAvailability("tmux-missing\n"), .missing)
        XCTAssertNil(TmuxParser.parseAvailability(""), "no answer is unknown, not Not installed")
        XCTAssertNil(TmuxParser.parseAvailability("  \n"))
        XCTAssertNil(TmuxParser.parseAvailability("Welcome to Ubuntu 24.04 LTS"), "unrecognised output is unknown")
        XCTAssertEqual(TmuxParser.parseAvailability("bash: tmux: command not found\n"), .missing)
        XCTAssertEqual(TmuxAvailability.missing.displayName, "Not installed")
        XCTAssertEqual(TmuxAvailability(isInstalled: true, version: "3.4").displayName, "tmux 3.4")
    }

    func testAnUnconnectedShellHasUnknownAvailability() {
        let shell = NSRemoteShell()
        let controller = TmuxController(shell: shell)
        XCTAssertFalse(shell.isConnected)
        XCTAssertNil(controller.availability())
        // Nothing is run on a shell that is not there, and nothing is inferred.
        XCTAssertEqual(controller.run("echo hi"), "")
        XCTAssertFalse(controller.hasSession("work"))
        XCTAssertTrue(controller.sessions().isEmpty)
    }

    func testSessionsAreParsedAndNoiseIsSkipped() {
        let output = [
            "work\t3\t1\t1710000000\t1710003600",
            "scratch\t1\t0\t1710001000\t1710001000",
            "no server running on /tmp/tmux-1000/default",
            "",
        ].joined(separator: "\n")
        let sessions = TmuxParser.parseSessions(output)
        XCTAssertEqual(sessions.count, 2)
        XCTAssertEqual(sessions[0].name, "work")
        XCTAssertEqual(sessions[0].windowCount, 3)
        XCTAssertEqual(sessions[0].attachedCount, 1)
        XCTAssertTrue(sessions[0].isAttached)
        XCTAssertEqual(sessions[0].created, Date(timeIntervalSince1970: 1_710_000_000))
        XCTAssertEqual(sessions[0].lastActivity, Date(timeIntervalSince1970: 1_710_003_600))
        XCTAssertEqual(sessions[1].name, "scratch")
        XCTAssertFalse(sessions[1].isAttached)
        XCTAssertEqual(sessions[1].id, "scratch")
    }

    func testSessionNamesWithSpacesSurviveParsing() {
        let sessions = TmuxParser.parseSessions("my project\t2\t0\t1710000000\t1710000000\n")
        XCTAssertEqual(sessions.map(\.name), ["my project"])
    }

    func testWindowsAreParsed() {
        let output = "work\t0\teditor\t1\t2\nwork\t1\tlogs\t0\t1\n"
        let windows = TmuxParser.parseWindows(output)
        XCTAssertEqual(windows.count, 2)
        XCTAssertEqual(windows[0].index, 0)
        XCTAssertEqual(windows[0].name, "editor")
        XCTAssertTrue(windows[0].isActive)
        XCTAssertEqual(windows[0].paneCount, 2)
        XCTAssertEqual(windows[0].target, "work:0")
        XCTAssertEqual(windows[0].id, "work:0")
        XCTAssertFalse(windows[1].isActive)
    }

    func testPanesAreParsed() {
        let line = ["work", "0", "0", "%0", "editor", "vim", "/home/kk/tamio", "1", "120", "40", "4321"].joined(separator: "\t")
        let panes = TmuxParser.parsePanes(line + "\n")
        XCTAssertEqual(panes.count, 1)
        let pane = panes[0]
        XCTAssertEqual(pane.paneID, "%0")
        XCTAssertEqual(pane.title, "editor")
        XCTAssertEqual(pane.currentCommand, "vim")
        XCTAssertEqual(pane.currentPath, "/home/kk/tamio")
        XCTAssertTrue(pane.isActive)
        XCTAssertEqual(pane.width, 120)
        XCTAssertEqual(pane.height, 40)
        XCTAssertEqual(pane.pid, 4321)
        XCTAssertEqual(pane.target, "work:0.0")
        XCTAssertEqual(pane.id, "%0")
    }

    func testAPanePathWithTabsIsRejectedRatherThanMispieced() {
        // 12 fields: not the 11 the format prints, so the line is skipped.
        let line = ["work", "0", "0", "%0", "editor", "vim", "/home/kk", "extra", "1", "120", "40", "4321"].joined(separator: "\t")
        XCTAssertTrue(TmuxParser.parsePanes(line).isEmpty)
    }

    func testYesNoParsing() {
        XCTAssertTrue(TmuxParser.parseYesNo("yes\n"))
        XCTAssertFalse(TmuxParser.parseYesNo("no\n"))
        XCTAssertFalse(TmuxParser.parseYesNo(""))
    }

    func testListCommandsUseTabSeparatedFormats() {
        XCTAssertTrue(TmuxCommands.listSessions().contains("#{session_name}\t#{session_windows}\t#{session_attached}"))
        XCTAssertTrue(TmuxCommands.listSessions().hasPrefix("tmux list-sessions -F '"))
        XCTAssertTrue(TmuxCommands.listWindows().contains("tmux list-windows -a -F '"))
        XCTAssertTrue(TmuxCommands.listPanes().contains("tmux list-panes -a -F '"))
        XCTAssertEqual(TmuxCommands.detect, "command -v tmux >/dev/null 2>&1 && tmux -V 2>&1 || echo tmux-missing")
    }

    func testSessionNamesAreQuotedAndCannotInjectCommands() {
        XCTAssertEqual(TmuxCommands.newSession(name: "my session"), "tmux new-session -d -s 'my session' 2>&1")
        let hostile = "x'; touch /tmp/pwned; echo '"
        let command = TmuxCommands.newSession(name: hostile)
        XCTAssertTrue(command.contains("'x'\\''; touch /tmp/pwned; echo '\\'''"), command)
        XCTAssertEqual(ShellQuote.single("it's"), "'it'\\''s'")
        XCTAssertTrue(TmuxCommands.hasSession("work").contains("-t '=work'"))
        XCTAssertTrue(TmuxCommands.killSession("work").contains("-t '=work'"))
        XCTAssertTrue(TmuxCommands.renameSession(from: "a", to: "b").contains("tmux rename-session -t '=a' 'b'"))
        XCTAssertTrue(TmuxCommands.killPane(paneID: "%3").contains("-t '%3'"))
        XCTAssertTrue(TmuxCommands.selectWindow(target: "work:1").contains("-t 'work:1'"))
    }

    func testAttachModes() {
        XCTAssertEqual(TmuxAttachMode.attach.command(session: "work"), "tmux attach-session -t '=work'")
        XCTAssertEqual(TmuxAttachMode.newOrAttach.command(session: "work"), "tmux new-session -A -s 'work'")
        XCTAssertTrue(TmuxCommands.switchClient(session: "work").contains("tmux switch-client -t '=work'"))
    }

    func testNewSessionOptionalArguments() {
        let command = TmuxCommands.newSession(name: "work", windowName: "editor window", startDirectory: "/srv/app", command: "htop")
        XCTAssertTrue(command.contains("-n 'editor window'"), command)
        XCTAssertTrue(command.contains("-c '/srv/app'"), command)
        XCTAssertTrue(command.contains("'htop'"), command)
        XCTAssertTrue(command.hasSuffix("2>&1"))
    }
}
