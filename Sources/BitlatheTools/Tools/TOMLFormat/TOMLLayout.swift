import Foundation
import BitlatheCore

/// Tidies TOML without rewriting it. Comments, quotes, table order, number styles and multi-line strings are carried
/// over as they are; only spacing changes: around `=`, `,` and brackets, the indentation of long arrays, and the blank
/// line above each table. The text must already parse. Nil when something here is not understood.
struct TOMLLayout {
    private let lines: [[UInt8]]
    private var n = 0
    private var out: [LaidOutLine] = []
    /// Comments waiting to see whether a table follows, which they then belong to.
    private var pending: [(text: [UInt8], blankBefore: Bool)] = []
    private var blanks = 0
    /// How far the document indents the lines of an array: as its author did the first time.
    private var step: Int?

    private init(_ text: String) { lines = TextLayout.lines(text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text) }

    static func format(_ text: String) -> String? {
        var layout = TOMLLayout(text)
        guard layout.run() else { return nil }
        return TextLayout.text(layout.out, like: text)
    }

    private mutating func run() -> Bool {
        while n < lines.count {
            let line = TextLayout.trimmingEnd(lines[n]), lead = Self.lead(line)
            if lead == line.count { blanks += 1; n += 1; continue }
            if line[lead] == TextLayout.hash {
                pending.append((Array(line[lead...]), blanks > 0))
                blanks = 0; n += 1
                continue
            }
            if line[lead] == UInt8(ascii: "[") {
                guard header(line, lead) else { return false }
            } else {
                flush()
                guard pair(line, lead) else { return false }
            }
        }
        flush()
        while out.last?.isBlank == true { out.removeLast() }
        return true
    }

    private static func lead(_ line: [UInt8]) -> Int { line.firstIndex { !TextLayout.isSpace($0) } ?? line.count }

    private mutating func flush() {
        for c in pending {
            if c.blankBefore, !out.isEmpty { out.append(.blank) }
            out.append(LaidOutLine(indent: 0, code: [], comment: c.text))
        }
        pending = []
        if blanks > 0, !out.isEmpty { out.append(.blank) }
        blanks = 0
    }

    private mutating func header(_ line: [UInt8], _ lead: Int) -> Bool {
        // A table starts after a blank line, with any comment that stands right above it.
        let afterHeader = out.last?.code.first == UInt8(ascii: "[")
        if !afterHeader || !pending.isEmpty {
            if blanks > 0 || pending.isEmpty { blanks = 1 } else { pending[pending.lastIndex { $0.blankBefore } ?? 0].blankBefore = true }
        }
        flush()
        var i = lead, code: [UInt8] = [], quote: UInt8 = 0, depth = 0
        while i < line.count {
            let b = line[i]
            if quote != 0 {
                code.append(b)
                if b == UInt8(ascii: "\\"), quote == 34, i + 1 < line.count { i += 1; code.append(line[i]) } else if b == quote { quote = 0 }
            } else if !TextLayout.isSpace(b) {
                if b == 34 || b == 39 { quote = b }
                if b == UInt8(ascii: "[") { depth += 1 }
                code.append(b)
                if b == UInt8(ascii: "]") { depth -= 1; if depth == 0 { i += 1; break } }
            }
            i += 1
        }
        guard depth == 0 else { return false }
        return finish(line, from: i, code: code, indent: 0)
    }

    /// Ends a line at a comment or at nothing.
    private mutating func finish(_ line: [UInt8], from: Int, code: [UInt8], indent: Int, verbatim: Bool = false) -> Bool {
        var at = from
        while at < line.count, TextLayout.isSpace(line[at]) { at += 1 }
        var l = LaidOutLine(indent: indent, code: verbatim ? code : TextLayout.trimmingEnd(code))
        if at < line.count {
            guard line[at] == TextLayout.hash else { return false }
            l.comment = TextLayout.trimmingEnd(Array(line[at...]))
            l.commentColumn = at
            var gap = 0
            while at - gap > 0, TextLayout.isSpace(line[at - gap - 1]) { gap += 1 }
            l.commentGap = gap
        }
        out.append(l)
        n += 1
        return true
    }

    // MARK: key = value

    private mutating func pair(_ line: [UInt8], _ lead: Int) -> Bool {
        var i = lead, code: [UInt8] = [], quote: UInt8 = 0
        while i < line.count {
            let b = line[i]
            if quote != 0 {
                code.append(b)
                if b == UInt8(ascii: "\\"), quote == 34, i + 1 < line.count { i += 1; code.append(line[i]) } else if b == quote { quote = 0 }
            } else if b == UInt8(ascii: "=") { break
            } else if !TextLayout.isSpace(b) {
                if b == 34 || b == 39 { quote = b }
                code.append(b)
            }
            i += 1
        }
        guard i < line.count else { return false }
        return value(line, i + 1, code: code + Array(" = ".utf8))
    }

    private enum Token { case start, open, close, openTable, closeTable, comma, equals, word }

    private mutating func value(_ first: [UInt8], _ from: Int, code: [UInt8]) -> Bool {
        var current = first, i = from, piece = code, indent = 0
        var nesting: [Bool] = []            // true for an inline table
        var last = Token.start, done = false
        var raw = false                     // the piece begins inside a multi-line string, so it keeps its own spaces

        func gap(before next: Token) -> Bool {
            switch (last, next) {
            case (.start, _), (_, .comma), (.open, _), (_, .close): false
            case (.openTable, .closeTable): false
            default: true
            }
        }
        func add(_ bytes: [UInt8], as token: Token) {
            if gap(before: token) { piece.append(TextLayout.space) }
            piece += bytes
            last = token
        }

        while true {
            var comment: Int?
            scan: while i < current.count {
                let b = current[i]
                switch b {
                case _ where TextLayout.isSpace(b): i += 1
                case TextLayout.hash:
                    comment = i
                    break scan
                case UInt8(ascii: "["): add([b], as: .open); nesting.append(false); i += 1
                case UInt8(ascii: "{"): add([b], as: .openTable); nesting.append(true); i += 1
                case UInt8(ascii: "]"), UInt8(ascii: "}"):
                    guard let table = nesting.popLast() else { return false }
                    if piece.isEmpty, indent > 0 { indent = nesting.count * (step ?? 4) }
                    add([b], as: table ? .closeTable : .close)
                    i += 1
                    // A closed list is a value like any other to what follows it.
                    last = .word
                    done = nesting.isEmpty
                case UInt8(ascii: ","): add([b], as: .comma); i += 1
                case UInt8(ascii: "="): add([b], as: .equals); i += 1
                case 34, 39:
                    let long = i + 2 < current.count && current[i + 1] == b && current[i + 2] == b
                    var text = [UInt8](repeating: b, count: long ? 3 : 1)
                    i += text.count
                    if gap(before: .word) { piece.append(TextLayout.space) }
                    last = .word
                    var closed = false
                    while !closed {
                        while i < current.count {
                            if b == 34, current[i] == UInt8(ascii: "\\"), i + 1 < current.count { text += [current[i], current[i + 1]]; i += 2; continue }
                            if current[i] == b, !long { text.append(b); i += 1; closed = true; break }
                            if long, current[i...].starts(with: [b, b, b]) {
                                // Up to two quotes may stand right before the closing three.
                                while i < current.count, current[i] == b { text.append(b); i += 1 }
                                closed = true
                                break
                            }
                            text.append(current[i]); i += 1
                        }
                        if closed { piece += text; break }
                        guard long, n + 1 < lines.count else { return false }
                        // The string goes on: this line is part of it and keeps every space it has.
                        out.append(LaidOutLine(indent: 0, code: (raw ? [] : [UInt8](repeating: TextLayout.space, count: indent)) + piece + text, verbatim: true))
                        n += 1
                        current = lines[n]; i = 0; piece = []; text = []; indent = 0; raw = true
                    }
                    if nesting.isEmpty { done = true }
                default:
                    var word: [UInt8] = []
                    while i < current.count, !TextLayout.isSpace(current[i]), !Array(",[]{}=#\"'".utf8).contains(current[i]) { word.append(current[i]); i += 1 }
                    guard !word.isEmpty else { return false }
                    add(word, as: .word)
                }
            }
            if nesting.isEmpty {
                guard done || last == .word else { return false }
                return finish(current, from: comment ?? current.count, code: piece, indent: raw ? 0 : indent, verbatim: raw)
            }
            if piece.isEmpty, comment == nil {
                if out.last?.isBlank == false { out.append(.blank) }
                n += 1
            } else {
                guard finish(current, from: comment ?? current.count, code: piece, indent: raw ? 0 : indent, verbatim: raw) else { return false }
            }
            guard n < lines.count else { return false }
            current = lines[n]
            let lead = Self.lead(current)
            i = lead; piece = []; raw = false; last = .start
            if step == nil, lead < current.count, nesting.count == 1, current[lead] != UInt8(ascii: "]") { step = lead == 2 && current[0] == TextLayout.space ? 2 : 4 }
            indent = nesting.count * (step ?? 4)
        }
    }
}
