import Foundation

/// Counting from a moment: "2 hours after 3:45pm", "3 days before 2026-12-30", "tomorrow plus 2 weeks", "add 45 minutes to
/// 9:15am", and the time from one moment to another. The moment that was named is always the one that is counted from.
extension SmartBox.Moment {
    typealias Word = SmartBox.Word
    typealias Step = (unit: Calendar.Component, count: Int)

    // MARK: Lengths of time

    /// Each unit of a length: the calendar's part, how many of them it is, and its size in seconds, to tell large from small.
    private static let lengths: [String: (unit: Calendar.Component, times: Int, seconds: Int)] = {
        var out: [String: (unit: Calendar.Component, times: Int, seconds: Int)] = [:]
        func add(_ words: String, _ unit: Calendar.Component, _ times: Int, _ seconds: Int) { for w in words.split(separator: " ") { out[String(w)] = (unit, times, seconds) } }
        add("second seconds sec secs s", .second, 1, 1); add("minute minutes min mins m", .minute, 1, 60); add("hour hours hr hrs h", .hour, 1, 3600)
        add("day days d", .day, 1, 86_400); add("week weeks wk wks w", .weekOfYear, 1, 604_800); add("fortnight fortnights", .weekOfYear, 2, 1_209_600)
        add("month months", .month, 1, 2_629_800); add("quarter quarters", .month, 3, 7_889_400); add("year years yr yrs", .year, 1, 31_557_600); add("decade decades", .year, 10, 315_576_000)
        return out
    }()

    static func isUnit(_ word: String) -> Bool { lengths[word] != nil }

    /// `n` of a unit in whole steps of the calendar: 1.5 hours is 90 minutes. Nil for what no calendar has (1.5 months).
    private static func steps(_ n: Double, _ word: String) -> [Step]? {
        guard let u = lengths[word], n >= 0, n * Double(u.times) < 1e10 else { return nil }
        let whole = n * Double(u.times)
        if whole == whole.rounded() { return [(u.unit, Int(whole))] }
        if u.unit == .year { let m = whole * 12; return m == m.rounded() ? [(.month, Int(m))] : nil }
        guard u.unit != .month else { return nil }
        // Whole days stay days, so that they keep their hour when the clocks change; only the rest is hours.
        let seconds = (n * Double(u.seconds)).rounded()
        guard abs(seconds - n * Double(u.seconds)) < 1e-6 * Double(u.seconds), seconds > 0 else { return nil }
        let days = u.seconds >= 86_400 ? Int(seconds) / 86_400 : 0, rest = Int(seconds) - days * 86_400
        let left: Step = rest % 3600 == 0 ? (.hour, rest / 3600) : rest % 60 == 0 ? (.minute, rest / 60) : (.second, rest)
        return (days > 0 ? [(.day, days)] : []) + (rest > 0 ? [left] : [])
    }

    /// "2 hours", "an hour and a half", "2 hours and 15 minutes", "1h 30m", "2h30m", "half an hour", "a week", "1.5 days".
    static func length(_ w: [Word], at start: Int) -> (steps: [Step], length: Int)? {
        func text(_ k: Int) -> String { k < w.count && !w[k].isData ? w[k].text : "" }
        func number(_ k: Int) -> Double? {
            guard k < w.count, !w[k].isData else { return nil }
            if ["a", "an", "another"].contains(w[k].text) { return 1 }
            if let n = w[k].number { return w[k].text.hasPrefix("x") ? nil : Double(n) }
            return w[k].text.wholeMatch(of: /\d{1,9}\.\d{1,6}/) == nil ? nil : Double(w[k].text)
        }
        // "2h30m", "1h30", "1d12h", "30m": one word, and its size from the smallest unit in it.
        func glued(_ k: Int) -> (steps: [Step], size: Int)? {
            let t = text(k)
            guard let last = t.last, t.first?.isNumber == true, t.contains(where: { "dhms".contains($0) }), let m = t.wholeMatch(of: /(?:(\d{1,4})d)?(?:(\d{1,5})h)?(?:(\d{1,6})(?:m|min|mins)?)?(?:(\d{1,6})s)?/), m.2 != nil || !last.isNumber else { return nil }
            let units: [(Substring?, Calendar.Component, Int)] = [(m.1, .day, 86_400), (m.2, .hour, 3600), (m.3, .minute, 60), (m.4, .second, 1)]
            let found = units.compactMap { digits, unit, size in digits.flatMap { Int($0) }.map { (step: (unit: unit, count: $0) as Step, size: size) } }
            return found.last.map { (found.map(\.step), $0.size) }
        }
        // "3 business days": on their own, not part of a longer length.
        if start < w.count, let n = w[start].number ?? (["a", "one"].contains(text(start)) ? 1 : nil), let used = workingDays(w, at: start + 1) { return ([(workingDay, n)], used + 1) }
        var out: [Step] = [], k = start, smallest = Int.max
        while true {
            var i = k
            if !out.isEmpty, text(i) == "and" { i += 1 }
            var found: [Step]?, size = 0
            if let g = glued(i) { found = g.steps; size = g.size; i += 1 }
            else if text(i) == "half", let u = lengths[text(i + 1)] ?? (["a", "an"].contains(text(i + 1)) ? lengths[text(i + 2)] : nil) {
                let at = lengths[text(i + 1)] != nil ? i + 1 : i + 2
                found = steps(0.5, text(at)); size = u.seconds; i = at + 1
            } else if out.isEmpty, let (n, used) = quarters(text, i), let u = lengths[text(i + used)] {
                found = steps(n, text(i + used)); size = u.seconds; i += used + 1
            } else if let n = number(i), let u = lengths[text(i + 1)] {
                // "2 and a half hours" is caught below by the unit; "an hour and a half" here.
                let half = text(i + 2) == "and" && ["a", "one"].contains(text(i + 3)) && text(i + 4) == "half" && lengths[text(i + 5)] == nil
                found = steps(half ? n + 0.5 : n, text(i + 1)); size = u.seconds; i += half ? 5 : 2
            } else if out.isEmpty, let n = number(i), text(i + 1) == "and", ["a", "one"].contains(text(i + 2)), text(i + 3) == "half", let u = lengths[text(i + 4)] {
                found = steps(n + 0.5, text(i + 4)); size = u.seconds; i += 5
            }
            // Only from large to small: "3 days and 2 weeks" is not one length, and neither is "2 hours 3 hours".
            guard let found, size < smallest else { break }
            out += found; smallest = size; k = i
        }
        return out.isEmpty ? nil : (out, k - start)
    }

    /// "a quarter of an hour", "three quarters of an hour".
    private static func quarters(_ text: (Int) -> String, _ i: Int) -> (Double, Int)? {
        for (words, n) in [(["a", "quarter", "of", "an"], 0.25), (["quarter", "of", "an"], 0.25), (["three", "quarters", "of", "an"], 0.75), (["3", "quarters", "of", "an"], 0.75)]
        where words.indices.allSatisfy({ text(i + $0) == words[$0] }) { return (n, words.count) }
        return nil
    }

    // MARK: Sums

    private static func shift(_ steps: [Step], by sign: Int) -> [Step] { steps.map { ($0.unit, $0.count * sign) } }

    /// This moment, and then so much later or earlier. "now" counted from is no longer now.
    private func moved(_ steps: [Step], words: Int) -> Self {
        var m = self
        m.isNow = false; m.offset += steps; m.words = words
        return m
    }

    /// A sum that starts at word `i`, with its length first: "2 hours after 3:45pm", "in 3 days", "add 2 weeks to friday".
    static func sum(_ w: [Word], at i: Int) -> (moment: Self, length: Int)? {
        func text(_ k: Int) -> String { k < w.count && !w[k].isData ? w[k].text : "" }
        func based(_ steps: [Step], at k: Int) -> (moment: Self, length: Int)? {
            guard let base = match(w, at: k) else { return nil }
            return (base.moment.moved(steps, words: k - i + base.length), k - i + base.length)
        }
        if ["add", "plus"].contains(text(i)), let l = length(w, at: i + 1), ["to", "onto", "after"].contains(text(i + 1 + l.length)) { return based(l.steps, at: i + 2 + l.length) }
        if ["subtract", "take", "minus", "deduct", "remove"].contains(text(i)), let l = length(w, at: i + 1) {
            let k = i + 1 + l.length + (text(i + 1 + l.length) == "away" || text(i + 1 + l.length) == "off" ? 1 : 0)
            if ["from", "before"].contains(text(k)) { return based(shift(l.steps, by: -1), at: k + 1) }
            return text(k - 1) == "off" ? based(shift(l.steps, by: -1), at: k) : nil
        }
        // "the next working day after friday"
        if ["next", "first", "previous", "last"].contains(text(i)), let used = workingDays(w, at: i + 1), ["after", "before", "from"].contains(text(i + 1 + used)) {
            return based([(workingDay, text(i + 1 + used) == "before" ? -1 : 1)], at: i + 2 + used)
        }
        let ahead = text(i) == "in"
        var k = ahead ? i + 1 : i, steps: [Step]
        if let l = length(w, at: k) { steps = l.steps; k += l.length }
        // "the day after tomorrow", "week before christmas".
        else if let u = lengths[text(text(k) == "the" ? k + 1 : k)], text(k).count > 2, ["before", "after"].contains(text(text(k) == "the" ? k + 2 : k + 1)) {
            steps = [(u.unit, u.times)]; k += text(k) == "the" ? 2 : 1
        } else { return nil }

        let next = text(k), after = text(k + 1)
        if ["earlier", "later"].contains(next), after == "than" { return based(shift(steps, by: next == "earlier" ? -1 : 1), at: k + 2) }
        if next == "prior", after == "to" { return based(shift(steps, by: -1), at: k + 2) }
        func done(_ steps: [Step], _ end: Int) -> (moment: Self, length: Int) { (Self().moved(steps, words: end - i), end - i) }
        if ["from", "before", "after"].contains(next), after == "now" { return done(shift(steps, by: next == "before" ? -1 : 1), k + 2) }
        if ["from", "after", "past", "before"].contains(next) { return based(shift(steps, by: next == "before" ? -1 : 1), at: k + 1) }
        if next == "ago" { return ahead ? nil : done(shift(steps, by: -1), k + 1) }
        if next == "earlier" { return ahead ? nil : done(shift(steps, by: -1), k + 1) }
        if next == "later" || next == "hence" { return ahead ? nil : done(steps, k + 1) }
        return ahead ? done(steps, k) : nil
    }

    /// What follows a moment: "3:45pm plus 2 hours", "tomorrow - 3 days", "now +2h".
    static func continued(_ m: Self, _ w: [Word], at start: Int, from first: Int) -> (moment: Self, length: Int) {
        var m = m, i = start
        while i < w.count, !w[i].isData {
            var sign = 0, k = i, words = w
            switch w[i].text {
            case "plus", "+", "add": sign = 1; k += 1
            case "minus", "-", "–", "−", "less", "subtract": sign = -1; k += 1
            default:
                // "+2h", "+3 days".
                guard let c = w[i].text.first, "+-−".contains(c), w[i].text.dropFirst().first?.isNumber == true else { return (m, i - first) }
                sign = c == "+" ? 1 : -1
                words[i].text = String(w[i].text.dropFirst()); words[i].number = SmartBox.Sentence.number(words[i].text)
                if let q = SmartBox.Sentence.quantity(words[i].text) {
                    var unit = words[i]; unit.text = q.unit; unit.number = nil
                    words[i].text = q.number; words[i].number = SmartBox.Sentence.number(q.number)
                    guard let l = length([words[i], unit], at: 0) else { return (m, i - first) }
                    m = m.moved(shift(l.steps, by: sign), words: i + 1 - first); i += 1
                    continue
                }
            }
            guard let l = length(words, at: k) else { break }
            i = k + l.length
            m = m.moved(shift(l.steps, by: sign), words: i - first)
        }
        return (m, i - first)
    }

    /// Hours, minutes or seconds were added, so the answer is a time of day.
    var countsHours: Bool { offset.contains { [.hour, .minute, .second].contains($0.unit) } }
    /// Counted from a moment that was named, not from now.
    var isAnchored: Bool { !offset.isEmpty && !isRelative }

    // MARK: From one moment to another

    /// How long it is from `a` to `b`, in days when neither has a time of day. "Between 10pm and 6am" goes past midnight,
    /// and "25 december to 3 january" into the next year.
    static func span(_ a: Self, _ b: Self, in zone: TimeZone, now: Date = Date()) -> (from: Date, to: Date, inDays: Bool)? {
        var a = a, b = b
        // "between 9am and 5pm tomorrow", "from 1 march 9am to 5pm": one day for both.
        func onlyClock(_ m: Self) -> Bool { m.clock != nil && m.day == nil && m.weekday == nil && m.dayOffset == nil && m.absolute == nil && m.place == nil }
        let bothClocks = onlyClock(a) && onlyClock(b)
        if onlyClock(a), !onlyClock(b), b.clock != nil { a.day = b.day; a.weekday = b.weekday; a.weekdayShift = b.weekdayShift; a.dayOffset = b.dayOffset }
        else if onlyClock(b), !onlyClock(a), a.clock != nil { b.day = a.day; b.weekday = a.weekday; b.weekdayShift = a.weekdayShift; b.dayOffset = a.dayOffset }
        if let da = a.day, da.year == nil, let y = b.day?.year { a.day?.year = b.day.map { ($0.month, $0.day) < (da.month, da.day) } == true ? y - 1 : y }
        let follows = b.weekday != nil || b.day != nil && b.day?.year == nil
        if let ya = a.day?.year, b.day != nil, b.day?.year == nil { b.day?.year = ya }
        guard let from = a.date(in: zone, now: now), var to = b.date(in: zone, now: now) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        if to < from {
            let step: Calendar.Component? = bothClocks || onlyClock(b) ? .day : b.weekday != nil ? .weekOfYear : follows ? .year : nil
            if let step { guard let later = cal.date(byAdding: step, value: 1, to: to) else { return nil }; to = later }
        }
        let inDays = [a, b].allSatisfy { ($0.clock == nil && $0.absolute == nil || $0.isNow) && !$0.countsHours }
        return (from, to, inDays)
    }

    static func days(from a: Date, to b: Date, in zone: TimeZone) -> Int {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        return cal.dateComponents([.day], from: cal.startOfDay(for: a), to: cal.startOfDay(for: b)).day ?? 0
    }
}
