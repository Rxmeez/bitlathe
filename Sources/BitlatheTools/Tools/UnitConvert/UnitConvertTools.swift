import Foundation
import BitlatheCore

public struct ByteSizeTool: DevTool {
    public static let id = "convert.bytesize"
    public static let name = "Byte Size Converter"
    public static let summary = "Bytes, KB/KiB, MB/MiB, GB/GiB, TB/TiB and bits, decimal and binary at once"
    public static let category = ToolCategory.convert
    public static let symbol = "externaldrive"
    public static let keywords = ["bytes", "kb", "mb", "gb", "kib", "mib", "gib", "size", "storage", "bits", "convert"]
    public static let samples = [ToolSample("Gigabytes", "1.5 GB"), ToolSample("Bytes", "1073741824"), ToolSample("Mebibytes", "512 MiB")]
    public static let optionFields: [OptionField] = [
        .picker("to", "Convert to", [.init("", "Every unit"), .init("bytes", "Bytes"), .init("bits", "Bits")] + units.dropFirst().map { .init($0.0, $0.0) }, default: ""),
        .text("also", "And to", placeholder: "KB, GiB", default: "", help: "More units to lead with", advanced: true),
        .stepper("precision", "Decimals", min: 0, max: 10, default: 3),
    ]
    public struct Options: ToolOptions {
        /// The unit to lead with: "MB".
        public var to = ""
        /// Others to put beside it: "KB, GiB".
        public var also = ""
        public var precision = 3
        public init() {}
    }
    public init() {}

    static let units: [(String, Double)] = [
        ("B", 1), ("KB", 1e3), ("MB", 1e6), ("GB", 1e9), ("TB", 1e12), ("PB", 1e15),
        ("KiB", 1024), ("MiB", 1048576), ("GiB", 1073741824), ("TiB", 1099511627776), ("PiB", 1125899906842624),
    ]

    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = try WrittenNumber.normalised(input.text.trimmed())
        guard let m = text.captures("^((?:[0-9]+(?:\\.[0-9]+)?|\\.[0-9]+))\\s*([A-Za-z]*)$") else { throw ToolError("Enter a size like 1.5 GB, 512 MiB or 1024") }
        // Decimal and not Double, which has no 9007199254740993.
        guard let value = Decimal(string: m[1], locale: Locale(identifier: "en_US_POSIX")), Double(m[1]).map({ $0 < 1e60 }) == true else { throw ToolError("That number is too large") }
        let unit = m[2].isEmpty ? "B" : m[2], lower = unit.lowercased()
        let exactBytes: Decimal
        if lower == "bit" || lower == "bits" || unit == "b" { exactBytes = value / 8 }
        else if lower.hasSuffix("bit") || lower.hasSuffix("bits") {
            let prefix = lower.removingSuffix("s").removingSuffix("bit")
            guard let mult = ["k": 1e3, "m": 1e6, "g": 1e9, "t": 1e12, "ki": 1024, "mi": 1048576, "gi": 1073741824][prefix] else { throw ToolError("Unknown unit \"\(unit)\"") }
            exactBytes = value * Decimal(mult) / 8
        } else {
            let normalized = lower.hasSuffix("ib") ? (lower.prefix(1).uppercased() + "iB") : (lower == "b" || lower == "bytes" || lower == "byte" ? "B" : lower.prefix(1).uppercased() + "B")
            guard let u = Self.units.first(where: { $0.0 == normalized }) else { throw ToolError("Unknown unit \"\(unit)\"", hint: "Use B, KB, MB, GB, TB, KiB, MiB, GiB, TiB or bits") }
            exactBytes = value * Decimal(u.1)
        }
        let bytes = NSDecimalNumber(decimal: exactBytes).doubleValue
        /// All its digits, when it is a whole number too long for a Double to hold.
        func whole(_ amount: Decimal) -> String? {
            let s = "\(amount)"
            return s.count > 15 && s.count <= 30 && s.allSatisfy(\.isNumber) ? s : nil
        }
        func grouped(_ digits: String) -> String {
            String(digits.reversed().enumerated().flatMap { $0.offset > 0 && $0.offset % 3 == 0 ? [",", $0.element] : [$0.element] }.reversed())
        }
        /// "1,500 MB", which copies as 1500. What is too small for the chosen decimals keeps its first digits instead of reading "0".
        func row(_ label: String, _ exact: Decimal, _ unit: String) -> MetaRow {
            if let digits = whole(exact) { return MetaRow(label, "\(grouped(digits)) \(unit)\(["byte", "bit"].contains(unit) ? "s" : "")", style: .mono, copy: digits) }
            let amount = NSDecimalNumber(decimal: exact).doubleValue
            let scale = pow(10, Double(options.precision))
            let rounded = amount >= 1 || options.precision == 0 ? (amount * scale).rounded() / scale : amount
            let shown = rounded.isFinite && (rounded > 0 || amount == 0) ? rounded : amount
            return MetaRow(label, "\(Readable.number(shown)) \(unit)\(["byte", "bit"].contains(unit) && Readable.number(shown) != "1" ? "s" : "")", style: .mono, copy: Readable.plain(shown))
        }
        func size(_ label: String, in table: ArraySlice<(String, Double)>) -> MetaRow {
            guard let u = table.last(where: { bytes >= $0.1 }) else { return row(label, exactBytes, "byte") }
            let two = (bytes / u.1 * 100).rounded() / 100
            return MetaRow(label, "\(Readable.number(two)) \(u.0)", copy: "\(Readable.plain(two)) \(u.0)")
        }
        let decimal = Self.units[1...5], binary = Self.units[6...]
        var rows = [row("Bytes", exactBytes, "byte")] + Self.units.dropFirst().map { row($0.0, exactBytes / Decimal($0.1), $0.0) } + [row("Bits", exactBytes * 8, "bit")]
        // Rows that would say 0.0000015 of something help nobody, unless it is the unit that was asked for.
        let wanted = options.to.isEmpty ? nil : rows.first { $0.label.lowercased() == options.to.lowercased() }
        let also = try options.also.split(separator: ",").map { $0.trimmed() }.filter { !$0.isEmpty }.map { name in
            guard let row = rows.first(where: { $0.label.lowercased() == name.lowercased() }) else { throw ToolError("Unknown unit \"\(name)\"", hint: "Use bytes, bits, KB, MB, GB, TB, KiB, MiB, GiB or TiB") }
            return row
        }
        if !options.to.isEmpty, wanted == nil { throw ToolError("Unknown unit \"\(options.to)\"", hint: "Use bytes, bits, KB, MB, GB, TB, KiB, MiB, GiB or TiB") }
        rows = zip(rows, [1] + Self.units.dropFirst().map(\.1) + [0.125]).filter { bytes == 0 || bytes / $1 >= 0.001 }.map(\.0)
        let sizes = [size("Size", in: decimal), size("Size (binary)", in: binary)]
        if let wanted {
            let factor = wanted.label == "Bytes" ? 1 : wanted.label == "Bits" ? 0.125 : Self.units.first { $0.0 == wanted.label }?.1 ?? 1
            let digits = "\(exactBytes / Decimal(factor))"
            let exact = (digits.count <= 26 ? digits : Readable.exactly(bytes / factor)).flatMap { $0 == wanted.copyText ? nil : MetaRow("Exactly", $0, style: .mono) }
            rows = [wanted] + (also.isEmpty ? exact.map { [$0] } ?? [] : also) + rows.filter { r in r.label != wanted.label && !also.contains { $0.label == r.label } } + sizes
        } else if ["b", "byte", "bytes", "bit", "bits"].contains(lower) {
            // Bytes are what they came as; the readable size is what is new.
            rows = (bytes < 1000 ? rows : [sizes[0], sizes[1]] + rows)
        } else { rows += sizes }
        return ToolOutput(text: "", metadata: UnitConverterTool.withoutRepeats(rows))
    }

    public static func detect(_ s: String) -> DetectionScore? {
        // Length guard + a regex without overlapping quantifiers: `[0-9]*\.?[0-9]+` is quadratic on a long run of digits.
        guard s.utf8.count <= 40 else { return nil }
        return s.range(of: "^(?:[0-9]+(?:\\.[0-9]+)?|\\.[0-9]+)\\s*([KMGTP]i?B|[kmgt]b|bytes?|bits?)$", options: [.regularExpression, .caseInsensitive]) != nil ? DetectionScore(0.8, "Byte size") : nil
    }
}

public struct UnitConverterTool: DevTool {
    public static let id = "convert.units"
    public static let name = "Unit Converter"
    public static let summary = "Time, length, weight, temperature, volume, area and speed, plus data rates and CSS px/pt/rem/em"
    public static let category = ToolCategory.convert
    public static let symbol = "ruler"
    public static let keywords = ["units", "duration", "milliseconds", "seconds", "data rate", "mbps", "px", "pt", "rem", "em", "css", "convert",
                                  "length", "miles", "km", "weight", "kg", "pounds", "temperature", "celsius", "fahrenheit", "litres", "speed", "area"]
    public static let samples = [ToolSample("Duration", "90061001 ms"), ToolSample("Length", "26.2 miles"), ToolSample("Temperature", "72 °F"), ToolSample("Data rate", "100 Mbps"),
                                 ToolSample("CSS", "24px", options: ["kind": .string("css")])]
    public static let optionFields: [OptionField] = [
        .picker("kind", "Kind", [.init("auto", "Auto"), .init("duration", "Duration"), .init("length", "Length"), .init("weight", "Weight"), .init("temperature", "Temperature"), .init("volume", "Volume"),
                                 .init("area", "Area"), .init("speed", "Speed"), .init("rate", "Data rate"), .init("css", "CSS units")], default: "auto"),
        .text("to", "Convert to", placeholder: "km", default: "", help: "Blank shows every unit"),
        .stepper("baseFont", "Base px", min: 8, max: 32, default: 16, visibleWhen: ("kind", ["css", "auto"])),
        EachItem.field,
    ]
    public struct Options: ToolOptions {
        public var kind = "auto"
        /// The unit to lead with: "km", "celsius", "rem".
        public var to = ""
        public var baseFont = 16
        public var each = ""
        public init() {}
    }
    public init() {}

    static let rates: [(String, [String], Double)] = [
        ("bit/s", ["bps", "bit/s"], 1), ("Kbit/s", ["kbps", "kbit/s"], 1e3), ("Mbit/s", ["mbps", "mbit/s"], 1e6), ("Gbit/s", ["gbps", "gbit/s"], 1e9),
        ("B/s", ["b/s", "bytes/s"], 8), ("KB/s", ["kb/s", "kbs"], 8e3), ("MB/s", ["mb/s", "mbs"], 8e6), ("GB/s", ["gb/s", "gbs"], 8e9),
        ("KiB/s", ["kib/s"], 8 * 1024), ("MiB/s", ["mib/s"], 8 * 1048576), ("GiB/s", ["gib/s"], 8 * 1073741824),
    ]
    private static let css = ["px", "pt", "rem", "em", "pc", "vw", "vh", "%"]

    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        if let list = try await EachItem.output(input.text, row: options.each, read: { item in
            var one = options; one.each = ""
            return try await run(ToolInput(text: item), options: one)
        }) { return list }
        var text = input.text.trimmed()
        guard !text.isEmpty else { throw ToolError.emptyInput }
        if options.kind == "auto" || options.kind == "duration", let iso = ISODuration(text) { return try iso.output { try quantity($0, .duration, to: options.to) } }
        if let e = Currency.exchange(in: text + (options.to.isEmpty ? "" : " in " + options.to)) {
            var out = ToolOutput(text: "", metadata: Currency.rows(for: e))
            out.isNotice = true
            return out
        }
        text = try WrittenNumber.normalised(text)
        let m = text.captures("^(-?(?:[0-9]+(?:\\.[0-9]+)?|\\.[0-9]+))\\s*([A-Za-zµμ/%]*)$")
        let value = m.flatMap { Double($0[1]) }, unit = m?[2].lowercased() ?? ""
        if let value, abs(value) > 1e60 { throw ToolError("That number is too large") }
        switch options.kind {
        case "css": guard let value else { throw ToolError("Enter a size like 24px or 1.5rem") }; return try css(value, unit, options)
        case "rate": guard let value else { throw ToolError("Enter a rate like 100 Mbps") }; return try rate(value, unit, to: options.to)
        case "auto":
            if let value {
                if Self.css.contains(unit) || unit.isEmpty && abs(value) < 200 { return try css(value, unit, options) }
                if Self.rates.contains(where: { $0.1.contains(unit) }) { return try rate(value, unit, to: options.to) }
                if unit.isEmpty { return try quantity(text + " s", .duration, to: options.to) }
            }
            return try quantity(text, nil, to: options.to)
        default:
            let d = Quantity.Dimension(rawValue: options.kind) ?? .duration
            // A bare number takes the first unit of its kind; for a duration that is seconds.
            let usual = d == .duration ? "s" : Quantity.units(of: d)[0].symbol
            return try quantity(unit.isEmpty && value != nil ? "\(text) \(usual)" : text, d, to: options.to)
        }
    }

    // MARK: Everything with a dimension

    private func quantity(_ text: String, _ dimension: Quantity.Dimension?, to: String) throws -> ToolOutput {
        guard let amount = Quantity.amount(text, in: dimension) else {
            throw ToolError("Could not read \"\(text.prefix(60))\"", hint: "Enter a value with a unit, such as 1500 ms, 26.2 miles, 72 °F or 100 Mbps")
        }
        let base = amount.base, d = amount.dimension
        guard base.isFinite else { throw ToolError("That number is too large") }
        if d == .temperature, base < 0 { throw ToolError("Nothing is colder than absolute zero (-273.15 °C)") }
        func row(_ u: Quantity.Unit) -> MetaRow {
            let v = u.value(ofBase: base)
            return MetaRow(u.label, u.text(v), style: .mono, copy: u.plain(v))
        }
        let own = amount.parts.count == 1 ? amount.parts[0].unit : nil
        var targets: [Quantity.Unit] = []
        for to in to.split(separator: ",").map({ $0.trimmed() }) where !to.isEmpty {
            guard let target = Quantity.unit(to, in: d) else { throw ToolError("\(to) does not measure \(d == .duration ? "time" : d.rawValue)", hint: "Try \(Quantity.units(of: d).prefix(4).map(\.symbol).joined(separator: ", "))") }
            if !targets.contains(target) { targets.append(target) }
        }
        // Tiny and huge readings are noise, unless they are what was asked for.
        let others = Quantity.units(of: d).filter { u in
            let size = abs(u.value(ofBase: base))
            return !targets.contains(u) && (d == .temperature || base == 0 || (0.01..<1e15).contains(size))
        }
        var rows = others.map(row)
        if let target = targets.first {
            rows = targets.map(row) + rows
            // "5 ft 10.87 in"
            if let name = Quantity.together(targets) { rows.insert(MetaRow(name, Quantity.text(ofBase: base, in: targets)), at: 0) }
            if targets.count == 1, d != .temperature, let exact = Readable.exactly(target.value(ofBase: base)) { rows.insert(MetaRow("Exactly", exact, style: .mono), at: 1) }
        } else if d == .duration, base >= 0, case let words = Readable.duration(base), own.map({ $0.text(amount.parts[0].value) != words }) ?? true {
            rows.insert(MetaRow("In words", words), at: 0)
        } else if let own, let natural = Self.counterpart[own.symbol], let i = rows.firstIndex(where: { $0.label == Quantity.unit(natural, in: d)?.label }) {
            rows.insert(rows.remove(at: i), at: 0)
        } else if let own, let i = rows.firstIndex(where: { $0.label != own.label }) {
            rows.insert(rows.remove(at: i), at: 0)
        }
        if d == .duration, base >= 0, base < 1e12 {
            if !targets.isEmpty { rows.append(MetaRow("In words", Readable.duration(base))) }
            rows.append(MetaRow("HH:MM:SS", Self.clock(seconds: base), style: .mono))
            rows.append(MetaRow("ISO 8601", Self.iso(seconds: base), style: .mono))
        }
        return ToolOutput(text: "", metadata: d == .duration ? Self.withoutRepeats(rows) : rows)
    }

    /// "Seconds: 5,400 seconds" says it twice. Only the first row, which stands large on its own, needs its unit.
    static func withoutRepeats(_ rows: [MetaRow]) -> [MetaRow] {
        rows.enumerated().map { i, row in
            guard i > 0, let space = row.value.firstIndex(of: " "), row.value[space...].dropFirst().lowercased().removingSuffix("s") == row.label.lowercased().removingSuffix("s") else { return row }
            return MetaRow(row.label, String(row.value[..<space]), style: row.style, copy: row.copyText)
        }
    }

    /// What someone who gives one unit usually wants to know.
    private static let counterpart = ["km": "miles", "miles": "km", "m": "ft", "ft": "m", "in": "cm", "cm": "in", "mm": "in", "yd": "m", "nmi": "km", "light years": "km", "kg": "lb", "lb": "kg", "g": "oz", "oz": "g", "st": "kg", "mg": "g", "t": "kg", "US tons": "kg",
                                      "°C": "°F", "°F": "°C", "K": "°C", "l": "US gal", "ml": "US fl oz", "US gal": "l", "UK gal": "l", "US pt": "ml", "UK pt": "ml", "US cups": "ml", "US fl oz": "ml", "tbsp": "ml", "tsp": "ml", "m³": "l",
                                      "m²": "ft²", "ft²": "m²", "acres": "ha", "ha": "acres", "km²": "sq mi", "sq mi": "km²", "km/h": "mph", "mph": "km/h", "m/s": "km/h", "knots": "km/h",
                                      "d": "h", "h": "min", "min": "s", "s": "ms", "wk": "d", "y": "d", "fortnights": "d", "decades": "y", "centuries": "y"]

    // MARK: CSS and data rates

    private func css(_ value: Double, _ unit: String, _ options: Options) throws -> ToolOutput {
        let base = Double(min(max(options.baseFont, 1), 1000))
        let px: Double = switch unit {
        case "pt": value * 4 / 3
        case "rem", "em": value * base
        case "pc": value * 16
        case "in": value * 96
        case "cm": value * 96 / 2.54
        case "mm": value * 96 / 25.4
        case "", "px": value
        default: throw ToolError("\(unit) depends on the page and cannot be converted", hint: "Supported: px, pt, rem, em, pc, in, cm, mm")
        }
        /// A length is pasted into a style sheet, so its unit comes along.
        func row(_ label: String, _ v: Double, _ unit: String) -> MetaRow { MetaRow(label, "\(Readable.number(v))\(unit)", style: .mono, copy: "\(Readable.plain(v))\(unit)") }
        let note = "(base \(options.baseFont))"
        var rows = [row("px", px, "px"), row("pt", px * 3 / 4, "pt"), row("rem \(note)", px / base, "rem"), row("em \(note)", px / base, "em"), row("pc", px / 16, "pc"), row("in", px / 96, "in"),
                    row("cm", px / 96 * 2.54, "cm"), row("mm", px / 96 * 25.4, "mm"), row("@2x px", px * 2, "px"), row("@3x px", px * 3, "px")]
        // Pixels are wanted in rem, everything else in pixels.
        let leads = options.to.isEmpty ? [["px", ""].contains(unit) ? "rem" : "px"] : options.to.lowercased().split(separator: ",").map { $0.trimmed() }
        for lead in leads.reversed() {
            guard let i = rows.firstIndex(where: { $0.label == lead || $0.label.hasPrefix(lead + " (") }) else { throw ToolError("Unknown CSS unit \"\(lead)\"") }
            rows.insert(rows.remove(at: i), at: 0)
        }
        return ToolOutput(text: "", metadata: rows)
    }

    private func rate(_ value: Double, _ unit: String, to: String) throws -> ToolOutput {
        guard let r = Self.rates.first(where: { $0.1.contains(unit) }) else { throw ToolError("Unknown data rate unit \"\(unit)\"", hint: "Supported: bps, Kbps, Mbps, Gbps, B/s, KB/s, MB/s, GB/s, MiB/s") }
        let bits = value * r.2
        func row(_ u: (String, [String], Double)) -> MetaRow { MetaRow(u.0, "\(Readable.number(bits / u.2)) \(u.0)", style: .mono, copy: Readable.plain(bits / u.2)) }
        // A line in bits a second is wanted in bytes a second, and the other way round.
        let usual = r.2 >= 8 && r.0.hasSuffix("B/s") ? "Mbit/s" : bits >= 8e6 ? "MB/s" : "KB/s"
        let leads = try (to.isEmpty ? [usual] : to.split(separator: ",").map { $0.trimmed() }).map { name in
            guard let lead = Self.rates.first(where: { $0.0.lowercased() == name.lowercased() || $0.1.contains(name.lowercased()) }) else { throw ToolError("Unknown data rate unit \"\(name)\"") }
            return lead
        }
        var rows = leads.map(row) + Self.rates.filter { u in !leads.contains { $0.0 == u.0 } }.filter { (bits == 0 || abs(bits / $0.2) >= 0.001) }.map(row)
        if bits > 0 {
            rows.append(MetaRow("1 GB takes", Self.roughly(8e9 / bits)))
            rows.append(MetaRow("1 GiB takes", Self.roughly(8 * 1073741824 / bits)))
        }
        return ToolOutput(text: "", metadata: rows)
    }

    /// How long a download takes: nobody needs the fraction of a second after a minute.
    private static func roughly(_ seconds: Double) -> String { Readable.duration(seconds >= 60 ? seconds.rounded() : (seconds * 100).rounded() / 100) }

    // MARK: Machine forms

    static func clock(seconds: Double) -> String {
        let total = Int((seconds * 1000).rounded()) / 1000, ms = Int((seconds * 1000).rounded()) % 1000
        return String(format: "%02d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60) + (ms > 0 ? String(format: ".%03d", ms) : "")
    }
    static func iso(seconds: Double) -> String {
        // ISO 8601 has fractions for the seconds: PT1.5S.
        let fraction = abs(seconds) < 1e9 ? Int(((seconds - seconds.rounded(.down)) * 1000).rounded()) : 0
        var rem = Int(nearest: fraction == 1000 ? seconds.rounded() : seconds.rounded(.down))
        let ms = fraction == 1000 || fraction == 0 ? "" : String(format: ".%03d", fraction).replacingOccurrences(of: "0+$", with: "", options: .regularExpression)
        let d = rem / 86400; rem %= 86400
        let h = rem / 3600; rem %= 3600
        let m = rem / 60; rem %= 60
        var s = "P"
        if d > 0 { s += "\(d)D" }
        if h > 0 || m > 0 || rem > 0 || !ms.isEmpty || d == 0 { s += "T" }
        if h > 0 { s += "\(h)H" }
        if m > 0 { s += "\(m)M" }
        if rem > 0 || !ms.isEmpty || (d == 0 && h == 0 && m == 0) { s += "\(rem)\(ms)S" }
        return s
    }

    public static func detect(_ s: String) -> DetectionScore? {
        guard s.utf8.count <= 40, s.contains(where: \.isNumber) else { return nil }
        if ISODuration(s) != nil { return DetectionScore(0.92, "ISO 8601 duration") }
        if s.range(of: "^-?(?:[0-9]+(?:\\.[0-9]+)?|\\.[0-9]+)\\s*(ms|ns|µs|us|sec|secs|seconds?|mins?|minutes?|hours?|hrs?|days?|weeks?|[KMG]?bps|[KMG]i?B/s|px|pt|rem|em)$", options: [.regularExpression, .caseInsensitive]) != nil {
            return DetectionScore(0.75, "Value with a unit")
        }
        return Quantity.isUnmistakable(s) ? DetectionScore(0.75, "Value with a unit") : nil
    }
}

/// "P1DT12H30M", as calendars, APIs and video sites write a length of time.
struct ISODuration {
    /// Years, months, weeks, days, hours, minutes, seconds.
    let parts: [Double]
    let isNegative: Bool

    init?(_ text: String) {
        let s = text.trimmed()
        guard let m = s.wholeMatch(of: /([-+])?P(?:(\d+)Y)?(?:(\d+)M)?(?:(\d+)W)?(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+(?:[.,]\d+)?)S)?)?/), !s.hasSuffix("P"), !s.hasSuffix("T") else { return nil }
        parts = [m.2, m.3, m.4, m.5, m.6, m.7, m.8].map { $0.flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) } ?? 0 }
        isNegative = m.1 == "-"
    }

    var words: String {
        let said = zip(parts, ["year", "month", "week", "day", "hour", "minute", "second"]).filter { $0.0 != 0 }.map { n, unit in "\(n == n.rounded() ? String(Int(n)) : String(n)) \(unit)\(n == 1 ? "" : "s")" }
        return (isNegative ? "minus " : "") + (said.isEmpty ? "0 seconds" : said.joined(separator: " "))
    }

    func output(_ inUnits: (String) throws -> ToolOutput) throws -> ToolOutput {
        let first = MetaRow("In words", words)
        // A month is 28 to 31 days: there is no number of seconds to give.
        guard parts[0] == 0, parts[1] == 0 else { return ToolOutput(text: "", metadata: [first, MetaRow("In seconds", "It depends on the date: months and years differ in length")]) }
        let seconds = zip(parts.dropFirst(2), [604_800.0, 86_400, 3600, 60, 1]).reduce(0) { $0 + $1.0 * $1.1 }
        let rest = try inUnits("\(seconds) s").metadata.filter { $0.label != "In words" }
        return ToolOutput(text: "", metadata: isNegative ? [first] : [first] + rest)
    }
}
