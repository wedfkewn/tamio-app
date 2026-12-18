//
//  CronExpression.swift
//  TamioModule
//
//  A crontab schedule: five fields (minute hour day-of-month month
//  day-of-week) or one of the @daily style macros, parsed and evaluated in
//  Swift. `nextDate(after:timeZone:)` works in the *server's* time zone —
//  cron runs on the server's clock, so a Mac in another zone would show
//  the wrong next run.
//

import Foundation

public struct CronField: Equatable, Sendable {
    public let values: Set<Int>
    public let min: Int
    public let max: Int
    public let isWildcard: Bool

    public func matches(_ value: Int) -> Bool { values.contains(value) }
}

public struct CronExpression: Equatable, Sendable {
    public let minute: CronField
    public let hour: CronField
    public let dayOfMonth: CronField
    public let month: CronField
    public let dayOfWeek: CronField
    /// The macro as written ("@daily"), nil for a five-field expression.
    public let macro: String?
    /// The text the expression was parsed from, trimmed.
    public let source: String

    public static let macros: [String: String] = [
        "@yearly": "0 0 1 1 *",
        "@annually": "0 0 1 1 *",
        "@monthly": "0 0 1 * *",
        "@weekly": "0 0 * * 0",
        "@daily": "0 0 * * *",
        "@midnight": "0 0 * * *",
        "@hourly": "0 * * * *",
    ]

    // MARK: - Parsing

    /// nil for anything cron would not accept: wrong number of fields, a
    /// value outside its range, a reversed range, a zero step, @reboot
    /// (which has no schedule) or an unknown name.
    public init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var fieldsText: String
        if trimmed.hasPrefix("@") {
            let name = trimmed.lowercased()
            guard let expanded = Self.macros[name] else { return nil }
            macro = name
            fieldsText = expanded
        } else {
            macro = nil
            fieldsText = trimmed
        }
        let fields = fieldsText.split(whereSeparator: \.isWhitespace).map(String.init)
        guard fields.count == 5,
              let minute = Self.parseField(fields[0], range: 0 ... 59),
              let hour = Self.parseField(fields[1], range: 0 ... 23),
              let dayOfMonth = Self.parseField(fields[2], range: 1 ... 31),
              let month = Self.parseField(fields[3], range: 1 ... 12, names: Self.monthNames),
              let dayOfWeek = Self.parseField(fields[4], range: 0 ... 7, names: Self.weekdayNames)
        else { return nil }
        self.minute = minute
        self.hour = hour
        self.dayOfMonth = dayOfMonth
        self.month = month
        // cron accepts 7 as Sunday; 0 is the same day.
        self.dayOfWeek = CronField(
            values: Set(dayOfWeek.values.map { $0 == 7 ? 0 : $0 }),
            min: 0,
            max: 6,
            isWildcard: dayOfWeek.isWildcard
        )
        source = trimmed
    }

    static let monthNames = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    static let weekdayNames = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]

    static func parseField(_ text: String, range: ClosedRange<Int>, names: [String] = []) -> CronField? {
        let wildcard = text == "*"
        var values: Set<Int> = []
        for item in text.split(separator: ",", omittingEmptySubsequences: false) {
            guard let parsed = parseItem(String(item), range: range, names: names) else { return nil }
            values.formUnion(parsed)
        }
        guard !values.isEmpty else { return nil }
        return CronField(values: values, min: range.lowerBound, max: range.upperBound, isWildcard: wildcard)
    }

    private static func parseItem(_ item: String, range: ClosedRange<Int>, names: [String]) -> Set<Int>? {
        guard !item.isEmpty else { return nil }
        let stepSplit = item.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard stepSplit.count <= 2 else { return nil }
        let base = stepSplit[0]
        var step = 1
        if stepSplit.count == 2 {
            guard let value = Int(stepSplit[1]), value > 0 else { return nil }
            step = value
        }
        var lower: Int
        var upper: Int
        if base == "*" {
            lower = range.lowerBound
            upper = range.upperBound
        } else if base.contains("-") {
            let bounds = base.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard bounds.count == 2, let low = value(bounds[0], names: names), let high = value(bounds[1], names: names),
                  range.contains(low), range.contains(high), low <= high
            else { return nil }
            lower = low
            upper = high
        } else {
            guard let single = value(base, names: names), range.contains(single) else { return nil }
            lower = single
            // "5/15" means from 5 to the end of the range in steps of 15.
            upper = stepSplit.count == 2 ? range.upperBound : single
        }
        guard step <= range.upperBound - range.lowerBound + 1 else { return nil }
        var result: Set<Int> = []
        var current = lower
        while current <= upper {
            result.insert(current)
            current += step
        }
        return result
    }

    private static func value(_ text: String, names: [String]) -> Int? {
        if let number = Int(text) { return number }
        let lower = text.lowercased()
        if let index = names.firstIndex(of: lower) {
            return names == weekdayNames ? index : index + 1
        }
        return nil
    }

    // MARK: - Writing

    /// The five fields as cron text with wildcards kept as `*`; macros stay
    /// as written.
    public var canonical: String {
        if let macro { return macro }
        return [Self.render(minute), Self.render(hour), Self.render(dayOfMonth), Self.render(month), Self.render(dayOfWeek)]
            .joined(separator: " ")
    }

    private static func render(_ field: CronField) -> String {
        if field.isWildcard { return "*" }
        let sorted = field.values.sorted()
        guard !sorted.isEmpty else { return "*" }
        // A run of three or more consecutive numbers reads better as a range.
        if sorted.count >= 3, sorted.last! - sorted.first! == sorted.count - 1 {
            return "\(sorted.first!)-\(sorted.last!)"
        }
        // So does an even step: */5, 5/15 or 1-13/3.
        if sorted.count >= 3 {
            let step = sorted[1] - sorted[0]
            let even = sorted.enumerated().allSatisfy { $0.element == sorted[0] + $0.offset * step }
            if step > 1, even {
                let reachesEnd = sorted.last! + step > field.max
                if reachesEnd && sorted[0] == field.min { return "*/\(step)" }
                // A short list reads better as a list than as "1-7/2".
                if sorted.count >= 4 {
                    if reachesEnd { return "\(sorted[0])/\(step)" }
                    return "\(sorted[0])-\(sorted.last!)/\(step)"
                }
            }
        }
        return sorted.map(String.init).joined(separator: ",")
    }

    // MARK: - Evaluation

    /// The first minute strictly after `date` that the expression fires in
    /// `timeZone` (the server's). nil when nothing matches within five
    /// years (e.g. 30 February).
    public func nextDate(after date: Date, timeZone: TimeZone) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        // Start at the minute that contains `date`; a candidate at or before
        // `date` itself is skipped by the `candidate > date` check below, so
        // 10:01 is still returned for 10:00:59.
        let start = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        guard let startYear = start.year, let startMonth = start.month, let startDay = start.day,
              let startHour = start.hour, let startMinute = start.minute
        else { return nil }
        let sortedMinutes = minute.values.sorted()
        let sortedHours = hour.values.sorted()
        let day = DateComponents(year: startYear, month: startMonth, day: startDay)
        for dayOffset in 0 ..< 366 * 5 {
            guard let base = calendar.date(from: day), let shifted = calendar.date(byAdding: .day, value: dayOffset, to: base) else { return nil }
            let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: shifted)
            guard let year = parts.year, let monthValue = parts.month, let monthDay = parts.day, let weekday = parts.weekday else { continue }
            guard month.matches(monthValue), dayMatches(dayOfMonth: monthDay, weekday: weekday) else { continue }
            for hourValue in sortedHours {
                if dayOffset == 0 && hourValue < startHour { continue }
                for minuteValue in sortedMinutes {
                    if dayOffset == 0 && hourValue == startHour && minuteValue < startMinute { continue }
                    var components = DateComponents()
                    components.year = year
                    components.month = monthValue
                    components.day = monthDay
                    components.hour = hourValue
                    components.minute = minuteValue
                    components.second = 0
                    guard let candidate = calendar.date(from: components) else { continue }
                    if candidate > date { return candidate }
                }
            }
        }
        return nil
    }

    /// Vixie cron: when both day fields are restricted, either may match;
    /// when only one is restricted, it decides; when neither, any day.
    func dayMatches(dayOfMonth day: Int, weekday: Int) -> Bool {
        let domRestricted = !dayOfMonth.isWildcard
        let dowRestricted = !dayOfWeek.isWildcard
        // Calendar weekday: 1 = Sunday … 7 = Saturday; cron: 0 = Sunday … 6.
        let cronWeekday = weekday - 1
        if domRestricted && dowRestricted {
            return dayOfMonth.matches(day) || dayOfWeek.matches(cronWeekday)
        }
        if domRestricted { return dayOfMonth.matches(day) }
        if dowRestricted { return dayOfWeek.matches(cronWeekday) }
        return true
    }
}

public extension CronExpression {
    /// "*/step * * * *" — nil outside 1...59.
    static func everyMinutes(_ step: Int) -> CronExpression? {
        guard (1 ... 59).contains(step) else { return nil }
        return step == 1 ? CronExpression("* * * * *") : CronExpression("*/\(step) * * * *")
    }

    static func hourly(minute: Int = 0) -> CronExpression? {
        guard (0 ... 59).contains(minute) else { return nil }
        return CronExpression("\(minute) * * * *")
    }

    static func daily(hour: Int, minute: Int = 0) -> CronExpression? {
        guard (0 ... 23).contains(hour), (0 ... 59).contains(minute) else { return nil }
        return CronExpression("\(minute) \(hour) * * *")
    }

    /// `weekday` uses cron numbers: 0 = Sunday … 6 = Saturday.
    static func weekly(weekday: Int, hour: Int, minute: Int = 0) -> CronExpression? {
        guard (0 ... 6).contains(weekday), (0 ... 23).contains(hour), (0 ... 59).contains(minute) else { return nil }
        return CronExpression("\(minute) \(hour) * * \(weekday)")
    }

    static func monthly(day: Int, hour: Int, minute: Int = 0) -> CronExpression? {
        guard (1 ... 31).contains(day), (0 ... 23).contains(hour), (0 ... 59).contains(minute) else { return nil }
        return CronExpression("\(minute) \(hour) \(day) * *")
    }
}
