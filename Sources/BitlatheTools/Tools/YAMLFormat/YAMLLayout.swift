import Foundation
import BitlatheCore

/// Re-indents YAML without rewriting it. Comments, quotes, anchors, key order, block strings and document markers are
/// carried over as they are; only indentation, the space after `:`, `-` and `,`, trailing space and runs of blank
/// lines change. The text must already parse. Nil when it uses something this cannot place for certain.
struct YAMLLayout {
    private struct Level { var sequence: Bool; var old: Int; var new: Int }

    private let lines: [[UInt8]]
    private let step: Int
    private var n = 0
    private var levels: [Level] = []
    private var out: [LaidOutLine] = []
    /// Comments whose place depends on the line they stand above.
    private var pending: [(column: Int, text: [UInt8], blankBefore: Bool)] = []
    private var blanks = 0
    private(set) var comments = 0

    private init(_ text: String, indent: Int) {
        lines = TextLayout.lines(text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text)
        step = indent
    }

    static func format(_ text: String, indent: Int) -> String? {
        var layout = YAMLLayout(text, indent: indent)
        guard layout.run() else { return nil }
        while layout.out.last?.isBlank == true { layout.out.removeLast() }
        return TextLayout.text(layout.out, like: text)
    }

    static func hasComments(_ text: String) -> Bool {
        guard text.contains("#") else { return false }
        var layout = YAMLLayout(text, indent: 2)
        return layout.run() ? layout.comments > 0 : true
    }

    // MARK: Lines

    private mutating func run() -> Bool {
        while n < lines.count {
            let line = TextLayout.trimmingEnd(lines[n])
            let column = Self.indent(line)
            if column == line.count { blanks += 1; n += 1; continue }
            if line[column] == TextLayout.tab { return false }
            if line[column] == TextLayout.hash {
                comments += 1
                pending.append((column, Array(line[column...]), blanks > 0))
                blanks = 0; n += 1
                continue
            }
            if column == 0, Self.isMarker(line) || line[0] == UInt8(ascii: "%") {
                flush(beside: nil)
                // `--- text` puts a value on the marker's own line.
                let rest = line[0] == UInt8(ascii: "%") ? [] : Array(line.dropFirst(3).drop(while: TextLayout.isSpace))
                if !rest.isEmpty {
                    guard rest[0] == TextLayout.hash else { return false }
                    comments += 1
                    out.append(LaidOutLine(indent: 0, code: Array(line[..<3]), comment: rest, commentColumn: line.count - rest.count, commentGap: line.count - rest.count - 3))
                } else { out.append(LaidOutLine(indent: 0, code: line)) }
                levels = []; n += 1
                continue
            }
            guard content(line, column) else { return false }
        }
        flush(beside: nil)
        return true
    }

    private static func indent(_ line: [UInt8]) -> Int { line.firstIndex { $0 != TextLayout.space } ?? line.count }

    private static func isMarker(_ line: [UInt8]) -> Bool {
        guard line.count >= 3, line.count == 3 || TextLayout.isSpace(line[3]) else { return false }
        return line[..<3].allSatisfy { $0 == UInt8(ascii: "-") } || line[..<3].allSatisfy { $0 == UInt8(ascii: ".") }
    }

    /// Writes the comments and the blank line that were waiting, now that the line under them has a column.
    private mutating func flush(beside next: (old: Int, new: Int)?, open: [Level] = []) {
        for c in pending {
            if c.blankBefore, !out.isEmpty { out.append(.blank) }
            var column = 0
            if c.column == 0 { column = 0 }
            else if let next, c.column == next.old { column = next.new }
            else if let level = open.last(where: { $0.old <= c.column }) { column = c.column == level.old ? level.new : max(0, c.column + level.new - level.old) }
            else { column = next?.new ?? c.column }
            out.append(LaidOutLine(indent: column, code: [], comment: c.text))
        }
        pending = []
        if blanks > 0, !out.isEmpty { out.append(.blank) }
        blanks = 0
    }

    // MARK: One line of structure

    private static let dash = UInt8(ascii: "-"), colon = UInt8(ascii: ":")

    private mutating func content(_ line: [UInt8], _ column: Int) -> Bool {
        let open = levels
        func isDash(_ i: Int) -> Bool { line[i] == Self.dash && (i + 1 == line.count || TextLayout.isSpace(line[i + 1])) }
        while let top = levels.last, top.old > column || (top.old == column && top.sequence && !isDash(column)) { levels.removeLast() }

        var at = column, code: [UInt8] = []
        // The column this line starts in: that of its siblings, or one step in from its parent.
        let start: Int
        if let top = levels.last { start = top.old == column ? top.new : top.new + (top.sequence ? 2 : step) } else { start = 0 }
        var here = start
        flush(beside: (column, start), open: open)

        // "- - key: value" opens a level for each dash.
        while at < line.count, isDash(at) {
            if !(levels.last.map { $0.sequence && $0.old == at } ?? false) { levels.append(Level(sequence: true, old: at, new: here)) }
            var next = at + 1
            while next < line.count, TextLayout.isSpace(line[next]) { next += 1 }
            code.append(Self.dash)
            if next == line.count || line[next] == TextLayout.hash {
                return finish(line, from: next, code: code, indent: start)
            }
            code.append(TextLayout.space)
            at = next; here += 2
        }
        // "? key" and ": value" on lines of their own, and keys that are themselves collections, are left to the person.
        if (line[at] == UInt8(ascii: "?") || line[at] == Self.colon), at + 1 == line.count || TextLayout.isSpace(line[at + 1]) { return false }

        if let key = Self.key(line, at) {
            if !(levels.last.map { !$0.sequence && $0.old == at } ?? false) { levels.append(Level(sequence: false, old: at, new: here)) }
            code += line[at..<key.end]
            code.append(Self.colon)
            var next = key.colon + 1
            while next < line.count, TextLayout.isSpace(line[next]) { next += 1 }
            if next == line.count || line[next] == TextLayout.hash { return finish(line, from: next, code: code, indent: start) }
            code.append(TextLayout.space)
            at = next
        }
        return value(line, at, code: code, indent: start)
    }

    /// Ends a line at a comment or at nothing.
    private mutating func finish(_ line: [UInt8], from at: Int, code: [UInt8], indent: Int) -> Bool {
        var l = LaidOutLine(indent: indent, code: TextLayout.trimmingEnd(code))
        if at < line.count {
            guard line[at] == TextLayout.hash else { return false }
            comments += 1
            l.comment = Array(line[at...])
            l.commentColumn = at
            var gap = 0
            while at - gap > 0, TextLayout.isSpace(line[at - gap - 1]) { gap += 1 }
            l.commentGap = gap
        }
        out.append(l)
        n += 1
        return true
    }

    // MARK: Values

    private mutating func value(_ line: [UInt8], _ from: Int, code: [UInt8], indent: Int) -> Bool {
        var at = from, code = code
        // Anchors and tags come before the value itself, which may then be on the next line.
        while at < line.count, line[at] == UInt8(ascii: "&") || line[at] == UInt8(ascii: "!") {
            while at < line.count, !TextLayout.isSpace(line[at]) { code.append(line[at]); at += 1 }
            while at < line.count, TextLayout.isSpace(line[at]) { at += 1 }
            if at < line.count, line[at] != TextLayout.hash { code.append(TextLayout.space) }
        }
        if at == line.count || line[at] == TextLayout.hash { return finish(line, from: at, code: code, indent: indent) }
        let parent = levels.last ?? Level(sequence: false, old: -1, new: levels.isEmpty ? 0 - step : 0)
        switch line[at] {
        case UInt8(ascii: "|"), UInt8(ascii: ">"): return block(line, at, code: code, indent: indent, parent: parent)
        case UInt8(ascii: "\""), UInt8(ascii: "'"): return quoted(line, at, code: code, indent: indent, parent: parent)
        case UInt8(ascii: "["), UInt8(ascii: "{"): return flow(line, at, code: code, indent: indent, parent: parent)
        default: return plain(line, at, code: code, indent: indent, parent: parent)
        }
    }

    /// `|` and `>`: the text under them keeps its shape and moves as one piece.
    private mutating func block(_ line: [UInt8], _ at: Int, code: [UInt8], indent: Int, parent: Level) -> Bool {
        var end = at
        while end < line.count, !TextLayout.isSpace(line[end]) { end += 1 }
        let header = Array(line[at..<end])
        var next = end
        while next < line.count, TextLayout.isSpace(line[next]) { next += 1 }
        guard finish(line, from: next, code: code + header, indent: indent) else { return false }
        // An indentation written into the header counts from the parent.
        let written = header.first { $0 >= 49 && $0 <= 57 }.map { Int($0) - 48 }
        var old = written.map { max(parent.old, 0) + $0 }
        if old == nil {
            var i = n
            while i < lines.count, Self.indent(lines[i]) == lines[i].count { i += 1 }
            if i < lines.count, Self.indent(lines[i]) > parent.old { old = Self.indent(lines[i]) }
        }
        guard let old else { return true }
        let new = written.map { max(parent.new, 0) + $0 } ?? max(parent.new, 0) + (parent.sequence ? 2 : (parent.old < 0 ? old : step))
        var end2 = n
        while end2 < lines.count {
            let lead = Self.indent(lines[end2])
            if lead == lines[end2].count { end2 += 1; continue }
            if lead < old { break }
            end2 += 1
        }
        // Blank lines after the text are part of it only for "|+"; elsewhere they are the space before what follows.
        var last = end2
        if !header.contains(UInt8(ascii: "+")) { while last > n, Self.indent(lines[last - 1]) == lines[last - 1].count, lines[last - 1].count <= old { last -= 1 } }
        for body in lines[n..<last] {
            // Spaces past the indentation are text, even on a line with nothing else.
            if body.count <= old, Self.indent(body) == body.count { out.append(LaidOutLine(indent: 0, code: [], verbatim: true)); continue }
            out.append(LaidOutLine(indent: 0, code: [UInt8](repeating: TextLayout.space, count: new) + body.dropFirst(old), verbatim: true))
        }
        n = last
        return true
    }

    private mutating func quoted(_ line: [UInt8], _ at: Int, code: [UInt8], indent: Int, parent: Level) -> Bool {
        let quote = line[at]
        var row = n, i = at + 1, current = lines[n], first = true
        while true {
            while i < current.count, current[i] != quote || (quote == 39 && i + 1 < current.count && current[i + 1] == 39) {
                i += quote == 39 ? (current[i] == 39 ? 2 : 1) : (current[i] == UInt8(ascii: "\\") ? 2 : 1)
            }
            if i < current.count { break }
            row += 1
            guard row < lines.count else { return false }
            current = lines[row]; i = 0
        }
        // One line, or several that move together.
        if row == n {
            var next = i + 1
            while next < line.count, TextLayout.isSpace(line[next]) { next += 1 }
            return finish(line, from: next, code: code + line[at...i], indent: indent)
        }
        for r in n...row {
            let lead = r == n ? 0 : Self.indent(lines[r])
            if first {
                out.append(LaidOutLine(indent: indent, code: code + lines[r][at...])); first = false
            } else if r == row {
                var next = i + 1
                while next < current.count, TextLayout.isSpace(current[next]) { next += 1 }
                n = row
                return finish(current, from: next, code: Array(current[lead...i]), indent: shift(lead, parent))
            } else if lead == lines[r].count { out.append(LaidOutLine(indent: 0, code: [], verbatim: true))
            } else { out.append(LaidOutLine(indent: shift(lead, parent), code: Array(lines[r][lead...]))) }
        }
        return false
    }

    /// A line that carries on a value moves as far as the value did, and stays inside it.
    private func shift(_ column: Int, _ parent: Level) -> Int {
        guard parent.old >= 0 else { return column }
        return max(column + parent.new - parent.old, column > parent.old ? parent.new + 1 : 0)
    }

    private mutating func flow(_ line: [UInt8], _ at: Int, code: [UInt8], indent: Int, parent: Level) -> Bool {
        func isOpener(_ b: UInt8) -> Bool { b == UInt8(ascii: "[") || b == UInt8(ascii: "{") }
        var depth = 0, quote: UInt8 = 0
        var current = line, i = at, piece = code, place = indent
        while true {
            var comment: Int?, closed = false
            while i < current.count, !closed {
                let b = current[i]
                if quote != 0 {
                    piece.append(b)
                    if b == UInt8(ascii: "\\"), quote == 34, i + 1 < current.count { i += 1; piece.append(current[i]) }
                    else if b == quote { quote = 0 }
                } else if b == TextLayout.hash, i == 0 || TextLayout.isSpace(current[i - 1]) {
                    comment = i
                    break
                } else {
                    // Quotes only open a string where a value can start: `it's` is a word.
                    if b == 34 || b == 39, let before = piece.last(where: { !TextLayout.isSpace($0) }) {
                        if isOpener(before) || before == UInt8(ascii: ",") || before == Self.colon { quote = b }
                    } else if b == 34 || b == 39 { quote = b }
                    if isOpener(b) { depth += 1 }
                    if b == UInt8(ascii: "]") || b == UInt8(ascii: "}") { depth -= 1; closed = depth == 0 }
                    piece.append(b)
                    if b == UInt8(ascii: ","), i + 1 < current.count, !TextLayout.isSpace(current[i + 1]) { piece.append(TextLayout.space) }
                }
                i += 1
            }
            if closed {
                while i < current.count, TextLayout.isSpace(current[i]) { i += 1 }
                return finish(current, from: i, code: piece, indent: place)
            }
            if piece.isEmpty, comment == nil {
                out.append(LaidOutLine(indent: 0, code: [], verbatim: quote != 0))
                n += 1
            } else {
                guard finish(current, from: comment ?? current.count, code: piece, indent: place) else { return false }
            }
            guard n < lines.count else { return false }
            current = TextLayout.trimmingEnd(lines[n])
            i = Self.indent(current)
            place = shift(i, parent)
            piece = []
        }
    }

    private mutating func plain(_ line: [UInt8], _ at: Int, code: [UInt8], indent: Int, parent: Level) -> Bool {
        let end = Self.comment(in: line, from: at)
        guard finish(line, from: end ?? line.count, code: code + line[at..<(end ?? line.count)], indent: indent) else { return false }
        guard end == nil else { return true }
        // Longer lines of the same value: anything further in than the parent, blank lines between them included.
        while true {
            var i = n
            while i < lines.count, Self.indent(lines[i]) == lines[i].count { i += 1 }
            guard i < lines.count else { return true }
            let next = TextLayout.trimmingEnd(lines[i]), lead = Self.indent(next)
            guard lead > parent.old, next[lead] != TextLayout.hash, !(lead == 0 && Self.isMarker(next)) else { return true }
            for _ in n..<i { out.append(LaidOutLine(indent: 0, code: [], verbatim: true)) }
            n = i
            let end = Self.comment(in: next, from: lead)
            guard finish(next, from: end ?? next.count, code: Array(next[lead..<(end ?? next.count)]), indent: shift(lead, parent)) else { return false }
            if end != nil { return true }
        }
    }

    private static func comment(in line: [UInt8], from: Int) -> Int? {
        var i = from + 1
        while i < line.count { if line[i] == TextLayout.hash, TextLayout.isSpace(line[i - 1]) { return i }; i += 1 }
        return nil
    }

    /// Where a key at `from` ends and its colon is, when there is one on this line.
    private static func key(_ line: [UInt8], _ from: Int) -> (end: Int, colon: Int)? {
        var i = from
        while i < line.count, line[i] == UInt8(ascii: "&") || line[i] == UInt8(ascii: "!") {
            while i < line.count, !TextLayout.isSpace(line[i]) { i += 1 }
            while i < line.count, TextLayout.isSpace(line[i]) { i += 1 }
        }
        guard i < line.count else { return nil }
        func isColon(_ j: Int) -> Bool { j < line.count && line[j] == colon && (j + 1 == line.count || TextLayout.isSpace(line[j + 1])) }
        if line[i] == 34 || line[i] == 39 {
            let quote = line[i]
            i += 1
            while i < line.count {
                if quote == 34, line[i] == UInt8(ascii: "\\") { i += 2; continue }
                if line[i] == quote { if quote == 39, i + 1 < line.count, line[i + 1] == 39 { i += 2; continue }; break }
                i += 1
            }
            guard i < line.count else { return nil }
            let end = i + 1
            var j = end
            while j < line.count, TextLayout.isSpace(line[j]) { j += 1 }
            return isColon(j) ? (end, j) : nil
        }
        if [UInt8(ascii: "["), UInt8(ascii: "{"), UInt8(ascii: "|"), UInt8(ascii: ">")].contains(line[i]) { return nil }
        while i < line.count {
            if isColon(i) {
                var end = i
                while end > from, TextLayout.isSpace(line[end - 1]) { end -= 1 }
                // `*alias : value` needs the space, or the colon is read as part of the name.
                return (line[from] == UInt8(ascii: "*") ? i : end, i)
            }
            if line[i] == TextLayout.hash, i > from, TextLayout.isSpace(line[i - 1]) { return nil }
            i += 1
        }
        return nil
    }
}
