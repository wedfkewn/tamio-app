//
//  CronCommands.swift
//  TamioModule
//
//  Commands for the user's crontab and for systemd timers. The crontab is
//  written as one piece: the new text goes to a temporary file and
//  `crontab <file>` installs it atomically; before installing, the server's
//  current crontab checksum is compared with the one the view read, so a
//  schedule changed elsewhere in the meantime is reported instead of being
//  silently overwritten.
//

import Foundation

public enum CronCommands {
    /// One round trip that answers everything a save needs: the current
    /// crontab (or `crontab-none`, `crontab-error`) together with the
    /// checksum of exactly the text that was read, so the checksum cannot
    /// drift from the content (no second `crontab -l` call).
    ///
    /// `crontab-content cksum:<n>` + newline + the crontab, `crontab-none
    /// cksum:<n>` when the user has no crontab yet, `crontab-error` with the
    /// message for anything else (a failure to read is never "empty").
    public static let readCrontab =
        "out=$(LC_ALL=C crontab -l 2>&1); rc=$?; "
        + "if [ $rc -eq 0 ]; then sum=$(printf '%s' \"$out\" | cksum | awk '{print $1}'); printf 'crontab-content cksum:%s\\n%s' \"$sum\" \"$out\"; "
        + "elif printf '%s' \"$out\" | grep -qi 'no crontab'; then sum=$(printf '' | cksum | awk '{print $1}'); printf 'crontab-none cksum:%s\\n' \"$sum\"; "
        + "else printf 'crontab-error\\n%s' \"$out\"; fi"

    public static func isValidChecksum(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 20 && value.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// Installs `text` as the whole crontab. With `expecting`, the write is
    /// refused (`cron-changed`) when the server's crontab no longer has that
    /// checksum. Prints `cron-ok` or `cron-error` (with `cron-said:` lines
    /// carrying the CLI's own message).
    public static func write(_ text: String, expecting checksum: String? = nil) -> String {
        let body = text.isEmpty || text.hasSuffix("\n") ? text : text + "\n"
        var steps: [String] = []
        if let checksum, isValidChecksum(checksum) {
            steps.append(
                // Hashed the same way readCrontab hashed what it printed: the
                // command substitution strips the trailing newlines on both sides.
                "cur=$(LC_ALL=C crontab -l 2>/dev/null); cur=$(printf '%s' \"$cur\" | cksum | awk '{print $1}'); "
                + "if [ \"$cur\" != '\(checksum)' ]; then echo cron-changed; exit 0; fi"
            )
        }
        steps.append("tmp=$(mktemp 2>/dev/null) || { echo cron-error: no-temp; exit 0; }")
        steps.append("printf '%s' \(ShellQuote.single(body)) > \"$tmp\" || { rm -f \"$tmp\"; echo cron-error: write-failed; exit 0; }")
        steps.append("LC_ALL=C crontab \"$tmp\" > \"$tmp.out\" 2>&1; rc=$?")
        steps.append("sed 's/^/cron-said: /' \"$tmp.out\" 2>/dev/null; rm -f \"$tmp\" \"$tmp.out\"")
        steps.append("if [ $rc -eq 0 ]; then echo cron-ok; else echo cron-error; fi")
        return steps.joined(separator: "; ")
    }

    /// `systemctl list-timers --all`: NEXT, LEFT, LAST, PASSED, UNIT, ACTIVATES.
    public static let listTimers = "LC_ALL=C systemctl list-timers --all --no-legend --no-pager 2>&1"

    /// A numeric UTC offset such as "+0800"; cron fires on the server's clock.
    public static let utcOffset = "date +%z"
}
