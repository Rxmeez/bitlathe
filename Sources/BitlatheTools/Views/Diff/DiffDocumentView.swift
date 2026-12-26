import AppKit
import SwiftUI
import BitlatheCore
import BitlatheUI

/// Draws the rows of a comparison and handles the mouse and keyboard in them.
final class DiffDocumentView: NSView, DrawnTextSelection {
    struct Mark { var rect: NSRect; var removes: Bool; var adds: Bool; var moves: Bool }
    private struct Spot: Equatable { var row: Int; var offset: Int }

    var actions = DiffCanvasActions()
    /// Called when anything the change map shows has moved.
    var changed: () -> Void = {}
    var currentBlock: Int? { didSet { if currentBlock != oldValue { needsDisplay = true; changed() } } }

    /// Kept free at the right edge for the change map.
    /// Kept free for the change map whether or not there is one, so that lines do not wrap differently as it comes and goes.
    var mapWidth: CGFloat = 0
    /// There is none while everything is in view, and the tints then run to the edge.
    var hasMap = false { didSet { if hasMap != oldValue { needsDisplay = true } } }
    private var rowWidth: CGFloat { laidOutWidth - (hasMap ? mapWidth : 0) }
    var showsNumbers = true { didSet { if showsNumbers != oldValue { laidOutWidth = 0 } } }

    private var report: DiffReport?
    private var rows: DiffLayout = DiffLayout()
    private var unified = false
    private var context: Int?
    private var expanded: Set<Int> = []
    private var config: EditorConfig?
    private var measure = DiffMeasure(font: .monospacedSystemFont(ofSize: 13, weight: .regular), width: 400, tabWidth: 4)
    private var numberFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    private var numberWidth: CGFloat = 0
    private var lineHeight: CGFloat = 18
    /// Top of each row, and the end of the last one.
    private var tops: [CGFloat] = [0]
    private var laidOutWidth: CGFloat = 0
    private var shown: [Int: DiffShownLine] = [:]
    /// Which row says where its block moved, by row and side, as `line` counts them. `isBelow`: no line of the block leaves room for it.
    private var moveNotes: [Int: (text: String, isBelow: Bool)] = [:]
    private(set) var blockMarks: [Mark] = []
    private(set) var contentHeight: CGFloat = 0

    private var selectionSide = DiffSide.original
    private var anchor: Spot?
    private var head: Spot?
    private var hoverFold: Int?
    private var rowElements: [NSAccessibilityElement]?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }

    // MARK: Content

    func show(_ report: DiffReport, unified: Bool, context: Int?, expanded: Set<Int>, config: EditorConfig) {
        guard report.id != self.report?.id || unified != self.unified || context != self.context || expanded != self.expanded || config != self.config else { return }
        let sameTexts = report.left == self.report?.left && report.right == self.report?.right
        if !(sameTexts && unified == self.unified) { anchor = nil; head = nil }
        self.report = report; self.unified = unified; self.context = context; self.expanded = expanded; self.config = config
        searchWillChange()
        rows = DiffLayout.build(report.model, unified: unified, context: context, expanded: expanded)
        if !sameTexts || head.map({ $0.row >= rows.rows.count }) == true { anchor = nil; head = nil }
        laidOutWidth = 0
        fit(enclosingScrollView?.contentView.bounds.size ?? bounds.size)
    }

    /// Lays the rows out for a width. Keeps the row at the top of the window where it is, so resizing does not lose the place.
    func fit(_ size: NSSize) {
        guard let config, let report, size.width > 1 else { return }
        if size.width != laidOutWidth {
            let clip = enclosingScrollView?.contentView
            let topRow = laidOutWidth > 0 ? row(atY: clip?.bounds.minY ?? 0) : nil
            let into = topRow.map { (clip?.bounds.minY ?? 0) - tops[$0] } ?? 0
            laidOutWidth = size.width
            let font = config.font
            numberFont = .monospacedDigitSystemFont(ofSize: max(9, font.pointSize - 2), weight: .regular)
            let digits = max(2, String(max(report.model.leftCount, report.model.rightCount)).count)
            numberWidth = showsNumbers ? CGFloat(digits) * ("0" as NSString).size(withAttributes: [.font: numberFont]).width : 0
            measure = DiffMeasure(font: font, width: 100, tabWidth: config.tabWidth)
            measure = DiffMeasure(font: font, width: textWidth, tabWidth: config.tabWidth)
            lineHeight = (font.ascender - font.descender + font.leading).rounded(.up) + Space.xs
            shown = [:]
            moveNotes = [:]
            var y = Space.sm
            tops = []
            tops.reserveCapacity(rows.rows.count + 1)
            for (i, r) in rows.rows.enumerated() {
                tops.append(y)
                if r.isBar { y += height(ofBar: r, isFirst: i == 0); continue }
                let below = r.block == nil ? 0 : placeMoveNotes(i, r)
                var n = 1
                if let c = r.left { n = max(n, DiffShownLine.height(of: c, measure)) }
                if let c = r.right, !(unified && r.kind == .equal && c.text == r.left?.text) { n = max(n, DiffShownLine.height(of: c, measure)) }
                y += CGFloat(n + below) * lineHeight
            }
            tops.append(y)
            contentHeight = y + Space.sm + (report.footnote == nil ? 0 : foldHeight)
            blockMarks = rows.blocks.map { b in
                Mark(rect: NSRect(x: 0, y: tops[b.lowerBound], width: size.width - mapWidth, height: tops[b.upperBound] - tops[b.lowerBound]),
                     removes: rows.rows[b].contains { $0.left != nil && $0.left?.move == nil }, adds: rows.rows[b].contains { $0.right != nil && $0.right?.move == nil },
                     moves: rows.rows[b].contains { $0.left?.move != nil || $0.right?.move != nil })
            }
            rowElements = nil
            setFrameSize(NSSize(width: size.width, height: max(contentHeight, size.height)))
            if let topRow, topRow < rows.rows.count { scroll(toY: tops[topRow] + into, animated: false) }
        } else if frame.height != max(contentHeight, size.height) {
            setFrameSize(NSSize(width: size.width, height: max(contentHeight, size.height)))
        }
        needsDisplay = true
        changed()
    }

    /// Finds the row for "Moved from line 7": the first of the block with room after its text. Returns the lines to add to this row.
    private func placeMoveNotes(_ i: Int, _ r: DiffRow) -> Int {
        var below = 0
        for (cell, side) in [(r.left, DiffSide.original), (r.right, .changed)] {
            guard let move = cell?.move, move.index == 0 else { continue }
            let text = side == .original ? "Moved to line \(move.line)" : "Moved from line \(move.line)"
            let width = (text as NSString).size(withAttributes: [.font: noteFont]).width + Space.xl
            func key(_ row: Int) -> Int { row * 2 + (unified ? 0 : side.rawValue) }
            let free = (i..<min(i + move.count, rows.rows.count)).first { k in
                guard let c = side == .original ? rows.rows[k].left : rows.rows[k].right, c.move?.line == move.line else { return false }
                let line = DiffShownLine(c, measure)
                return line.length > 0 && line.starts.count == 1 && line.x(of: line.length, visual: 0, measure) + width <= textWidth
            }
            moveNotes[key(free ?? i)] = (text, free == nil)
            if free == nil { below = 1 }
        }
        return below
    }
    private var noteFont: NSFont { .preferredFont(forTextStyle: .caption1) }

    // MARK: Geometry

    private let barWidth: CGFloat = 3
    private var foldHeight: CGFloat { lineHeight + Space.sm }
    /// To the nearest pixel, which is where SwiftUI puts the divider above it.
    private var sideWidth: CGFloat {
        guard !unified else { return laidOutWidth }
        let scale = window?.backingScaleFactor ?? 2
        return ((laidOutWidth - 1) / 2 * scale).rounded() / scale
    }
    private func sideX(_ s: DiffSide) -> CGFloat { unified || s == .original ? 0 : sideWidth + 1 }
    private var gutter: CGFloat {
        let numbers = showsNumbers ? (unified ? 2 * numberWidth + Space.sm : numberWidth) + Space.sm : 0
        return barWidth + Space.sm + numbers + measure.charWidth + Space.sm
    }
    /// The same on both sides, though only the right one has the map beside it: lines have to wrap alike.
    private var textWidth: CGFloat { max(40, sideWidth - gutter - Space.sm - mapWidth) }

    private func row(atY y: CGFloat) -> Int? {
        guard !rows.rows.isEmpty else { return nil }
        var lo = 0, hi = rows.rows.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if tops[mid] <= y { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    private func cell(_ row: Int, _ side: DiffSide) -> DiffCell? {
        let r = rows.rows[row]
        return unified ? (r.right ?? r.left) : (side == .original ? r.left : r.right)
    }

    private func line(_ row: Int, _ side: DiffSide) -> DiffShownLine? {
        guard let c = cell(row, side) else { return nil }
        let key = row * 2 + (unified ? 0 : side.rawValue)
        if let s = shown[key] { return s }
        if shown.count > 2_000 { shown.removeAll(keepingCapacity: true) }
        let s = DiffShownLine(c, measure)
        shown[key] = s
        return s
    }

    func topLine(_ side: DiffSide) -> Int {
        guard let clip = enclosingScrollView?.contentView, let first = row(atY: clip.bounds.minY + Space.sm) else { return 1 }
        if clip.bounds.minY <= Space.sm { return 1 }
        return rows.rows[first...].lazy.compactMap { side == .original ? $0.left?.no : $0.right?.no }.first ?? 1
    }

    // MARK: Scrolling

    func scroll(toY y: CGFloat, animated: Bool) {
        guard let scroll = enclosingScrollView else { return }
        let clip = scroll.contentView
        let to = NSPoint(x: 0, y: min(max(0, y), max(0, frame.height - clip.bounds.height)))
        // Motion.animation() is nil when the person asked for less movement.
        if animated, Motion.animation() != nil {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = Motion.normal
                clip.animator().setBoundsOrigin(to)
            }
        } else { clip.setBoundsOrigin(to) }
        scroll.reflectScrolledClipView(clip)
    }

    func reveal(_ block: Int) {
        guard blockMarks.indices.contains(block), let clip = enclosingScrollView?.contentView else { return }
        let r = blockMarks[block].rect
        // A third of the way down, with some lines before it for context; a change taller than the window starts at the top.
        let above = max(lineHeight * 2, (clip.bounds.height - r.height) / 3)
        scroll(toY: r.minY - above, animated: true)
    }

    // MARK: Drawing

    private struct Colours {
        enum Tone: Int, CaseIterable {
            case plain, old, new, moved
            /// Strong at low strength, behind text.
            var wash: NSColor { switch self { case .plain: .clear; case .old: .systemRed; case .new: .systemGreen; case .moved: .systemIndigo } }
        }
        let background, text, quiet, danger, success, accent, filler, separator, fold, selection: NSColor
        /// Token colours on a line of each tone, made to be readable there.
        let tokens: [[UInt8: NSColor]]
        static let line = 0.12, mark = 0.32
        @MainActor init(_ config: EditorConfig, dark: Bool, active: Bool) {
            let c = dark ? config.theme.dark : config.theme.light
            background = NSColor(hex: c.background); text = NSColor(hex: c.text)
            quiet = NSColor(Palette.subtle); danger = NSColor(Palette.danger); success = NSColor(Palette.success)
            accent = NSColor(Palette.accent)
            filler = NSColor.labelColor.withAlphaComponent(dark ? 0.08 : 0.07)
            separator = NSColor(Palette.separator)
            fold = NSColor.labelColor.withAlphaComponent(dark ? 0.05 : 0.04)
            selection = active ? .selectedTextBackgroundColor : .unemphasizedSelectedTextBackgroundColor
            let (background, text) = (background, text)
            tokens = Tone.allCases.map { tone in
                let behind = tone == .plain ? background : background.usingColorSpace(.sRGB)?.blended(withFraction: Self.line, of: tone.wash.usingColorSpace(.sRGB) ?? .gray) ?? background
                return Dictionary(uniqueKeysWithValues: Highlighter.Token.allCases.map { t in
                    let own = NSColor(hex: Highlighter.color(for: t, c))
                    // Towards the text colour just as far as reading it takes, so a keyword stays recognisable.
                    let steps = [0, 0.25, 0.5, 0.75].lazy.compactMap { own.usingColorSpace(.sRGB)?.blended(withFraction: $0, of: text.usingColorSpace(.sRGB) ?? text) }
                    return (t.rawValue, steps.first { Contrast.ratio($0, behind) >= 4.5 } ?? text)
                })
            }
        }
    }

    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true; changed() }

    override func draw(_ dirtyRect: NSRect) {
        guard let config else { return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let c = Colours(config, dark: dark, active: window?.firstResponder === self)
        c.background.setFill()
        dirtyRect.fill()
        guard !rows.rows.isEmpty, let first = row(atY: dirtyRect.minY) else { return }
        var i = first
        while i < rows.rows.count, tops[i] < dirtyRect.maxY {
            let r = rows.rows[i]
            let box = NSRect(x: 0, y: tops[i], width: rowWidth, height: tops[i + 1] - tops[i])
            if case .fold(_, let count) = r.kind { drawFold(count, box, hover: hoverFold == i, c) }
            else if case .file(let f) = r.kind { drawFile(f, box, isFirst: i == 0, c) }
            else if case .gap(let text) = r.kind { drawBand(NSAttributedString(string: text, attributes: [.font: noteFont, .foregroundColor: c.quiet]), box, c) }
            else if unified { drawSide(i, .original, box, c, dirtyRect) }
            else {
                for s in DiffSide.allCases { drawSide(i, s, NSRect(x: sideX(s), y: box.minY, width: s == .original ? sideWidth : box.width - sideX(s), height: box.height), c, dirtyRect) }
            }
            i += 1
        }
        if !unified {
            c.separator.setFill()
            // Not through what is said about both sides.
            for k in first..<i where report?.patch != nil && !rows.rows[k].isBar { NSRect(x: sideWidth, y: tops[k], width: 1, height: tops[k + 1] - tops[k]).fill() }
            if report?.patch == nil { NSRect(x: sideWidth, y: dirtyRect.minY, width: 1, height: dirtyRect.height).fill() }
        }
        if let note = report?.footnote, let end = tops.last {
            let s = NSAttributedString(string: note, attributes: [.font: NSFont.preferredFont(forTextStyle: .caption1), .foregroundColor: c.quiet])
            let size = s.size()
            let at = NSPoint(x: gutter, y: end + (foldHeight + Space.sm - size.height) / 2)
            c.background.setFill()
            NSRect(x: at.x, y: at.y, width: size.width + Space.sm, height: size.height).fill()   // a long one crosses the divider
            s.draw(at: at)
        }
        if isSearched, let range = visibleCharacterRanges.first?.rangeValue { search?.drawMatches(in: range) }
        if let b = currentBlock, blockMarks.indices.contains(b) {
            // An outline as well as a colour, so the change you are on is plain without telling the tints apart.
            c.accent.setStroke()
            var around = blockMarks[b].rect
            around.size.width = rowWidth
            let ring = NSBezierPath(roundedRect: around.insetBy(dx: 1, dy: 0), xRadius: Space.xs, yRadius: Space.xs)
            ring.lineWidth = 2
            ring.stroke()
        }
    }

    // MARK: What a patch says about its files

    private func height(ofBar r: DiffRow, isFirst: Bool) -> CGFloat {
        guard case .file = r.kind else { return foldHeight }
        return lineHeight + Space.md + (isFirst ? 0 : Space.lg)
    }

    private func drawBand(_ s: NSAttributedString, _ box: NSRect, _ c: Colours) {
        c.background.setFill(); box.fill()
        let band = box.insetBy(dx: 0, dy: Space.xxs)
        c.fold.setFill(); band.fill()
        let height = s.size().height
        s.draw(with: NSRect(x: gutter, y: band.midY - height / 2, width: max(0, box.width - gutter - Space.sm), height: height), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    /// Its name, what became of it, and how many lines came and went.
    private func drawFile(_ f: PatchFile, _ box: NSRect, isFirst: Bool, _ c: Colours) {
        c.background.setFill(); box.fill()
        let line = NSRect(x: barWidth + Space.sm, y: box.maxY - lineHeight - Space.sm, width: box.width - barWidth - 2 * Space.sm, height: lineHeight)
        if !isFirst { c.separator.setFill(); NSRect(x: 0, y: box.minY + Space.sm, width: box.width, height: 1).fill() }
        let body = NSFont.preferredFont(forTextStyle: .body), counts = NSMutableAttributedString()
        for (n, sign, colour) in [(f.added, "+", c.success), (f.removed, "−", c.danger)] where n > 0 {
            counts.append(NSAttributedString(string: (counts.length > 0 ? "  " : "") + sign + n.formatted(), attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: body.pointSize, weight: .medium), .foregroundColor: colour]))
        }
        let size = counts.size()
        counts.draw(at: NSPoint(x: line.maxX - size.width, y: line.midY - size.height / 2))
        let cut = NSMutableParagraphStyle()
        cut.lineBreakMode = .byTruncatingMiddle
        let name = NSMutableAttributedString(string: f.name, attributes: [.font: NSFont.systemFont(ofSize: body.pointSize, weight: .semibold), .foregroundColor: c.text])
        if let note = f.note { name.append(NSAttributedString(string: "   " + note, attributes: [.font: NSFont.preferredFont(forTextStyle: .callout), .foregroundColor: c.quiet])) }
        name.addAttribute(.paragraphStyle, value: cut, range: NSRange(location: 0, length: name.length))
        let height = name.size().height
        name.draw(with: NSRect(x: line.minX, y: line.midY - height / 2, width: max(0, line.width - size.width - Space.lg), height: height), options: .usesLineFragmentOrigin)
    }

    private func drawFold(_ count: Int, _ box: NSRect, hover: Bool, _ c: Colours) {
        let band = box.insetBy(dx: 0, dy: Space.xxs)
        c.background.setFill(); box.fill()
        (hover ? c.accent.withAlphaComponent(0.14) : c.fold).setFill()
        band.fill()
        let label = "\(hover ? "Show " : "")\(count.formatted()) unchanged lines"
        let text = NSAttributedString(string: label, attributes: [.font: NSFont.preferredFont(forTextStyle: .caption1), .foregroundColor: hover ? NSColor.labelColor : c.quiet])
        let size = text.size()
        let icon = NSImage(systemSymbolName: "chevron.up.chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .medium).applying(.init(paletteColors: [hover ? .labelColor : c.quiet])))
        // Lines up with the text of the first side.
        let x = gutter
        text.draw(at: NSPoint(x: x, y: band.midY - size.height / 2))
        if let icon {
            icon.draw(in: NSRect(x: x - Space.sm - icon.size.width, y: band.midY - icon.size.height / 2, width: icon.size.width, height: icon.size.height),
                      from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }

    private func drawSide(_ i: Int, _ side: DiffSide, _ box: NSRect, _ c: Colours, _ dirty: NSRect) {
        let r = rows.rows[i]
        guard let cell = cell(i, side), let line = line(i, side) else { drawFiller(box, c); return }
        let isOld = unified ? r.kind == .removed : side == .original
        let isChange = r.block != nil
        // Signs are text and use the text-safe colours; behind text the clearer system hues stay fresh at low strength.
        let tone: Colours.Tone = !isChange ? .plain : cell.move != nil ? .moved : isOld ? .old : .new
        let tint = tone == .moved ? c.quiet : isOld ? c.danger : c.success
        let wash = tone.wash
        if isChange {
            wash.withAlphaComponent(Colours.line).setFill(); box.fill()
            tint.withAlphaComponent(0.85).setFill(); NSRect(x: box.minX, y: box.minY, width: barWidth, height: box.height).fill()
        }
        // Gutter: line number, then a sign, so the kind of change does not hang on its colour.
        let numberTop = box.minY + (lineHeight - (numberFont.ascender - numberFont.descender)) / 2
        func number(_ n: Int?, right: CGFloat) {
            guard let n else { return }
            let s = NSAttributedString(string: String(n), attributes: [.font: numberFont, .foregroundColor: c.quiet])
            s.draw(at: NSPoint(x: right - s.size().width, y: numberTop))
        }
        var x = box.minX + barWidth + Space.sm + numberWidth
        if !showsNumbers { x = box.minX + barWidth } else if unified { number(r.left?.no, right: x); x += Space.sm + numberWidth; number(r.right?.no, right: x) } else { number(cell.no, right: x) }
        let textTop = Space.xxs
        if isChange {
            // An arrow to where the block is on the other side.
            let sign = cell.move.map { $0.line + $0.index > cell.no ? "↓" : "↑" } ?? (isOld ? "−" : "+")
            NSAttributedString(string: sign, attributes: [.font: measure.font, .foregroundColor: tint]).draw(at: NSPoint(x: x + Space.sm, y: box.minY + textTop))
        }
        let left = box.minX + gutter
        if let note = moveNotes[i * 2 + (unified ? 0 : side.rawValue)] {
            let s = NSAttributedString(string: note.text, attributes: [.font: noteFont, .foregroundColor: c.quiet]), last = line.starts.count - 1
            let x = note.isBelow ? 0 : line.x(of: line.length, visual: last, measure) + Space.xl
            s.draw(at: NSPoint(x: left + x, y: box.minY + CGFloat(note.isBelow ? last + 1 : last) * lineHeight + (lineHeight - s.size().height) / 2))
        }
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let picked = selection(in: i, side: side, line)
        let firstVisual = max(0, Int((dirty.minY - box.minY) / lineHeight))
        for v in firstVisual..<max(firstVisual, line.starts.count) {
            let y = box.minY + CGFloat(v) * lineHeight
            if y > dirty.maxY { break }
            let range = line.range(of: v)
            func rect(_ r: NSRange) -> NSRect? {
                guard let part = r.intersection(range), part.length > 0 else { return nil }
                let x0 = line.x(of: part.location, visual: v, measure), x1 = line.x(of: NSMaxRange(part), visual: v, measure)
                return NSRect(x: left + x0, y: y, width: x1 - x0, height: lineHeight)
            }
            for m in line.marks {
                guard let box = rect(m) else { continue }
                wash.withAlphaComponent(Colours.mark).setFill()
                NSBezierPath(roundedRect: box.insetBy(dx: -0.5, dy: 1), xRadius: 3, yRadius: 3).fill()
            }
            if let picked {
                if let box = rect(picked) { c.selection.setFill(); box.fill() }
                // A picked line end shows as a sliver, so empty lines are seen to be part of the selection.
                if v == line.starts.count - 1, NSMaxRange(picked) > line.length {
                    c.selection.setFill()
                    NSRect(x: left + line.x(of: line.length, visual: v, measure), y: y, width: measure.charWidth / 2, height: lineHeight).fill()
                }
            }
            guard range.length > 0 else { continue }
            let s = NSMutableAttributedString(string: line.text.substring(with: range), attributes: [.font: measure.font, .foregroundColor: c.text])
            if let syntax = report?.syntax {
                let onLine = c.tokens[tone.rawValue], from = unified && r.right != nil ? DiffSide.changed : unified ? .original : side
                colour(s, line, range, onLine) { syntax.token(from, line: cell.at ?? cell.no - 1, at: $0) }
            }
            for g in line.ghosts {
                if let part = g.intersection(range), part.length > 0 {
                    s.addAttribute(.foregroundColor, value: c.quiet, range: NSRange(location: part.location - range.location, length: part.length))
                }
            }
            ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            ctx.textPosition = CGPoint(x: left, y: y + textTop + measure.font.ascender)
            CTLineDraw(CTLineCreateWithAttributedString(s), ctx)
        }
    }

    /// Token colours for one visual line. A changed word keeps the plain text colour: on its stronger tint that reads best, and
    /// it is the word to look at.
    private func colour(_ s: NSMutableAttributedString, _ line: DiffShownLine, _ range: NSRange, _ colours: [UInt8: NSColor], token: (Int) -> UInt8) {
        var run = 0, current: UInt8 = 0
        func flush(_ end: Int) {
            if end > run, let c = colours[current] { s.addAttribute(.foregroundColor, value: c, range: NSRange(location: run, length: end - run)) }
            run = end
        }
        for i in 0..<range.length {
            let at = range.location + i
            let t = line.marks.contains { NSLocationInRange(at, $0) } ? 0 : token(line.original(at))
            if t != current { flush(i); current = t }
        }
        flush(range.length)
    }

    /// "Nothing here": faint diagonal lines, which no real line has. They run on from row to row.
    private func drawFiller(_ box: NSRect, _ c: Colours) {
        NSGraphicsContext.saveGraphicsState()
        box.clip()
        c.filler.setStroke()
        let path = NSBezierPath()
        let step = Space.sm
        var d = ((box.minX + box.minY) / step).rounded(.down) * step
        while d < box.maxX + box.maxY {
            path.move(to: NSPoint(x: d - box.minY, y: box.minY))
            path.line(to: NSPoint(x: d - box.maxY, y: box.maxY))
            d += step
        }
        path.lineWidth = 1
        path.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: Selection

    private var ordered: (Spot, Spot)? {
        guard let a = anchor, let h = head, a != h else { return nil }
        return (a.row, a.offset) < (h.row, h.offset) ? (a, h) : (h, a)
    }

    /// The selected part of one row. One longer than the line when the line end is selected too.
    private func selection(in row: Int, side: DiffSide, _ line: DiffShownLine) -> NSRange? {
        guard let (a, b) = ordered, unified || side == selectionSide, row >= a.row, row <= b.row else { return nil }
        let from = row == a.row ? a.offset : 0, to = row == b.row ? b.offset : line.length + 1
        return to > from ? NSRange(location: from, length: to - from) : nil
    }

    var selectedText: String? {
        guard let (a, b) = ordered else { return nil }
        var out: [String] = []
        for i in a.row...b.row {
            if case .fold(let part, let count) = rows.rows[i].kind {
                // The hidden lines are part of the text, so they are part of what is copied.
                guard case .equal(let lines)? = report?.model.parts[part] else { continue }
                let head = part == 0 ? 0 : (context ?? 0)
                out += lines[head..<(head + count)].compactMap { selectionSide == .original && !unified ? $0.left?.text : $0.right?.text }
                continue
            }
            guard let cell = cell(i, selectionSide), let line = line(i, selectionSide) else { continue }
            let units = Array(cell.text.utf16)
            let from = i == a.row ? line.original(a.offset) : 0
            let to = i == b.row ? line.original(min(b.offset, line.length)) : units.count
            out.append(from < to ? String(decoding: units[from..<min(to, units.count)], as: UTF16.self) : "")
        }
        return out.joined(separator: "\n")
    }

    private func spot(_ p: NSPoint) -> Spot? {
        guard var i = row(atY: p.y) else { return nil }
        if p.y >= tops[rows.rows.count] { i = rows.rows.count - 1 }
        guard let line = line(i, selectionSide) else { return Spot(row: i, offset: 0) }
        if p.y >= tops[i + 1] { return Spot(row: i, offset: line.length) }
        let v = min(max(0, Int((p.y - tops[i]) / lineHeight)), line.starts.count - 1)
        return Spot(row: i, offset: line.offset(atX: p.x - sideX(selectionSide) - gutter, visual: v, measure))
    }

    // MARK: Mouse

    private func side(_ p: NSPoint) -> DiffSide { !unified && p.x > sideWidth ? .changed : .original }

    private func rowHit(_ p: NSPoint) -> Int? {
        guard let i = row(atY: p.y), p.y >= tops[i], p.y < tops[i + 1] else { return nil }
        return i
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        if let i = rowHit(p), case .fold(let part, _) = rows.rows[i].kind { hoverFold = nil; actions.expand(part); return }
        if event.clickCount == 2, let edit = actions.edit, let i = rowHit(p) {
            let r = rows.rows[i]
            let s: DiffSide = unified ? (r.right == nil ? .original : .changed) : side(p)
            if let c = s == .original ? r.left : r.right { edit(s, c.no) }
            return
        }
        if event.modifierFlags.contains(.shift), anchor != nil { head = spot(p); needsDisplay = true; return }
        selectionSide = side(p)
        anchor = spot(p); head = anchor
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard anchor != nil else { return }
        autoscroll(with: event)
        head = spot(convert(event.locationInWindow, from: nil))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard ordered == nil, event.clickCount == 1, let i = rowHit(convert(event.locationInWindow, from: nil)), let b = rows.rows[i].block else { return }
        actions.select(b)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let i = rowHit(p)
        let fold = i.flatMap { rows.rows[$0].isFold ? $0 : nil }
        if fold != hoverFold { hoverFold = fold; needsDisplay = true }
        if fold != nil { NSCursor.pointingHand.set() }
        else if i != nil, p.x - sideX(side(p)) > gutter { NSCursor.iBeam.set() } else { NSCursor.arrow.set() }
    }
    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
        if hoverFold != nil { hoverFold = nil; needsDisplay = true }
    }

    // MARK: Keyboard and menu

    override func becomeFirstResponder() -> Bool { needsDisplay = true; return true }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return true }

    override func keyDown(with event: NSEvent) {
        guard let clip = enclosingScrollView?.contentView, event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return super.keyDown(with: event) }
        let y = clip.bounds.minY, page = clip.bounds.height - lineHeight * 2
        switch event.specialKey {
        case .upArrow?: scroll(toY: y - lineHeight * 2, animated: false)
        case .downArrow?: scroll(toY: y + lineHeight * 2, animated: false)
        case .pageUp?: scroll(toY: y - page, animated: true)
        case .pageDown?: scroll(toY: y + page, animated: true)
        case .home?: scroll(toY: 0, animated: true)
        case .end?: scroll(toY: contentHeight, animated: true)
        default:
            if event.charactersIgnoringModifiers == " " { scroll(toY: y + (event.modifierFlags.contains(.shift) ? -page : page), animated: true) } else { super.keyDown(with: event) }
        }
    }

    /// With nothing selected, Copy copies the answer: the patch.
    @objc func copy(_ sender: Any?) {
        if let s = selectedText { Clipboard.copy(s) } else { actions.copyPatch() }
    }

    override func selectAll(_ sender: Any?) {
        guard !rows.rows.isEmpty else { return }
        let last = rows.rows.count - 1
        anchor = Spot(row: 0, offset: 0)
        head = Spot(row: last, offset: line(last, selectionSide)?.length ?? 0)
        needsDisplay = true
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let p = convert(event.locationInWindow, from: nil)
        guard let i = rowHit(p), !rows.rows[i].isBar else { return nil }
        let r = rows.rows[i]
        let s: DiffSide = unified ? (r.right == nil ? .original : .changed) : side(p)
        let menu = NSMenu()
        menu.autoenablesItems = false
        if selectedText != nil { menu.addItem(DiffMenuItem("Copy selection") { [weak self] in self?.copy(nil) }) }
        if let c = s == .original ? r.left : r.right {
            menu.addItem(DiffMenuItem("Copy line \(c.no)") { Clipboard.copy(c.text) })
            if let edit = actions.edit { menu.addItem(DiffMenuItem("Edit \(s.title.lowercased()) here") { edit(s, c.no) }) }
            menu.addItem(.separator())
        }
        if let copySide = actions.copySide { menu.addItem(DiffMenuItem("Copy \(s.title.lowercased())") { copySide(s) }) }
        menu.addItem(DiffMenuItem("Copy patch") { [weak self] in self?.actions.copyPatch() })
        return menu
    }

    // MARK: Find

    private var search: TextSearch?
    /// Every line in reading order as one text: the original's, then the changed one's beside it.
    private struct Searched {
        struct Part { var start: Int; var row: Int; var side: DiffSide }
        var text: NSString = ""
        var parts: [Part] = []
        func part(at i: Int) -> Part? {
            guard !parts.isEmpty else { return nil }
            var lo = 0, hi = parts.count - 1
            while lo < hi { let mid = (lo + hi + 1) / 2; if parts[mid].start <= i { lo = mid } else { hi = mid - 1 } }
            return parts[lo]
        }
    }
    private var searched: Searched?

    private func searchWillChange() { search?.textWillChange(); searched = nil }

    private var searchedText: Searched {
        if let searched { return searched }
        var out = Searched()
        let text = NSMutableString()
        for (i, r) in rows.rows.enumerated() where !r.isBar {
            func add(_ cell: DiffCell?, _ side: DiffSide) {
                guard let cell else { return }
                out.parts.append(.init(start: text.length, row: i, side: side))
                text.append(cell.text); text.append("\n")
            }
            if unified { add(cell(i, .original), r.right == nil ? .original : .changed) } else { add(r.left, .original); add(r.right, .changed) }
        }
        out.text = text.copy() as? NSString ?? ""
        searched = out
        return out
    }

    /// Where a stretch of that text is drawn. A match does not run over a line end.
    private func place(_ range: NSRange) -> (part: Searched.Part, line: DiffShownLine, range: NSRange)? {
        guard let part = searchedText.part(at: range.location), part.row < rows.rows.count, let line = line(part.row, part.side) else { return nil }
        let from = line.shown(range.location - part.start), to = line.shown(NSMaxRange(range) - part.start)
        return (part, line, NSRange(location: from, length: max(0, min(to, line.length) - from)))
    }

    // MARK: Accessibility: a list with one element per row

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .list }
    override func accessibilityLabel() -> String? { "Comparison, \(report.map { DiffWording.summary($0) } ?? "")" }
    override func accessibilityChildren() -> [Any]? {
        if let rowElements { return rowElements }
        let made = rows.rows.indices.map { DiffRowElement(self, row: $0, label: spoken(rows.rows[$0]), part: rows.rows[$0].kind) }
        rowElements = made
        return made
    }

    fileprivate func screenRect(ofRow i: Int) -> NSRect {
        guard i + 1 < tops.count else { return .zero }
        return NSAccessibility.screenRect(fromView: self, rect: NSRect(x: 0, y: tops[i], width: laidOutWidth, height: tops[i + 1] - tops[i]))
    }

    private func spoken(_ r: DiffRow) -> String {
        func say(_ c: DiffCell?) -> String { c.map { $0.text.trimmingCharacters(in: .whitespaces).isEmpty ? "blank" : $0.text } ?? "" }
        switch r.kind {
        case .fold(_, let n): return "Show \(n) unchanged lines"
        case .file(let f): return [f.name, f.note, f.added > 0 ? "\(DiffWording.lines(f.added)) added" : nil, f.removed > 0 ? "\(DiffWording.lines(f.removed)) removed" : nil].compactMap { $0 }.joined(separator: ", ")
        case .gap(let text): return text
        case .equal: return "Line \(r.right?.no ?? 0): \(say(r.right))"
        case .edited, .replaced: return "Changed, line \(r.left?.no ?? 0): \(say(r.left)). Now line \(r.right?.no ?? 0): \(say(r.right))"
        case .removed: return "\(r.left?.move.map { "Moved to line \($0.line + $0.index)" } ?? "Removed"), line \(r.left?.no ?? 0): \(say(r.left))"
        case .added: return "\(r.right?.move.map { "Moved from line \($0.line + $0.index)" } ?? "Added"), line \(r.right?.no ?? 0): \(say(r.right))"
        }
    }
}

extension DiffDocumentView: SearchableView, @preconcurrency NSTextFinderClient {
    var isSearched: Bool { search?.isOpen == true }
    var hasTextToSearch: Bool { !rows.rows.isEmpty }
    func endSearch() { search?.close() }

    func find(_ action: NSTextFinder.Action) {
        if search == nil, let scroll = enclosingScrollView { search = TextSearch(self, view: self, in: scroll) }
        // Something in the unchanged lines that are folded away is in the texts all the same.
        if action == .showFindInterface { for r in rows.rows { if case .fold(let part, _) = r.kind { actions.expand(part) } } }
        search?.perform(action)
    }

    var string: String { searchedText.text as String }
    var isSelectable: Bool { true }
    var isEditable: Bool { false }
    var allowsMultipleSelection: Bool { false }

    var firstSelectedRange: NSRange {
        guard let (a, b) = ordered ?? anchor.map({ ($0, $0) }), let part = searchedText.parts.first(where: { $0.row == a.row && (unified || $0.side == selectionSide) }),
              let line = line(a.row, selectionSide) else { return NSRange() }
        let from = part.start + line.original(a.offset)
        return NSRange(location: from, length: a.row == b.row ? max(0, line.original(b.offset) - line.original(a.offset)) : 0)
    }
    var selectedRanges: [NSValue] {
        get { [NSValue(range: firstSelectedRange)] }
        set {
            guard let range = newValue.first?.rangeValue, let (part, _, shown) = place(range) else { return }
            selectionSide = part.side
            anchor = Spot(row: part.row, offset: shown.location)
            head = Spot(row: part.row, offset: NSMaxRange(shown))
            needsDisplay = true
        }
    }
    func scrollRangeToVisible(_ range: NSRange) {
        guard let rect = rects(forCharacterRange: range)?.first?.rectValue, let clip = enclosingScrollView?.contentView, !clip.bounds.insetBy(dx: 0, dy: lineHeight).contains(rect) else { return }
        scroll(toY: rect.midY - clip.bounds.height / 2, animated: false)
    }
    func contentView(at index: Int, effectiveCharacterRange range: NSRangePointer) -> NSView {
        range.pointee = NSRange(location: 0, length: searchedText.text.length)
        return self
    }
    func rects(forCharacterRange range: NSRange) -> [NSValue]? {
        guard let (part, line, shown) = place(range) else { return nil }
        let left = sideX(part.side) + gutter
        return line.starts.indices.compactMap { v in
            guard let piece = shown.intersection(line.range(of: v)), piece.length > 0 else { return nil }
            let from = line.x(of: piece.location, visual: v, measure), to = line.x(of: NSMaxRange(piece), visual: v, measure)
            return NSValue(rect: NSRect(x: left + from, y: tops[part.row] + CGFloat(v) * lineHeight, width: to - from, height: lineHeight))
        }
    }
    var visibleCharacterRanges: [NSValue] {
        guard let first = row(atY: visibleRect.minY), let last = row(atY: visibleRect.maxY), let from = searchedText.parts.first(where: { $0.row >= first }) else { return [] }
        let end = searchedText.parts.first { $0.row > last }?.start ?? searchedText.text.length
        return [NSValue(range: NSRange(location: from.start, length: max(0, end - from.start)))]
    }
    func drawCharacters(in range: NSRange, forContentView view: NSView) {
        guard let (part, line, shown) = place(range), let at = rects(forCharacterRange: range)?.first?.rectValue else { return }
        _ = part
        NSAttributedString(string: line.text.substring(with: shown), attributes: [.font: measure.font, .foregroundColor: NSColor.black]).draw(at: NSPoint(x: at.minX, y: at.minY + Space.xxs))
    }
}

private final class DiffRowElement: NSAccessibilityElement {
    private weak var owner: DiffDocumentView?
    private let row: Int
    private let kind: DiffRow.Kind

    @MainActor
    init(_ owner: DiffDocumentView, row: Int, label: String, part: DiffRow.Kind) {
        self.owner = owner
        self.row = row
        kind = part
        super.init()
        setAccessibilityParent(owner)
        setAccessibilityLabel(label)
        if case .fold = part { setAccessibilityRole(.button) } else { setAccessibilityRole(.staticText) }
        if case .file = part { setAccessibilityRoleDescription("file") }
    }

    // AppKit asks on the main thread, but the class is not marked as belonging to it.
    override func accessibilityFrame() -> NSRect {
        let (view, row) = (owner, row)
        return MainActor.assumeIsolated { view?.screenRect(ofRow: row) ?? .zero }
    }
    override func accessibilityPerformPress() -> Bool {
        guard case .fold(let part, _) = kind else { return false }
        let view = owner
        MainActor.assumeIsolated { view?.actions.expand(part) }
        return true
    }
}

/// A menu item that runs a closure.
private final class DiffMenuItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func fire() { run() }
}
