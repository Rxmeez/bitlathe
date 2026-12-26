import Foundation

/// Requests that are worked out here and now: bills, tips, VAT, averages, a column of a table, chance. And the check that
/// every request goes through: whatever was said has to have changed the answer.
extension SmartBox.Command {

    /// "split 128.50 between 3 people", "15% tip on 48", "average of 3, 4 and 5", "20 usd to eur".
    static func reckoned(_ text: String, tools: [String: AnyTool]) -> SmartBox.Command? {
        func command(_ name: String, _ action: SmartBox.Action?) -> SmartBox.Command? { action.map { .init(name: name, actions: [$0], isExact: true) } }
        if let e = Currency.exchange(in: text) {
            return command("currency", SmartBox.requested(tools["convert.units"], [:], input: "\(e.amount) \(e.from) in \(e.to)", title: "Currency", headline: "\(e.amount) \(e.from) in \(e.to)", reason: "Exchange rates change every day"))
        }
        guard let tool = tools["math.calc"] else { return nil }
        guard text.utf8.count <= 4000 else { return nil }
        // The numbers may stand above the question: "3", "4", "5", then "average".
        let lines = text.split(whereSeparator: \.isNewline)
        for t in [text] + (lines.count > 1 ? [String(lines[lines.count - 1]) + " " + lines.dropLast().joined(separator: " ")] : []) {
            guard let r = Reckoning.result(for: t) else { continue }
            return command("sum", SmartBox.requested(tool, [:], input: t.split(whereSeparator: \.isWhitespace).joined(separator: " "), title: "Calculator", headline: r.title, reason: "Worked out on this Mac"))
        }
        return nil
    }

    // MARK: Chance

    private static let small = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "twelve": 12, "twenty": 20]

    /// "random number between 1 and 100", "roll a dice", "flip a coin".
    static func chance(_ text: String, tools: [String: AnyTool]) -> SmartBox.Command? {
        guard text.utf8.count <= 120, let tool = tools["random.number"] else { return nil }
        let s = Reckoning.tidy(text)
        let n = "(\\d{1,4}|\(small.keys.sorted().joined(separator: "|")))"
        func count(_ g: String) -> Int? { g.isEmpty ? nil : small[g] ?? Int(g) }
        func make(_ options: OptionValues, _ headline: String) -> SmartBox.Command? {
            SmartBox.requested(tool, options, input: nil, title: "Random", headline: headline, reason: "Random, made on this Mac").map { .init(name: "chance", actions: [$0], isExact: true) }
        }
        if s == "heads or tails" { return make(["kind": .string("coin")], "Coin flip") }
        if let g = s.captures("^(?:flip|toss|throw)(?: me| us)? (?:a |\(n) )?coins?(?: (?:\(n) times|(twice)))?$") {
            let k = (count(g[1]) ?? 1) * (count(g[2]) ?? (g[3].isEmpty ? 1 : 2))
            guard (1...1000).contains(k) else { return nil }
            return make(["kind": .string("coin"), "count": .int(k)], k == 1 ? "Coin flip" : "\(k) coin flips")
        }
        let sided = "(?:\(n)[- ]sided )?"
        if let g = s.captures("^(?:roll|throw|toss|cast)(?: me| us)? (?:(?:a |an |the |some )?\(sided)(?:dice|die)|\(n) \(sided)(?:dice|die)|(?:a |an |the )?(?:\(n) ?)?d(\\d{1,4})s?)(?: (?:\(n) times|(twice)))?$") {
            guard g[5].isEmpty || Int(g[5]) != nil else { return nil }
            let sides = count(g[1]) ?? count(g[3]) ?? Int(g[5]) ?? 6, k = (count(g[2]) ?? count(g[4]) ?? 1) * (count(g[6]) ?? (g[7].isEmpty ? 1 : 2))
            guard (2...1000).contains(sides), (1...1000).contains(k) else { return nil }
            return make(["kind": .string("dice"), "sides": .int(sides), "count": .int(k)], (k == 1 ? "Dice roll" : "\(k) dice") + (sides == 6 ? "" : ", \(sides) sides"))
        }
        let value = "(-?\\d{1,15}(?:,\\d{3})*(?:\\.\\d{1,6})?)"
        let form = "^(?:(?:pick|choose|generate|make|draw|select|create|print|output|roll|think of) (?:me |us )?)?(?:(?:a|an|some|any|another|\(n)) )?((?:(?:random|unique|different|distinct|whole) )*)(numbers?|integers?|ints?|decimals?|floats?|)((?: at random)?)"
            + "(?: ?(?:(?:between|from|in|in the range|in range|within)(?: of)? )?\(value) ?(?:and|to|-|–|through|\\.\\.\\.?) ?\(value)| (?:up to|under|below|less than|no more than) \(value))?((?: inclusive| at random)?)((?:,? (?:without|with no|no) (?:repeats|duplicates|repetition))?)$"
        guard let g = s.captures(form), g[2].contains("random") || g[4].contains("random") || g[8].contains("random") || s.captures("^(?:pick|choose|draw|think of) ") != nil && !g[3].isEmpty else { return nil }
        let plural = g[3].hasSuffix("s"), hasRange = !g[5].isEmpty || !g[7].isEmpty
        guard !g[3].isEmpty || hasRange else { return nil }
        func number(_ t: String) -> Decimal? { t.hasPrefix("-") ? Reckoning.decimal(String(t.dropFirst())).map { -$0 } : Reckoning.decimal(t) }
        let fraction = g[3].hasPrefix("decimal") || g[3].hasPrefix("float")
        var low = fraction && !hasRange ? Decimal(0) : Decimal(1), high = fraction && !hasRange ? Decimal(1) : Decimal(100)
        if !g[5].isEmpty { guard let a = number(g[5]), let b = number(g[6]) else { return nil }; (low, high) = (min(a, b), max(a, b)) }
        if !g[7].isEmpty { guard let b = number(g[7]) else { return nil }; high = s.contains("under ") || s.contains("below ") || s.contains("less than ") ? b - 1 : b }
        guard low <= high else { return nil }
        let places = fraction ? 4 : [g[5], g[6], g[7]].map { $0.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first?.count ?? 0 }.max() ?? 0
        let k = count(g[1]) ?? (plural ? 5 : 1), unique = g[2].contains("unique") || g[2].contains("different") || g[2].contains("distinct") || !g[9].isEmpty
        guard (1...1000).contains(k) else { return nil }
        var options: OptionValues = ["kind": .string("number"), "low": .string("\(low)"), "high": .string("\(high)"), "count": .int(k)]
        if places > 0 { options["decimals"] = .int(places) }
        if unique { options["unique"] = .bool(true) }
        return make(options, "\(k == 1 ? "Random number" : "\(k) random numbers"), \(Reckoning.grouped("\(low)")) to \(Reckoning.grouped("\(high)"))")
    }
}

// MARK: - One column of a table

extension SmartBox {
    /// "total the qty column", above a CSV, below it, or before it on the same line.
    static func column(in text: String, tools: [String: AnyTool]) -> Intent? {
        // A first line longer than this names no columns, and is not worth looking through.
        guard text.utf8.count <= 5_000_000, text.utf8.prefix(4000).contains(10), let tool = tools["math.calc"] else { return nil }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let end = t.utf8.firstIndex(of: 10) else { return nil }
        let first = t[..<end], rest = t[end...].trimmingCharacters(in: .newlines)
        var cuts: [(String, String)] = [(String(first), rest)]
        if let last = lastLine(of: t) { cuts.append((last.line, last.above)) }
        if let colon = first.firstIndex(of: ":") { cuts.append((String(first[..<colon]), first[first.index(after: colon)...].trimmingCharacters(in: .whitespaces) + "\n" + rest)) }
        for (line, data) in cuts where line.utf8.count <= 120 {
            guard let (kind, name) = columnAsked(line), let (names, _) = TableColumn.header(of: data) else { continue }
            let ordinals = ["first": 0, "1st": 0, "1": 0, "second": 1, "2nd": 1, "2": 1, "third": 2, "3rd": 2, "3": 2, "fourth": 3, "4th": 3, "4": 3, "last": names.count - 1]
            guard let at = TableColumn.position(of: name, in: names) ?? ordinals[name], names.indices.contains(at), let c = TableColumn(named: names[at], in: data), !c.values.isEmpty else { continue }
            var a = requested(tool, ["column": .string(c.name)], input: data, title: "\(kind.rawValue) of \(c.name)", headline: "\(kind.rawValue) of \(c.name)", reason: "Worked out from that column")
            a?.answerFact = kind.rawValue
            return a.map { Intent(name: "column", data: data, actions: [$0]) }
        }
        return nil
    }

    /// "what's the average of the unit price column in this csv" → the average, "unit price".
    private static func columnAsked(_ line: String) -> (Reckoning.Statistic, String)? {
        guard let (kind, tail) = Reckoning.Statistic.leading(Reckoning.tidy(line)) else { return nil }
        var s = tail.replacingOccurrences(of: "[\"'“”‘’`]", with: "", options: .regularExpression)
        for noise in ["(?:up )", "(?:value |values |number )", "(?:of |for |in |on )", "(?:all )", "(?:of )", "(?:the |my )", "(?:values |numbers )", "(?:of |for |in |on )", "(?:the )", "(?:column |col )"] {
            if let r = s.range(of: "^" + noise, options: .regularExpression) { s.removeSubrange(r) }
        }
        if let r = s.range(of: "(?:^| )(?:column|col|field|values?)?(?: (?:(?:in|of|from|for) )?(?:this|the|these|that|my)?(?: ?(?:csv|tsv|table|data|file|rows|sheet|spreadsheet|below|above|following))*)?$", options: .regularExpression), !r.isEmpty, r.lowerBound > s.startIndex { s.removeSubrange(r) }
        s = s.trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? nil : (kind, s)
    }
}

// MARK: - Nothing left out

/// A wrong answer given calmly is worse than none. Rules read a sentence word by word and could still drop what a word
/// said: "2 hours after 3:45pm" once counted from now. So each answer is tested: change a number, a time, a day, a unit
/// or a place in the request, and the answer has to change too. If it does not, that part was not used, and the box says
/// it is not sure. This holds for every rule, whoever wrote it.
extension SmartBox {
    typealias Understood = (command: Command?, intent: Intent?)

    static func leavesSomethingOut(_ text: String, _ answer: Understood, reading: (String) -> Understood) -> Bool {
        // Only requests in words. Long texts are data with a line about them, and reading them again and again costs too much.
        guard answer.command != nil || answer.intent != nil, text.utf8.count <= 400, let s = Sentence(text) else { return false }
        let given = mark(answer)
        var tried = 0
        for i in s.words.indices where !s.words[i].isData {
            // Nine to five is eight hours on any day: naming one is no part left out.
            if answer.command?.name == "span", dayWords.contains(s.words[i].text) { continue }
            // "the first of the month" names a day, not a length of time.
            if s.words[i].text == "month" || s.words[i].text == "day", namesTheDayOfTheMonth(s.words, at: i) { continue }
            // "401 or 403 when the user is not an admin": the answer is one of the two, and the other was weighed.
            if s.words[i].number != nil, (answer.command?.actions ?? answer.intent?.actions ?? []).first?.tool.id == "http.reference",
               (i > 0 && s.words[i - 1].text == "or") || (i + 1 < s.words.count && s.words[i + 1].text == "or") { continue }
            let others = alternatives(to: i, in: s.words)
            guard !others.isEmpty else { continue }
            tried += 1
            if tried > 8 { return false }
            var same = 0
            for other in others {
                var changed = s.source
                changed.replaceSubrange(s.words[i].core, with: other)
                let r = reading(changed)
                // Not understood any more: the word mattered.
                if r.command == nil, r.intent == nil { continue }
                if mark(r) != given { same = 0; break }
                same += 1
            }
            if same > 0 { return true }
        }
        return false
    }

    /// "first day of the month", "the 1st of every month".
    private static func namesTheDayOfTheMonth(_ words: [Word], at i: Int) -> Bool {
        let after = words[i...].prefix(4).map(\.text)
        if after.first == "day" { return after.count == 4 && after[1] == "of" && after[3] == "month" }
        return i >= 2 && words[i - 2].text == "of" && ["the", "every", "each"].contains(words[i - 1].text)
    }

    /// What an answer comes down to: the tools, their settings and what they work on.
    private static func mark(_ r: Understood) -> [String] {
        let actions = r.command?.actions ?? r.intent?.actions ?? []
        return [r.intent?.data ?? ""] + actions.prefix(1).flatMap { [$0.key, $0.inputOverride ?? "", $0.secondaryInput ?? "", $0.answerFact ?? "", $0.unmet ?? ""] }
    }

    private static let circles: [[String]] = [
        ["monday", "tuesday"], ["wednesday", "thursday"], ["friday", "saturday"], ["sunday", "monday"], ["january", "march"], ["february", "april"], ["may", "june"], ["july", "august"], ["september", "october"], ["november", "december"],
        ["jan", "mar"], ["feb", "apr"], ["jun", "jul"], ["aug", "oct"], ["sep", "nov"], ["dec", "jan"], ["today", "tomorrow"], ["yesterday", "today"], ["noon", "midnight"],
        ["seconds", "minutes"], ["hours", "days"], ["weeks", "months"], ["years", "weeks"], ["second", "minute"], ["hour", "day"], ["week", "month"], ["year", "week"], ["before", "after"],
    ]
    private static let swaps: [String: String] = {
        var out: [String: String] = [:]
        for c in circles { if out[c[0]] == nil { out[c[0]] = c[1] }; if out[c[1]] == nil { out[c[1]] = c[0] } }
        return out
    }()

    private static let dayWords: Set<String> = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "today", "tomorrow", "yesterday"]

    /// Other things that could have been said in this place. Empty for a word that carries no value of its own.
    private static func alternatives(to i: Int, in words: [Word]) -> [String] {
        let t = words[i].text
        if let c = t.wholeMatch(of: /(\d{1,2}):(\d{2})(.*)/), let m = Int(c.2) { return ["\(c.1):\(String(format: "%02d", (m + 1) % 60))\(c.3)"] }
        if let d = t.wholeMatch(of: /(\d{4}-\d{2}-)(\d{2})(.*)/), let n = Int(d.2) {
            // The day beside it, and one well away: a Friday and the Saturday after it have the same next working day.
            return [n == 1 ? 2 : n - 1, (n + 12) % 28 + 1].map { "\(d.1)\(String(format: "%02d", $0))\(d.3)" }
        }
        if let p = t.wholeMatch(of: /(\d+(?:\.\d+)?)(am|pm|%|st|nd|rd|th)/), let n = Double(p.1) { return n == 1 ? ["2\(p.2 == "st" ? "nd" : p.2)"] : ["\(p.2 == "am" || p.2 == "pm" ? "\(Int(nearest: n) == 3 ? 4 : 3)\(p.2)" : p.2 == "%" ? "\(Int(nearest: n) &+ 1)%" : Int(nearest: n) == 4 ? "5th" : "4th")"] }
        // A cap may hide one more ("100001 uuids"), so a small number is tried as well.
        if let n = words[i].number { return ["\(n == .max ? n - 1 : n + 1)", n == 2 ? "3" : "2"] }
        if let n = Double(t), t.contains(".") { return ["\(n + 1)"] }
        if let other = swaps[t] { return [other] }
        if let p = Places.match(words, at: i), p.length == 1 { return ["oslo", "utc"].filter { $0 != t } }
        return []
    }

    /// The same check for an answer that did not come from a rule and cannot be asked again: every number in the request
    /// has to be in what the tool was given.
    static func leavesNumbersOut(_ request: String, _ action: Action) -> Bool {
        guard !action.opensTool, let s = Sentence(request) else { return false }
        let whole = ([action.inputOverride ?? "", action.secondaryInput ?? ""] + action.options.values.map(\.stringValue)).joined(separator: " ").lowercased().split(whereSeparator: \.isWhitespace)
        // Whole numbers, not digits: the 3 of "3 days" is not in "2026-12-30".
        let given = Set(whole.map(String.init) + whole.flatMap { $0.split { !$0.isNumber && $0 != "." }.map(String.init) })
        return s.words.contains { w in
            guard !w.isData, let first = w.text.first, first.isNumber || w.number.map({ $0 > 1 }) == true else { return false }
            guard w.number != nil || w.text.wholeMatch(of: /\d[\d.,:]*(?:am|pm|%)?|\d{4}-\d{2}-\d{2}.*/) != nil else { return false }
            return !given.contains(w.text) && !(w.number.map { given.contains(String($0)) } ?? false)
        }
    }
}
