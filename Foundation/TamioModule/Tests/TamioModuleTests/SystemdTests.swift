//
//  SystemdTests.swift
//  TamioModuleTests
//
//  The systemd service manager: what systemctl and journalctl print, the
//  commands built from a unit name, and "unknown is not missing".
//

import XCTest
import NSRemoteShell
@testable import TamioModule

final class SystemdTests: XCTestCase {
    private let unitsOutput = """
    ssh.service              loaded active running OpenBSD Secure Shell server
    cron.service             loaded failed failed  Regular background program processing daemon
    systemd-journald.service loaded active running Journal Service
    ● broken.service         loaded failed failed  A unit from an older systemctl
    not-found.service        not-found inactive dead not-found.service

    LOAD   = Reflects whether the unit definition was properly loaded.
    To show all installed unit files use 'systemctl list-unit-files'.
    """

    func testUnitsAreParsedWithStateAndSummary() {
        let units = SystemdParser.parseUnits(unitsOutput)
        XCTAssertEqual(units.map(\.name), ["ssh.service", "cron.service", "systemd-journald.service", "broken.service", "not-found.service"])
        let ssh = units[0]
        XCTAssertEqual(ssh.loadState, "loaded")
        XCTAssertEqual(ssh.activeState, "active")
        XCTAssertEqual(ssh.subState, "running")
        XCTAssertEqual(ssh.summary, "OpenBSD Secure Shell server")
        XCTAssertTrue(ssh.isRunning)
        XCTAssertFalse(ssh.isFailed)

        let cron = units[1]
        XCTAssertTrue(cron.isFailed)
        XCTAssertFalse(cron.isRunning)
        XCTAssertEqual(cron.summary, "Regular background program processing daemon")

        // The bullet is not part of the unit name.
        XCTAssertEqual(units[3].name, "broken.service")
        XCTAssertTrue(units[3].isFailed)
        // not-found units are listed but cannot be acted on.
        XCTAssertFalse(units[4].isLoaded)
    }

    func testUnitFileStates() {
        let output = """
        ssh.service enabled enabled
        cron.service disabled enabled
        getty@.service enabled enabled
        """
        let states = SystemdParser.parseUnitFileStates(output)
        XCTAssertEqual(states["ssh.service"], "enabled")
        XCTAssertEqual(states["cron.service"], "disabled")
        XCTAssertEqual(states["getty@.service"], "enabled")
    }

    func testUnitNames() {
        XCTAssertTrue(SystemdParser.looksLikeUnitName("ssh.service"))
        XCTAssertTrue(SystemdParser.looksLikeUnitName("getty@tty1.service"))
        XCTAssertFalse(SystemdParser.looksLikeUnitName("To"))
        XCTAssertFalse(SystemdParser.looksLikeUnitName("ssh.service."))
        XCTAssertFalse(SystemdParser.looksLikeUnitName(".service"))
        // Characters that could never be a unit name are refused by the command builder.
        XCTAssertFalse(SystemdCommands.isValidUnitName("-H evil.service"))
        XCTAssertFalse(SystemdCommands.isValidUnitName("ssh.service; rm -rf /"))
        XCTAssertFalse(SystemdCommands.isValidUnitName("ssh service"))
        XCTAssertNil(SystemdCommands.start("ssh.service; rm -rf /"))
        XCTAssertNil(SystemdCommands.stop("-m.service"))
        XCTAssertNil(SystemdCommands.restart("ssh.service\nid"))
    }

    func testCommandsQuoteAValidUnitName() {
        XCTAssertEqual(SystemdCommands.start("ssh.service"), "systemctl start 'ssh.service' 2>&1")
        XCTAssertEqual(SystemdCommands.stop("ssh.service"), "systemctl stop 'ssh.service' 2>&1")
        XCTAssertEqual(SystemdCommands.restart("ssh.service"), "systemctl restart 'ssh.service' 2>&1")
        XCTAssertEqual(SystemdCommands.reload("ssh.service"), "systemctl reload 'ssh.service' 2>&1")
        XCTAssertEqual(SystemdCommands.enable("ssh.service"), "systemctl enable 'ssh.service' 2>&1")
        XCTAssertEqual(SystemdCommands.disable("ssh.service"), "systemctl disable 'ssh.service' 2>&1")
        XCTAssertEqual(SystemdCommands.isEnabled("ssh.service"), "systemctl is-enabled 'ssh.service' 2>&1")
        XCTAssertTrue(SystemdCommands.listUnits.contains("--type=service"))
        XCTAssertTrue(SystemdCommands.listUnits.contains("--no-pager"))
        XCTAssertTrue(SystemdCommands.detect.contains("/run/systemd/system"))
    }

    func testJournalCommand() {
        XCTAssertEqual(
            SystemdCommands.journal(unit: "nginx.service"),
            "journalctl -u 'nginx.service' -n 200 --no-pager -o json 2>&1"
        )
        let filtered = SystemdCommands.journal(unit: "nginx.service", lines: 50, minimumPriority: .error, since: "1 hour ago", grep: "timeout")
        XCTAssertEqual(
            filtered,
            "journalctl -u 'nginx.service' -n 50 --no-pager -o json -p err --since '1 hour ago' --grep 'timeout' 2>&1"
        )
        // A single quote in a search term cannot close the shell word.
        XCTAssertTrue(SystemdCommands.journal(unit: "nginx.service", grep: "x'; id; '")?.contains("'x'\\''; id; '\\'''") ?? false)
        XCTAssertNil(SystemdCommands.journal(unit: "not a unit"))
        // Lines are clamped to a sane range.
        XCTAssertTrue(SystemdCommands.journal(unit: "nginx.service", lines: 0)?.contains("-n 1 ") ?? false)
        XCTAssertTrue(SystemdCommands.journal(unit: "nginx.service", lines: 1_000_000)?.contains("-n 5000 ") ?? false)
    }

    func testJournalJSONLines() {
        let output = """
        {"__REALTIME_TIMESTAMP":"1766000000000000","PRIORITY":"3","SYSLOG_IDENTIFIER":"sshd","_PID":"1234","_SYSTEMD_UNIT":"ssh.service","MESSAGE":"error: no matching host key type"}
        {"__REALTIME_TIMESTAMP":"1766000001000000","PRIORITY":"6","SYSLOG_IDENTIFIER":"nginx","_PID":4321,"MESSAGE":"GET /index.html 200"}
        {"__REALTIME_TIMESTAMP":"1766000002000000","PRIORITY":"7","MESSAGE":[104,105,32,255,33]}
        not json at all
        """
        let entries = SystemdParser.parseJournalJSON(output)
        XCTAssertEqual(entries.count, 3)

        let first = entries[0]
        XCTAssertEqual(first.identifier, "sshd")
        XCTAssertEqual(first.pid, 1234)
        XCTAssertEqual(first.priority, .error)
        XCTAssertEqual(first.unit, "ssh.service")
        XCTAssertEqual(first.message, "error: no matching host key type")
        XCTAssertEqual(first.timestamp, Date(timeIntervalSince1970: 1_766_000_000))
        XCTAssertTrue(first.priority?.isProblem ?? false)

        let second = entries[1]
        XCTAssertEqual(second.pid, 4321)
        XCTAssertEqual(second.priority, .info)
        XCTAssertNil(second.unit)
        XCTAssertFalse(second.priority?.isProblem ?? true)

        // A message that is not UTF-8 arrives as bytes; bad bytes are replaced, not dropped.
        let third = entries[2]
        XCTAssertEqual(third.priority, .debug)
        XCTAssertEqual(third.message, "hi \u{FFFD}!")
    }

    func testAvailabilityUnknownIsNotMissing() {
        XCTAssertEqual(SystemdParser.parseAvailability("systemd 255 (255.4-1ubuntu8)"), .available(version: "255"))
        XCTAssertEqual(SystemdParser.parseAvailability("systemd 252 (252.22-1~deb12u1)\n"), .available(version: "252"))
        XCTAssertEqual(SystemdParser.parseAvailability("systemd-missing\n"), .missing)
        XCTAssertEqual(SystemdParser.parseAvailability(""), .unknown)
        XCTAssertEqual(SystemdParser.parseAvailability("bash: systemctl: command not found"), .unknown)
        XCTAssertEqual(SystemdParser.parseAvailability("Welcome to Ubuntu"), .unknown)
        XCTAssertFalse(SystemdAvailability.unknown.isAvailable)
        XCTAssertEqual(SystemdAvailability.available(version: "255").version, "255")
    }

    func testAnUnconnectedShellAnswersUnknown() {
        let controller = SystemdController(shell: NSRemoteShell())
        XCTAssertEqual(controller.availability(), .unknown)
        XCTAssertTrue(controller.units().isEmpty)
        XCTAssertNil(controller.journal(unit: "ssh.service"), "an unanswered journal is unknown, not empty")
        XCTAssertNil(controller.start("ssh.service"))
        XCTAssertNil(controller.status("ssh.service"))
    }

    func testPriorityNames() {
        XCTAssertEqual(JournalPriority.error.name, "err")
        XCTAssertEqual(JournalPriority.critical.name, "crit")
        XCTAssertEqual(JournalPriority.warning.name, "warning")
        XCTAssertEqual(JournalPriority(number: "3"), .error)
        XCTAssertNil(JournalPriority(number: "9"))
        XCTAssertNil(JournalPriority(number: "nope"))
    }
}
