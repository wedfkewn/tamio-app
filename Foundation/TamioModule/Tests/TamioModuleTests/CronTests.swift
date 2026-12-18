//
//  CronTests.swift
//  TamioModuleTests
//
//  Crontab schedules and documents: parsing five fields and macros,
//  next-run times in the server's time zone, a crontab that round-trips
//  every line it did not edit, and a write that refuses to overwrite a
//  crontab changed elsewhere.
//

import XCTest
import NSRemoteShell
@testable import TamioModule

final class CronTests: XCTestCase {
    private let utc8 = TimeZone(secondsFromGMT: 8 * 3600)!

    private func date(_ text: String, zone: TimeZone? = nil) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = zone ?? utc8
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.date(from: text)!
    }

    private func text(_ date: Date, zone: TimeZone? = nil) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = zone ?? utc8
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }

    // MARK: - Expressions

    func testStepsRangesListsAndNames() {
        XCTAssertEqual(CronExpression("*/5 * * * *")?.minute.values, Set(stride(from: 0, through: 55, by: 5)))
        XCTAssertEqual(CronExpression("*/5 * * * *")?.canonical, "*/5 * * * *")
        XCTAssertEqual(CronExpression("1-5 * * * *")?.minute.values, [1, 2, 3, 4, 5])
        XCTAssertEqual(CronExpression("1-5 * * * *")?.canonical, "1-5 * * * *")
        XCTAssertEqual(CronExpression("1,3,5 * * * *")?.minute.values, [1, 3, 5])
        XCTAssertEqual(CronExpression("1,3,5 * * * *")?.canonical, "1,3,5 * * * *")
        XCTAssertEqual(CronExpression("0-30/10 * * * *")?.minute.values, [0, 10, 20, 30])
        XCTAssertEqual(CronExpression("0-30/10 * * * *")?.canonical, "0-30/10 * * * *")
        XCTAssertEqual(CronExpression("5/15 * * * *")?.minute.values, [5, 20, 35, 50])
        XCTAssertEqual(CronExpression("5/15 * * * *")?.canonical, "5/15 * * * *")
        XCTAssertEqual(CronExpression("10-20 * * * *")?.minute.values, Set(10 ... 20))
        XCTAssertEqual(CronExpression("0 0 * * 7")?.dayOfWeek.values, [0], "7 is Sunday, the same as 0")
        XCTAssertEqual(CronExpression("0 0 * * mon")?.dayOfWeek.values, [1])
        XCTAssertEqual(CronExpression("0 0 1 jan *")?.month.values, [1])
        XCTAssertEqual(CronExpression("0 0 * * 1-5")?.dayOfWeek.values, [1, 2, 3, 4, 5])
        XCTAssertEqual(CronExpression("0 0 * * 1-5")?.canonical, "0 0 * * 1-5")
    }

    func testWhatCronWouldRejectIsNil() {
        XCTAssertNil(CronExpression(""))
        XCTAssertNil(CronExpression("   "))
        XCTAssertNil(CronExpression("* * * *"), "four fields")
        XCTAssertNil(CronExpression("* * * * * *"), "six fields")
        XCTAssertNil(CronExpression("60 * * * *"))
        XCTAssertNil(CronExpression("* 24 * * *"))
        XCTAssertNil(CronExpression("* * 0 * *"))
        XCTAssertNil(CronExpression("* * * 13 *"))
        XCTAssertNil(CronExpression("* * * * 8"))
        XCTAssertNil(CronExpression("*/0 * * * *"))
        XCTAssertNil(CronExpression("5-1 * * * *"), "a reversed range")
        XCTAssertNil(CronExpression("1,,2 * * * *"))
        XCTAssertNil(CronExpression("mon * * * *"), "a name in a numeric field")
        XCTAssertNil(CronExpression("0 0 * foo *"))
        XCTAssertNil(CronExpression("@reboot"), "no schedule to preview")
        XCTAssertNil(CronExpression("@nope"))
    }

    func testMacros() {
        XCTAssertEqual(CronExpression("@daily")?.macro, "@daily")
        XCTAssertEqual(CronExpression("@daily")?.canonical, "@daily")
        XCTAssertEqual(CronExpression("@daily")?.minute.values, [0])
        XCTAssertEqual(CronExpression("@daily")?.hour.values, [0])
        XCTAssertEqual(CronExpression("@hourly")?.minute.values, [0])
        XCTAssertEqual(CronExpression("@hourly")?.hour.values, Set(0 ... 23))
        XCTAssertEqual(CronExpression("@weekly")?.dayOfWeek.values, [0])
        XCTAssertEqual(CronExpression("@monthly")?.dayOfMonth.values, [1])
        XCTAssertEqual(CronExpression("@yearly")?.month.values, [1])
        XCTAssertEqual(CronExpression("@annually")?.canonical, "@annually")
        // @daily computes the same next run as "0 0 * * *".
        let after = date("2026-12-18 23:59:00")
        XCTAssertEqual(CronExpression("@daily")?.nextDate(after: after, timeZone: utc8), CronExpression("0 0 * * *")?.nextDate(after: after, timeZone: utc8))
    }

    // MARK: - Next run

    func testNextRunIsStrictlyAfterAndMinuteAccurate() {
        let every = CronExpression("* * * * *")!
        XCTAssertEqual(text(every.nextDate(after: date("2026-12-18 10:00:30"), timeZone: utc8)!), "2026-12-18 10:01:00")
        // 10:00:59 is still before 10:01, not after it.
        XCTAssertEqual(text(every.nextDate(after: date("2026-12-18 10:00:59"), timeZone: utc8)!), "2026-12-18 10:01:00")
        XCTAssertEqual(text(every.nextDate(after: date("2026-12-18 10:00:00"), timeZone: utc8)!), "2026-12-18 10:01:00")
        XCTAssertEqual(text(CronExpression("*/5 * * * *")!.nextDate(after: date("2026-12-18 10:00:00"), timeZone: utc8)!), "2026-12-18 10:05:00")
        XCTAssertEqual(text(CronExpression("*/5 * * * *")!.nextDate(after: date("2026-12-18 10:05:00"), timeZone: utc8)!), "2026-12-18 10:10:00")
    }

    func testNextRunCrossesMidnightMonthsAndWeekdays() {
        let daily = CronExpression("@daily")!
        XCTAssertEqual(text(daily.nextDate(after: date("2026-12-18 23:59:00"), timeZone: utc8)!), "2026-12-19 00:00:00")
        XCTAssertEqual(text(daily.nextDate(after: date("2026-12-31 23:59:00"), timeZone: utc8)!), "2027-01-01 00:00:00")
        // 2026-12-18 is a Friday; the next Sunday 03:00 is the 20th.
        XCTAssertEqual(text(CronExpression("0 3 * * 0")!.nextDate(after: date("2026-12-18 12:00:00"), timeZone: utc8)!), "2026-12-20 03:00:00")
        XCTAssertEqual(text(CronExpression("30 3 * * *")!.nextDate(after: date("2026-12-18 03:29:59"), timeZone: utc8)!), "2026-12-18 03:30:00")
        XCTAssertEqual(text(CronExpression("30 3 * * *")!.nextDate(after: date("2026-12-18 03:30:00"), timeZone: utc8)!), "2026-12-19 03:30:00")
    }

    func testDayOfMonthAndWeekdayFollowVixieCron() {
        // Both restricted: either day matches. 2026-12-18 is a Friday.
        let or = CronExpression("0 0 1 * mon")!
        XCTAssertEqual(text(or.nextDate(after: date("2026-12-18 12:00:00"), timeZone: utc8)!), "2026-12-21 00:00:00", "Monday the 21st comes before the 1st")
        // Only dom restricted: dom decides.
        XCTAssertEqual(text(CronExpression("0 0 25 * *")!.nextDate(after: date("2026-12-18 12:00:00"), timeZone: utc8)!), "2026-12-25 00:00:00")
        // A date that never exists has no next run.
        XCTAssertNil(CronExpression("0 0 30 2 *")!.nextDate(after: date("2026-12-18 12:00:00"), timeZone: utc8))
    }

    func testNextRunUsesTheServerTimeZone() {
        let after = date("2026-12-18 12:00:00")
        let expression = CronExpression("0 3 * * *")!
        // 03:00 in UTC+8 is 19:00 UTC the evening before; 03:00 UTC is 11:00 in UTC+8.
        let inShanghai = expression.nextDate(after: after, timeZone: utc8)!
        let inUTC = expression.nextDate(after: after, timeZone: TimeZone(secondsFromGMT: 0)!)!
        XCTAssertEqual(text(inShanghai, zone: utc8), "2026-12-19 03:00:00")
        XCTAssertEqual(text(inUTC, zone: utc8), "2026-12-19 11:00:00")
        XCTAssertNotEqual(inShanghai, inUTC)
    }

    func testBuildersStayInRange() {
        XCTAssertEqual(CronExpression.everyMinutes(1)?.canonical, "* * * * *")
        XCTAssertEqual(CronExpression.everyMinutes(15)?.canonical, "*/15 * * * *")
        XCTAssertNil(CronExpression.everyMinutes(0))
        XCTAssertNil(CronExpression.everyMinutes(60))
        XCTAssertEqual(CronExpression.hourly(minute: 30)?.canonical, "30 * * * *")
        XCTAssertEqual(CronExpression.daily(hour: 3, minute: 30)?.canonical, "30 3 * * *")
        XCTAssertNil(CronExpression.daily(hour: 24))
        XCTAssertEqual(CronExpression.weekly(weekday: 1, hour: 4)?.canonical, "0 4 * * 1")
        XCTAssertNil(CronExpression.weekly(weekday: 7, hour: 4))
        XCTAssertEqual(CronExpression.monthly(day: 1, hour: 0)?.canonical, "0 0 1 * *")
        XCTAssertNil(CronExpression.monthly(day: 32, hour: 0))
    }

    // MARK: - Crontab documents

    private let sample = """
    # my jobs
    SHELL=/bin/bash
    MAILTO=me@example.com
    0 3 * * * /usr/local/bin/backup.sh
    */5 * * * * cd /srv && ./check.sh

    @daily /usr/bin/logrotate /etc/logrotate.conf
    """

    func testCrontabIsReadAndRoundTripsUnchanged() {
        let document = CrontabDocument(text: sample)
        XCTAssertEqual(document.entries.count, 3)
        XCTAssertEqual(document.entries[0].command, "/usr/local/bin/backup.sh")
        XCTAssertEqual(document.entries[0].scheduleText, "0 3 * * *")
        XCTAssertEqual(document.entries[1].scheduleText, "*/5 * * * *", "the schedule is kept as written")
        XCTAssertEqual(document.entries[1].command, "cd /srv && ./check.sh")
        XCTAssertEqual(document.entries[2].expression.macro, "@daily")
        XCTAssertEqual(document.entries[1].index, 4)
        XCTAssertTrue(document.entries.allSatisfy(\.enabled))
        // Every line, including comments, env lines and the blank line, comes back as read.
        XCTAssertEqual(document.text, sample + "\n")
        XCTAssertTrue(CrontabDocument(text: document.text).text == document.text, "a second pass changes nothing")
    }

    func testUnusualSpacingAndUnknownLinesAreKeptVerbatim() {
        let odd = "  0   4 *  *  *   /bin/true\nnot a schedule line\n@reboot /usr/local/bin/warm.sh\n"
        let document = CrontabDocument(text: odd)
        XCTAssertEqual(document.entries.count, 1)
        XCTAssertEqual(document.entries[0].command, "/bin/true")
        // @reboot cannot be previewed and is not offered as an editable entry.
        XCTAssertEqual(document.text, odd)
    }

    func testAddingEditingDisablingAndRemoving() {
        let document = CrontabDocument(text: sample)

        let added = document.adding(schedule: "0 5 * * *", command: "/bin/echo hi")
        XCTAssertEqual(added?.entries.count, 4)
        XCTAssertTrue(added?.text.hasSuffix("0 5 * * * /bin/echo hi\n") ?? false)
        XCTAssertTrue(added?.text.contains("SHELL=/bin/bash") ?? false)
        XCTAssertNil(document.adding(schedule: "nope", command: "x"), "an invalid schedule is not added")
        XCTAssertNil(document.adding(schedule: "0 5 * * *", command: ""))
        XCTAssertNil(document.adding(schedule: "0 5 * * *", command: "a\nb"), "a newline would become a second crontab line")
        XCTAssertNil(document.adding(schedule: "0 5 * * *", command: "a\rb"))

        let replaced = document.replacing(at: 3, schedule: "30 2 * * *", command: "/usr/local/bin/backup.sh --fast")
        XCTAssertEqual(replaced?.entries[0].scheduleText, "30 2 * * *")
        XCTAssertTrue(replaced?.text.contains("30 2 * * * /usr/local/bin/backup.sh --fast\n") ?? false)
        XCTAssertTrue(replaced?.text.contains("# my jobs") ?? false)
        XCTAssertNil(document.replacing(at: 0, schedule: "0 3 * * *", command: "x"), "a comment is not an entry")
        XCTAssertNil(document.replacing(at: 3, schedule: "bad", command: "x"))

        let disabled = document.settingEnabled(false, at: 3)
        XCTAssertEqual(disabled?.entries[0].enabled, false)
        XCTAssertTrue(disabled?.text.contains("# tamio-disabled: 0 3 * * * /usr/local/bin/backup.sh") ?? false)
        // A disabled line survives a save and reload, and can be switched back on.
        let reloaded = CrontabDocument(text: disabled?.text ?? "")
        XCTAssertEqual(reloaded.entries.count, 3)
        XCTAssertEqual(reloaded.entries[0].enabled, false)
        XCTAssertEqual(reloaded.entries[0].command, "/usr/local/bin/backup.sh")
        XCTAssertEqual(reloaded.settingEnabled(true, at: 3)?.text, document.text)
        XCTAssertNil(document.settingEnabled(true, at: 3), "already enabled: nothing to do")
        XCTAssertNil(document.settingEnabled(false, at: 0), "a comment cannot be disabled")

        let removed = document.removing(at: 4)
        XCTAssertEqual(removed?.entries.count, 2)
        XCTAssertFalse(removed?.text.contains("check.sh") ?? true)
        XCTAssertNil(document.removing(at: 0))
        XCTAssertNil(document.removing(at: 99))
    }

    func testNextRunSkipsDisabledEntriesAndPicksTheEarliest() {
        let document = CrontabDocument(text: sample)
        let after = date("2026-12-18 02:59:00")
        let next = document.nextRun(after: after, timeZone: utc8)
        XCTAssertEqual(next?.entry.command, "/usr/local/bin/backup.sh")
        XCTAssertEqual(text(next!.date), "2026-12-18 03:00:00")

        let paused = document.settingEnabled(false, at: 3)!
        let nextWhenPaused = paused.nextRun(after: after, timeZone: utc8)
        XCTAssertTrue(nextWhenPaused?.entry.command.contains("check.sh") ?? false, "a disabled line does not fire")
        XCTAssertEqual(text(nextWhenPaused!.date), "2026-12-18 03:00:00")

        let nothing = CrontabDocument().nextRun(after: after, timeZone: utc8)
        XCTAssertNil(nothing)
    }

    // MARK: - Parsers

    func testCrontabReadAnswers() {
        XCTAssertEqual(CronParser.parseCrontabRead("crontab-none cksum:4294967295\n"), .none(checksum: "4294967295"))
        XCTAssertEqual(CronParser.parseCrontabRead("crontab-content cksum:123456\n0 3 * * * /bin/x"), .content("0 3 * * * /bin/x", checksum: "123456"))
        // Content and checksum arrive in one answer; a missing checksum is nil, not guessed.
        XCTAssertEqual(CronParser.parseCrontabRead("crontab-none\n"), .none(checksum: nil))
        XCTAssertEqual(CronParser.parseCrontabRead("crontab-content\n0 3 * * * /bin/x"), .content("0 3 * * * /bin/x", checksum: nil))
        XCTAssertEqual(CronParser.parseCrontabRead("crontab-content"), .content("", checksum: nil))
        // A broken or forged checksum field is dropped, never trusted.
        XCTAssertEqual(CronParser.parseCrontabRead("crontab-content cksum:12;rm\nx"), .content("x", checksum: nil))
        XCTAssertEqual(CronParser.parseCrontabRead("crontab-error\ncrontab: permission denied"), .failed("crontab: permission denied"))
        // An empty answer is a failure, never "no crontab": an empty document
        // saved back would wipe the real crontab.
        XCTAssertEqual(CronParser.parseCrontabRead(""), .failed("no answer from crontab"))
        XCTAssertEqual(CronParser.parseCrontabRead("garbage"), .failed("garbage"))
    }

    func testWriteResultAnswers() {
        XCTAssertEqual(CronParser.parseWriteResult("cron-ok\n"), .ok)
        XCTAssertEqual(CronParser.parseWriteResult("cron-changed\n"), .changed)
        XCTAssertEqual(CronParser.parseWriteResult("cron-said: crontab: bad minute\ncron-error\n"), .failed("crontab: bad minute"))
        XCTAssertEqual(CronParser.parseWriteResult("cron-error: no-temp\n"), .failed("no-temp"))
        XCTAssertEqual(CronParser.parseWriteResult(""), .unknown)
        XCTAssertEqual(CronParser.parseWriteResult("something else"), .unknown)
    }

    func testWriteCommandIsAtomicAndChecksTheChecksum() {
        let command = CronCommands.write("0 3 * * * /bin/x\n", expecting: "12345")
        XCTAssertTrue(command.contains("!= '12345'"), "the current crontab is compared with the one that was read")
        XCTAssertTrue(command.contains("echo cron-changed"))
        XCTAssertTrue(command.contains("mktemp"), "the new crontab goes to a temporary file first")
        XCTAssertTrue(command.contains("crontab \"$tmp\""), "crontab installs the whole file atomically")
        XCTAssertTrue(command.contains("echo cron-ok"))
        XCTAssertTrue(command.contains("echo cron-error"))
        // The read command carries the checksum of what it printed, and the
        // write compares against that same number in one round trip.
        XCTAssertTrue(CronCommands.readCrontab.contains("crontab-content cksum:%s"))
        XCTAssertTrue(CronCommands.readCrontab.contains("crontab-none cksum:%s"))
        XCTAssertTrue(command.contains("cur=$(LC_ALL=C crontab -l 2>/dev/null)"))
        XCTAssertTrue(command.contains("printf '%s' \"$cur\" | cksum"))
        XCTAssertTrue(command.contains("rm -f \"$tmp\""), "the temporary file is removed on every path")

        // A quote in a command cannot leave the single-quoted word.
        XCTAssertTrue(CronCommands.write("0 3 * * * echo 'hi'\n").contains("'0 3 * * * echo '\\''hi'\\''"))
        // A hostile checksum is ignored, not pasted into the script.
        let hostile = CronCommands.write("x\n", expecting: "12; rm -rf /")
        XCTAssertFalse(hostile.contains("rm -rf"))
        XCTAssertFalse(hostile.contains("cron-changed"))
        // The text always ends in a newline: cron ignores a last line that has none.
        XCTAssertTrue(CronCommands.write("x").contains("'x\n'"))
        XCTAssertTrue(CronCommands.isValidChecksum("1234567890"))
        XCTAssertFalse(CronCommands.isValidChecksum(""))
        XCTAssertFalse(CronCommands.isValidChecksum("12 34"))
        XCTAssertTrue(CronCommands.readCrontab.contains("no crontab"))
        XCTAssertTrue(CronCommands.listTimers.contains("list-timers"))
    }

    func testUTCOffsetParsing() {
        XCTAssertEqual(CronParser.parseUTCOffset("+0800\n")?.secondsFromGMT(), 8 * 3600)
        XCTAssertEqual(CronParser.parseUTCOffset("-0530")?.secondsFromGMT(), -(5 * 3600 + 30 * 60))
        XCTAssertEqual(CronParser.parseUTCOffset("+0000")?.secondsFromGMT(), 0)
        XCTAssertNil(CronParser.parseUTCOffset("UTC"))
        XCTAssertNil(CronParser.parseUTCOffset(""))
        XCTAssertNil(CronParser.parseUTCOffset("+2500"))
    }

    func testTimerRowsAreParsed() {
        let output = """
        Thu 2026-12-18 10:00:00 CST  1h 20min left  Thu 2026-12-18 09:00:00 CST  20min ago  logrotate.timer  logrotate.service
        -                            -              -                            -           my.timer         my.service
        n/a                          n/a            n/a                          n/a         fstrim.timer     fstrim.service
        System has not been booted with systemd as init system (PID 1). Can't operate.
        """
        let timers = CronParser.parseTimers(output, timeZone: utc8)
        XCTAssertEqual(timers.map(\.unit), ["logrotate.timer", "my.timer", "fstrim.timer"])
        XCTAssertEqual(timers[0].activates, "logrotate.service")
        XCTAssertEqual(timers[0].next.map { text($0) }, "2026-12-18 10:00:00")
        XCTAssertEqual(timers[0].last.map { text($0) }, "2026-12-18 09:00:00")
        // A dash is "not scheduled", n/a is unknown: both nil, never a made-up date.
        XCTAssertNil(timers[1].next)
        XCTAssertNil(timers[1].last)
        XCTAssertNil(timers[2].next)
        XCTAssertTrue(CronParser.parseTimers("", timeZone: utc8).isEmpty)
    }

    // MARK: - Controller

    func testAnUnconnectedShellAnswersNil() {
        let controller = CronController(shell: NSRemoteShell())
        XCTAssertNil(controller.crontab(), "an unreadable crontab is not an empty one")
        XCTAssertEqual(controller.write(CrontabDocument(), expecting: nil), CronWriteResult.unknown)
        XCTAssertNil(controller.serverTimeZone())
        XCTAssertNil(controller.timers(timeZone: utc8))
        XCTAssertNil(controller.startTimer("logrotate.timer"))
        XCTAssertNil(controller.stopTimer("logrotate.timer"))
        XCTAssertNil(controller.enableTimer("logrotate.timer"))
        XCTAssertNil(controller.disableTimer("logrotate.timer"))
    }
}
