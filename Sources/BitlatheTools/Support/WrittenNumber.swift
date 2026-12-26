import Foundation
import BitlatheCore

/// Numbers as people write them in different countries: 1,000.5 and 1.000,5 and 1 000,5 and 1'000.5 are the same one.
enum WrittenNumber {
    /// The text with each number in it as a program writes it: no groups, and a point.
    static func normalised(_ text: String) throws -> String {
        // A space groups digits only where threes follow it: "5 ft 100" keeps its own.
        let pattern = "[0-9]{1,3}(?:[ \\u00A0\\u202F\\u2009][0-9]{3})+(?![0-9])(?:[.,][0-9]+)?|[0-9]+(?:[.,'’_][0-9]+)+"
        guard let re = try? NSRegularExpression(pattern: pattern) else { return text }
        var out = "", end = text.startIndex
        for m in re.matches(in: text, range: text.nsRange) {
            guard let r = Range(m.range, in: text) else { continue }
            out += text[end..<r.lowerBound] + (try plain(String(text[r])))
            end = r.upperBound
        }
        return out + text[end...]
    }

    private static func plain(_ written: String) throws -> String {
        let s = written.filter { !" \u{A0}\u{202F}\u{2009}'’_".contains($0) }
        let points = s.filter { $0 == "." }.count, commas = s.filter { $0 == "," }.count
        func grouped(_ mark: Character, in s: Substring) -> Bool {
            let parts = s.split(separator: mark, omittingEmptySubsequences: false)
            // Threes, or as in India twos before the last three: 12,34,567.
            return (1...3).contains(parts[0].count) && parts.last?.count == 3 && parts.dropFirst().dropLast().allSatisfy { $0.count == 3 || $0.count == 2 }
        }
        func without(_ mark: Character, _ s: some StringProtocol) -> String { String(s.filter { $0 != mark }) }
        let unclear = ToolError("“\(written)” can be read in more than one way", hint: "Write it without separators, with a point before the decimals")
        switch (points, commas) {
        case (_, 0) where points <= 1: return s
        case (0, 1):
            // 1,500 is fifteen hundred here; 1,5 and 0,125 can only be decimals.
            let isGroup = grouped(",", in: s[...]) && !s.hasPrefix("0")
            return isGroup ? without(",", s) : s.replacingOccurrences(of: ",", with: ".")
        case (0, _), (_, 0):
            let mark: Character = commas > 0 ? "," : "."
            guard grouped(mark, in: s[...]) else { throw unclear }
            return without(mark, s)
        default:
            // The last mark is the one before the decimals.
            guard let last = s.lastIndex(where: { $0 == "." || $0 == "," }) else { return s }
            let group: Character = s[last] == "." ? "," : "."
            guard s.filter({ $0 == s[last] }).count == 1, grouped(group, in: s[..<last]) else { throw unclear }
            return without(group, s[..<last]) + "." + s[s.index(after: last)...]
        }
    }
}
