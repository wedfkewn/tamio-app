//
//  CommandHistoryTests.swift
//  TamioModuleTests
//
//  The client-side command history: recording, searching, starring,
//  trimming, persistence — and the input line tracker that feeds it.
//

import XCTest
@testable import TamioModule

final class TerminalInputLineTrackerTests: XCTestCase {
    func testReturnCompletesALine() {
        var tracker = TerminalInputLineTracker()
        XCTAssertEqual(tracker.feed("ls -la\r"), ["ls -la"])
        XCTAssertEqual(tracker.feed("uptime\n"), ["uptime"])
        XCTAssertTrue(tracker.feed("\r").isEmpty, "an empty line is not a command")
    }

    func testCarriageReturnLineFeedCountsOnce() {
        var tracker = TerminalInputLineTracker()
        XCTAssertEqual(tracker.feed("ls\r\n"), ["ls"])
        XCTAssertEqual(tracker.feed("pwd\r\n"), ["pwd"])
    }

    func testBackspaceEditsTheLine() {
        var tracker = TerminalInputLineTracker()
        XCTAssertEqual(tracker.feed("lss\u{7F}\r"), ["ls"])
        XCTAssertEqual(tracker.feed("pwxx\u{08}\u{08}d\r"), ["pwd"])
    }

    func testCtrlCAbandonsTheLine() {
        var tracker = TerminalInputLineTracker()
        XCTAssertEqual(tracker.feed("rm -rf /\u{03}ls\r"), ["ls"])
        XCTAssertTrue(tracker.feed("oops\u{15}\r").isEmpty)
    }

    func testEscapeSequencesAreNotRecorded() {
        var tracker = TerminalInputLineTracker()
        // Up arrow then typing: the CSI sequence must not pollute the line.
        XCTAssertEqual(tracker.feed("l\u{1B}[As\r"), ["ls"])
        XCTAssertEqual(tracker.feed("ls\u{1B}[1~ -l\r"), ["ls -l"])
    }

    func testCtrlWDeletesTheWordBeforeTheCursor() {
        var tracker = TerminalInputLineTracker()
        XCTAssertEqual(tracker.feed("git commit\u{17}status\r"), ["git status"])
    }

    func testMultipleCommandsInOneChunk() {
        var tracker = TerminalInputLineTracker()
        XCTAssertEqual(tracker.feed("ls\rpwd\r"), ["ls", "pwd"])
    }
}

final class SecretPromptGateTests: XCTestCase {
    func testAnOrdinaryPromptIsNotASecretPrompt() {
        var gate = SecretPromptGate()
        gate.noteOutput("kk@server:~$ ")
        XCTAssertFalse(gate.isAwaitingSecret)
        XCTAssertFalse(gate.noteInput("ls\r"))
    }

    func testSudoPasswordPromptSwallowsTheTypedPassword() {
        var gate = SecretPromptGate()
        gate.noteOutput("[sudo] password for kk: ")
        XCTAssertTrue(gate.isAwaitingSecret)
        XCTAssertTrue(gate.noteInput("hunter2"), "the password is not a command")
        XCTAssertTrue(gate.noteInput("\r"))
        XCTAssertFalse(gate.isAwaitingSecret, "Return answers the prompt")
        XCTAssertFalse(gate.noteInput("ls\r"), "the next line is an ordinary command again")
    }

    func testPassphrasePromptSurvivesColourSequences() {
        var gate = SecretPromptGate()
        gate.noteOutput("\u{1B}[1;31mEnter passphrase for key '/Users/kk/.ssh/id_ed25519': \u{1B}[0m")
        XCTAssertTrue(gate.isAwaitingSecret)
        let cjk = SecretPromptGate.visible("\u{1B}]0;title\u{07}请输入密码：")
        XCTAssertEqual(cjk, "请输入密码：")
    }

    func testTheSamePromptInOtherLanguages() {
        for prompt in ["请输入密码：", "密碼：", "パスワード:", "비밀번호:"] {
            var gate = SecretPromptGate()
            gate.noteOutput(prompt)
            XCTAssertTrue(gate.isAwaitingSecret, prompt)
        }
    }

    func testOutputThatEndedInANewlineIsNotAPrompt() {
        var gate = SecretPromptGate()
        gate.noteOutput("Password:\n")
        XCTAssertFalse(gate.isAwaitingSecret)
    }

    func testOnlyTheLastLineCounts() {
        var gate = SecretPromptGate()
        gate.noteOutput("Password: \nkk@server:~$ ")
        XCTAssertFalse(gate.isAwaitingSecret)
    }

    func testCtrlCAbandonsTheSecretPrompt() {
        var gate = SecretPromptGate()
        gate.noteOutput("Password: ")
        XCTAssertTrue(gate.noteInput("\u{03}"))
        XCTAssertFalse(gate.isAwaitingSecret)
        XCTAssertFalse(gate.noteInput("echo ok\r"))
    }
}

@MainActor
final class CommandHistoryStoreTests: XCTestCase {
    private let machine = UUID()
    private let other = UUID()

    func testRecordAndHistoryAreNewestFirst() {
        let store = CommandHistoryStore()
        store.record("ls", for: machine, at: Date(timeIntervalSince1970: 100))
        store.record("pwd", for: machine, at: Date(timeIntervalSince1970: 200))
        store.record("uptime", for: other, at: Date(timeIntervalSince1970: 300))
        XCTAssertEqual(store.history(for: machine).map(\.command), ["pwd", "ls"])
        XCTAssertEqual(store.history(for: other).map(\.command), ["uptime"])
    }

    func testRepeatingTheLastCommandOnlyBumpsItsTime() {
        let store = CommandHistoryStore()
        store.record("ls", for: machine, at: Date(timeIntervalSince1970: 100))
        store.record("ls", for: machine, at: Date(timeIntervalSince1970: 200))
        XCTAssertEqual(store.history(for: machine).count, 1)
        XCTAssertEqual(store.history(for: machine).first?.executedAt, Date(timeIntervalSince1970: 200))
        // A command repeated later, after another, is recorded again.
        store.record("pwd", for: machine, at: Date(timeIntervalSince1970: 300))
        store.record("ls", for: machine, at: Date(timeIntervalSince1970: 400))
        XCTAssertEqual(store.history(for: machine).map(\.command), ["ls", "pwd", "ls"])
    }

    func testBlankCommandsAreIgnored() {
        let store = CommandHistoryStore()
        store.record("   ", for: machine)
        store.record("\n", for: machine)
        XCTAssertTrue(store.history(for: machine).isEmpty)
    }

    func testSearchIsCaseInsensitiveSubstring() {
        let store = CommandHistoryStore()
        store.record("systemctl status nginx", for: machine)
        store.record("docker ps -a", for: machine)
        XCTAssertEqual(store.history(for: machine, matching: "SYSTEMCTL").map(\.command), ["systemctl status nginx"])
        XCTAssertEqual(store.history(for: machine, matching: "ps").count, 1)
        XCTAssertTrue(store.history(for: machine, matching: "nothing").isEmpty)
    }

    func testStarsSurviveClearAndTrimming() {
        let store = CommandHistoryStore(perMachineLimit: 3)
        for index in 0 ..< 5 {
            store.record("cmd \(index)", for: machine)
            if index == 0 { store.toggleStar(store.history(for: machine).first!.id) }
        }
        let all = store.history(for: machine)
        XCTAssertLessThanOrEqual(all.count, 3)
        XCTAssertTrue(all.contains { $0.command == "cmd 0" }, "a starred command is never trimmed")
        XCTAssertEqual(store.starred(for: machine).map(\.command), ["cmd 0"])
        store.clear(for: machine)
        XCTAssertEqual(store.history(for: machine).map(\.command), ["cmd 0"])
    }

    func testRemoveDeletesOneEntry() throws {
        let store = CommandHistoryStore()
        store.record("a", for: machine)
        store.record("b", for: machine)
        let id = try XCTUnwrap(store.history(for: machine).first { $0.command == "a" }?.id)
        store.remove(id)
        XCTAssertEqual(store.history(for: machine).map(\.command), ["b"])
    }

    func testTheSharedHistoryIsMemoryOnly() {
        XCTAssertFalse(CommandHistoryStore.shared.persistsToDisk, "typed input, which can include secrets, must not be written to disk by default")
    }

    func testPersistenceRoundTrip() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("command-history-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let first = CommandHistoryStore(file: file)
        first.record("echo hi", for: machine)
        first.toggleStar(first.history(for: machine).first!.id)

        let second = CommandHistoryStore(file: file)
        XCTAssertEqual(second.history(for: machine).map(\.command), ["echo hi"])
        XCTAssertEqual(second.history(for: machine).first?.isStarred, true)
        XCTAssertEqual(second.history(for: machine).first?.machineID, machine)
    }
}
