import Foundation
import BitlatheCore

/// HTML cut into the pieces a browser sees. Joined again they are the source, byte for byte.
///
/// Templates are HTML with code in it, and the code may stand anywhere: between words, in an attribute, as the name of a tag. It has its
/// own quotes and its own `>`, so whoever reads the markup has to know where it starts and ends.
struct HTMLPiece {
    enum Kind { case text, code, comment, declaration, open, close, raw }
    var kind: Kind
    var range: Range<Int>
    /// Lower case, for `open`, `close` and `raw`: what is inside a script, style, textarea or title.
    var name = ""

    /// Elements that start and end a line, or are not shown: space just inside or outside them is layout.
    static let blocks: Set<String> = [
        "html", "head", "body", "address", "article", "aside", "blockquote", "center", "dd", "details", "dialog", "dir", "div", "dl", "dt", "fieldset", "figcaption",
        "figure", "footer", "form", "frameset", "frame", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hgroup", "hr", "legend", "li", "main", "menu", "nav", "ol",
        "optgroup", "option", "p", "pre", "search", "section", "summary", "table", "caption", "col", "colgroup", "tbody", "td", "tfoot", "th", "thead", "tr", "ul",
    ]

    static func isSpace(_ b: UInt8) -> Bool { b == 0x20 || (0x09...0x0D).contains(b) && b != 0x0B }
    static func isLetter(_ b: UInt8) -> Bool { (0x41...0x5A).contains(b) || (0x61...0x7A).contains(b) }

    static func has(_ s: [UInt8], _ i: Int, _ word: StaticString) -> Bool {
        guard i >= 0, i + word.utf8CodeUnitCount <= s.count else { return false }
        return word.withUTF8Buffer { w in w.indices.allSatisfy { s[i + $0] == w[$0] } }
    }

    static func find(_ s: [UInt8], _ word: StaticString, from: Int) -> Int? {
        var i = from
        while i < s.count { if has(s, i, word) { return i }; i += 1 }
        return nil
    }

    static func text(_ s: [UInt8], _ r: Range<Int>) -> String { String(decoding: s[r], as: UTF8.self) }

    /// Where template code that starts at `i` ends, or nil when none starts there: ERB, EJS, PHP, Blade, Twig, Jinja and Handlebars.
    static func codeEnd(_ s: [UInt8], _ i: Int) -> Int? {
        func upTo(_ close: StaticString, from: Int) -> Int? { find(s, close, from: from).map { $0 + close.utf8CodeUnitCount } }
        guard i + 1 < s.count else { return nil }
        switch (s[i], s[i + 1]) {
        case (0x3C, 0x25): // <% … %>, where %%> is a written-out %>
            var from = i + 2
            while let end = find(s, "%>", from: from) {
                if end > i + 2, s[end - 1] == 0x25 { from = end + 1; continue }
                return end + 2
            }
            return nil
        case (0x3C, 0x3F): // <? … ?>, but not an XML declaration
            guard !has(s, i, "<?xml") else { return nil }
            var j = i + 2
            while j < s.count {
                if has(s, j, "?>") { return j + 2 }
                if has(s, j, "/*") { j = upTo("*/", from: j + 2) ?? s.count; continue }
                if s[j] == 0x23 || has(s, j, "//") { while j < s.count, s[j] != 0x0A, !has(s, j, "?>") { j += 1 }; continue }
                if s[j] == 0x22 || s[j] == 0x27 || s[j] == 0x60 {
                    let quote = s[j]
                    j += 1
                    while j < s.count, s[j] != quote { j += s[j] == 0x5C ? 2 : 1 }
                }
                j += 1
            }
            // PHP at the end of a file is usually left open.
            return has(s, i, "<?php") || has(s, i, "<?=") ? s.count : nil
        case (0x7B, 0x7B):
            if has(s, i, "{{--") { return upTo("--}}", from: i + 4) }
            if has(s, i, "{{!--") { return upTo("--}}", from: i + 5) }
            guard var end = upTo("}}", from: i + 2) else { return nil }
            while end < s.count, s[end] == 0x7D { end += 1 }
            return end
        case (0x7B, 0x25): return upTo("%}", from: i + 2)
        case (0x7B, 0x23): return upTo("#}", from: i + 2)
        case (0x7B, 0x21): return has(s, i, "{!!") ? upTo("!!}", from: i + 3) : nil
        case (0x40, 0x61...0x7A): return directiveEnd(s, i)
        default: return nil
        }
    }

    /// Blade: `@if ($a)` on a line of its own, and `@php … @endphp` as a whole, whose line breaks end its comments.
    private static func directiveEnd(_ s: [UInt8], _ i: Int) -> Int? {
        var j = i + 1
        while j < s.count, isLetter(s[j]) { j += 1 }
        let name = text(s, i + 1..<j)
        guard name.count > 1, directives.contains(name) || name.hasPrefix("end") && directives.contains(String(name.dropFirst(3))) else { return nil }
        if name == "verbatim" || name == "php" && !(j < s.count && s[j] == 0x28) {
            return (name == "php" ? find(s, "@endphp", from: j) : find(s, "@endverbatim", from: j)).map { $0 + 4 + name.utf8.count }
        }
        var before = i
        while before > 0, s[before - 1] == 0x20 || s[before - 1] == 0x09 { before -= 1 }
        guard before == 0 || s[before - 1] == 0x0A else { return nil }
        var end = j, k = j, depth = 0, quote: UInt8?
        while k < s.count, s[k] == 0x20 { k += 1 }
        if k < s.count, s[k] == 0x28 {
            while k < s.count {
                let b = s[k]
                if let q = quote { if b == 0x5C { k += 1 } else if b == q { quote = nil } } else if b == 0x22 || b == 0x27 { quote = b } else if b == 0x28 { depth += 1 } else if b == 0x29 { depth -= 1 }
                k += 1
                if depth == 0, quote == nil { break }
            }
            guard depth == 0 else { return nil }
            end = k
        }
        k = end
        while k < s.count, s[k] == 0x20 || s[k] == 0x09 || s[k] == 0x0D { k += 1 }
        return k == s.count || s[k] == 0x0A ? end : nil
    }
    private static let directives = Set("""
        if elseif else unless isset empty auth guest foreach forelse for while switch case break continue default section show stop overwrite yield extends include includeIf \
        includeWhen includeUnless includeFirst each component slot push prepend stack once error csrf method props php verbatim can cannot canany env production session \
        livewire livewireStyles livewireScripts vite inject parent aware fragment
        """.split(separator: " ").map(String.init))

    /// The end of a tag that starts at `i`: past its `>`, which does not count inside quotes or code.
    static func tagEnd(_ s: [UInt8], _ i: Int) -> Int {
        var j = i + 1, quote: UInt8?, valueFollows = false
        while j < s.count {
            if let end = codeEnd(s, j) { j = end; valueFollows = false; continue }
            let b = s[j]
            if let q = quote { if b == q { quote = nil } } else if b == 0x3E { return j + 1 } else if valueFollows, b == 0x22 || b == 0x27 { quote = b }
            // A quote that does not follow an equals sign is only an odd letter in a name.
            if !isSpace(b) { valueFollows = b == 0x3D }
            j += 1
        }
        return s.count
    }

    static func all(_ s: [UInt8]) -> [HTMLPiece] {
        var out: [HTMLPiece] = [], start = 0, i = 0
        func flush(_ end: Int) { if start < end { out.append(HTMLPiece(kind: .text, range: start..<end)) } }
        func add(_ kind: Kind, _ end: Int, _ name: String = "") {
            flush(i)
            out.append(HTMLPiece(kind: kind, range: i..<end, name: name))
            i = end
            start = end
        }
        while i < s.count {
            if let end = codeEnd(s, i) { add(.code, end); continue }
            guard s[i] == 0x3C, i + 1 < s.count else { i += 1; continue }
            if has(s, i, "<!--") {
                // `<!-->` is a whole comment.
                add(.comment, has(s, i, "<!-->") ? i + 5 : find(s, "-->", from: i + 4).map { $0 + 3 } ?? s.count)
                continue
            }
            if has(s, i, "<![CDATA["), let end = find(s, "]]>", from: i) { add(.declaration, end + 3); continue }
            if s[i + 1] == 0x21 || s[i + 1] == 0x3F { add(.declaration, tagEnd(s, i)); continue }
            let closes = s[i + 1] == 0x2F, first = i + (closes ? 2 : 1)
            guard first < s.count, isLetter(s[first]) || codeEnd(s, first) != nil else { i += 1; continue }
            var j = first
            while j < s.count, codeEnd(s, j) == nil, !isSpace(s[j]), s[j] != 0x3E, s[j] != 0x2F { j += 1 }
            let name = text(s, first..<j).lowercased(), end = tagEnd(s, i)
            add(closes ? .close : .open, end, name)
            guard !closes, ["script", "style", "textarea", "title", "xmp"].contains(name) else { continue }
            var k = i
            while k < s.count {
                if has(s, k, "</"), k + 2 + name.utf8.count <= s.count, text(s, k + 2..<k + 2 + name.utf8.count).lowercased() == name { break }
                k += 1
            }
            if k > i { add(.raw, k, name) }
        }
        flush(s.count)
        return out
    }
}
