import Foundation
import BitlatheCore

/// One line on one side of the comparison. `segs` marks the words that changed, when the line was edited rather than replaced.
struct DiffCell: Sendable, Equatable {
    struct Seg: Sendable, Equatable { var text: String; var changed: Bool }
    var no: Int
    var text: String
    var segs: [Seg]?
}

/// One row: the same line on both sides, or what stands opposite it.
struct DiffPair: Sendable, Equatable {
    enum Kind: Sendable { case equal, edited, replaced, removed, added }
    var kind: Kind
    var left: DiffCell?
    var right: DiffCell?
}

struct DiffModel: Sendable {
    enum Part: Sendable {
        case equal([DiffPair])
        case change(block: Int, pairs: [DiffPair])
    }
    var parts: [Part] = []
    var blockCount = 0
    /// Rows of each kind. Together they are every row that is not the same on both sides, so a summary of them adds up.
    var added = 0
    var removed = 0
    var edited = 0
    var changed: Int { added + removed + edited }
    var leftCount = 0
    var rightCount = 0
    var isIdentical: Bool { blockCount == 0 }
}

struct DiffSettings: Hashable, Sendable {
    var a: String
    var b: String
    var granularity = "auto"
    var ignoreWhitespace = false
    var ignoreCase = false
    var ignoreOrder = false
    /// What the texts are called, when they came from files: the ending says which language it is.
    var names: [String] = []

    var isSameText: Bool { DiffEngine.Exact(a) == DiffEngine.Exact(b) }

    /// By the exact characters: replacing "é" with "e" and an accent is a new comparison.
    static func == (x: DiffSettings, y: DiffSettings) -> Bool {
        x.granularity == y.granularity && x.ignoreWhitespace == y.ignoreWhitespace && x.ignoreCase == y.ignoreCase && x.ignoreOrder == y.ignoreOrder && x.names == y.names
            && DiffEngine.Exact(x.a) == DiffEngine.Exact(y.a) && DiffEngine.Exact(x.b) == DiffEngine.Exact(y.b)
    }
}

/// Everything the screen shows about two texts.
struct DiffReport: Sendable {
    enum Basis: Sendable, Equatable { case text, json }
    /// Tells one result from the next without comparing the texts.
    let id = UUID()
    var settings: DiffSettings
    var basis = Basis.text
    /// What the rows show: the texts themselves, or both formatted when compared as JSON.
    var left = ""
    var right = ""
    var model = DiffModel()
    var jsonChanges: [DiffEngine.JSONChange] = []
    /// Both sides are JSON, whether or not they are being compared that way.
    var bothJSON = false
    /// Sides that should have been JSON and are not, which is why the texts are compared as they are.
    var mistakes: [JSONMistake] = []
    /// They would be, read leniently (comments, single quotes, a comma too many).
    var isLooseJSON = false
    /// The texts differ, but would not with this rule switched on ("ignoreWhitespace" or "ignoreCase").
    var onlyDiffersBy: String?
    /// Differences that are not lines, or that nobody can see: line endings, a newline at the very end, and `unseen`.
    var footnote: String?
    /// Changed lines that look the same: what is different in them.
    var unseen: String?
    /// Token colours, for JSON and common code.
    var syntax: DiffSyntax?

    struct JSONMistake: Sendable, Equatable { var side: DiffSide; var error: ToolError }
}

enum DiffComputer {
    static func compute(_ s: DiffSettings) -> DiffReport {
        var r = DiffReport(settings: s)
        var rules = DiffEngine.LineRules(ignoreWhitespace: s.ignoreWhitespace, ignoreCase: s.ignoreCase)
        (r.left, r.right) = (s.a, s.b)
        if let json = DiffBasis.json(s.a, s.b, granularity: s.granularity, ignoreOrder: s.ignoreOrder) {
            r.basis = .json
            r.bothJSON = true
            (r.left, r.right, r.jsonChanges) = (json.a, json.b, json.changes)
            rules.isJSON = true
        } else {
            (r.mistakes, r.isLooseJSON) = DiffBasis.mistakes(s.a, s.b, granularity: s.granularity)
            if !["auto", "json"].contains(s.granularity) { r.bothJSON = DiffBasis.json(s.a, s.b, granularity: "auto", ignoreOrder: false) != nil }
        }
        let la = DiffEngine.rawLines(r.left), lb = DiffEngine.rawLines(r.right)
        let ta = la.map(\.text), tb = lb.map(\.text)
        r.model = model(ta, tb, rules: rules, highlight: r.basis == .json ? "word" : s.granularity)
        if r.basis == .text { r.footnote = footnote(la, lb) }
        if !r.model.isIdentical {
            let seen = DiffEngine.LineRules(ignoreWhitespace: s.ignoreWhitespace)
            r.unseen = UnseenDifferences.note(r.model.parts.flatMap { part -> [(String, String)] in
                guard case .change(_, let pairs) = part else { return [] }
                return pairs.compactMap { p in p.left.flatMap { l in p.right.map { (seen.key(l.text), seen.key($0.text)) } } }
            })
            let notes = [r.unseen, r.footnote].compactMap { $0 }
            r.footnote = notes.isEmpty ? nil : notes.joined(separator: ". ")
            for key in ["ignoreWhitespace", "ignoreCase"] {
                var looser = rules
                if key == "ignoreWhitespace" { looser.ignoreWhitespace = true } else { looser.ignoreCase = true }
                if looser != rules, r.basis == .text || key == "ignoreCase", ta.count == tb.count, zip(ta, tb).allSatisfy({ DiffEngine.Exact(looser.key($0)) == DiffEngine.Exact(looser.key($1)) }) { r.onlyDiffersBy = key; break }
            }
        }
        r.syntax = DiffSyntax(r)
        return r
    }

    static func footnote(_ a: [DiffEngine.RawLine], _ b: [DiffEngine.RawLine], names: (String, String) = ("Original", "Changed")) -> String? {
        var notes: [String] = []
        if let ea = DiffEngine.lineEnding(a), let eb = DiffEngine.lineEnding(b), ea != eb {
            notes.append("\(names.0) has \(ea == "LF" ? "Unix (LF)" : "Windows (CRLF)") line endings, \(names.1) has \(eb == "LF" ? "Unix (LF)" : "Windows (CRLF)")")
        }
        if let x = a.last, let y = b.last, x.hasNewline != y.hasNewline {
            notes.append("Only \((x.hasNewline ? names.0 : names.1).replacingOccurrences(of: "The ", with: "the ")) ends with a new line")
        }
        if notes.isEmpty, a.count == b.count, zip(a, b).contains(where: { $0.text == $1.text && !$0.ending.utf8.elementsEqual($1.ending.utf8) }) {
            notes.append("Some lines end differently (LF and CRLF)")
        }
        return notes.isEmpty ? nil : notes.joined(separator: ". ")
    }

    /// Characters worth of word-by-word comparison per report, so a huge rewrite still appears promptly.
    private static let highlightBudget = 3_000_000

    static func model(_ la: [String], _ lb: [String], rules: DiffEngine.LineRules, highlight: String) -> DiffModel {
        var model = DiffModel()
        model.leftCount = la.count
        model.rightCount = lb.count
        var budget = highlightBudget
        var equalRun: [DiffPair] = []
        var dels: [Int] = []
        var inss: [Int] = []

        func flushEqual() {
            if !equalRun.isEmpty { model.parts.append(.equal(equalRun)); equalRun = [] }
        }
        func flushBlock() {
            guard !dels.isEmpty || !inss.isEmpty else { return }
            var pairs: [DiffPair] = []
            for (d, i) in align(dels, inss, la, lb) {
                switch (d, i) {
                case (let d?, let i?):
                    budget -= la[d].utf8.count + lb[i].utf8.count
                    let (l, r) = highlight == "line" || budget < 0 ? (nil, nil) : intraLine(la[d], lb[i], rules: rules, characters: highlight == "char")
                    pairs.append(DiffPair(kind: .edited, left: DiffCell(no: d + 1, text: la[d], segs: l), right: DiffCell(no: i + 1, text: lb[i], segs: r)))
                case (let d?, nil):
                    pairs.append(DiffPair(kind: .removed, left: DiffCell(no: d + 1, text: la[d])))
                case (nil, let i?):
                    // A line that went and an unrelated one that came share a row, which keeps the two sides level.
                    let cell = DiffCell(no: i + 1, text: lb[i])
                    if let k = freeRow(pairs) { pairs[k].kind = .replaced; pairs[k].right = cell }
                    else { pairs.append(DiffPair(kind: .added, right: cell)) }
                default: break
                }
            }
            for p in pairs {
                switch p.kind {
                case .edited, .replaced: model.edited += 1       // on screen both are one line facing another
                case .removed: model.removed += 1
                case .added: model.added += 1
                case .equal: break
                }
            }
            model.parts.append(.change(block: model.blockCount, pairs: pairs))
            model.blockCount += 1
            dels = []; inss = []
        }

        for e in DiffEngine.lineEdits(la, lb, rules: rules) {
            switch e.op {
            case .equal:
                flushBlock()
                if let o = e.oldIndex, let n = e.newIndex {
                    equalRun.append(DiffPair(kind: .equal, left: DiffCell(no: o + 1, text: la[o]), right: DiffCell(no: n + 1, text: lb[n])))
                }
            case .delete:
                flushEqual()
                if let o = e.oldIndex { dels.append(o) }
            case .insert:
                flushEqual()
                if let n = e.newIndex { inss.append(n) }
            }
        }
        flushBlock()
        flushEqual()
        return model
    }

    /// The first row of the trailing run of removed-only rows: where an unrelated new line can stand opposite an old one.
    private static func freeRow(_ pairs: [DiffPair]) -> Int? {
        var k = pairs.count
        while k > 0, pairs[k - 1].kind == .removed { k -= 1 }
        return k < pairs.count ? k : nil
    }

    // MARK: Which old line became which new line

    /// Pairs the removed and added lines of one change by likeness, in order: (old, new) for an edited line, one side only
    /// for the others.
    private static func align(_ dels: [Int], _ inss: [Int], _ la: [String], _ lb: [String]) -> [(Int?, Int?)] {
        guard !dels.isEmpty, !inss.isEmpty else { return dels.map { ($0, nil) } + inss.map { (nil, $0) } }
        let wa = dels.map { Weighed(la[$0]) }, wb = inss.map { Weighed(lb[$0]) }
        return DiffEngine.pair(dels.count, inss.count, atLeast: Weighed.edited) { wa[$0].likeness(wb[$1]) }
            .map { d, i in (d.map { dels[$0] }, i.map { inss[$0] }) }
    }

    /// A line reduced to what matters for "is this the same line, edited?": its words count, punctuation hardly does.
    private struct Weighed {
        static let edited = 0.4
        let bytes: [UInt8]
        let tokens: [(hash: Int, weight: Double)]
        let total: Double
        /// "host" in `host: localhost`, `"host": "localhost"` and `host=localhost`.
        let key: String?

        init(_ line: String) {
            key = Self.key(of: line)
            bytes = Array(line.trimmed().utf8)
            tokens = DiffEngine.words(String(line.prefix(2_000))).compactMap { w in
                guard let c = w.first, !c.isWhitespace else { return nil }
                return (w.hashValue, c.isLetter || c.isNumber || c == "_" ? 1 : 0.25)
            }.sorted { $0.0 < $1.0 }
            total = tokens.reduce(0) { $0 + $1.weight }
        }

        /// 0 for nothing in common, 1 for the same: the better of shared words, and a shared beginning and end.
        func likeness(_ o: Weighed) -> Double {
            let longest = max(bytes.count, o.bytes.count)
            guard longest > 0 else { return 1 }
            guard !bytes.isEmpty, !o.bytes.isEmpty else { return 0 }
            var shared = 0.0, i = 0, j = 0
            while i < tokens.count, j < o.tokens.count {
                if tokens[i].hash == o.tokens[j].hash { shared += tokens[i].weight; i += 1; j += 1 }
                else if tokens[i].hash < o.tokens[j].hash { i += 1 } else { j += 1 }
            }
            let words = total + o.total > 0 ? 2 * shared / (total + o.total) : 0
            let shortest = min(bytes.count, o.bytes.count)
            var head = 0, tail = 0
            while head < shortest, bytes[head] == o.bytes[head] { head += 1 }
            while tail < shortest - head, bytes[bytes.count - 1 - tail] == o.bytes[o.bytes.count - 1 - tail] { tail += 1 }
            // The same setting with another value was edited, however little the values share.
            return max(words, Double(head + tail) / Double(longest), key != nil && key == o.key ? Self.edited + 0.1 : 0)
        }

        private static func key(of line: String) -> String? {
            let u = Array(line.utf8.prefix(120))
            guard let end = u.firstIndex(where: { $0 == 0x3A || $0 == 0x3D }) else { return nil }
            // Not a URL, `==`, `=>` or `::`, and nothing but a name before the sign.
            if end + 1 < u.count, [0x2F, 0x3A, 0x3D, 0x3E].contains(u[end + 1]) { return nil }
            let name = String(decoding: u[..<end], as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'"))
            guard name.contains(where: \.isLetter), name.allSatisfy({ $0.isLetter || $0.isNumber || " _-.$@/".contains($0) }) else { return nil }
            return name
        }
    }

    // MARK: Which words changed

    static func intraLine(_ a: String, _ b: String, rules: DiffEngine.LineRules, characters: Bool) -> ([DiffCell.Seg], [DiffCell.Seg]) {
        // One enormous line (minified code): only where the change starts and ends.
        if a.utf8.count + b.utf8.count > (characters ? 8_000 : 60_000) { return outerChange(a, b) }
        let ta = characters ? DiffEngine.characters(a) : DiffEngine.words(a)
        let tb = characters ? DiffEngine.characters(b) : DiffEngine.words(b)
        func key(_ t: String) -> String {
            if rules.ignoreWhitespace, t.allSatisfy(\.isWhitespace) { return " " }
            return rules.ignoreCase ? t.lowercased() : t
        }
        var left: [DiffCell.Seg] = [], right: [DiffCell.Seg] = []
        for e in DiffEngine.diff(ta.map(key), tb.map(key)) {
            if let o = e.oldIndex { add(&left, ta[o], e.op != .equal) }
            if let n = e.newIndex { add(&right, tb[n], e.op != .equal) }
        }
        return (tidy(left, rules), tidy(right, rules))
    }

    private static func add(_ list: inout [DiffCell.Seg], _ text: String, _ changed: Bool) {
        guard !text.isEmpty else { return }
        if let last = list.last, last.changed == changed { list[list.count - 1].text += text } else { list.append(.init(text: text, changed: changed)) }
    }

    /// Marks lie on words, not on the space a word brought along, and never on the comma that a following item did.
    private static func tidy(_ segs: [DiffCell.Seg], _ rules: DiffEngine.LineRules) -> [DiffCell.Seg] {
        var out: [DiffCell.Seg] = []
        for (i, s) in segs.enumerated() {
            guard s.changed, !s.text.allSatisfy(\.isWhitespace) else { add(&out, s.text, s.changed); continue }
            var text = Substring(s.text), before = "", after = ""
            if i > 0, text.first == " " { before = " "; text.removeFirst() }
            if i < segs.count - 1 { if text.last == " " { after = " "; text.removeLast() } }
            else if rules.isJSON, text.last == "," { after = ","; text.removeLast() }
            add(&out, before, false); add(&out, String(text), true); add(&out, after, false)
        }
        return out
    }

    private static func outerChange(_ a: String, _ b: String) -> ([DiffCell.Seg], [DiffCell.Seg]) {
        let ua = Array(a.unicodeScalars), ub = Array(b.unicodeScalars)
        let shortest = min(ua.count, ub.count)
        var head = 0, tail = 0
        while head < shortest, ua[head] == ub[head] { head += 1 }
        while tail < shortest - head, ua[ua.count - 1 - tail] == ub[ub.count - 1 - tail] { tail += 1 }
        func segs(_ u: [Unicode.Scalar]) -> [DiffCell.Seg] {
            func text(_ s: ArraySlice<Unicode.Scalar>) -> String { var v = String.UnicodeScalarView(); v.append(contentsOf: s); return String(v) }
            var out: [DiffCell.Seg] = []
            add(&out, text(u[..<head]), false)
            add(&out, text(u[head..<(u.count - tail)]), true)
            add(&out, text(u[(u.count - tail)...]), false)
            return out
        }
        return (segs(ua), segs(ub))
    }
}

// MARK: - Words for the screen

enum DiffWording {
    /// "3 lines changed: 2 added, 1 edited", or just "1 line edited". For JSON it counts values, as lines there are only layout.
    static func summary(_ r: DiffReport, brief: Bool = false) -> String {
        guard !r.model.isIdentical else { return identicalTitle(r) }
        var counts = [(r.model.added, "added"), (r.model.edited, "edited"), (r.model.removed, "removed")]
        var noun = ("line", "lines")
        if r.basis == .json, !r.jsonChanges.isEmpty {
            noun = ("value", "values")
            counts = [(r.jsonChanges.count { $0.kind == .added }, "added"),
                      (r.jsonChanges.count { $0.kind == .changed || $0.kind == .typeChanged }, "edited"), (r.jsonChanges.count { $0.kind == .removed }, "removed")]
        }
        counts = counts.filter { $0.0 > 0 }
        let total = counts.reduce(0) { $0 + $1.0 }
        let start = "\(total.formatted()) \(total == 1 ? noun.0 : noun.1)"
        if counts.count == 1 { return "\(start) \(counts[0].1)" }
        return brief ? "\(start) changed" : "\(start) changed: " + counts.map { "\($0.0.formatted()) \($0.1)" }.joined(separator: ", ")
    }

    static func identicalTitle(_ r: DiffReport) -> String {
        guard let note = r.footnote, !r.settings.isSameText else { return "Identical" }
        return note.hasPrefix("Only ") ? "Only the new line at the end differs" : "Only the line endings differ"
    }

    /// "Changed is not valid JSON"
    static func mistakes(_ r: DiffReport) -> String {
        r.mistakes.count == 1 ? "\(r.mistakes[0].side.title) is not valid JSON" : "Neither side is valid JSON"
    }

    /// Under which rules two texts count as identical.
    static func identical(_ r: DiffReport) -> String {
        if r.settings.isSameText { return "Every character matches" }
        var ignored: [String] = []
        if r.basis == .json { ignored += ["key order", "spacing"] }
        if r.basis == .json, r.settings.ignoreOrder { ignored.append("array order") }
        if r.settings.ignoreWhitespace, r.basis == .text { ignored.append("whitespace") }
        if r.settings.ignoreCase { ignored.append("case") }
        let list = ignored.count > 1 ? ignored.dropLast().joined(separator: ", ") + " and " + (ignored.last ?? "") : ignored.first
        let lead = r.basis == .json ? "The same JSON" : r.footnote == nil ? "Every line matches" : "The lines are the same"
        return list.map { "\(lead), ignoring \($0)" } ?? lead
    }

    static func lines(_ n: Int) -> String { n == 1 ? "1 line" : "\(n.formatted()) lines" }
}

// MARK: - Rows

struct DiffRow: Sendable {
    enum Kind: Sendable, Equatable { case equal, edited, replaced, removed, added, fold(part: Int, count: Int) }
    var kind: Kind
    var left: DiffCell?
    var right: DiffCell?
    var block: Int?
    var isFold: Bool { if case .fold = kind { true } else { false } }
}

struct DiffLayout: Sendable {
    var rows: [DiffRow] = []
    /// The rows of each change.
    var blocks: [Range<Int>] = []

    /// A fold takes about the height of a line itself, so hiding fewer lines than this only costs the reader a click.
    static let smallestFold = 4

    /// `context` nil shows every line.
    static func build(_ model: DiffModel, unified: Bool, context: Int?, expanded: Set<Int>) -> DiffLayout {
        var out = DiffLayout()
        for (p, part) in model.parts.enumerated() {
            switch part {
            case .equal(let lines):
                func add(_ r: Range<Int>) { for l in lines[r] { out.rows.append(DiffRow(kind: .equal, left: l.left, right: l.right)) } }
                let head = p == 0 ? 0 : (context ?? 0), tail = p == model.parts.count - 1 ? 0 : (context ?? 0)
                let hidden = lines.count - head - tail
                if context != nil, hidden >= smallestFold, !expanded.contains(p), !model.isIdentical {
                    add(0..<head)
                    out.rows.append(DiffRow(kind: .fold(part: p, count: hidden)))
                    add((lines.count - tail)..<lines.count)
                } else { add(0..<lines.count) }
            case .change(let block, let pairs):
                let start = out.rows.count
                if unified {
                    for pr in pairs where pr.left != nil { out.rows.append(DiffRow(kind: .removed, left: pr.left, block: block)) }
                    for pr in pairs where pr.right != nil { out.rows.append(DiffRow(kind: .added, right: pr.right, block: block)) }
                } else {
                    for pr in pairs {
                        let kind: DiffRow.Kind = switch pr.kind { case .equal: .equal; case .edited: .edited; case .replaced: .replaced; case .removed: .removed; case .added: .added }
                        out.rows.append(DiffRow(kind: kind, left: pr.left, right: pr.right, block: block))
                    }
                }
                out.blocks.append(start..<out.rows.count)
            }
        }
        return out
    }
}
