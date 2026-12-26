import Foundation

/// Requests about numbers and amounts, answered at once: sums ("17% of 240"), units ("72f in celsius"), Roman numerals,
/// leap years and ages. Each reads the whole text; anything it cannot account for means it is not one.
extension SmartBox.Command {

    /// Sums are read from the text as typed, before it is cut into words: "(12+8)*3/4" has none.
    static func sum(_ text: String, tools: [String: AnyTool]) -> SmartBox.Command? {
        guard text.utf8.count <= 200, let tool = tools["math.calc"], text.contains(where: { $0.isASCII && $0.isNumber }) || text.contains("π") else { return nil }
        let (said, asked) = Calculator.withoutQuestion(text)
        let likeness = asked ? (try? Calculator.evaluate(said)).map { _ in Calculator.Likeness.surely } ?? .no : Calculator.looksLikeSum(said)
        guard likeness == .surely, let result = try? Calculator.evaluate(said) else { return nil }
        // "what is 1700000000" and "what is 0xff" are about a number, not a sum. "what is 555-1234" was asked, but not of a calculator.
        guard said.contains(where: { !$0.isNumber && !",._- ".contains($0) }) || said.contains(" - ") || said.contains(" -") , said.wholeMatch(of: /0[xXbBoO][0-9a-fA-F_]+|[-+]?[\d.,]+%?/) == nil, !(asked && isDate(said)) else { return nil }
        return SmartBox.requested(tool, [:], input: said, title: "Calculator", headline: result.sum, reason: "Worked out on this Mac").map { .init(name: "sum", actions: [$0], isExact: true) }
    }

    /// "10/12/2026" and "2026-12-10": asked about or not, not a sum. "What is 10/12" is one.
    private static func isDate(_ s: String) -> Bool { s.wholeMatch(of: /\d{1,4}\/\d{1,2}\/\d{1,4}|\d{1,4}-\d{1,2}-\d{1,4}/) != nil }
}

extension SmartBox.Kit {
    /// Tried last: these know fewer words than the other rules.
    func numbers() -> SmartBox.Command? { about() ?? amount() ?? roman() ?? life() }

    /// "is 7919 a prime number", "factors of 360", "how many days in february 2028": questions the calculator answers as they are.
    private func about() -> SmartBox.Command? {
        let said = words.indices.map { sentence.source[words[$0].range] }.joined(separator: " ")
        if let (question, n) = NumberFacts.question(said), n > 0 {
            guard NumberFacts.rows(for: said) != nil else { return nil }
            let number = Readable.whole(n)
            let (title, input) = switch question {
            case .prime: ("Is \(number) a prime number?", "is \(n) prime")
            case .primeFactors: ("Prime factors of \(number)", "prime factors of \(n)")
            case .next: ("The next prime after \(number)", "next prime after \(n)")
            case .previous: ("The largest prime below \(number)", "largest prime below \(n)")
            case .divisors: ("Factors of \(number)", "factors of \(n)")
            }
            return command("sum", action("math.calc", [:], input: input, title: "Number", headline: title, reason: "Worked out on this Mac"), exact: true)
        }
        guard let days = Almanac.days(in: said) else { return nil }
        var found = action("math.calc", [:], input: days.input, title: "Days", headline: days.title, reason: "Counted on the calendar")
        if days.input.hasPrefix("working") { found?.correction = SmartBox.Moment.withoutWeekends }
        return command("sum", found, exact: true)
    }

    /// Amounts in units the time, size and CSS rules do not know, and the ones they do in other words ("1h 30m in minutes").
    func amount() -> SmartBox.Command? {
        let said = words.indices.map { sentence.source[words[$0].range] }.joined(separator: " ")
        guard let r = Quantity.request(said) else { return nil }
        return command("units", convert(input: r.amount.text, to: r.targets, said: r.amount.text), exact: true)
    }

    private func convert(input: String, to targets: [Quantity.Unit], said: String) -> SmartBox.Action? {
        guard let first = targets.first else { return nil }
        let together = Quantity.together(targets), names = SmartBox.list(targets.map { $0.symbol == "in" ? "inches" : $0.name })
        var found = action("convert.units", ["kind": .string(first.dimension.rawValue), "to": .string(targets.map(\.symbol).joined(separator: ", "))], input: input, title: "Units", headline: "\(said) in \(together?.lowercased() ?? names)", reason: "In every unit")
        found?.answerFact = together ?? SmartBox.several(targets.map(\.label))
        return found
    }

    // MARK: Roman numerals

    private static let romanWords = SmartBox.Lexicon<Bool>([
        ("what|is|convert|turn|change|show|give|write|to|in|into|as|from|the|a|me|of|number|digits|decimal|arabic|normal|year|mean|does|equal|value", false), ("roman numeral|numerals|number?", true), ("numeral|numerals", true), ("roman numerals", true),
    ])
    func roman() -> SmartBox.Command? {
        var said = false, literal: String?, i = 0
        while i < words.count {
            if let m = Self.romanWords.match(words, at: i) { said = said || m.meaning; i += m.length; continue }
            guard literal == nil, !words[i].isData else { return nil }
            literal = sentence.typed(i); i += 1
        }
        guard let literal, tools["number.base"] != nil else { return nil }
        let toRoman = Int(literal.replacingOccurrences(of: ",", with: ""))
        if let n = toRoman { guard said, Roman.write(n) != nil else { return nil } } else {
            // "what is MIX" is about a word; a longer numeral, or the word "roman", is about a number.
            guard Roman.read(literal) != nil, said || literal == literal.uppercased() && literal.count >= 4 && words.count > 1 else { return nil }
        }
        var found = action("number.base", toRoman == nil ? ["inputBase": .string("roman")] : [:], input: literal, title: "Roman numerals", headline: toRoman == nil ? "\(literal.uppercased()) as a number" : "\(literal) in Roman numerals", reason: "Roman numerals, both ways")
        found?.answerFact = toRoman == nil ? "Decimal" : "Roman numeral"
        return command("base", found, exact: true)
    }

    // MARK: Leap years and ages

    private enum Life: Sendable { case noise, leap, age, born }
    private static let lifeWords = SmartBox.Lexicon<Life>([
        ("is|was|will|be|a|an|the|year|it|if|of|in|on|for|from|at|am|are|i|someone|somebody|who|what|person|now|today|old|he|she|they|calculate|work|out|and|my|date|you|people", .noise), ("leap", .leap), ("how old", .age), ("age", .age), ("born", .born), ("birthday|birthdate|dob", .born), ("birth date?", .born), ("date of birth", .born),
    ])
    func life() -> SmartBox.Command? {
        guard words.contains(where: { ["leap", "age", "old", "born", "birthday", "dob", "birth", "birthdate"].contains($0.text) }), tools["math.calc"] != nil else { return nil }
        var leap = false, age = false, born = false, year: Int?, date: SmartBox.Moment?, i = 0
        while i < words.count {
            // The list first: "a year" is not a length of time here, and "on" is not part of the date.
            if let m = Self.lifeWords.match(words, at: i) {
                switch m.meaning {
                case .noise: break
                case .leap: leap = true
                case .age: age = true
                case .born: born = true
                }
                i += m.length
            } else if !leap, date == nil, let m = SmartBox.Moment.match(words, at: i), !m.moment.isRelative, m.moment.day?.year != nil { date = m.moment; i += m.length }
            else if !leap, date == nil, let d = SlashedDate.read(sentence.typed(i))?.day { date = SmartBox.Moment(day: (d.year, d.month, d.day)); i += 1 }
            else if year == nil, let n = words[i].number, (1...9999).contains(n), words[i].text.count == 4 || leap { year = n; i += 1 }
            else { return nil }
        }
        if leap {
            guard !age, !born, date == nil else { return nil }
            let y = year ?? Calendar(identifier: .gregorian).component(.year, from: Date())
            guard year != nil || words.contains(where: { $0.text == "is" }) else { return nil }
            return command("sum", action("math.calc", [:], input: "is \(y) a leap year", title: "Leap year", headline: "Is \(y) a leap year?", reason: "Counted on this Mac"), exact: true)
        }
        guard age || born, year == nil, let date, let d = date.day, let y = d.year, date.date(in: .current).map({ $0 < Date() }) == true else { return nil }
        let iso = String(format: "%04d-%02d-%02d", y, d.month, d.day)
        return command("sum", action("math.calc", [:], input: "age from \(iso)", title: "Age", headline: "Age, born \(d.day) \(Calendar(identifier: .gregorian).monthSymbols(in: SmartBox.english)[d.month - 1]) \(y)", reason: "Counted on this Mac"), exact: true)
    }

}

extension SmartBox { static let english = Locale(identifier: "en_GB") }

extension Calendar {
    func monthSymbols(in locale: Locale) -> [String] { var c = self; c.locale = locale; return c.monthSymbols }
}

/// Roman numerals from 1 to 3999, written one way only: "IIII" and "IC" are not numbers.
public enum Roman {
    private static let signs: [(Int, String)] = [(1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"), (50, "L"), (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")]

    public static func write(_ n: Int) -> String? {
        guard (1...3999).contains(n) else { return nil }
        var rest = n, out = ""
        for (value, sign) in signs { while rest >= value { out += sign; rest -= value } }
        return out
    }

    public static func read(_ s: String) -> Int? {
        guard (1...15).contains(s.count) else { return nil }
        let text = s.uppercased()
        var rest = text[...], n = 0
        for (value, sign) in signs { while rest.hasPrefix(sign) { n += value; rest = rest.dropFirst(sign.count) } }
        return rest.isEmpty && write(n) == text ? n : nil
    }
}

/// Questions about a year or a birthday, in the words the calculator reads.
public enum Almanac {
    public static func isLeap(_ y: Int) -> Bool { y % 4 == 0 && (y % 100 != 0 || y % 400 == 0) }

    /// The facts for "is 2028 a leap year" and "age from 1990-05-17". Nil for anything else.
    public static func rows(for text: String, now: Date = Date()) -> [MetaRow]? {
        let s = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " ?."))
        if let m = s.wholeMatch(of: /(?:is |was )?(?:the year )?(\d{1,4}) (?:is )?a? ?leap year|leap year (\d{1,4})/), let y = Int(m.1 ?? m.2 ?? "") , y > 0 {
            let leap = isLeap(y)
            func near(_ step: Int) -> String { var k = y + step; while k > 0, !isLeap(k) { k += step }; return k > 0 ? String(k) : "None" }
            return [MetaRow("Answer", leap ? "Yes, \(y) is a leap year" : "No, \(y) is not a leap year"), MetaRow("Days in \(y)", leap ? "366" : "365"),
                    MetaRow("Why", y % 400 == 0 ? "It divides by 400" : y % 100 == 0 ? "It divides by 100 and not by 400" : leap ? "It divides by 4" : "It does not divide by 4"),
                    MetaRow("Leap year before", near(-1)), MetaRow("Leap year after", near(1))]
        }
        if let m = s.wholeMatch(of: /(?:from )?(\d{4}-\d{2}-\d{2}) to (\d{4}-\d{2}-\d{2}) in (month|year)s/) { return between(String(m.1), String(m.2), inYears: m.3 == "year") }
        if let rows = NumberFacts.rows(for: s) ?? counted(s, now: now) { return rows }
        guard let m = s.wholeMatch(of: /(?:my )?(?:age )?(?:from|of|born)(?: on)? (\d{4})-(\d{1,2})-(\d{1,2})/), let y = Int(m.1), let mo = Int(m.2), let d = Int(m.3) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.locale = SmartBox.english
        guard let born = cal.date(from: DateComponents(year: y, month: mo, day: d)), cal.component(.day, from: born) == d, born <= now else { return nil }
        let today = cal.startOfDay(for: now), c = cal.dateComponents([.year, .month, .day], from: born, to: today)
        let years = c.year ?? 0, days = cal.dateComponents([.day], from: born, to: today).day ?? 0
        var next = cal.date(byAdding: .year, value: years, to: born) ?? born
        if next < today { next = cal.date(byAdding: .year, value: years + 1, to: born) ?? next }
        let left = cal.dateComponents([.day], from: today, to: next).day ?? 0
        let full = Date.FormatStyle(locale: SmartBox.english).weekday(.wide).day().month(.wide).year()
        return [MetaRow("Answer", Readable.count(years, "year"), copy: String(years)),
                MetaRow("To the day", [(years, "year"), (c.month ?? 0, "month"), (c.day ?? 0, "day")].filter { $0.0 > 0 }.map { Readable.count($0.0, $0.1) }.joined(separator: " ").nonEmpty ?? "Born today"),
                MetaRow("In days", Readable.count(days, "day"), copy: String(days)), MetaRow("Born on", born.formatted(full)),
                MetaRow("Next birthday", left == 0 ? "Today" : "\(next.formatted(full)), \(left == 1 ? "tomorrow" : "in \(left) days")")]
    }
}

extension Almanac {
    /// "how many days in february 2028", "how many working days in march", "days in 2028" → what the calculator reads, and a title.
    static func days(in text: String, now: Date = Date()) -> (input: String, title: String)? {
        guard text.utf8.count <= 80, text.lowercased().contains("days ") else { return nil }
        let s = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " ?.!")).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let kind = "((?:working|business|work) ?|week)?days", period = "(?:the month of |the year |year )?([a-z]{3,9})?(?: ?(\\d{4}))?"
        guard let g = s.captures("^(?:how many|number of|the number of|count) \(kind) (?:are |is )?(?:there )?in \(period)$") ?? s.captures("^(?:how many|number of) \(kind) (?:does|do|will|did) \(period) (?:have|has)$")
                ?? s.captures("^\(kind) in \(period)$"), !g[2].isEmpty || !g[3].isEmpty, g[2].isEmpty || SmartBox.Moment.month(g[2]) != nil else { return nil }
        guard s.hasPrefix("how") || s.contains("number") || s.hasPrefix("count") || !g[3].isEmpty else { return nil }
        let working = !g[1].isEmpty
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let month = SmartBox.Moment.month(g[2]), today = cal.dateComponents([.year, .month], from: now)
        // Without a year, the next one there is.
        guard let y = Int(g[3]) ?? today.year.map({ (month ?? 12) < (today.month ?? 1) ? $0 + 1 : $0 }), y > 0 else { return nil }
        let name = (month.map { cal.monthSymbols(in: SmartBox.english)[$0 - 1] + " " } ?? "") + String(y)
        return ("\(working ? "working days" : "days") in \(name.lowercased())", "\(working ? "Working days" : "Days") in \(name)")
    }

    /// The facts for those, and for "working days from 2027-02-01 to 2027-02-26".
    private static func counted(_ s: String, now: Date) -> [MetaRow]? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .gmt
        func working(_ a: Date, _ b: Date) -> Int {
            // Whole weeks have five each; only the rest is looked at.
            let days = (cal.dateComponents([.day], from: a, to: b).day ?? 0) + 1
            var n = days / 7 * 5, d = cal.date(byAdding: .day, value: days / 7 * 7, to: a) ?? a
            for _ in 0..<(days % 7) { if !cal.isDateInWeekend(d, saturdayAndSundayOnly: true) { n += 1 }; d = cal.date(byAdding: .day, value: 1, to: d) ?? d }
            return n
        }
        func row(_ label: String, _ n: Int, _ unit: String) -> MetaRow { MetaRow(label, Readable.count(n, unit), copy: String(n)) }
        if let m = s.wholeMatch(of: /working days from (\d{4}-\d{2}-\d{2}) to (\d{4}-\d{2}-\d{2})/) {
            let f = Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day()
            guard let a = try? f.parse(String(m.1)), let b = try? f.parse(String(m.2)), a <= b else { return nil }
            let n = working(a, b)
            return [row("Answer", n, "working day"), row("Without the first day", n - (cal.isDateInWeekend(a, saturdayAndSundayOnly: true) ? 0 : 1), "working day"), row("With weekends", (cal.dateComponents([.day], from: a, to: b).day ?? 0) + 1, "day")]
        }
        guard let m = s.wholeMatch(of: /(working )?days in ([a-z]+ )?(\d{1,4})/), let y = Int(m.3), y > 0 else { return nil }
        let month = m.2.flatMap { SmartBox.Moment.month($0.trimmingCharacters(in: .whitespaces)) }
        guard m.2 == nil || month != nil, let first = cal.date(from: DateComponents(year: y, month: month ?? 1, day: 1)), let next = cal.date(byAdding: month == nil ? .year : .month, value: 1, to: first),
              let last = cal.date(byAdding: .day, value: -1, to: next) else { return nil }
        let days = cal.dateComponents([.day], from: first, to: next).day ?? 0, full = Date.FormatStyle(locale: SmartBox.english, timeZone: .gmt).weekday(.wide).day().month(.wide).year()
        var rows = m.1 != nil ? [row("Answer", working(first, last), "working day"), row("All days", days, "day")] : [row("Answer", days, "day"), row("Working days", working(first, last), "day")]
        if month == 2 { rows.append(MetaRow("Leap year", isLeap(y) ? "Yes" : "No, one has 29 days")) }
        return rows + [MetaRow("First day", first.formatted(full)), MetaRow("Last day", last.formatted(full))]
    }

    /// "from 2027-01-15 to 2027-06-01 in months": whole months on the calendar, and the days that are left.
    private static func between(_ a: String, _ b: String, inYears: Bool) -> [MetaRow]? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .gmt
        let f = Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day()
        guard let from = try? f.parse(a), let to = try? f.parse(b), from <= to else { return nil }
        let c = cal.dateComponents(inYears ? [.year, .month, .day] : [.month, .day], from: from, to: to), days = cal.dateComponents([.day], from: from, to: to).day ?? 0
        let parts = [(c.year ?? 0, "year"), (c.month ?? 0, "month"), (c.day ?? 0, "day")].filter { $0.0 > 0 }.map { Readable.count($0.0, $0.1) }
        let whole = parts.count == 1 && (inYears ? c.year ?? 0 > 0 : c.month ?? 0 > 0) ? String(inYears ? c.year ?? 0 : c.month ?? 0) : nil
        let said = parts.joined(separator: " ").nonEmpty ?? "The same day"
        return [MetaRow("Answer", said, copy: whole ?? said), MetaRow("In days", Readable.count(days, "day"), copy: String(days)), MetaRow("In weeks", Readable.number(Double(days) / 7), copy: Readable.plain(Double(days) / 7))]
    }
}

private extension String { var nonEmpty: String? { isEmpty ? nil : self } }
