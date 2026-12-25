import Foundation

/// Lays XML out, or takes the layout away, by working on the text itself: only space between elements is ever written or removed.
/// Attribute values, references such as `&#10;`, CDATA, comments and mixed text stay as they were typed.
/// The text has to be well formed; `XMLDocument` sees to that first.
enum XMLLayout {
    private enum Kind { case text, blank, cdata, open, close, empty, other }
    private struct Piece { var kind: Kind; var range: Range<Int>; var match = -1; var isLaidOut = false }

    private static func pieces(_ s: [UInt8]) -> [Piece] {
        var out: [Piece] = [], open: [(at: Int, hasText: Bool, elements: Int, keeps: Bool)] = [], i = 0
        func isSpace(_ b: UInt8) -> Bool { b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D }
        while i < s.count {
            let start = i
            if s[i] != 0x3C {
                while i < s.count, s[i] != 0x3C { i += 1 }
                let blank = s[start..<i].allSatisfy(isSpace)
                if !blank, !open.isEmpty { open[open.count - 1].hasText = true }
                out.append(Piece(kind: blank ? .blank : .text, range: start..<i))
                continue
            }
            func to(_ end: StaticString) { i = HTMLPiece.find(s, end, from: i).map { $0 + end.utf8CodeUnitCount } ?? s.count }
            if HTMLPiece.has(s, i, "<!--") { i += 4; to("-->"); out.append(Piece(kind: .other, range: start..<i)) } else if HTMLPiece.has(s, i, "<![CDATA[") {
                to("]]>")
                if !open.isEmpty { open[open.count - 1].hasText = true }
                out.append(Piece(kind: .cdata, range: start..<i))
            } else if HTMLPiece.has(s, i, "<?") { to("?>"); out.append(Piece(kind: .other, range: start..<i)) } else {
                // A tag, or a DOCTYPE with its own list in [ ].
                let isDeclaration = HTMLPiece.has(s, i, "<!")
                var quote: UInt8?, depth = 0
                while i < s.count {
                    let b = s[i]
                    if isDeclaration, quote == nil, HTMLPiece.has(s, i, "<!--") { i += 4; to("-->"); continue }
                    i += 1
                    if let q = quote { if b == q { quote = nil }; continue }
                    if b == 0x22 || b == 0x27 { quote = b } else if isDeclaration, b == 0x5B { depth += 1 } else if isDeclaration, b == 0x5D { depth -= 1 } else if b == 0x3E, depth == 0 { break }
                }
                if isDeclaration { out.append(Piece(kind: .other, range: start..<i)); continue }
                if s[start + 1] == 0x2F {
                    out.append(Piece(kind: .close, range: start..<i))
                    guard let e = open.popLast() else { continue }
                    out[e.at].match = out.count - 1
                    out[e.at].isLaidOut = !e.hasText && e.elements > 0 && !e.keeps
                    continue
                }
                if !open.isEmpty { open[open.count - 1].elements += 1 }
                let isEmpty = s[i - 2] == 0x2F
                if !isEmpty {
                    let tag = HTMLPiece.text(s, start..<i)
                    var keeps = open.last?.keeps ?? false
                    if tag.contains("xml:space"), let r = tag.range(of: "\\sxml:space\\s*=\\s*[\"'](preserve|default)[\"']", options: .regularExpression) { keeps = tag[r].contains("preserve") }
                    open.append((out.count, false, 0, keeps))
                }
                out.append(Piece(kind: isEmpty ? .empty : .open, range: start..<i))
            }
        }
        return out
    }

    /// One space between the attributes, none at the end, and double quotes where the value has none itself.
    private static func tag(_ s: [UInt8], _ r: Range<Int>, closed: Bool = false) -> [UInt8] {
        var out: [UInt8] = [], quote: UInt8?, space = false, from = 0
        for b in s[r] {
            if let q = quote {
                out.append(b)
                if b == q {
                    if q == 0x27, !out[from...].contains(0x22) { out[from] = 0x22; out[out.count - 1] = 0x22 }
                    quote = nil
                }
                continue
            }
            if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D { space = true; continue }
            if space, b != 0x3E, b != 0x2F, b != 0x3D, out.last != 0x3D { out.append(0x20) }
            space = false
            if b == 0x22 || b == 0x27 { quote = b; from = out.count }
            out.append(b)
        }
        if closed { out.insert(0x2F, at: out.count - 1) }
        return out
    }

    /// `indent` nil puts everything on as few lines as the text allows.
    static func write(_ text: String, indent: String?, declaration: Bool) -> String {
        // Every XML reader takes \r\n for \n.
        let s = Array(text.replacingOccurrences(of: "\r\n", with: "\n").utf8), all = pieces(s)
        var out: [UInt8] = [], depth = 0, i = 0
        let step = indent.map { Array($0.utf8) }
        if declaration, step != nil, !(all.first.map { HTMLPiece.has(s, $0.range.lowerBound, "<?xml ") } ?? false) { out += "<?xml version=\"1.0\" encoding=\"UTF-8\"?>".utf8 }
        func place() {
            guard let step else { return }
            if !out.isEmpty { out.append(0x0A) }
            for _ in 0..<depth { out += step }
        }
        // Whatever comes by here is between elements; the insides of anything with text in it are written in one go.
        while i < all.count {
            let p = all[i]
            i += 1
            switch p.kind {
            case .blank:
                // `<b>Hello</b> <i>world</i>`: on one line it is as likely a space between words.
                if step == nil, depth > 0, !s[p.range].contains(0x0A) { out += s[p.range] }
            case .text, .cdata: out += s[p.range]
            case .other:
                if HTMLPiece.has(s, p.range.lowerBound, "<?xml "), p.range.lowerBound == all[0].range.lowerBound, !declaration { continue }
                place()
                out += s[p.range]
            case .empty:
                place()
                out += tag(s, p.range)
            case .open:
                place()
                if p.match == i { out += tag(s, p.range, closed: true); i += 1 } else if p.isLaidOut { out += tag(s, p.range); depth += 1 } else {
                    out += tag(s, p.range)
                    let end = p.match < 0 ? all.count - 1 : p.match
                    out += s[p.range.upperBound..<all[end].range.upperBound]
                    i = end + 1
                }
            case .close:
                depth = max(depth - 1, 0)
                place()
                out += tag(s, p.range)
            }
        }
        return String(decoding: out, as: UTF8.self)
    }
}
