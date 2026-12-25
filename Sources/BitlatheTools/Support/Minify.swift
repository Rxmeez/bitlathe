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

    /// SQL on one line: comments go, and spaces wherever they are not part of a quoted text or name.
    static func sql(_ text: String) -> (text: String, comments: Int) {
        var out = "", comments = 0
        scan(text, line: ["--"], block: true, quotes: ["'", "\"", "`"]) { piece, kind in
            switch kind {
            case .comment:
                // Hints for the database look like comments and are not.
                if piece.hasPrefix("/*+") || piece.hasPrefix("/*!") { out += piece } else {
                    comments += 1
                    if out.last != " " { out += " " }
                }
            case .quoted: out += piece
            case .code:
                var s = piece.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                s = s.replacingOccurrences(of: " ?([(),;]) ?", with: "$1", options: .regularExpression)
                if s.first == " ", let l = out.last, " (,;".contains(l) { s.removeFirst() }
                out += s
            }
        }
        return (out.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression).trimmed(), comments)
    }

    /// Conservative CSS minifier: strips comments and whitespace, keeps strings and url() intact.
    static func css(_ input: String) -> String {
        var out = ""
        out.reserveCapacity(input.count)
        let chars = Array(input)
        var i = 0
        var inString: Character?
        var pendingSpace = false
        func last() -> Character? { out.last }
        while i < chars.count {
            let c = chars[i]
            if let q = inString {
                out.append(c)
                if c == "\\", i + 1 < chars.count { out.append(chars[i + 1]); i += 2; continue }
                if c == q { inString = nil }
                i += 1
                continue
            }
            if c == "\"" || c == "'" { inString = c; if pendingSpace, let l = last(), !"{};:,>+~(".contains(l) { out.append(" ") }; pendingSpace = false; out.append(c); i += 1; continue }
            if c == "/", i + 1 < chars.count, chars[i + 1] == "*" {
                i += 2
                while i + 1 < chars.count, !(chars[i] == "*" && chars[i + 1] == "/") { i += 1 }
                i += 2
                continue
            }
            if c.isWhitespace { pendingSpace = true; i += 1; continue }
            if "{};:,>+~".contains(c) {
                if c == "}" , last() == ";" { out.removeLast() }
                pendingSpace = false
                out.append(c)
                i += 1
                continue
            }
            if pendingSpace, let l = last(), !"{};:,>+~(".contains(l) { out.append(" ") }
            pendingSpace = false
            out.append(c)
            i += 1
        }
        return out.replacingOccurrences(of: ";}", with: "}").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// HTML minifier: removes comments, collapses whitespace between tags; preserves pre/textarea/script/style.
    static func html(_ input: String) -> String {
        var out = ""
        let ns = input as NSString
        let protectPattern = try? NSRegularExpression(pattern: "<(pre|textarea|script|style)\\b[^>]*>[\\s\\S]*?</\\1>", options: .caseInsensitive)
        var cursor = 0
        var segments: [(String, Bool)] = []
        protectPattern?.enumerateMatches(in: input, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m else { return }
            segments.append((ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor)), false))
            segments.append((ns.substring(with: m.range), true))
            cursor = NSMaxRange(m.range)
        }
        segments.append((ns.substring(from: cursor), false))
        for (seg, protected) in segments {
            if protected { out += seg; continue }
            var s = seg.replacingOccurrences(of: "<!--(?!\\[if)[\\s\\S]*?-->", with: "", options: .regularExpression)
            s = s.replacingOccurrences(of: ">\\s+<", with: "><", options: .regularExpression)
            s = s.replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression)
            s = s.replacingOccurrences(of: "\\n", with: "", options: .regularExpression)
            out += s
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
