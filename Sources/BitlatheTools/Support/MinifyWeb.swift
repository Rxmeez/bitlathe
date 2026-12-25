import Foundation

// Space means something in CSS and in HTML: `.card :hover` is not `.card:hover`, `calc(1px + 2px)` needs both of its spaces, and
// `<b>Hello</b> <i>world</i>` is two words. These two take out only what the languages themselves say is layout.

extension Minify {
    // MARK: CSS

    private struct CSSToken {
        enum Kind { case space, comment, kept, text, mark }
        var kind: Kind
        var range: Range<Int>
    }

    private static func isHex(_ b: UInt8) -> Bool { (0x30...0x39).contains(b) || (0x41...0x46).contains(b) || (0x61...0x66).contains(b) }
    private static func isCSSName(_ b: UInt8) -> Bool { HTMLPiece.isLetter(b) || (0x30...0x39).contains(b) || b == 0x2D || b == 0x5F || b >= 0x80 }

    private static func cssTokens(_ s: [UInt8], lineComments: Bool) -> [CSSToken] {
        var out: [CSSToken] = [], i = 0
        func has(_ i: Int, _ w: StaticString) -> Bool { HTMLPiece.has(s, i, w) }
        func escape(_ i: inout Int) {
            // `\31 ` is one letter: the space ends the number and belongs to it.
            i += 1
            let first = i
            while i < s.count, i < first + 6, isHex(s[i]) { i += 1 }
            if i == first { i += 1 } else if i < s.count, HTMLPiece.isSpace(s[i]) { i += has(i, "\r\n") ? 2 : 1 }
            i = min(i, s.count)
        }
        while i < s.count {
            let b = s[i], start = i
            var kind = CSSToken.Kind.text
            if HTMLPiece.isSpace(b) {
                kind = .space
                while i < s.count, HTMLPiece.isSpace(s[i]) { i += 1 }
            } else if has(i, "/*") {
                kind = has(i, "/*!") ? .kept : .comment
                i = HTMLPiece.find(s, "*/", from: i + 2).map { $0 + 2 } ?? s.count
            } else if has(i, "//") {
                // Plain CSS has no such comment, but people write them. Kept with its line break it means the same to every reader.
                kind = lineComments ? .comment : .kept
                while i < s.count, s[i] != 0x0A { i += 1 }
                if !lineComments { i = min(i + 1, s.count) }
            } else if b == 0x22 || b == 0x27 {
                i += 1
                while i < s.count, s[i] != b, s[i] != 0x0A { i += s[i] == 0x5C ? 2 : 1 }
                i = min(i + 1, s.count)
            } else if (b == 0x23 || b == 0x40), i + 1 < s.count, s[i + 1] == 0x7B {
                // #{$name} and @{name}
                var depth = 0
                while i < s.count {
                    if s[i] == 0x7B { depth += 1 } else if s[i] == 0x7D { depth -= 1; if depth == 0 { i += 1; break } }
                    i += 1
                }
            } else if isCSSName(b) || b == 0x5C {
                while i < s.count, isCSSName(s[i]) || s[i] == 0x5C { if s[i] == 0x5C { escape(&i) } else { i += 1 } }
                if i < s.count, s[i] == 0x28, HTMLPiece.text(s, start..<i).lowercased() == "url" {
                    var j = i + 1
                    while j < s.count, HTMLPiece.isSpace(s[j]) { j += 1 }
                    if j < s.count, s[j] != 0x22, s[j] != 0x27 {
                        while j < s.count, s[j] != 0x29 { j += s[j] == 0x5C ? 2 : 1 }
                        i = min(j + 1, s.count)
                    }
                }
            } else {
                kind = .mark
                i += 1
            }
            out.append(CSSToken(kind: kind, range: start..<i))
        }
        return out
    }

    private enum CSSPart { case selector, atRule, declaration }

    /// CSS without its comments and layout. `lineComments` is for SCSS and LESS, where `//` starts one.
    static func css(_ input: String, lineComments: Bool = false) -> (text: String, comments: Int) {
        let s = Array(input.utf8), all = cssTokens(s, lineComments: lineComments)
        var out: [UInt8] = [], i = 0, depth = 0, comments = 0, mayDrop = false
        func mark(_ t: CSSToken) -> UInt8? { t.kind == .mark ? s[t.range.lowerBound] : nil }

        while i < all.count {
            if all[i].kind == .space { i += 1; continue }
            if all[i].kind == .comment { comments += 1; i += 1; continue }
            if all[i].kind == .kept { out += s[all[i].range]; i += 1; mayDrop = false; continue }
            // One statement: up to its { or ; or the } that ends the block it is in.
            let start = i
            var k = i + 1
            while k < all.count, [.space, .comment].contains(all[k].kind) { k += 1 }
            let custom = HTMLPiece.has(s, all[i].range.lowerBound, "--") && k < all.count && mark(all[k]) == 0x3A
            var open: [UInt8] = []
            while i < all.count {
                guard let m = mark(all[i]) else { i += 1; continue }
                if m == 0x28 || m == 0x5B || (custom && m == 0x7B) { open.append(m) }
                if m == 0x29 || m == 0x5D || (m == 0x7D && !open.isEmpty) { _ = open.popLast() } else if open.isEmpty, m == 0x7B || m == 0x3B || m == 0x7D { break }
                i += 1
            }
            let end = i < all.count ? mark(all[i]) : nil
            let part: CSSPart = mark(all[start]) == 0x40 ? .atRule : end == 0x7B ? .selector : .declaration
            let before = out.count
            comments += write(all[start..<i], part)
            let isEmpty = custom && out.last == 0x3A
            i += 1
            switch end {
            case 0x7B:
                out.append(0x7B)
                depth += 1
                mayDrop = false
            case 0x3B:
                // Outside every block a stray ; is part of the next selector and spoils it.
                if out.count > before || (depth == 0 && !lineComments) {
                    if isEmpty { out.append(0x20) }
                    out.append(0x3B)
                    mayDrop = !isEmpty && depth > 0
                }
            case 0x7D:
                if isEmpty { out.append(0x20) } else if out.count == before, mayDrop, out.last == 0x3B { out.removeLast() }
                out.append(0x7D)
                depth = max(depth - 1, 0)
                mayDrop = false
            default: break
            }
        }

        func write(_ tokens: ArraySlice<CSSToken>, _ part: CSSPart) -> Int {
            var space = false, dropped = 0, commentBetween = false, brackets = 0, parens = 0, sawColon = false, last: UInt8?
            for t in tokens {
                if t.kind == .space { space = true; continue }
                if t.kind == .comment { dropped += 1; commentBetween = true; continue }
                let m = mark(t), first = s[t.range.lowerBound]
                let combines: (UInt8?) -> Bool = { part == .selector && brackets == 0 && ($0 == 0x3E || $0 == 0x2B || $0 == 0x7E) }
                if let l = last {
                    let after = l == 0x2C || l == 0x28 || l == 0x5B || combines(l) || (l == 0x3A && (part == .declaration || part == .atRule && parens > 0))
                    let ahead = m == 0x2C || m == 0x29 || m == 0x5D || combines(m) || (m == 0x3A && part == .declaration && !sawColon)
                    let glues: (UInt8) -> Bool = { isCSSName($0) || ".%#@+$&\\(/*\"'".utf8.contains($0) }
                    if space, !after, !ahead { out.append(0x20) } else if !space, commentBetween, glues(out[out.count - 1]), glues(first) { out += "/**/".utf8 }
                }
                out += s[t.range]
                if m == 0x5B { brackets += 1 } else if m == 0x5D { brackets -= 1 } else if m == 0x28 { parens += 1 } else if m == 0x29 { parens -= 1 }
                // A colon later in a value is its own: only the one after the property's name is followed by layout.
                last = m == 0x3A && part == .declaration && sawColon ? 0 : m ?? 0
                if m == 0x3A { sawColon = true }
                space = false
                commentBetween = false
            }
            return dropped
        }
        return (String(decoding: out, as: UTF8.self), comments)
    }

    // MARK: HTML

    /// Elements in a line of text. What they start with and end with is the line's own space.
    private static let inline: Set<String> = [
        "a", "abbr", "acronym", "b", "bdi", "bdo", "big", "cite", "code", "data", "del", "dfn", "em", "font", "i", "ins", "kbd", "label", "mark", "q", "s", "samp",
        "small", "span", "strike", "strong", "sub", "sup", "time", "tt", "u", "var",
    ]
    private static let void: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"]

    /// Comments that a browser, a server or a library reads.
    private static func isRead(_ comment: String) -> Bool {
        comment.range(of: "^<!--(\\[if|<!\\[endif|#|!|\\s*/?ko\\b|/?\\$|\\[|\\])", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// HTML without its comments and layout. Runs of space become one, and it goes altogether only at the edges of blocks.
    static func html(_ input: String) -> (text: String, comments: Int) {
        let s = Array(input.utf8)
        var out: [UInt8] = [], comments = 0, space = false, atEdge = true, inHead = false, drawing = 0, drawnText = 0
        var kept: (name: String, depth: Int)?
        func flush() { if space, !atEdge { out.append(0x20) }; space = false }
        for p in HTMLPiece.all(s) {
            switch p.kind {
            case .text:
                if kept != nil { out += s[p.range]; continue }
                for b in s[p.range] {
                    if HTMLPiece.isSpace(b) {
                        // PHP and -%> swallow the line break right after them.
                        if b == 0x0A, !space, HTMLPiece.has(out, out.count - 2, "?>") || HTMLPiece.has(out, out.count - 3, "-%>"), out.count > 2, p.range.lowerBound > 0, s[p.range.lowerBound - 1] == 0x3E, !atEdge { out.append(b) } else { space = true }
                        continue
                    }
                    flush()
                    out.append(b)
                    atEdge = false
                }
            case .code:
                if kept == nil { flush() }
                out += s[p.range]
                atEdge = false
            case .comment:
                let text = HTMLPiece.text(s, p.range)
                guard isRead(text) || p.range.dropFirst(4).contains(where: { HTMLPiece.codeEnd(s, $0) != nil }) else { comments += 1; continue }
                if kept == nil { flush() }
                out += s[p.range]
            case .declaration:
                if kept == nil { flush() }
                out += s[p.range]
            case .raw:
                if p.name == "title", !p.range.contains(where: { HTMLPiece.codeEnd(s, $0) != nil }) {
                    out += HTMLPiece.text(s, p.range).split(whereSeparator: { " \t\n\r\u{0C}\r\n".contains($0) }).joined(separator: " ").utf8
                } else { out += s[p.range] }
                if p.name == "script", HTMLPiece.find(Array(s[p.range]), "document.write", from: 0) != nil { atEdge = false }
            case .open, .close:
                let opens = p.kind == .open
                if let k = kept {
                    out += s[p.range]
                    if p.name == k.name { kept = k.depth + (opens ? 1 : -1) == 0 ? nil : (k.name, k.depth + (opens ? 1 : -1)) }
                    if kept == nil { atEdge = HTMLPiece.blocks.contains(p.name) }
                    continue
                }
                if p.name == "head" { inHead = opens } else if p.name == "body" { inHead = false }
                if p.name == "svg" { drawing = max(drawing + (opens ? 1 : -1), 0) }
                if drawing > 0, ["text", "foreignobject"].contains(p.name) { drawnText = max(drawnText + (opens ? 1 : -1), 0) }
                let isLayout = HTMLPiece.blocks.contains(p.name) || p.name == "br" || inHead || (drawing > 0 && drawnText == 0 && !(opens && p.name == "svg"))
                if isLayout { space = false } else { flush() }
                out += opens ? shortTag(s, p.range) : s[p.range].filter { !HTMLPiece.isSpace($0) }
                if isLayout { atEdge = !(p.name == "svg") } else if !inline.contains(p.name), !["script", "style", "link", "meta", "template"].contains(p.name) { atEdge = false }
                if opens, !void.contains(p.name), s[p.range.upperBound - 2] != 0x2F {
                    let tag = HTMLPiece.text(s, p.range).lowercased()
                    if ["pre", "listing", "plaintext"].contains(p.name) || tag.contains("white-space") || tag.contains("xml:space") { kept = (p.name, 1); atEdge = false }
                }
            }
        }
        return (String(decoding: out, as: UTF8.self).trimmingCharacters(in: ["\n", "\t", " ", "\r"]), comments)
    }

    /// A tag with one space between its attributes. What is in quotes, and code, stays.
    private static func shortTag(_ s: [UInt8], _ r: Range<Int>) -> [UInt8] {
        var out: [UInt8] = [], i = r.lowerBound, quote: UInt8?, space = false, valueFollows = false
        while i < r.upperBound {
            if let end = HTMLPiece.codeEnd(s, i) {
                if space { out.append(0x20); space = false }
                out += s[i..<end]
                i = end
                valueFollows = false
                continue
            }
            let b = s[i]
            i += 1
            if let q = quote { out.append(b); if b == q { quote = nil }; continue }
            if HTMLPiece.isSpace(b) { space = true; continue }
            if space, b != 0x3E { out.append(0x20) }
            space = false
            if valueFollows, b == 0x22 || b == 0x27 { quote = b }
            valueFollows = b == 0x3D
            out.append(b)
        }
        return out
    }
}
