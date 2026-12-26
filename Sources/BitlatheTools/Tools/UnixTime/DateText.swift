import Foundation
import BitlatheCore

/// A date and a clock as people and programs write them. Every character has to be accounted for: a date with something
/// beside it that is not understood is refused, never read as the date alone, because the part left out is usually the time.
struct DateText {
    /// Seconds since 1970 and the nanoseconds past that second. A `Date` holds microseconds at best.
    struct Instant: Sendable, Equatable {
        var seconds: Int64
        var nanos = 0
        var date: Date { Date(timeIntervalSince1970: Double(seconds) + Double(nanos) / 1e9) }
    }

    var instant: Instant
    var source: String
    /// What had to be assumed, for the person to check.
    var notes: [String] = []

    // MARK: Reading

    /// Nil when this is not a written date at all; an error when it is one that cannot be right, or has a part not understood.
    static func read(_ raw: String, zone: TimeZone) throws -> DateText? {
        var rest = raw.trimmed().replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        guard rest.count <= 120, rest.contains(where: \.isNumber) else { return nil }
        // "GMT+0000 (Greenwich Mean Time)", as JavaScript writes it: the brackets only repeat the offset.
        if let m = rest.wholeMatch(of: /(.*[+-]\d{4}) \([A-Za-z ]+\)/) { rest = String(m.1) }
        // "14/Nov/2023:22:13:20 +0000", from a web server's log.
        if let m = rest.wholeMatch(of: /\[?(\d{1,2}\/[A-Za-z]{3}\/\d{4}):(\d.*?)\]?/) { rest = m.1 + " " + m.2 }
        if rest.hasPrefix("@") { rest.removeFirst() }

        var notes: [String] = []
        let clock = try Clock.take(from: &rest)
        let place = try Zone.take(from: &rest, hasClock: clock != nil, notes: &notes)
        guard let day = try Day.read(rest, notes: &notes) else {
            // A date in there, and more that is not: say what is in the way.
            if let left = Day.leftover(in: rest) { throw ToolError("The date is clear but \"\(left)\" beside it is not", hint: "Remove it, or write the date as 2023-11-14 22:13:20 +01:00") }
            return nil
        }
        let local = Int64(day.number) * 86_400 + Int64(clock?.seconds ?? 0)
        var said = clock == nil ? "Date" : "Date and time"
        if day.isMail { said = "RFC 2822" } else if day.isISO, clock?.isISO == true { said = "ISO 8601" }
        let seconds: Int64
        switch place {
        case .offset(let o): seconds = local - Int64(o)
        case .region(let region): seconds = Self.resolve(local, in: region, notes: &notes)
        case nil:
            seconds = Self.resolve(local, in: zone, notes: &notes)
            said += ", read in \(zone.identifier)"
        }
        return DateText(instant: Instant(seconds: seconds, nanos: clock?.nanos ?? 0), source: said, notes: notes)
    }

    /// The moment a wall clock in a zone shows this time. When clocks go back a time comes twice, and when they go forward
    /// it never comes: the first of the two, or as far past the jump, as Python and JavaScript have it, and it is said.
    static func resolve(_ local: Int64, in zone: TimeZone, notes: inout [String]) -> Int64 {
        func offset(_ t: Int64) -> Int64 { Int64(zone.secondsFromGMT(for: Date(timeIntervalSince1970: Double(t)))) }
        let before = offset(local - 86_400), after = offset(local + 86_400)
        let valid = [before, after].filter { offset(local - $0) == $0 }
        guard before != after else { return local - (valid.first ?? offset(local - before)) }
        if valid.count == 2 { notes.append("The clocks went back in \(zone.identifier) that day, so this time came twice. This is the first of them.") }
        if valid.isEmpty { notes.append("The clocks went forward in \(zone.identifier) that day and skipped this time.") }
        return local - (valid.first ?? before)
    }

    /// The first match of a pattern that looks behind itself, which Swift's own regular expressions cannot.
    private struct Found {
        let range: Range<String.Index>
        private let groups: [Substring?]
        subscript(_ i: Int) -> Substring? { groups[i] }

        init?(_ pattern: String, in s: String) {
            guard let re = try? NSRegularExpression(pattern: pattern), let m = re.firstMatch(in: s, range: s.nsRange), let whole = Range(m.range, in: s) else { return nil }
            range = whole
            groups = (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { s[$0] } }
        }
    }

    // MARK: The clock

    struct Clock {
        var seconds: Int
        var nanos: Int
        var isISO: Bool

        static func take(from rest: inout String) throws -> Clock? {
            func number(_ s: Substring?) -> Int { s.flatMap { Int($0) } ?? 0 }
            // "T221320", "T2213" and "T22", which only follow a date.
            if let m = rest.firstMatch(of: /(\d)[Tt](\d{2})(?:(\d{2})(?:(\d{2})(?:[.,](\d+))?)?)?(?![\d:])/) {
                rest.replaceSubrange(m.range, with: String(m.1) + " ")
                return try make(number(m.2), number(m.3), number(m.4), m.5, half: nil, iso: true)
            }
            if let m = Found(#"(?:(\d)[Tt]|(?<![\d:.]))(\d{1,2}):(\d{2})(?::(\d{2})(?:[.,](\d+))?)?(?: ?([AaPp])\.?[Mm]\b\.?)?(?![\d:])"#, in: rest) {
                rest.replaceSubrange(m.range, with: (m[1].map(String.init) ?? "") + " ")
                return try make(number(m[2]), number(m[3]), number(m[4]), m[5], half: m[6]?.lowercased(), iso: m[2]?.count == 2)
            }
            if let m = Found(#"(?<![\d:.])(\d{1,2}) ?([AaPp])\.?[Mm]\b\.?"#, in: rest) {
                rest.replaceSubrange(m.range, with: " ")
                return try make(number(m[1]), 0, 0, nil, half: m[2]?.lowercased(), iso: false)
            }
            return nil
        }

        private static func make(_ hour: Int, _ minute: Int, _ second: Int, _ fraction: Substring?, half: String?, iso: Bool) throws -> Clock {
            let shown = String(format: "%02d:%02d:%02d", hour, minute, second)
            var h = hour
            if let half {
                guard (1...12).contains(hour) else { throw ToolError("\(hour) \(half)m is not a time", hint: "With am or pm the hour is 1 to 12") }
                h = hour % 12 + (half == "p" ? 12 : 0)
            }
            let nanos = fraction.flatMap { Int($0.prefix(9).padding(toLength: 9, withPad: "0", startingAt: 0)) } ?? 0
            // 24:00 is the end of the day in ISO 8601, and :60 a leap second, which Unix time counts as the next second.
            guard h < 24 || h == 24 && minute == 0 && second == 0 && nanos == 0, minute < 60, second < 60 || second == 60 && minute == 59 else {
                throw ToolError("\(shown) is not a time of day", hint: "Hours go to 23, minutes and seconds to 59")
            }
            return Clock(seconds: h * 3600 + minute * 60 + second, nanos: nanos, isISO: iso && half == nil)
        }
    }

    // MARK: The zone

    enum Zone {
        case offset(Int)
        case region(TimeZone)

        /// Fixed offsets, in minutes. A zone's letters say whether it is summer time, so "EST" in July is still five hours behind:
        /// `TimeZone(abbreviation:)` would answer with New York, which is not.
        private static let letters: [String: Int] = [
            "Z": 0, "UTC": 0, "GMT": 0, "UT": 0, "WET": 0, "WEST": 60, "BST": 60, "CET": 60, "CEST": 120, "EET": 120, "EEST": 180, "MSK": 180, "SAST": 120,
            "EST": -300, "EDT": -240, "CST": -360, "CDT": -300, "MST": -420, "MDT": -360, "PST": -480, "PDT": -420, "AKST": -540, "AKDT": -480, "HST": -600,
            "IST": 330, "PKT": 300, "SGT": 480, "HKT": 480, "JST": 540, "KST": 540, "AWST": 480, "ACST": 570, "ACDT": 630, "AEST": 600, "AEDT": 660, "NZST": 720, "NZDT": 780,
        ]
        private static let shared = ["IST": "India", "CST": "North American Central Time", "BST": "British Summer Time"]

        static func take(from rest: inout String, hasClock: Bool, notes: inout [String]) throws -> Zone? {
            rest = rest.trimmed()
            // "[Europe/Paris]" after an offset repeats it, as Java writes it; the offset alone is exact.
            var region: TimeZone?
            if let m = rest.firstMatch(of: /\[?([A-Z][A-Za-z_]+\/[A-Za-z_\/+-]+\d*)\]?/) {
                guard let known = TimeZone(identifier: String(m.1)) else { throw ToolError("\"\(m.1)\" is not a time zone", hint: "Use a name like Europe/Paris, or an offset like +01:00") }
                region = known
                rest.removeSubrange(m.range)
                rest = rest.trimmed()
            }
            // An offset stands after the clock, which has just been taken out and left a gap, or at the end. Without a clock only
            // "+01:00" is one: the "-14" of 2023-11-14 is a day.
            if let m = Found(hasClock ? #"(?:(?:UTC|GMT) ?|(?<= )|^)([+\-−])(\d{1,2})(?::?(\d{2}))?(?::?00)?(?= |$)"# : #"(?:UTC|GMT)? ?([+\-−])(\d{2}):(\d{2})(?::?00)?$"#, in: rest) {
                let hours = m[2].flatMap { Int($0) } ?? 0, minutes = m[3].flatMap { Int($0) } ?? 0
                guard hours <= 18, minutes < 60 else { throw ToolError("\(rest[m.range].trimmed()) is not a time zone offset", hint: "Offsets go from -12:00 to +14:00") }
                rest.removeSubrange(m.range)
                rest = rest.trimmed()
                return .offset((hours * 3600 + minutes * 60) * (m[1] == "+" ? 1 : -1))
            }
            if let region { return .region(region) }
            for word in rest.split(whereSeparator: { !$0.isLetter }) where word == word.uppercased() || word == "z" {
                let name = word.uppercased()
                guard let minutes = letters[name] else { continue }
                if let meaning = shared[name] { notes.append("\(name) stands for more than one time zone. It is read here as \(meaning), \(UnixTimeTool.offset(minutes * 60)).") }
                rest.removeSubrange(word.startIndex..<word.endIndex)
                rest = rest.trimmed()
                return .offset(minutes * 60)
            }
            return nil
        }
    }

    // MARK: The day

    struct Day {
        /// Days since 1 January 1970.
        var number: Int
        var isISO = false
        var isMail = false

        private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        private static let fullMonths = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
        private static let weekdays = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
        private static let fullWeekdays = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]

        static func read(_ raw: String, notes: inout [String]) throws -> Day? {
            var text = raw.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmed()
            // What joins a date and a clock: "14 Nov 2023 at", "14 Nov 2023,".
            if let m = text.firstMatch(of: /(?:,| at| on)$/) { text.removeSubrange(m.range) }
            if let m = text.firstMatch(of: #/^(?:at|on),? /#) { text.removeSubrange(m.range) }
            var weekday: Int?
            if let m = text.firstMatch(of: #/^([A-Za-z]{3,9})\.?,? (?=.)|,? ([A-Za-z]{3,9})$/#), let name = (m.1 ?? m.2)?.lowercased(), let i = index(name, weekdays, fullWeekdays) {
                weekday = i
                text.removeSubrange(m.range)
                text = text.trimmed()
            }
            guard var day = try plain(text, notes: &notes) else { return nil }
            if let weekday {
                let real = ((day.number + 3) % 7 + 7) % 7
                if real != weekday { notes.append("That date is a \(fullWeekdays[real].capitalized), not a \(fullWeekdays[weekday].capitalized).") }
                if text.first?.isNumber == true, text.contains(where: \.isLetter) { day.isMail = true }
            }
            return day
        }

        private static func index(_ name: String, _ short: [String], _ full: [String]) -> Int? {
            if name == "sept" { return short.firstIndex(of: "sep") }
            return short.firstIndex(of: name) ?? full.firstIndex(of: name)
        }

        private static func plain(_ text: String, notes: inout [String]) throws -> Day? {
            if let m = text.wholeMatch(of: /([+-]?\d{4,6})([-\/.])(\d{1,2})\2(\d{1,2})/) {
                return Day(number: try number(Int(m.1) ?? 0, Int(m.3) ?? 0, Int(m.4) ?? 0), isISO: m.2 == "-")
            }
            if let m = text.wholeMatch(of: /(\d{4})(\d{2})(\d{2})/) { return Day(number: try number(Int(m.1) ?? 0, Int(m.2) ?? 0, Int(m.3) ?? 0), isISO: true) }
            if let m = text.wholeMatch(of: /(\d{4})-?W(\d{2})(?:-?([1-7]))?/) {
                let year = Int(m.1) ?? 0, week = Int(m.2) ?? 0
                // Week 1 holds 4 January.
                let fourth = civil(year, 1, 4), monday = fourth - ((fourth + 3) % 7 + 7) % 7
                let next = civil(year + 1, 1, 4), last = (next - ((next + 3) % 7 + 7) % 7 - monday) / 7
                guard (1...last).contains(week) else { throw ToolError("\(year) has no week \(week)", hint: "Its weeks go from 1 to \(last)") }
                return Day(number: monday + (week - 1) * 7 + (m.3.flatMap { Int($0) } ?? 1) - 1, isISO: true)
            }
            if let m = text.wholeMatch(of: /(\d{4})-(\d{3})/) {
                let year = Int(m.1) ?? 0, day = Int(m.2) ?? 0, last = isLeap(year) ? 366 : 365
                guard (1...last).contains(day) else { throw ToolError("\(year) has no day \(day)", hint: "It has \(last) days") }
                return Day(number: civil(year, 1, 1) + day - 1, isISO: true)
            }
            if let m = text.wholeMatch(of: /(\d{1,2})([-\/.])(\d{1,2})\2(\d{4}|\d{2})/) {
                let a = Int(m.1) ?? 0, b = Int(m.3) ?? 0, y = year(m.4, notes: &notes)
                // Day first unless that cannot be: 11/14/2023 has no month 14.
                let monthFirst = b > 12 && a <= 12
                let day = monthFirst ? b : a, month = monthFirst ? a : b
                let number = try number(y, month, day)
                if a <= 12, b <= 12, a != b { notes.append("Read with the day first: \(day) \(fullMonths[month - 1].capitalized) \(y). With the month first it is \(a <= 12 ? "\(b) \(fullMonths[a - 1].capitalized)" : "") \(y).") }
                return Day(number: number)
            }
            if let m = text.wholeMatch(of: /(\d{1,2})(?:st|nd|rd|th)?(?: of)?[ \-\/]([A-Za-z]{3,9})\.?,?[ \-\/](\d{4}|\d{2})/), let month = index(m.2.lowercased(), months, fullMonths) {
                return Day(number: try number(year(m.3, notes: &notes), month + 1, Int(m.1) ?? 0))
            }
            if let m = text.wholeMatch(of: /([A-Za-z]{3,9})\.?[ \-](\d{1,2})(?:st|nd|rd|th)?,?[ \-](\d{4})/), let month = index(m.1.lowercased(), months, fullMonths) {
                return Day(number: try number(Int(m.3) ?? 0, month + 1, Int(m.2) ?? 0))
            }
            if let m = text.wholeMatch(of: /(\d{4})[ \-]([A-Za-z]{3,9})\.?[ \-](\d{1,2})/), let month = index(m.2.lowercased(), months, fullMonths) {
                return Day(number: try number(Int(m.1) ?? 0, month + 1, Int(m.3) ?? 0))
            }
            return nil
        }

        private static func year(_ text: Substring, notes: inout [String]) -> Int {
            guard text.count == 2, let n = Int(text) else { return Int(text) ?? 0 }
            let full = n < 69 ? 2000 + n : 1900 + n
            notes.append("The year \(text) is read as \(full).")
            return full
        }

        /// What stands beside a date in a text that is not only a date; nil when there is no date in it.
        static func leftover(in text: String) -> String? {
            guard let m = Found(#"(?<![\d.])(?:\d{4}[-\/]\d{1,2}[-\/]\d{1,2}|\d{1,2}\/\d{1,2}\/\d{4}|\d{1,2} [A-Z][a-z]{2,8} \d{4}|[A-Z][a-z]{2,8} \d{1,2},? \d{4}|\d{8}(?= |$))(?!\d)"#, in: text) else { return nil }
            var left = text
            left.removeSubrange(m.range)
            left = left.trimmed()
            return left.isEmpty ? nil : String(left.prefix(40))
        }

        private static func isLeap(_ y: Int) -> Bool { y % 4 == 0 && (y % 100 != 0 || y % 400 == 0) }

        private static func number(_ y: Int, _ m: Int, _ d: Int) throws -> Int {
            guard (1...12).contains(m) else { throw ToolError("There is no month \(m)", hint: "Write the date as year-month-day, such as 2023-11-14") }
            let last = [31, isLeap(y) ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][m - 1], name = fullMonths[m - 1].capitalized
            guard (1...last).contains(d) else { throw ToolError("There is no \(d) \(name) \(y)", hint: "\(name) \(y) has \(last) days") }
            return civil(y, m, d)
        }

        /// Days since 1970 of a date in the Gregorian calendar, for any year.
        private static func civil(_ year: Int, _ month: Int, _ day: Int) -> Int {
            let y = month <= 2 ? year - 1 : year
            let era = (y >= 0 ? y : y - 399) / 400, inEra = y - era * 400
            let ofYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
            return era * 146_097 + inEra * 365 + inEra / 4 - inEra / 100 + ofYear - 719_468
        }
    }
}
