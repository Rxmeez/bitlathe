import Foundation
import BitlatheCore

public struct UnixTimeTool: DevTool {
    public static let id = "time.unix"
    public static let name = "Unix Time Converter"
    public static let summary = "Seconds, milliseconds, microseconds and nanoseconds ⇄ dates in any time zone, with relative time"
    public static let category = ToolCategory.inspect
    public static let symbol = "clock"
    public static let keywords = ["unix", "epoch", "timestamp", "date", "time", "iso 8601", "rfc 2822", "utc", "timezone", "milliseconds", "relative"]
    public static let samples = [ToolSample("Seconds", "1700000000"), ToolSample("Milliseconds", "1700000000123"), ToolSample("ISO 8601", "2026-11-12T15:30:00+01:00"), ToolSample("Now", "now")]
    public static let optionFields: [OptionField] = [
        .picker("unit", "Number is in", [.init("auto", "Auto"), .init("s", "Seconds"), .init("ms", "Milliseconds"), .init("us", "Microseconds"), .init("ns", "Nanoseconds")], default: "auto"),
        .text("timeZone", "Time zone", placeholder: "Europe/London", default: "", help: "IANA identifier; blank = system zone"),
        .picker("countIn", "Count in", [.init("off", "Off"), .init("auto", "Auto"), .init("minutes", "Minutes"), .init("hours", "Hours"), .init("days", "Days"), .init("weeks", "Weeks"), .init("months", "Months")], default: "off"),
        .text("cities", "Compare", placeholder: "America/New_York, Asia/Tokyo", default: "America/Los_Angeles, America/New_York, Europe/London, Europe/Berlin, Asia/Kolkata, Asia/Tokyo, Australia/Sydney", advanced: true),
        EachItem.field,
    ]
    public struct Options: ToolOptions {
        public var unit = "auto"
        public var timeZone = ""
        /// "days": lead with how many there are from now until then, or since.
        public var countIn = "off"
        public var each = ""
        public var cities = "America/Los_Angeles, America/New_York, Europe/London, Europe/Berlin, Asia/Kolkata, Asia/Tokyo, Australia/Sydney"
        public init() {}
    }
    public init() {}

    public struct Parsed: Sendable {
        var instant: DateText.Instant
        public var date: Date { instant.date }
        public var source: String
        /// What had to be assumed to read it.
        public var notes: [String] = []
    }

    /// Nil for anything `read` refuses.
    public static func parse(_ raw: String, unit: String = "auto", zone: TimeZone = .current) -> Parsed? {
        try? read(raw, unit: unit, zone: zone)
    }

    /// A date without a zone is read in `zone`.
    public static func read(_ raw: String, unit: String = "auto", zone: TimeZone = .current) throws -> Parsed {
        let text = raw.trimmed()
        guard !text.isEmpty else { throw ToolError.emptyInput }
        if ["now", "today"].contains(text.lowercased()) {
            let t = Date.now.timeIntervalSince1970
            return Parsed(instant: .init(seconds: Int64(t.rounded(.down)), nanos: Int(t.truncatingRemainder(dividingBy: 1) * 1e9)), source: "now")
        }
        if let number = try number(text, unit: unit) { return number }
        if let written = try DateText.read(text, zone: zone) { return Parsed(instant: written.instant, source: written.source, notes: written.notes) }
        // "next friday", "tomorrow at 3pm". All of it has to be the date: what is left out could be what matters.
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
           let m = detector.firstMatch(in: text, range: text.nsRange), let d = m.date, m.range == text.nsRange {
            var t = Int64(d.timeIntervalSince1970.rounded(.down)), notes: [String] = []
            // The detector reads a clock without a zone on this Mac's clock.
            if m.timeZone == nil, zone != .current, text.range(of: "\\b(in \\d|\\d+ \\w+ ago)", options: [.regularExpression, .caseInsensitive]) == nil { t = DateText.resolve(t + Int64(TimeZone.current.secondsFromGMT(for: d)), in: zone, notes: &notes) }
            return Parsed(instant: .init(seconds: t), source: "Natural language", notes: notes)
        }
        throw ToolError("Could not understand \"\(text.prefix(80))\" as a time", hint: "Try a Unix timestamp, ISO 8601, RFC 2822 or 'now'")
    }

    /// Counted in tens, so that every digit of a nanosecond timestamp survives: a Double has room for sixteen of them.
    private static func number(_ text: String, unit: String) throws -> Parsed? {
        guard text.range(of: "^-?(\\d{1,3}(,\\d{3})+|\\d[\\d_]*)(\\.\\d+)?$", options: .regularExpression) != nil else { return nil }
        let digits = text.filter { $0 != "," && $0 != "_" }
        let tooFar = ToolError("\(text.prefix(40)) is too far away to be a date", hint: "Choose the unit it is in under \"Number is in\"")
        guard digits.count <= 36, let n = Decimal(string: digits, locale: Locale(identifier: "en_US_POSIX")) else { throw tooFar }
        let size = abs(n), units = ["s": 0, "ms": 3, "us": 6, "ns": 9]
        let power = units[unit] ?? (digits.contains(".") || size < Decimal(sign: .plus, exponent: 11, significand: 1) ? 0 : size < Decimal(sign: .plus, exponent: 14, significand: 1) ? 3 : size < Decimal(sign: .plus, exponent: 17, significand: 1) ? 6 : 9)
        var seconds = n * Decimal(sign: .plus, exponent: -power, significand: 1), whole = Decimal()
        NSDecimalRound(&whole, &seconds, 0, .down)
        // The furthest a date goes in JavaScript, and past what the calendar here can name.
        guard abs(whole) <= 8_640_000_000_000 else { throw tooFar }
        var rest = (seconds - whole) * 1_000_000_000, nanos = Decimal()
        NSDecimalRound(&nanos, &rest, 0, .down)
        return Parsed(instant: .init(seconds: Int64("\(whole)") ?? 0, nanos: Int("\(nanos)") ?? 0), source: "Unix " + ([0: "seconds", 3: "milliseconds", 6: "microseconds"][power] ?? "nanoseconds"))
    }

    public static func relative(_ date: Date, to now: Date = .now) -> String {
        let delta = date.timeIntervalSince(now), size = abs(delta)
        if size < 5 { return "just now" }
        // To the nearest of what is left, never cut short: three weeks less a second is not "2 weeks", nor 9½ hours "9 hours".
        func many(_ n: Double, _ one: String) -> String { Readable.count(Int(nearest: n), one) }
        let minutes = (size / 60).rounded(), days = (size / 86_400).rounded(), months = (size / 2_629_746).rounded()
        let said: String
        if size < 59.5 { said = many(size.rounded(), "second") }
        else if minutes < 60 { said = many(minutes, "minute") }
        else if minutes < 1440 { said = many((minutes / 60).rounded(.down), "hour") + (minutes.truncatingRemainder(dividingBy: 60) > 0 ? " " + many(minutes.truncatingRemainder(dividingBy: 60), "minute") : "") }
        else if days < 60 { said = days >= 14 && days.truncatingRemainder(dividingBy: 7) == 0 ? many(days / 7, "week") : many(days, "day") }
        else if months < 24 { said = many(months, "month") }
        // Two years and seven months are neither two years nor three.
        else if months < 240 { said = many((months / 12).rounded(.down), "year") + (months.truncatingRemainder(dividingBy: 12) > 0 ? " " + many(months.truncatingRemainder(dividingBy: 12), "month") : "") }
        else { said = many((size / 31_556_952).rounded(), "year") }
        return delta < 0 ? said + " ago" : "in " + said
    }

    /// "2023-11-14T22:13:20.123Z": to the millisecond, which is as fine as anyone reads a time, and without a point when
    /// there is nothing after it. The rows of milli-, micro- and nanoseconds have the rest.
    /// `isWhole`: with every digit, in threes, for data that is decoded.
    static func iso(_ at: DateText.Instant, _ zone: TimeZone, isWhole: Bool = false) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = zone
        let whole = f.string(from: Date(timeIntervalSince1970: Double(at.seconds)))
        let shown = at.nanos == 0 ? 0 : !isWhole ? (at.nanos < 1_000_000 ? 0 : 3) : at.nanos % 1_000_000 == 0 ? 3 : at.nanos % 1000 == 0 ? 6 : 9
        let cut = whole.index(whole.startIndex, offsetBy: whole.count - (whole.hasSuffix("Z") ? 1 : 6))
        return shown == 0 ? whole : whole[..<cut] + "." + String(format: "%09d", at.nanos).prefix(shown) + whole[cut...]
    }

    static func rows(for at: DateText.Instant, zone: TimeZone, cities: [TimeZone]) -> [MetaRow] {
        let date = at.date
        let rfc = DateFormatter()
        rfc.locale = Locale(identifier: "en_US_POSIX")
        rfc.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        rfc.timeZone = zone
        let human = DateFormatter()
        human.dateStyle = .full
        human.timeStyle = .long
        human.timeZone = zone
        let t = date.timeIntervalSince1970
        let cal = Calendar(identifier: .iso8601)
        var c = cal
        c.timeZone = zone
        let comps = c.dateComponents([.weekOfYear, .yearForWeekOfYear, .weekday], from: date)
        let dayOfYear = c.ordinality(of: .day, in: .year, for: date) ?? 0
        let weekday = human.weekdaySymbols[(comps.weekday ?? 1) - 1]
        var rows: [MetaRow] = [
            MetaRow("Local (\(zone.identifier))", human.string(from: date)),
            MetaRow("Time", clock(date, zone)),
            MetaRow("Relative", relative(date)),
            MetaRow("ISO 8601 (UTC)", Self.iso(at, .gmt), style: .mono),
            MetaRow("ISO 8601 (local)", Self.iso(at, zone), style: .mono),
            MetaRow("RFC 2822", rfc.string(from: date), style: .mono),
            MetaRow("Unix seconds", String(at.seconds), style: .mono),
            MetaRow("Unix milliseconds", Self.count(at, 3), style: .mono),
            MetaRow("Unix microseconds", Self.count(at, 6), style: .mono),
            MetaRow("Unix nanoseconds", Self.count(at, 9), style: .mono),
            MetaRow("Date", "\(weekday), \(Self.day(date, zone))"),
            MetaRow("Day", weekday),
            MetaRow("ISO week", "Week \(comps.weekOfYear ?? 0) of \(comps.yearForWeekOfYear ?? 0)", copy: String(comps.weekOfYear ?? 0)),
            MetaRow("Day of the year", String(dayOfYear)),
            MetaRow("UTC offset", Self.offset(zone, date) + (zone.isDaylightSavingTime(for: date) ? " (DST)" : "")),
            MetaRow("Excel serial", String(format: "%.6f", t / 86400 + 25569), style: .mono),
            MetaRow("Mac absolute time", String(format: "%.3f", date.timeIntervalSinceReferenceDate), style: .mono),
            MetaRow("Julian day", String(format: "%.5f", t / 86400 + 2440587.5), style: .mono),
        ]
        return rows + cities.map { row(for: date, in: $0, name: nil) }
    }

    /// The time in another place.
    static func row(for date: Date, in zone: TimeZone, name: String?) -> MetaRow {
        let f = DateFormatter()
        f.locale = Locale.current
        f.dateFormat = "EEE HH:mm (dd MMM)"
        f.timeZone = zone
        let city: String = zone.identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? zone.identifier
        return MetaRow(name ?? city, f.string(from: date) + "  " + Self.offset(zone, date))
    }

    /// "16:34".
    static func clock(_ date: Date, _ zone: TimeZone) -> String {
        var style = Date.FormatStyle(locale: Locale(identifier: "en_GB")).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
        style.timeZone = zone
        return date.formatted(style)
    }

    /// "25 December 2027".
    static func day(_ date: Date, _ zone: TimeZone) -> String {
        var style = Date.FormatStyle(locale: Locale(identifier: "en_GB")).day().month(.wide).year()
        style.timeZone = zone
        return date.formatted(style)
    }

    /// "366 days" from now until then, in whole units. Whole days are counted from midnight to midnight: tomorrow is one
    /// day away, whatever the time is now. A unit too long to say anything gives way to a shorter one ("0 weeks").
    static func count(to date: Date, in unit: String, zone: TimeZone, now: Date = .now) -> MetaRow {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let hours = abs(date.timeIntervalSince(now)) / 3600
        var u: Calendar.Component = ["minutes": .minute, "hours": .hour, "days": .day, "weeks": .weekOfYear, "months": .month][unit] ?? (hours < 48 ? .hour : .day)
        if u == .weekOfYear && hours < 24 * 7 || u == .month && hours < 24 * 31 { u = .day }
        if u == .hour && hours < 2 || hours < 1 && u != .day { u = .minute }
        let whole = u != .hour && u != .minute, from = whole ? cal.startOfDay(for: now) : now, to = whole ? cal.startOfDay(for: date) : date
        // What is left over is part of the answer: 8 hours 44 minutes is not "8 hours", nor 22 weeks 4 days "22 weeks".
        let next: Calendar.Component? = [.hour: .minute, .weekOfYear: .day, .month: .day][u]
        let parts = cal.dateComponents(next.map { [u, $0] } ?? [u], from: min(from, to), to: max(from, to))
        let n = parts.value(for: u) ?? 0, rest = next.flatMap { parts.value(for: $0) } ?? 0
        let names: [Calendar.Component: String] = [.day: "day", .hour: "hour", .weekOfYear: "week", .month: "month"]
        let name = names[u] ?? "minute", left = rest > 0 ? " " + Readable.count(rest, next.flatMap { names[$0] } ?? "minute") : ""
        // Asked in days, the number is the answer; asked "how long", its unit is part of it.
        return MetaRow(date < now ? "How long since" : "How long until", Readable.count(n, name) + left, copy: unit == name + "s" && rest == 0 ? String(n) : nil)
    }

    public static func offset(_ zone: TimeZone, _ date: Date) -> String { offset(zone.secondsFromGMT(for: date)) }

    static func offset(_ s: Int) -> String {
        let sign = s < 0 ? "-" : "+"
        return String(format: "UTC%@%02d:%02d", sign, abs(s) / 3600, (abs(s) % 3600) / 60)
    }

    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        if let list = try await EachItem.output(input.text, row: options.each, read: { item in
            var one = options; one.each = ""
            return try await run(ToolInput(text: item), options: one)
        }) { return list }
        let text = input.text.trimmed()
        guard !text.isEmpty else { throw ToolError.emptyInput }
        let lines = text.components(separatedBy: "\n").map { $0.trimmed() }.filter { !$0.isEmpty }
        let zone = options.timeZone.isEmpty ? TimeZone.current : (TimeZone(identifier: options.timeZone) ?? TimeZone(abbreviation: options.timeZone))
        guard let zone else { throw ToolError("Unknown time zone \"\(options.timeZone)\"", hint: "Use an IANA name like Europe/Paris or an abbreviation like EST") }
        // "San Francisco=America/Los_Angeles" has the name it was asked by.
        let cities: [(name: String?, zone: TimeZone)] = options.cities.split(separator: ",").compactMap { part in
            let pair = part.split(separator: "=").map { $0.trimmed() }
            return pair.last.flatMap { TimeZone(identifier: $0) }.map { (pair.count > 1 ? pair[0] : nil, $0) }
        }
        if lines.count > 1 {
            // Batch mode: one line per timestamp.
            var out: [String] = [], notes: [String] = []
            for l in lines {
                do {
                    let p = try Self.read(l, unit: options.unit, zone: zone)
                    out.append("\(l)  →  \(Self.iso(p.instant, zone))  (\(Self.relative(p.date)))")
                    for n in p.notes where !notes.contains(n) { notes.append(n) }
                } catch let e as ToolError {
                    out.append("\(l)  →  ?" + (e.message.hasPrefix("Could not") ? "" : "  (\(e.message))"))
                }
            }
            return ToolOutput(text: out.joined(separator: "\n"), warnings: notes)
        }
        let parsed = try Self.read(text, unit: options.unit, zone: zone)
        var rows = [MetaRow("Interpreted as", parsed.source)]
        rows += Self.rows(for: parsed.instant, zone: zone, cities: [])
        rows += cities.map { Self.row(for: parsed.date, in: $0.zone, name: $0.name) }
        if options.countIn != "off" {
            // "In 11 months" beside "365 days" only raises a question.
            rows.removeAll { $0.label == "Relative" }
            rows.insert(Self.count(to: parsed.date, in: options.countIn, zone: zone), at: 1)
        }
        var shown = parsed.instant
        // Nobody asks the time to the nanosecond.
        if parsed.source == "now" { shown.nanos = 0 }
        return ToolOutput(text: "", facets: [OutputFacet("ISO 8601", text: Self.iso(shown, zone)), OutputFacet("Unix seconds", text: String(parsed.instant.seconds))], metadata: rows, warnings: parsed.notes)
    }

    /// How many thousandths, millionths or billionths of a second since 1970; there are more of the last than an Int64 holds.
    private static func count(_ at: DateText.Instant, _ power: Int) -> String {
        var n = (Decimal(at.seconds) * 1_000_000_000 + Decimal(at.nanos)) * Decimal(sign: .plus, exponent: power - 9, significand: 1), whole = Decimal()
        NSDecimalRound(&whole, &n, 0, .down)
        return NSDecimalNumber(decimal: whole).description(withLocale: Locale(identifier: "en_US_POSIX"))
    }

    public static func detect(_ s: String) -> DetectionScore? {
        if s.contains("\n") {
            // One timestamp a line; the tool converts each.
            let lines = s.split(separator: "\n").map { $0.trimmed() }.filter { !$0.isEmpty }
            return lines.count <= 1000 && lines.allSatisfy({ (detect($0)?.confidence ?? 0) >= 0.8 }) ? DetectionScore(0.85, "Timestamps") : nil
        }
        guard s.count <= 40 else { return nil }
        if s.range(of: "^[1-9]\\d{8,18}(\\.\\d{1,9})?$", options: .regularExpression) != nil, let v = Double(s) {
            // Between 2001 and 2050 in one unit or another. Outside that a long number is an account, a card or an id.
            let usual = 978_307_200.0..<2_524_608_000.0
            if usual.contains(v) { return DetectionScore(0.88, "Unix timestamp (seconds)") }
            guard !s.contains(".") else { return nil }
            if usual.contains(v / 1e3) { return DetectionScore(0.88, "Unix timestamp (milliseconds)") }
            if usual.contains(v / 1e6) { return DetectionScore(0.85, "Unix timestamp (microseconds)") }
            if usual.contains(v / 1e9) { return DetectionScore(0.85, "Unix timestamp (nanoseconds)") }
            return v >= 1e8 && v < 1e9 ? DetectionScore(0.5, "Unix timestamp (seconds)") : nil
        }
        let day = "\\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\\d|3[01])"
        if s.range(of: "^\(day)[T ]([01]\\d|2[0-3]):[0-5]\\d(:[0-6]\\d([.,]\\d+)?)?\\s?(Z|UTC|GMT|[+-]\\d{2}:?(\\d{2})?)?$", options: .regularExpression) != nil { return DetectionScore(0.95, "ISO 8601 date") }
        if s.range(of: "^\(day)[T ]\\d{2}:\\d{2}(:\\d{2})? ?[A-Z]{2,5}$", options: .regularExpression) != nil, parse(s) != nil { return DetectionScore(0.95, "ISO 8601 date") }
        if s.range(of: "^\\d{8}T\\d{6}Z$", options: .regularExpression) != nil { return DetectionScore(0.92, "ISO 8601 date") }
        if s.range(of: "^\(day)$", options: .regularExpression) != nil { return DetectionScore(0.88, "Date") }
        if s.range(of: "^\\d{4}/\\d{2}/\\d{2}$|^\\d{2}/\\d{2}/\\d{4}$", options: .regularExpression) != nil, parse(s) != nil { return DetectionScore(0.7, "Date") }
        if s.range(of: "^[A-Z][a-z]{2}, \\d{1,2} [A-Z][a-z]{2} \\d{4}", options: .regularExpression) != nil { return DetectionScore(0.95, "RFC 2822 date") }
        // What `date` prints.
        if s.range(of: "^[A-Z][a-z]{2} [A-Z][a-z]{2} [ \\d]\\d \\d{2}:\\d{2}:\\d{2} ([A-Z]{3,4} )?\\d{4}$", options: .regularExpression) != nil { return DetectionScore(0.92, "RFC 2822 date") }
        return nil
    }
}
