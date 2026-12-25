import Foundation

/// Whether the title over an answer is worth its line. "15% of 240", under a field that says "15% of 240", is not: there the
/// answer itself takes the title's place.
extension SmartBox {

    /// True when `title` says nothing that is not in `request`. A title that tells how the request was read ("Time in
    /// Tokyo" for "tokyo", "2 UUIDs, version 4" for "2 uuids") says more, and stays.
    public static func repeats(title: String, request: String) -> Bool {
        let said = Set(titleWords(request)), words = titleWords(title)
        guard !words.isEmpty, !said.isEmpty else { return false }
        return words.allSatisfy { word in
            said.contains(word) || joining.contains(word) || sameWord[word].map { !said.isDisjoint(with: $0) } == true
        }
    }

    private static let joining: Set = ["a", "an", "and", "as", "at", "for", "from", "in", "is", "of", "on", "the", "to"]

    /// Lower case, without punctuation, and with the hyphen of "SHA-256" and the comma of "1,500" gone.
    private static func titleWords(_ s: String) -> [String] {
        let plain = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).replacingOccurrences(of: "%", with: " percent ")
        var words: [String] = [], word = ""
        func finish() { if !word.isEmpty { words.append(word); word = "" } }
        let all = Array(plain)
        for (i, c) in all.enumerated() {
            let inside = i > 0 && i + 1 < all.count && all[i - 1].isLetter || i > 0 && all[i - 1].isNumber
            if c.isLetter || c.isNumber || "+*/^<>=#".contains(c) { word.append(c) }
            else if ".:".contains(c), inside, i + 1 < all.count, all[i + 1].isLetter || all[i + 1].isNumber { word.append(c) }
            else if "-,".contains(c), inside, i + 1 < all.count, all[i + 1].isNumber { continue }
            else { finish() }
        }
        finish()
        return words
    }

    /// Units are written out in titles, whichever way they were asked for.
    private static let sameWord: [String: Set<String>] = [:]
}
