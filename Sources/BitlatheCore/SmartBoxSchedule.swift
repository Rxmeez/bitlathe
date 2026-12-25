import Foundation

/// A schedule said in words → a cron expression: "every 15 mins", "first of every month at midnight", "twice a day, 6 in
/// the morning and 6 at night", "monday to friday at 9". Nil for what cron cannot say ("every 90 minutes", "the last day
/// of the month"): a schedule that is nearly right runs at the wrong time.
extension SmartBox.Kit {

    /// `asked`: a request for a schedule was made, by the word cron or by asking for a job to be run.
    func cronExpression() -> String? {
        guard asksForSchedule else { return nil }
        let w = words
        func text(_ i: Int) -> String { w.indices.contains(i) && !w[i].isData ? w[i].text : "" }
        func isAny(_ i: Int, _ s: String) -> Bool { s.split(separator: "|").contains(Substring(text(i))) }

        var step: (n: Int, unit: Int)?          // 0 minute, 1 hour, 2 day, 3 week, 4 month, 5 year
        var clocks: [(hour: Int, minute: Int)] = [], window: (Int, Int)?, past: Int?
        var dates: [Int] = [], months: [Int] = [], days: [String] = []
        var twice = false, part: String?, afterEvery = false, i = 0
        var inPurpose = false, unknown = 0
        if w.contains(where: { Self.tellsOfASchedule.contains($0.text) }) { return nil }

        /// "9am", "18:30", "noon", or a bare hour where one is expected; then "in the morning", "at night".
        func clock(at i: Int, bare: Bool) -> (hour: Int, minute: Int, length: Int)? {
            guard let c = SmartBox.Moment.clock(w, at: i, bare: bare) else { return nil }
            var hour = c.hour, length = c.length
            var j = i + length
            if isAny(j, "in") { j += 1; if isAny(j, "the") { j += 1 } } else if isAny(j, "at") { j += 1 }
            if j > i + length, isAny(j, "morning|afternoon|evening|night") { hour = Self.hour(hour, in: text(j)); length = j + 1 - i }
            else if let part, !text(i).contains("m"), !text(i + 1).hasSuffix("m") || text(i + 1).count > 2 { hour = Self.hour(hour, in: part) }
            return (hour, c.minute, length)
        }
        func unit(_ i: Int) -> Int? {
            for (u, names) in ["minute|minutes|min|mins|m", "hour|hours|hr|hrs|h", "day|days", "week|weeks|wk|wks", "month|months", "year|years"].enumerated() where isAny(i, names) { return u }
            return nil
        }
        func day(_ i: Int) -> Int? {
            let t = text(i)
            for (n, names) in ["sunday|sun", "monday|mon", "tuesday|tue|tues", "wednesday|wed|weds", "thursday|thu|thur|thurs", "friday|fri", "saturday|sat"].enumerated()
            where names.split(separator: "|").contains(where: { t == $0 || t == $0 + "s" }) { return n }
            return nil
        }
        func set(_ n: Int, _ u: Int) -> Bool { guard step == nil, n >= 1 else { return false }; step = (n, u); return true }

        while i < w.count {
            guard !w[i].isData else { return nil }
            let every = afterEvery
            afterEvery = false
            // Minutes past the hour: "quarter past every hour", "5 minutes past".
            var k = i, minutes: Int?
            if isAny(k, "a"), isAny(k + 1, "quarter") { k += 1 }
            if isAny(k, "quarter") { minutes = 15; k += 1 } else if isAny(k, "half") { minutes = 30; k += 1 } else if let n = w[k].number, (0...59).contains(n) { minutes = n; k += 1; if unit(k) == 0 { k += 1 } }
            if var m = minutes, isAny(k, "past|after|to|before") {
                let before = isAny(k, "to|before")
                var j = k + 1
                if isAny(j, "every|each|the") { j += 1 }
                let onTheHour = unit(j) == 1
                if onTheHour || !before && j == k + 1 && (j == w.count || isAny(j, "hourly")) && step?.unit == 1 {
                    if before { m = (60 - m) % 60 }
                    past = m; if step == nil { step = (1, 1) }
                    i = onTheHour ? j + 1 : j
                    continue
                }
                if isAny(i, "quarter|half|a"), let c = clock(at: k + 1, bare: true), c.minute == 0 {
                    clocks.append(before ? ((c.hour + 23) % 24, 60 - m) : (c.hour, m)); i = k + 1 + c.length
                    continue
                }
            }
            // "every 15 minutes", "every other day", "every half hour"
            if isAny(i, "every|each|per") || isAny(i, "once|a|an") && isAny(i + 1, "a|an|every|per") {
                i += isAny(i, "once") ? 2 : 1
                if isAny(i, "single") { i += 1 }
                if isAny(i, "half"), unit(i + (isAny(i + 1, "a|an") ? 2 : 1)) == 1 { guard set(30, 0) else { return nil }; i += isAny(i + 1, "a|an") ? 3 : 2; continue }
                if isAny(i, "quarter") {
                    if isAny(i + 1, "hour") || isAny(i + 1, "of") && isAny(i + 2, "an") && isAny(i + 3, "hour") { guard set(15, 0) else { return nil }; i += isAny(i + 1, "of") ? 4 : 2 } else { guard set(3, 4) else { return nil }; i += 1 }
                    continue
                }
                // "every 2nd hour" is a step, "every 2nd of the month" is not.
                if let n = SmartBox.Moment.ordinal(text(i)) ?? ["third": 3, "fourth": 4, "fifth": 5, "sixth": 6][text(i)], let u = unit(i + 1), u < 2 { guard set(n, u) else { return nil }; i += 2; continue }
                if isAny(i, "other|second"), let u = unit(i + 1) { guard set(2, u) else { return nil }; i += 2; continue }
                if let n = w.indices.contains(i) ? w[i].number : nil, let u = unit(i + 1) { guard set(n, u) else { return nil }; i += 2; continue }
                if let u = unit(i) { guard set(1, u) else { return nil }; i += 1; continue }
                if isAny(i, "morning|night|evening|afternoon") { part = text(i); guard set(1, 2) else { return nil }; i += 1; continue }
                afterEvery = true
                continue
            }
            if isAny(i, "twice|2"), isAny(i, "twice") || isAny(i + 1, "times") {
                i += isAny(i, "twice") ? 1 : 2
                guard isAny(i, "a|per|each|every|daily") else { return nil }
                if !isAny(i, "daily") { i += 1 }
                guard isAny(i, "day|daily") else { return nil }
                twice = true; i += 1
                continue
            }
            // "run the nightly backup every day at 1am": the name of the job.
            if isAny(i, "nightly|daily|weekly|monthly|hourly"), i > 0, isAny(i - 1, "the|my|our|this|a"), i + 1 < w.count, !isAny(i + 1, "at|on|cron|schedule|job|run|expression"), w[(i + 1)...].contains(where: { ["every", "each", "at"].contains($0.text) }) { inPurpose = true; i += 1; continue }
            if let macro = ["hourly": 1, "daily": 2, "nightly": 2, "weekly": 3, "monthly": 4, "yearly": 5, "annually": 5, "quarterly": 6][text(i)] {
                guard macro == 6 ? set(3, 4) : set(1, macro) else { return nil }
                i += 1; continue
            }
            // "between 9 and 5", "from 8am to 6pm", "9 to 5"
            let opens = isAny(i, "between|from")
            if opens || w[i].number != nil && !every, let a = clock(at: opens ? i + 1 : i, bare: true) {
                let mid = (opens ? i + 1 : i) + a.length
                if isAny(mid, opens ? "and|to|until|till|-" : "to|until|till"), let b = clock(at: mid + 1, bare: true) {
                    let end = b.hour <= a.hour && b.hour + 12 < 24 ? b.hour + 12 : b.hour
                    guard window == nil, a.minute == 0, b.minute == 0, a.hour < end else { return nil }
                    window = (a.hour, end); i = mid + 1 + b.length
                    continue
                }
                if opens { return nil }
            }
            if let a = day(i) {
                if isAny(i + 1, "to|through|thru|until|till|-"), let b = day(i + 2) { guard a < b || b == 0 else { return nil }; days.append("\(a)-\(b == 0 ? 7 : b)"); i += 3 } else { days.append(String(a)); i += 1 }
                continue
            }
            // "friday nights at 10", "every weekday evening at 6"
            if !days.isEmpty, isAny(i, "morning|mornings|night|nights|evening|evenings|afternoon|afternoons") { part = text(i).hasSuffix("s") ? String(text(i).dropLast()) : text(i); i += 1; continue }
            if isAny(i, "weekday|weekdays") { days.append("1-5"); i += 1; continue }
            if isAny(i, "working|business|work|week"), unit(i + 1) == 2 { days.append("1-5"); i += 2; continue }
            if isAny(i, "weekend|weekends") { days.append("0,6"); i += 1; continue }
            // "the 1st and 15th", "first day of every month", "15th of march"
            let ordinal = SmartBox.Moment.ordinal(text(i)) ?? (isAny(i, "first") ? 1 : nil)
            if let ordinal {
                guard !isAny(i, "first") || day(i + 1) == nil else { return nil }
                dates.append(ordinal); i += 1
                if unit(i) == 2 { i += 1 }
                if isAny(i, "of") { i += 1 }
                if isAny(i, "every|each|the|a") , unit(i + 1) == 4 { i += 2 } else if unit(i) == 4 { i += 1 }
                continue
            }
            if let m = SmartBox.Moment.month(text(i)) {
                months.append(m); i += 1
                if w.indices.contains(i), let n = w[i].number, (1...31).contains(n), clock(at: i, bare: false) == nil { dates.append(n); i += 1 }
                continue
            }
            let expectsHour = i > 0 && (isAny(i - 1, "at") || !clocks.isEmpty && isAny(i - 1, "and|&") || twice)
            if let c = clock(at: i, bare: expectsHour) { clocks.append((c.hour, c.minute)); i += c.length; continue }
            // What the job is for says nothing about when it runs: "a cron that emails the report on fridays at 5pm".
            if Self.scheduleNoise.contains(text(i)) { inPurpose = inPurpose || isAny(i, "to|that|which|for|my|our|this"); i += 1; continue }
            guard inPurpose, unknown < 6, w[i].number == nil, text(0) != "the", !Self.tellsOfASchedule.contains(text(i)) else { return nil }
            unknown += 1; i += 1
        }
        return Self.fields(step: step, clocks: clocks, window: window, past: past, dates: dates, months: months, days: days, twice: twice)
    }

    private static func fields(step: (n: Int, unit: Int)?, clocks: [(hour: Int, minute: Int)], window: (Int, Int)?, past: Int?, dates: [Int], months: [Int], days: [String], twice: Bool) -> String? {
        guard step != nil || !clocks.isEmpty || window != nil || !dates.isEmpty || !months.isEmpty || !days.isEmpty || twice else { return nil }
        var f = ["0", "0", "*", "*", "*"]
        switch step.map({ $0.unit }) {
        case 0:
            guard let n = step?.n, n < 60, clocks.isEmpty, !twice else { return nil }
            f[0] = n == 1 ? "*" : "*/\(n)"; f[1] = "*"
        case 1:
            guard let n = step?.n, n < 24, clocks.isEmpty, !twice else { return nil }
            f[0] = String(past ?? 0); f[1] = n == 1 ? "*" : "*/\(n)"
        case 2: guard let n = step?.n, n < 29 else { return nil }; if n > 1 { f[2] = "*/\(n)" }
        case 3: guard step?.n == 1 else { return nil }; if days.isEmpty { f[4] = "0" }
        case 4: guard let n = step?.n, n < 12 else { return nil }; f[2] = "1"; if n > 1 { f[3] = "*/\(n)" }
        case 5: guard step?.n == 1 else { return nil }; f[2] = "1"; f[3] = "1"
        default: break
        }
        if twice { guard clocks.isEmpty || clocks.count == 2 else { return nil }; if clocks.isEmpty { f[1] = "0,12" } }
        if let first = clocks.first {
            // One expression has one minute: 9:00 and 17:30 need two.
            guard clocks.allSatisfy({ $0.minute == first.minute }), window == nil else { return nil }
            f[0] = String(first.minute); f[1] = Set(clocks.map(\.hour)).sorted().map(String.init).joined(separator: ",")
        }
        if let window {
            if step?.unit == 1, let n = step?.n, n > 1 { f[1] = "\(window.0)-\(window.1)/\(n)" } else { f[1] = "\(window.0)-\(window.1)" }
        }
        if !dates.isEmpty {
            // Cron runs on either when both a date and a weekday are set, which is not what "and" means.
            guard days.isEmpty, step.map({ $0.unit >= 4 || $0.unit < 2 || $0.n == 1 }) ?? true else { return nil }
            f[2] = Set(dates).sorted().map(String.init).joined(separator: ",")
        }
        if !months.isEmpty { f[3] = Set(months).sorted().map(String.init).joined(separator: ","); if dates.isEmpty, days.isEmpty, step == nil { f[2] = "1" } }
        if !days.isEmpty { f[4] = days.joined(separator: ","); if step?.unit == 4 { return nil } }
        return f.joined(separator: " ")
    }

    private static func hour(_ h: Int, in part: String) -> Int {
        switch part {
        case "morning": h == 12 ? 0 : h
        case "night": h == 12 ? 0 : (5...11).contains(h) ? h + 12 : h
        default: h < 12 ? h + 12 : h
        }
    }

    private static let scheduleNoise: Set<String> = ["cron", "a", "an", "the", "for", "that", "which", "runs", "run", "running", "expression", "expressions", "syntax", "string", "schedule", "job", "me", "to", "of", "is", "what", "something", "starting", "and", "in", "on", "at", "as",
                                                     "give", "make", "get", "show", "create", "generate", "write", "build", "entry", "line", "task", "script", "go", "off", "fire", "fires", "firing", "trigger", "execute", "please", "it", "only", "time", "set", "up", "with", "goes", "triggers", "executes", "would", "be", "i", "want", "&", "backup", "sync", "notation", "format", "style", "syntax", "kick", "start", "launch", "how", "say", "you", "crontab", "write", "need", "my", "this", "our"]

    /// Words of a story about a schedule, or of one that cron cannot say.
    private static let tellsOfASchedule: Set<String> = ["failed", "fails", "fail", "did", "didn't", "does", "doesn't", "not", "isn't", "stopped", "stops", "keeps", "kept", "why", "ran", "never", "broken", "broke", "was", "were", "had", "has", "last", "except", "unless", "but", "they", "instead", "too", "than", "because", "late", "if", "when", "missed", "skipped", "skips", "random", "alternate"]

    /// "cron …", or a job that someone asks to be run. "The job runs every 5 minutes" only tells.
    private var asksForSchedule: Bool {
        if words.contains(where: { $0.text == "cron" }) { return true }
        guard let first = words.first?.text, words.contains(where: { ["job", "task", "script", "backup", "sync", "cleanup", "import", "export"].contains($0.text) }) else { return false }
        return ["run", "schedule", "create", "make", "trigger", "execute", "set", "kick", "start", "launch", "fire"].contains(first) || sentence.isPolite && ["a", "my", "this", "job"].contains(first)
    }
}
