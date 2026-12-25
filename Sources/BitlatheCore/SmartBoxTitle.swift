import Foundation

/// Whether the title over an answer is worth its line. "15% of 240", under a field that says "15% of 240", is not: there the
/// answer itself takes the title's place.
extension SmartBox {

    /// True when `title` says nothing that is not in `request`, though it may write it better ("3 + 4 × 2" for "3+4*2"). A
    /// title that tells how the request was read ("2 UUIDs, version 4" for "2 uuids") says more, and stays.
    public static func repeats(title: String, request: String) -> Bool {
        let said = titleWords(request), words = titleWords(title).filter { !joining.contains($0) }
        guard !words.isEmpty, words.allSatisfy(said.contains) else { return false }
        // From what to what matters: "km in miles" is not "miles in km". Only "how many km in a mile" turns them round.
        let units = words.filter { $0.hasPrefix(unitMark) }
        guard units.count > 1, !said.contains("many"), !said.contains("much") else { return true }
        return units == said.filter { units.contains($0) }
    }

    private static let joining: Set = ["a", "an", "and", "as", "at", "for", "from", "in", "is", "of", "on", "the", "to"]
    private static let unitMark = "unit "
    private static let operators: [Character: String] = ["×": "*", "÷": "/", "−": "-", "·": "*"]

    /// Lower case, without punctuation, with a unit under one name however it is written ("72f", "72 °F"), and with the hyphen
    /// of "SHA-256" and the comma of "1,500" gone.
    private static func titleWords(_ s: String) -> [String] {
        let all = Array(s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).replacing("%", with: " percent "))
        var words: [String] = [], word = ""
        func finish() {
            defer { word = "" }
            guard !word.isEmpty else { return }
            // "1.5gb" is an amount and its unit, "0xff" is one number.
            let number = word.prefix { $0.isNumber || $0 == "." }, rest = String(word.dropFirst(number.count))
            if !number.isEmpty, !rest.isEmpty, rest.allSatisfy(\.isLetter), let unit = unitName(rest) { words += [String(number), unit] }
            else { words.append(joining.contains(word) ? word : unitName(word) ?? word) }
        }
        for (i, c) in all.enumerated() {
            let before = i > 0 ? all[i - 1] : " ", after = i + 1 < all.count ? all[i + 1] : " "
            if c.isLetter || c.isNumber || c == "#" { word.append(c) }
            else if ".:".contains(c), before.isNumber || before.isLetter, after.isNumber || after.isLetter { word.append(c) }
            else if c == "," && before.isNumber && after.isNumber || c == "-" && before.isLetter && after.isNumber { continue }
            else {
                finish()
                if let sign = operators[c] ?? ("+*/^<>=".contains(c) ? String(c) : nil) { words.append(sign) }
                // A minus, not the hyphen of a word or a date.
                else if c == "-", !before.isLetter, !after.isLetter { words.append("-") }
            }
        }
        finish()
        return words
    }

    private static func unitName(_ word: String) -> String? {
        if let unit = Quantity.unit(word) { return unitMark + unit.label.lowercased() }
        return ["kb", "mb", "gb", "tb", "pb", "kib", "mib", "gib", "tib", "bytes", "bits"].contains(word) ? unitMark + word : nil
    }
}
