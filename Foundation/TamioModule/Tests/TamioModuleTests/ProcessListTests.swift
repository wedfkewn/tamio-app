//
//  ProcessListTests.swift
//  TamioModuleTests
//
//  The process list: parsing `ps`, the tree built from parent PIDs, search
//  that keeps ancestors, and the kill command that refuses a reused PID.
//

import XCTest
@testable import TamioModule

final class ProcessListTests: XCTestCase {
    private let psOutput = """
      1     0 root       0.0  0.1   2345 86400 Ss   Fri Dec 18 00:00:00 2026 /sbin/init
    100     1 root       0.1  0.2   5678  3600 S    Fri Dec 18 10:00:00 2026 /usr/sbin/sshd -D
    101   100 kk         1.5  0.4  23456   180 R+   Fri Dec 18 20:00:00 2026 ps -eo pid=,ppid=
    200     1 www-data   0.0  0.3  12345  7200 Ss   Fri Dec 18 08:00:00 2026 nginx: master process /usr/sbin/nginx
    201   200 www-data   2.0  0.5  33456   7200 S    Fri Dec 18 08:00:00 2026 nginx: worker process
    """

    func testRowsAreParsed() {
        let rows = ProcessListParser.parse(psOutput)
        XCTAssertEqual(rows.map(\.pid), [1, 100, 101, 200, 201])
        let nginx = rows[4]
        XCTAssertEqual(nginx.ppid, 200)
        XCTAssertEqual(nginx.user, "www-data")
        XCTAssertEqual(nginx.cpuPercent, 2.0)
        XCTAssertEqual(nginx.memoryPercent, 0.5)
        XCTAssertEqual(nginx.residentKB, 33456)
        XCTAssertEqual(nginx.elapsedSeconds, 7200)
        XCTAssertEqual(nginx.state, "S")
        XCTAssertEqual(nginx.startTag, "Fri Dec 18 08:00:00 2026")
        XCTAssertEqual(nginx.command, "nginx: worker process")
        XCTAssertFalse(nginx.isZombie)
    }

    func testPSRunsInTheCLocale() {
        // A comma decimal separator or a translated weekday would break the parse.
        XCTAssertTrue(ProcessListParser.listCommand.contains("LC_ALL=C ps"))
        XCTAssertTrue(ProcessCommands.kill(pid: 42, signal: .term, expectingStart: nil)?.contains("LC_ALL=C ps -o lstart=") ?? false)
    }

    func testDarwinEtimeRowsStillParse() {
        // BSD ps has no `etimes`; the fallback asks for `etime` ("[[dd-]hh:]mm:ss").
        let line = "  4242  1 kk  0.0  0.1  1234 2-03:15:07 Ss Sun Dec 16 05:00:00 2026 /usr/bin/thing --flag"
        let rows = ProcessListParser.parse(line)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].pid, 4242)
        XCTAssertEqual(rows[0].elapsedSeconds, 2 * 86400 + 3 * 3600 + 15 * 60 + 7)
        XCTAssertEqual(rows[0].command, "/usr/bin/thing --flag")
        XCTAssertEqual(rows[0].startTag, "Sun Dec 16 05:00:00 2026")
    }

    func testElapsedFormats() {
        XCTAssertEqual(ProcessListParser.parseElapsed("3600"), 3600)
        XCTAssertEqual(ProcessListParser.parseElapsed("03:15:07"), 3 * 3600 + 15 * 60 + 7)
        XCTAssertEqual(ProcessListParser.parseElapsed("05:07"), 307)
        XCTAssertEqual(ProcessListParser.parseElapsed("2-03:15:07"), 2 * 86400 + 3 * 3600 + 15 * 60 + 7)
        XCTAssertNil(ProcessListParser.parseElapsed("soon"))
        XCTAssertNil(ProcessListParser.parseElapsed("1:2:3:4"))
    }

    func testGarbageLinesAreSkipped() {
        let output = """
        PID PPID USER %CPU %MEM RSS ETIMES STAT STARTED COMMAND
        not a row
          12   1
        """
        XCTAssertTrue(ProcessListParser.parse(output).isEmpty)
    }

    func testTreeListsParentsBeforeChildren() {
        let rows = ProcessTree.rows(for: ProcessListParser.parse(psOutput))
        XCTAssertEqual(rows.map(\.process.pid), [1, 100, 101, 200, 201])
        XCTAssertEqual(rows.map(\.depth), [0, 1, 2, 1, 2])
        XCTAssertTrue(rows[0].hasChildren)
        XCTAssertFalse(rows[2].hasChildren)
        XCTAssertEqual(rows[1].process.command, "/usr/sbin/sshd -D")
    }

    func testSearchKeepsAncestors() {
        let processes = ProcessListParser.parse(psOutput)
        let rows = ProcessTree.rows(for: processes, matching: "nginx: worker")
        XCTAssertEqual(rows.map(\.process.pid), [1, 200, 201])
        XCTAssertEqual(rows.map(\.depth), [0, 1, 2])
        // A search that matches nothing returns nothing, not the whole tree.
        XCTAssertTrue(ProcessTree.rows(for: processes, matching: "definitely-not-here").isEmpty)
        // PID search works too.
        XCTAssertEqual(ProcessTree.rows(for: processes, matching: "101").map(\.process.pid), [1, 100, 101])
    }

    func testAParentCycleStillListsEveryProcess() {
        let a = ServerProcess(pid: 10, ppid: 11, user: "u", cpuPercent: 0, memoryPercent: 0, residentKB: 1, elapsedSeconds: 1, state: "S", startTag: "x", command: "a")
        let b = ServerProcess(pid: 11, ppid: 10, user: "u", cpuPercent: 0, memoryPercent: 0, residentKB: 1, elapsedSeconds: 1, state: "S", startTag: "x", command: "b")
        let rows = ProcessTree.rows(for: [a, b])
        XCTAssertEqual(Set(rows.map(\.process.pid)), [10, 11])
        XCTAssertEqual(rows.map(\.depth), [0, 1])
    }

    func testUptimeText() {
        XCTAssertEqual(ProcessFormat.uptime(0), "0s")
        XCTAssertEqual(ProcessFormat.uptime(45), "45s")
        XCTAssertEqual(ProcessFormat.uptime(60), "1m")
        XCTAssertEqual(ProcessFormat.uptime(3600), "1h")
        XCTAssertEqual(ProcessFormat.uptime(3660), "1h 1m")
        XCTAssertEqual(ProcessFormat.uptime(90_000), "1d 1h")
        XCTAssertEqual(ProcessFormat.uptime(-5), "0s")
    }

    // MARK: - Signals

    func testKillChecksTheStartTagFirst() {
        let command = ProcessCommands.kill(pid: 201, signal: .term, expectingStart: "Fri Dec  18 08:00:00 2026")
        XCTAssertNotNil(command)
        XCTAssertTrue(command?.contains("pid=201") ?? false)
        XCTAssertTrue(command?.contains("kill -TERM \"$pid\" 2>&1") ?? false)
        // The padded day is collapsed and quoted, so the comparison survives the shell.
        XCTAssertTrue(command?.contains("elif [ \"$have\" != 'Fri Dec 18 08:00:00 2026' ]; then echo TAMIO:CHANGED") ?? false)
        XCTAssertFalse(command?.contains("exit") ?? true, "a remote shell command must not exit the login shell")
    }

    func testKillWithoutAStartTagSkipsTheComparison() {
        let command = ProcessCommands.kill(pid: 42, signal: .kill, expectingStart: nil)
        XCTAssertTrue(command?.contains("kill -KILL \"$pid\"") ?? false)
        XCTAssertFalse(command?.contains("TAMIO:CHANGED") ?? true)
        // A start tag that could change the shell word is ignored, not interpolated.
        let hostile = ProcessCommands.kill(pid: 42, signal: .hup, expectingStart: "Fri Dec 18'; rm -rf /; '")
        XCTAssertFalse(hostile?.contains("rm -rf") ?? true)
    }

    func testInitAndNonsensePIDsAreRefused() {
        XCTAssertNil(ProcessCommands.kill(pid: 0, signal: .term, expectingStart: nil))
        XCTAssertNil(ProcessCommands.kill(pid: 1, signal: .kill, expectingStart: nil))
        XCTAssertNil(ProcessCommands.kill(pid: -5, signal: .term, expectingStart: nil))
    }

    func testKillOutcomes() {
        XCTAssertEqual(ProcessCommands.parseKillOutcome("TAMIO:SIGNALLED\n"), .killed)
        XCTAssertEqual(ProcessCommands.parseKillOutcome("TAMIO:GONE\n"), .gone)
        XCTAssertEqual(ProcessCommands.parseKillOutcome("TAMIO:CHANGED\n"), .changed)
        XCTAssertEqual(
            ProcessCommands.parseKillOutcome("kill: (201) - Operation not permitted\nTAMIO:SIGNAL_FAILED\n"),
            .failed("kill: (201) - Operation not permitted")
        )
    }

    func testNiceStaysInRange() {
        XCTAssertEqual(ProcessCommands.renice(pid: 201, nice: 5), "renice -n 5 -p 201 2>&1")
        XCTAssertEqual(ProcessCommands.renice(pid: 201, nice: -20), "renice -n -20 -p 201 2>&1")
        XCTAssertEqual(ProcessCommands.renice(pid: 201, nice: 19), "renice -n 19 -p 201 2>&1")
        XCTAssertNil(ProcessCommands.renice(pid: 201, nice: 20))
        XCTAssertNil(ProcessCommands.renice(pid: 201, nice: -21))
        XCTAssertNil(ProcessCommands.renice(pid: 1, nice: 5))
    }
}
