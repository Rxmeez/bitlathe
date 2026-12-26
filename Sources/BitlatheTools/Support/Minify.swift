import Foundation

enum Minify {
    /// Comments in a text, not counting what only looks like one inside quotes.
    static func commentCount(_ text: String, line markers: [String], block: Bool = true, quotes: Set<Character> = ["\"", "'"]) -> Int {
        var count = 0
        scan(text, line: markers, block: block, quotes: quotes) { _, kind in if kind == .comment { count += 1 } }
        return count
    }

    /// What a warning says when comments did not make it.
    static func commentsLeftOut(_ n: Int, because reason: String = "") -> [String] {
        n == 0 ? [] : ["\(n) comment\(n == 1 ? " was" : "s were") left out\(reason)"]
    }

    private enum Piece { case code, quoted, comment }

    /// Walks a text as code, quoted text and comments. A quote inside quotes is doubled or follows a backslash.
    private static func scan(_ text: String, line markers: [String], block: Bool, quotes: Set<Character>, _ body: (Substring, Piece) -> Void) {
        var i = text.startIndex, start = i
        func flush(to end: String.Index) { if start < end { body(text[start..<end], .code) } }
        while i < text.endIndex {
            let c = text[i], rest = text[i...]
            var end: String.Index?, kind = Piece.quoted
            if quotes.contains(c) {
                var j = text.index(after: i)
                while j < text.endIndex, text[j] != c { j = text.index(text[j] == "\\" ? text.index(after: j) : j, offsetBy: 1, limitedBy: text.endIndex) ?? text.endIndex }
                end = j < text.endIndex ? text.index(after: j) : j
            } else if block, rest.hasPrefix("/*") {
                kind = .comment
                end = rest.dropFirst(2).range(of: "*/")?.upperBound ?? text.endIndex
            } else if markers.contains(where: { rest.hasPrefix($0) }) {
                kind = .comment
                end = rest.firstIndex(where: \.isNewline) ?? text.endIndex
            }
            if let end {
                flush(to: i)
                body(text[i..<end], kind)
                i = end
                start = i
            } else { i = text.index(after: i) }
        }
        flush(to: i)
    }
}
