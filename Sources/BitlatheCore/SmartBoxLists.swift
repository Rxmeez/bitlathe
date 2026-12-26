import Foundation

/// Requests that ask for several things at once: "255 in binary and hex". Each of them is an answer, in the
/// order it was asked for, and Copy takes them all.
extension SmartBox {

    /// The name of several facts in one (`Action.answerFact`).
    static func several(_ facts: [String]) -> String? { facts.isEmpty ? nil : facts.joined(separator: "\n") }

    /// "binary, octal and hex".
    static func list(_ names: [String]) -> String { names.count < 2 ? names.first ?? "" : names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "") }

    /// The facts that were asked for by name, one line each for Copy. With their labels: two bare numbers do not say which is which.
    static func several(_ wants: String, in output: ToolOutput) -> Answer? {
        let names = wants.split(whereSeparator: \.isLineBreak).map(String.init)
        let rows = names.compactMap { fact($0, in: output) }
        guard names.count > 1, rows.count == names.count else { return nil }
        let labels = Set(rows.map(\.label))
        return Answer(headline: nil, copyText: rows.map { "\($0.label): \($0.copyText)" }.joined(separator: "\n"), rows: rows,
                      more: output.metadata.filter { !labels.contains($0.label) && !$0.value.isEmpty && !$0.label.hasPrefix("──") })
    }
}

extension SmartBox {
    /// "md5, sha1 and crc32": the hash tool makes them all in one run, and these are its names for those that were asked for.
    static func hashes(_ algorithms: [String], isKeyed: Bool = false, tools: [String: AnyTool]) -> (fact: String, names: String)? {
        guard algorithms.count > 1, case .picker(let choices)? = tools["hash.generate"]?.optionFields.first(where: { $0.key == "algorithm" })?.kind else { return nil }
        let labels = algorithms.compactMap { a in choices.first { $0.value == a }?.label }
        guard labels.count == algorithms.count, let fact = several(labels.map { $0 + (isKeyed ? " (HMAC)" : "") }) else { return nil }
        return (fact, list(algorithms.compactMap { Intent.algorithms[$0] }))
    }
}

extension SmartBox.Intent {
    /// The hashes by their usual names.
    static let algorithms: [String: String] = ["md5": "MD5", "sha1": "SHA-1", "sha256": "SHA-256", "sha384": "SHA-384", "sha512": "SHA-512", "sha3_256": "SHA3-256", "sha3_512": "SHA3-512", "keccak256": "Keccak-256", "blake3": "BLAKE3", "blake2b": "BLAKE2b", "blake2s": "BLAKE2s", "crc32": "CRC-32", "adler32": "Adler-32"]
}

extension SmartBox.Action {
    /// "255 in binary and hex": more than one of the facts is the answer.
    public var asksForSeveral: Bool { answerFact?.hasNewline == true }
}

extension SmartBox.Sentence {
    enum Link: Sendable { case joined, beside }

    /// Whether the item at word `i` goes on with the list whose last item ended before word `end`: "binary *and hex*",
    /// "binary*, hex*", "in binary and *in hex*". `beside` when nothing stands between them: "in hex *binary*".
    func link(_ i: Int, after end: Int) -> Link? {
        guard end > 0, end <= i else { return nil }
        var k = i
        while k > end, ["to", "in", "into", "as", "the", "its", "also"].contains(words[k - 1].text) { k -= 1 }
        if k > end, ["and", "&", "plus", "or"].contains(words[k - 1].text) { k -= 1; if k == end { return .joined } }
        guard k == end else { return nil }
        let last = words[end - 1]
        return source[last.core.upperBound..<last.range.upperBound].contains(",") ? .joined : k == i ? .beside : nil
    }
}
