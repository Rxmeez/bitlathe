import Foundation

/// Days that are named by their place in a month ("last friday of march"), days without weekends, and dates that can be
/// read in two ways ("03/04/2026").
extension SmartBox.Moment {

    /// "last friday of march 2027", "third monday in september", "last day of the month".
    struct Place: Sendable {
        enum Kind: Sendable, Equatable { case any, working, weekday(Int) }
        var kind: Kind
        /// 1 is the first, -1 the last.
        var nth: Int
        var month: Int?
        var year: Int?
        /// From this month or year, where none is named: "next month" is 1.
        var shift = 0
        /// The last day of a year, not of a month.
        var ofYear = false

        /// Nil when there is none: not every month has a fifth Friday.
        func date(in cal: Calendar, now: Date, passed: Bool = false) -> Date? {
            let today = cal.dateComponents([.year, .month], from: now)
            guard let thisYear = today.year, let thisMonth = today.month else { return nil }
            if ofYear {
                let y = year ?? thisYear + shift
                return day(in: cal, year: y, month: nth > 0 ? 1 : 12)
            }
            guard let month else {
                let k = thisYear * 12 + thisMonth - 1 + shift
                return day(in: cal, year: k / 12, month: k % 12 + 1)
            }
            if let year { return day(in: cal, year: year, month: month) }
            // Without a year it is the next one there is. The answer names its year.
            let start = cal.startOfDay(for: now)
            for y in passed ? [thisYear, thisYear - 1] : [thisYear, thisYear + 1, thisYear + 2] {
                if let d = day(in: cal, year: y, month: month), passed ? d <= start : d >= start { return d }
            }
            return nil
        }

        private func day(in cal: Calendar, year: Int, month: Int) -> Date? {
            guard let first = cal.date(from: DateComponents(year: year, month: month, day: 1)), let count = cal.range(of: .day, in: .month, for: first)?.count else { return nil }
            var left = abs(nth)
            for n in nth > 0 ? Array(1...count) : Array((1...count).reversed()) {
                guard let d = cal.date(from: DateComponents(year: year, month: month, day: n)) else { return nil }
                let weekday = cal.component(.weekday, from: d)
                switch kind {
                case .any: break
                case .working: if weekday == 1 || weekday == 7 { continue }
                case .weekday(let w): if weekday != w { continue }
                }
                left -= 1
                if left == 0 { return d }
            }
            return nil
        }
    }

    static func place(_ w: [Word], at start: Int) -> (place: Place, length: Int)? {
        func text(_ k: Int) -> String { k < w.count && !w[k].isData ? w[k].text : "" }
        func number(_ k: Int) -> Int? { k < w.count && !w[k].isData ? w[k].number : nil }
        var i = start
        let order = ["first": 1, "1st": 1, "second": 2, "2nd": 2, "third": 3, "3rd": 3, "fourth": 4, "4th": 4, "fifth": 5, "5th": 5, "last": -1, "final": -1]
        guard var nth = order[text(i)] else { return nil }
        i += 1
        // "the second last friday", "the 2nd to last day".
        if nth > 1, text(i) == "last" || text(i) == "to" && text(i + 1) == "last" { nth = -nth; i += text(i) == "to" ? 2 : 1 }
        let kind: Place.Kind
        if let d = weekday(text(i)) { kind = .weekday(d) }
        else if ["weekday", "workday"].contains(text(i)) { kind = .working }
        else if ["working", "business", "work"].contains(text(i)), text(i + 1) == "day" { kind = .working; i += 1 }
        else if text(i) == "day" { kind = .any }
        else { return nil }
        i += 1
        guard ["of", "in"].contains(text(i)) else { return nil }
        i += 1
        if text(i) == "the" { i += 1 }
        var place = Place(kind: kind, nth: nth)
        if let m = month(text(i)) {
            place.month = m; i += 1
            if let y = number(i), text(i).count == 4, (1000...9999).contains(y) { place.year = y; i += 1 }
            return (place, i - start)
        }
        if let y = number(i), text(i).count == 4, (1000...9999).contains(y), kind == .any, abs(nth) == 1 { place.year = y; place.ofYear = true; return (place, i + 1 - start) }
        if let shift = ["this": 0, "next": 1, "last": -1, "current": 0][text(i)] { place.shift = shift; i += 1 }
        switch text(i) {
        case "month": return (place, i + 1 - start)
        case "year": guard kind == .any, abs(nth) == 1 else { return nil }; place.ofYear = true; return (place, i + 1 - start)
        default: return nil
        }
    }

    // MARK: Clocks as they are read out

    /// "quarter past 3", "half past six", "quarter to 9pm", "20 past 4", "10 minutes to 5".
    static func spokenClock(_ w: [Word], at start: Int) -> (hour: Int, minute: Int, length: Int)? {
        func text(_ k: Int) -> String { k < w.count && !w[k].isData ? w[k].text : "" }
        var i = start, minutes: Int, said = true
        if text(i) == "a", text(i + 1) == "quarter" { i += 1 }
        if text(i) == "quarter" { minutes = 15; i += 1 } else if text(i) == "half" { minutes = 30; i += 1 }
        else if i < w.count, !w[i].isData, let n = w[i].number, (1...29).contains(n) {
            minutes = n; i += 1
            if ["minute", "minutes", "min", "mins"].contains(text(i)) { i += 1 } else { said = false }
        } else { return nil }
        // "10 to 5" may be a range; "10 minutes to 5" and "quarter to 5" are not.
        let past = text(i) == "past"
        guard past || said && minutes != 30 && ["to", "till"].contains(text(i)) else { return nil }
        i += 1
        let hour: Int, length: Int
        if let c = clock(w, at: i, bare: true) { guard c.minute == 0, c.second == 0 else { return nil }; hour = c.hour; length = c.length }
        else if i < w.count, !w[i].isData, let n = w[i].number, (1...12).contains(n) {
            let half = ["am", "pm"].contains(text(i + 1)) ? text(i + 1) : nil
            hour = half.map { n % 12 + ($0 == "pm" ? 12 : 0) } ?? n; length = half == nil ? 1 : 2
        } else { return nil }
        let at = (hour * 60 + (past ? minutes : -minutes) + 1440) % 1440
        return (at / 60, at % 60, i + length - start)
    }

    // MARK: Days without weekends

    /// `.weekday` stands for a working day among the steps of a sum: no calendar has a part of that name.
    static let workingDay = Calendar.Component.weekday

    /// "3 business days", at the number: how many words name them.
    static func workingDays(_ w: [Word], at k: Int) -> Int? {
        func text(_ k: Int) -> String { k < w.count && !w[k].isData ? w[k].text : "" }
        if ["weekday", "weekdays", "workday", "workdays"].contains(text(k)) { return 1 }
        return ["business", "working", "work"].contains(text(k)) && ["day", "days"].contains(text(k + 1)) ? 2 : nil
    }

    static func move(_ date: Date, workingDays n: Int, in cal: Calendar) -> Date? {
        guard abs(n) <= 20_000 else { return nil }
        var d = date, left = abs(n)
        while left > 0 {
            guard let next = cal.date(byAdding: .day, value: n < 0 ? -1 : 1, to: d) else { return nil }
            d = next
            if !cal.isDateInWeekend(d, saturdayAndSundayOnly: true) { left -= 1 }
        }
        return d
    }

    var countsWorkingDays: Bool { offset.contains { $0.unit == Self.workingDay } || place?.kind == .working }
    static let withoutWeekends = "Weekends left out, public holidays counted"
}

extension Calendar {
    /// Saturday and Sunday, whatever the region's own weekend is: that is what the answer says.
    func isDateInWeekend(_ d: Date, saturdayAndSundayOnly: Bool) -> Bool { [1, 7].contains(component(.weekday, from: d)) }
}

// MARK: - 03/04/2026

/// A date with slashes. The day or the month comes first, depending on where it was written, and up to the 12th nothing in
/// the date tells which. This Mac's region decides, the answer says so, and the other reading is one press away.
public enum SlashedDate {
    /// Another region than the Mac's own, for tests.
    @TaskLocal public static var region: Locale?

    public typealias Day = (year: Int, month: Int, day: Int)

    /// "3/4" is the 4th of March in the United States and the 3rd of April in most other places.
    public static var monthFirst: Bool {
        let order = DateFormatter.dateFormat(fromTemplate: "yMd", options: 0, locale: region ?? .current) ?? "dd/MM/y"
        guard let m = order.firstIndex(of: "M"), let d = order.firstIndex(of: "d") else { return false }
        return m < d
    }

    /// Both readings, the likelier first. The second is nil when only one of them is a date, or both are the same day.
    public static func read(_ text: some StringProtocol, monthFirst: Bool = SlashedDate.monthFirst) -> (day: Day, other: Day?)? {
        guard (8...10).contains(text.utf8.count), let m = String(text).wholeMatch(of: /(\d{1,2})([\/.-])(\d{1,2})([\/.-])(\d{4})/), m.2 == m.4, let a = Int(m.1), let b = Int(m.3), let y = Int(m.5), y > 0 else { return nil }
        func day(_ d: Int, _ month: Int) -> Day? {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = .gmt
            guard (1...12).contains(month), d > 0, let first = cal.date(from: DateComponents(year: y, month: month, day: 1)), let count = cal.range(of: .day, in: .month, for: first)?.count, d <= count else { return nil }
            return (y, month, d)
        }
        // With dots the day is always first.
        let american = monthFirst && m.2 != "."
        let one = american ? day(b, a) : day(a, b), two = m.2 == "." ? nil : american ? day(a, b) : day(b, a)
        guard let first = one ?? two else { return nil }
        return (first, one == nil || a == b ? nil : two)
    }

    /// "3 April 2026".
    public static func words(_ d: Day) -> String { "\(d.day) \(Calendar(identifier: .gregorian).monthSymbols(in: SmartBox.english)[d.month - 1]) \(d.year)" }
    public static func iso(_ d: Day) -> String { String(format: "%04d-%02d-%02d", d.year, d.month, d.day) }

    /// The dates with slashes in a request that can be read in two ways.
    static func ambiguous(in text: String) -> [(range: Range<String.Index>, day: Day, other: Day)] {
        guard text.utf8.count <= 400, text.contains("/") || text.contains("-") else { return [] }
        return text.matches(of: /\d{1,2}[\/-]\d{1,2}[\/-]\d{4}(?![\d\/-])/).compactMap { m in
            // Not the end of something longer: a path, a phone number.
            if m.range.lowerBound > text.startIndex, case let before = text[text.index(before: m.range.lowerBound)], before.isNumber || "/.-".contains(before) { return nil }
            guard let r = read(text[m.range]), let other = r.other else { return nil }
            return (m.range, r.day, other)
        }
    }
}

extension SmartBox {
    /// Says how a date with slashes was read, and offers the other reading as the next choice.
    static func withBothDates(_ command: Command, for text: String, reading: (String) -> Command?) -> Command {
        let dates = SlashedDate.ambiguous(in: text)
        guard let date = dates.first, var first = command.actions.first else { return command }
        func used(_ a: Action) -> String { (a.inputOverride ?? "") + a.options.values.map(\.stringValue).joined() }
        var other = text
        for d in dates.reversed() { other.replaceSubrange(d.range, with: SlashedDate.iso(d.other)) }
        // The same answer either way: the date was not used as one.
        // An ISO date by itself is data and no request, so it is asked for.
        guard let second = (reading(other) ?? reading("what is " + other))?.actions.first, second.tool.id == first.tool.id, used(second) != used(first) else { return command }
        // Two dates are read the same way round.
        let american = SlashedDate.monthFirst
        func note(_ d: SlashedDate.Day, monthFirst: Bool) -> String { dates.count > 1 ? "Read with the \(monthFirst ? "month" : "day") first" : "Read as \(SlashedDate.words(d))" }
        first.correction = [first.correction, note(date.day, monthFirst: american)].compactMap { $0 }.joined(separator: ". ")
        var headline = second.headline
        for d in dates { headline = headline?.replacingOccurrences(of: SlashedDate.iso(d.other), with: text[d.range]) }
        var swapped = Action(key: second.key + "&other", tool: second.tool, options: second.options, then: nil, inputOverride: second.inputOverride, opensTool: false, title: dates.count > 1 ? "\(american ? "Day" : "Month") first" : SlashedDate.words(date.other), detail: nil,
                             reason: "The day and the month the other way round", confidence: second.confidence - 0.1, learned: 0, headline: headline, secondaryInput: second.secondaryInput)
        swapped.answerFact = second.answerFact
        swapped.correction = [second.correction, note(date.other, monthFirst: !american)].compactMap { $0 }.joined(separator: ". ")
        return Command(name: command.name, actions: [first, swapped] + command.actions.dropFirst(), isExact: command.isExact)
    }

    /// "03/04/2026" or "03/04/2026 14:30" by itself: how it was read, and the other way.
    static func slashed(_ text: String, _ tool: AnyTool, confidence: Double) -> [Action] {
        let date = text.prefix { $0 != " " }, clock = text.dropFirst(date.count)
        guard let r = SlashedDate.read(date), clock.isEmpty || clock.wholeMatch(of: /[ ]+\d{1,2}:\d{2}(:\d{2})?( ?[AaPp][Mm])?/) != nil else { return [] }
        /// The day as it begins here: a bare ISO date is midnight in Greenwich.
        func midnight(_ d: SlashedDate.Day) -> String {
            Moment(day: (d.year, d.month, d.day)).date(in: .current).map { $0.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day().timeZone(separator: .colon).time(includingFractionalSeconds: false)) } ?? SlashedDate.iso(d)
        }
        return ([(r.day, "")] + (r.other.map { [($0, "&other")] } ?? [])).enumerated().map { i, d in
            var a = Action(key: tool.id + d.1, tool: tool, options: [:], then: nil, inputOverride: clock.isEmpty ? midnight(d.0) : SlashedDate.iso(d.0) + clock, opensTool: false, title: SlashedDate.words(d.0), detail: nil,
                           reason: i == 0 ? "The way dates are written here" : "The day and the month the other way round", confidence: confidence - Double(i) * 0.05, learned: 0, headline: text)
            if clock.isEmpty { a.answerFact = "Date" }
            if r.other != nil { a.correction = "Read as \(SlashedDate.words(d.0))" }
            return a
        }
    }
}
