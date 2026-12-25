import Foundation
import BitlatheCore

/// One line of a config file as a formatter lays it out: its code, and the comment after it.
struct LaidOutLine {
    var indent: Int
    var code: [UInt8]
    var comment: [UInt8]?
    /// Where the comment started and how far it stood from the code, before anything moved.
    var commentColumn = 0
    var commentGap = 1
    /// Written exactly as it is: the inside of a multi-line string.
    var verbatim = false

    static let blank = LaidOutLine(indent: 0, code: [])
    var isBlank: Bool { code.isEmpty && comment == nil && !verbatim }
}

/// What the YAML and TOML formatters share. Both move text about and never write any: every character that is not
/// space comes out as it went in, in the same order, which `sameInk` checks.
enum TextLayout {
    static let space = UInt8(ascii: " "), tab = UInt8(ascii: "\t"), hash = UInt8(ascii: "#"), newline = UInt8(ascii: "\n")

    static func isSpace(_ b: UInt8) -> Bool { b == space || b == tab }

    static func lines(_ text: String) -> [[UInt8]] {
        var out: [[UInt8]] = [], current: [UInt8] = []
        for b in text.utf8 {
            if b == newline {
                if current.last == 13 { current.removeLast() }
                out.append(current)
                current.removeAll(keepingCapacity: true)
            } else { current.append(b) }
        }
        out.append(current)
        return out
    }

    static func trimmingEnd(_ line: [UInt8]) -> [UInt8] {
        var end = line.count
        while end > 0, isSpace(line[end - 1]) { end -= 1 }
        return end == line.count ? line : Array(line[..<end])
    }

    /// Puts lines together. Comments that stood in one column on neighbouring lines still do; any other keeps the gap
    /// it had.
    static func text(_ lines: [LaidOutLine], like original: String) -> String {
        var gaps = [Int](repeating: 1, count: lines.count)
        var i = 0
        while i < lines.count {
            guard lines[i].comment != nil, !lines[i].code.isEmpty else { i += 1; continue }
            var end = i + 1
            while end < lines.count, lines[end].comment != nil, !lines[end].code.isEmpty, lines[end].commentColumn == lines[i].commentColumn { end += 1 }
            func width(_ l: LaidOutLine) -> Int { l.indent + String(decoding: l.code, as: UTF8.self).count }
            if end - i > 1 {
                let gap = max((i..<end).map { lines[$0].commentGap }.min() ?? 1, 1)
                let column = (i..<end).map { width(lines[$0]) }.max()! + gap
                for j in i..<end { gaps[j] = column - width(lines[j]) }
            } else { gaps[i] = max(lines[i].commentGap, 1) }
            i = end
        }
        var out: [UInt8] = []
        out.reserveCapacity(original.utf8.count + 64)
        let ending: [UInt8] = original.utf8.firstIndex(of: newline).map { $0 > original.utf8.startIndex && original.utf8[original.utf8.index(before: $0)] == 13 } == true ? [13, newline] : [newline]
        for (n, line) in lines.enumerated() {
            if n > 0 { out += ending }
            if line.isBlank { continue }
            if !line.verbatim { out += [UInt8](repeating: space, count: line.indent) }
            out += line.code
            if let comment = line.comment {
                if !line.code.isEmpty { out += [UInt8](repeating: space, count: gaps[n]) }
                out += comment
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// `laidOut` when it holds the same characters and reads as the same data, with the line break at its end that a
    /// block of text there may need. Nil when it cannot be trusted.
    static func checked(_ laidOut: String?, against original: String, reads: (String) -> Bool) -> String? {
        guard let laidOut, sameInk(laidOut, original.removingPrefix("\u{FEFF}")) else { return nil }
        return [laidOut, laidOut + "\n"].first(where: reads)
    }

    static let untouched = "Left as it was: its layout could not be changed without a risk to what it says"

    /// Whether two texts are the same apart from their spacing.
    static func sameInk(_ a: String, _ b: String) -> Bool {
        func ink(_ s: String) -> [UInt8] { s.utf8.filter { !isSpace($0) && $0 != newline && $0 != 13 } }
        return ink(a) == ink(b)
    }
}
