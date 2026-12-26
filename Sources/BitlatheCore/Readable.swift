import Foundation

/// Numbers and lengths of time as people read them: grouped, rounded where the digits stop meaning anything, and never
/// "0" for something that is not nothing. `plain` is the same number as it should be pasted: digits only.
public enum Readable {
    static let locale = Locale(identifier: "en_GB")

    /// "1,430.51", "0.0004882", "1.5 × 10⁻¹²".
    public static func number(_ d: Double) -> String { write(d, grouped: true) }
    /// The same digits without the commas: "1430.51", "1.5e-12".
    public static func plain(_ d: Double) -> String { write(d, grouped: false) }

    /// All the digits a Double can vouch for, or nil when `plain` already shows them.
    public static func exactly(_ d: Double) -> String? {
        guard d.isFinite else { return nil }
        let full = String(format: "%.15g", d)
        return full.contains("e") || full == plain(d) ? nil : full
    }

    public static func whole(_ n: Int) -> String { n.formatted(.number.locale(locale)) }
    public static func whole(_ n: UInt64) -> String { n.formatted(.number.locale(locale)) }

    /// "1 day", "3 days", "1,024 bytes".
    public static func count(_ n: Int, _ one: String) -> String { "\(whole(n)) \(one)\(n.magnitude == 1 ? "" : "s")" }

    private static func write(_ d: Double, grouped: Bool) -> String {
        guard d.isFinite else { return d.isNaN ? "not a number" : d < 0 ? "-∞" : "∞" }
        let size = abs(d)
        if size == 0 { return "0" }
        if size >= 1e21 || size < 1e-6 { return scientific(d, grouped: grouped) }
        var decimals = size >= 1000 ? 2 : 4
        // Below one, count from the first digit that is not a zero.
        if size < 1 { decimals = 3 - Int(floor(log10(size))) }
        // 90061001000.000015 is what a division left behind, not a fact.
        if abs(d - d.rounded()) <= size * 1e-12 { decimals = 0 }
        return d.formatted(.number.precision(.fractionLength(0...decimals)).grouping(grouped ? .automatic : .never).locale(locale))
    }

    static func scientific(_ d: Double, digits: Int = 4, grouped: Bool) -> String {
        let parts = String(format: "%.\(digits)g", d).split(separator: "e")
        guard parts.count == 2, let power = Int(parts[1]) else { return String(format: "%.\(digits)g", d) }
        if !grouped { return "\(parts[0])e\(power)" }
        let raised: [Character: Character] = ["-": "⁻", "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹"]
        return "\(parts[0]) × 10\(String(String(power).compactMap { raised[$0] }))"
    }

    /// "1 hour 30 minutes", "1 day 1 hour 1 minute 1.001 seconds", "0.25 seconds", "15 microseconds".
    public static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite else { return number(seconds) }
        if seconds < 0 { return "minus " + duration(-seconds) }
        func say(_ d: Double, _ one: String) -> String { "\(number(d)) \(one)\(number(d) == "1" ? "" : "s")" }
        if seconds > 0, seconds < 1e-6 { return say(seconds * 1e9, "nanosecond") }
        if seconds > 0, seconds < 1e-3 { return say(seconds * 1e6, "microsecond") }
        if seconds < 60 { return say(seconds, "second") }
        var rest = (seconds * 1000).rounded() / 1000, parts: [String] = []
        // A year is 365.25 days here, so only whole years are said as years: "366 days", not "1 year 18 hours".
        if rest.truncatingRemainder(dividingBy: 31_557_600) == 0 { return say(rest / 31_557_600, "year") }
        for (name, size) in [("day", 86_400.0), ("hour", 3600), ("minute", 60)] {
            let n = (rest / size).rounded(.down)
            if n > 0 { parts.append(say(n, name)); rest -= n * size }
        }
        rest = (rest * 1000).rounded() / 1000
        if rest > 0 { parts.append(say(rest, "second")) }
        return parts.joined(separator: " ")
    }
}
