import AppKit
import CoreText

/// How wide the text of one side is, and how to measure in it.
struct DiffMeasure: Equatable {
    var font: NSFont
    var width: CGFloat
    var tabWidth: Int
    let charWidth: CGFloat
    /// Whole characters per visual line, for a fixed-pitch font.
    let columns: Int

    init(font: NSFont, width: CGFloat, tabWidth: Int) {
        self.font = font
        self.width = width
        self.tabWidth = max(1, tabWidth)
        charWidth = ("0" as NSString).size(withAttributes: [.font: font]).width
        columns = max(8, Int((width / max(charWidth, 1)).rounded(.down)))
    }
}

/// One line as it is drawn: tabs opened up, control characters made visible, cut into visual lines, changed words marked.
struct DiffShownLine {
    var text: NSString
    /// Where each visual line starts, in UTF-16 units of `text`.
    var starts: [Int]
    /// Changed words.
    var marks: [NSRange]
    /// Spaces and tabs that are themselves the change, drawn as dots and arrows.
    var ghosts: [NSRange]
    /// Every character is one column wide, so positions are arithmetic rather than layout.
    var isGrid: Bool
    /// For each position in `text`, the position in the original line. nil when they are the same.
    private var origins: [Int]?

    var length: Int { text.length }
    func range(of visual: Int) -> NSRange {
        let end = visual + 1 < starts.count ? starts[visual + 1] : length
        return NSRange(location: starts[visual], length: end - starts[visual])
    }
    /// The other way: where a position of the original line is drawn.
    func shown(_ original: Int) -> Int { origins.map { $0.firstIndex { $0 >= original } ?? length } ?? original }
    func original(_ shown: Int) -> Int { origins.map { $0[min(max(shown, 0), $0.count - 1)] } ?? shown }

    /// The number of visual lines, without building anything for the usual case of a short plain line: a comparison needs
    /// every row's height up front, and thousands of rows are measured each time the window is resized.
    static func height(of cell: DiffCell, _ m: DiffMeasure) -> Int {
        var t = cell.text
        let simple = m.font.isFixedPitch && t.withUTF8 { b in b.count <= m.columns && b.allSatisfy { $0 >= 0x20 && $0 < 0x7F } }
        return simple ? 1 : DiffShownLine(cell, m).starts.count
    }

    init(_ cell: DiffCell, _ m: DiffMeasure) {
        var units: [UInt16] = []
        var from: [Int] = []
        var marks: [NSRange] = [], ghosts: [NSRange] = []
        var source = 0, column = 0
        var plain = true, moved = false
        for seg in cell.segs ?? [.init(text: cell.text, changed: false)] {
            let start = units.count
            let ghost = seg.changed && seg.text.allSatisfy(\.isWhitespace)
            for u in seg.text.utf16 {
                switch u {
                case 0x09:
                    let n = m.tabWidth - column % m.tabWidth
                    units.append(ghost ? 0x2192 : 0x20)
                    from.append(source)
                    for _ in 1..<max(n, 1) { units.append(0x20); from.append(source) }
                    if n > 1 { moved = true }
                    column += n
                    if ghost { plain = false }
                case 0x20 where ghost: units.append(0xB7); from.append(source); column += 1; plain = false
                case 0..<0x20: units.append(0x2400 + u); from.append(source); column += 1; plain = false
                case 0x7F, 0x85, 0x2028, 0x2029: units.append(0x2424); from.append(source); column += 1; plain = false
                default: units.append(u); from.append(source); column += 1; if u > 0x7E { plain = false }
                }
                source += 1
            }
            let r = NSRange(location: start, length: units.count - start)
            if seg.changed, r.length > 0 { marks.append(r); if ghost { ghosts.append(r) } }
        }
        text = NSString(characters: units, length: units.count)
        self.marks = marks
        self.ghosts = ghosts
        origins = moved ? from + [source] : nil
        isGrid = plain && m.font.isFixedPitch
        starts = isGrid ? Self.wrapGrid(units, m.columns) : Self.wrapLayout(text, m)
    }

    /// Breaks after a space when there is one in the second half of the line, and mid-word otherwise (minified code).
    private static func wrapGrid(_ u: [UInt16], _ columns: Int) -> [Int] {
        var starts = [0]
        var at = 0
        while u.count - at > columns {
            var cut = at + columns
            if u[cut] != 0x20 {
                var k = cut
                while k > at + columns / 2, u[k - 1] != 0x20 { k -= 1 }
                if k > at + columns / 2 { cut = k }
            }
            starts.append(cut)
            at = cut
        }
        return starts
    }

    private static func wrapLayout(_ text: NSString, _ m: DiffMeasure) -> [Int] {
        guard text.length > 0 else { return [0] }
        let setter = CTTypesetterCreateWithAttributedString(NSAttributedString(string: text as String, attributes: [.font: m.font]))
        var starts: [Int] = []
        var at = 0
        while at < text.length {
            starts.append(at)
            at += max(1, CTTypesetterSuggestLineBreak(setter, at, Double(m.width)))
        }
        return starts
    }

    // MARK: Positions

    private func line(_ visual: Int, _ m: DiffMeasure) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text.substring(with: range(of: visual)), attributes: [.font: m.font]))
    }

    /// Distance from the start of a visual line to `offset`.
    func x(of offset: Int, visual: Int, _ m: DiffMeasure) -> CGFloat {
        let r = range(of: visual)
        let local = min(max(offset - r.location, 0), r.length)
        return isGrid ? CGFloat(local) * m.charWidth : CTLineGetOffsetForStringIndex(line(visual, m), local, nil)
    }

    func offset(atX x: CGFloat, visual: Int, _ m: DiffMeasure) -> Int {
        let r = range(of: visual)
        if isGrid { return r.location + min(max(Int((x / m.charWidth).rounded()), 0), r.length) }
        let i = CTLineGetStringIndexForPosition(line(visual, m), CGPoint(x: x, y: 0))
        return r.location + (i == kCFNotFound ? 0 : min(max(i, 0), r.length))
    }
}
