import Foundation
import BitlatheCore

/// Myers diff over arbitrary equatable tokens plus helpers for lines, words and characters.
public enum DiffEngine {
    public enum Op: Sendable, Equatable { case equal, insert, delete }
    public struct Edit<T: Sendable & Equatable>: Sendable, Equatable {
        public var op: Op
        public var token: T
        public var oldIndex: Int?
        public var newIndex: Int?
    }

    /// Largest edit distance explored in a single middle-snake search before that region is reported as wholly changed.
    static let maxSearchDepth = 6_000

    /// A text that is only equal to the same bytes. To Swift "é" and "e" with an accent after it are one and the same, but a file, a
    /// checksum and `patch` tell them apart.
    struct Exact: Hashable, Sendable {
        let text: String
        init(_ text: String) { self.text = text }
        static func == (a: Exact, b: Exact) -> Bool {
            guard a.text.utf8.count == b.text.utf8.count else { return false }
            return a.text.utf8.withContiguousStorageIfAvailable { x in b.text.utf8.withContiguousStorageIfAvailable { memcmp(x.baseAddress, $0.baseAddress, x.count) == 0 } }.flatMap { $0 } ?? a.text.utf8.elementsEqual(b.text.utf8)
        }
        func hash(into h: inout Hasher) {
            var text = text
            text.withUTF8 { h.combine(bytes: UnsafeRawBufferPointer($0)) }
        }
    }

    public static func diff<T: Equatable & Sendable & Hashable>(_ a: [T], _ b: [T]) -> [Edit<T>] {
        if let x = a as? [String], let y = b as? [String] { return edits(x.map(Exact.init), y.map(Exact.init), a, b) }
        return edits(a, b, a, b)
    }

    /// Compares by `x` and `y`, and speaks of `a` and `b`, which stand in the same places.
    private static func edits<K: Hashable, T: Equatable & Sendable & Hashable>(_ x: [K], _ y: [K], _ a: [T], _ b: [T]) -> [Edit<T>] {
        // Intern tokens as dense integers so the inner loop compares Ints, not Strings.
        var ids: [K: Int] = [:]
        ids.reserveCapacity(a.count + b.count)
        func intern(_ t: K) -> Int {
            if let i = ids[t] { return i }
            let i = ids.count
            ids[t] = i
            return i
        }
        let ia = x.map(intern), ib = y.map(intern)
        var solver = MyersSolver(a: ia, b: ib)
        solver.solve(0, ia.count, 0, ib.count)
        var edits: [Edit<T>] = []
        edits.reserveCapacity(Swift.max(a.count, b.count) + 16)
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, solver.deleted[i] {
                edits.append(Edit(op: .delete, token: a[i], oldIndex: i, newIndex: nil)); i += 1
            } else if j < b.count, solver.inserted[j] {
                edits.append(Edit(op: .insert, token: b[j], oldIndex: nil, newIndex: j)); j += 1
            } else {
                edits.append(Edit(op: .equal, token: a[i], oldIndex: i, newIndex: j)); i += 1; j += 1
            }
        }
        return edits
    }

    /// Linear-space Myers (1986 section 4b): find the middle snake, recurse on both halves.
    /// Memory is O(N + M); time is O(ND) with D bounded by `maxSearchDepth` per region.
    private struct MyersSolver {
        let a: [Int]
        let b: [Int]
        var deleted: [Bool]
        var inserted: [Bool]
        var vf: [Int]
        var vb: [Int]

        init(a: [Int], b: [Int]) {
            self.a = a
            self.b = b
            deleted = [Bool](repeating: false, count: a.count)
            inserted = [Bool](repeating: false, count: b.count)
            let size = 2 * Swift.min(a.count + b.count, DiffEngine.maxSearchDepth) + 4
            vf = [Int](repeating: 0, count: size)
            vb = [Int](repeating: 0, count: size)
        }

        mutating func solve(_ aLo0: Int, _ aHi0: Int, _ bLo0: Int, _ bHi0: Int) {
            var aLo = aLo0, aHi = aHi0, bLo = bLo0, bHi = bHi0
            while aLo < aHi, bLo < bHi, a[aLo] == b[bLo] { aLo += 1; bLo += 1 }
            while aLo < aHi, bLo < bHi, a[aHi - 1] == b[bHi - 1] { aHi -= 1; bHi -= 1 }
            if aLo == aHi {
                for j in bLo..<bHi { inserted[j] = true }
                return
            }
            if bLo == bHi {
                for i in aLo..<aHi { deleted[i] = true }
                return
            }
            guard let (xs, ys, xe, ye) = middleSnake(aLo, aHi, bLo, bHi) else {
                // Too different to align cheaply: report the region as replaced.
                for i in aLo..<aHi { deleted[i] = true }
                for j in bLo..<bHi { inserted[j] = true }
                return
            }
            solve(aLo, aLo + xs, bLo, bLo + ys)
            solve(aLo + xe, aHi, bLo + ye, bHi)
        }

        /// Returns the middle snake in coordinates relative to (aLo, bLo), or nil when the search budget is exhausted.
        private mutating func middleSnake(_ aLo: Int, _ aHi: Int, _ bLo: Int, _ bHi: Int) -> (Int, Int, Int, Int)? {
            let n = aHi - aLo, m = bHi - bLo
            let delta = n - m
            let odd = delta & 1 != 0
            let maxD = Swift.min((n + m + 1) / 2, DiffEngine.maxSearchDepth)
            let off = maxD + 1
            vf[off + 1] = 0
            vb[off + 1] = 0
            for d in 0...maxD {
                var k = -d
                while k <= d {
                    var x = (k == -d || (k != d && vf[off + k - 1] < vf[off + k + 1])) ? vf[off + k + 1] : vf[off + k - 1] + 1
                    var y = x - k
                    let x0 = x, y0 = y
                    while x < n, y < m, a[aLo + x] == b[bLo + y] { x += 1; y += 1 }
                    vf[off + k] = x
                    if odd {
                        let kb = delta - k
                        if kb >= -(d - 1), kb <= d - 1, x + vb[off + kb] >= n { return (x0, y0, x, y) }
                    }
                    k += 2
                }
                k = -d
                while k <= d {
                    var x = (k == -d || (k != d && vb[off + k - 1] < vb[off + k + 1])) ? vb[off + k + 1] : vb[off + k - 1] + 1
                    var y = x - k
                    let x0 = x, y0 = y
                    while x < n, y < m, a[aLo + n - 1 - x] == b[bLo + m - 1 - y] { x += 1; y += 1 }
                    vb[off + k] = x
                    if !odd {
                        let kf = delta - k
                        if kf >= -d, kf <= d, vf[off + kf] + x >= n { return (n - x, m - y, n - x0, m - y0) }
                    }
                    k += 2
                }
            }
            return nil
        }
    }

    // MARK: Pairing what went with what came

    /// Above this many comparisons things are matched by position instead: a long rewrite has no better answer worth the wait.
    private static let pairLimit = 10_000

    /// Pairs `m` removed things with `n` added ones by likeness, keeping both in order: (old, new) for one that was edited,
    /// one side only for the others.
    static func pair(_ m: Int, _ n: Int, atLeast threshold: Double, likeness: (Int, Int) -> Double) -> [(Int?, Int?)] {
        guard m > 0, n > 0 else { return (0..<m).map { ($0, nil) } + (0..<n).map { (nil, $0) } }
        var matches: [(Int, Int)] = []
        if m * n > pairLimit {
            for k in 0..<Swift.min(m, n) where likeness(k, k) >= threshold { matches.append((k, k)) }
        } else {
            // Longest common subsequence, weighted by likeness.
            var score = [[Double]](repeating: [Double](repeating: 0, count: n + 1), count: m + 1)
            var like = [[Double]](repeating: [Double](repeating: 0, count: n), count: m)
            for i in stride(from: m - 1, through: 0, by: -1) {
                for j in stride(from: n - 1, through: 0, by: -1) {
                    let l = likeness(i, j)
                    like[i][j] = l
                    score[i][j] = Swift.max(score[i + 1][j], score[i][j + 1], l >= threshold ? l + score[i + 1][j + 1] : 0)
                }
            }
            var i = 0, j = 0
            while i < m, j < n {
                if like[i][j] >= threshold, score[i][j] == like[i][j] + score[i + 1][j + 1] { matches.append((i, j)); i += 1; j += 1 }
                else if score[i][j] == score[i + 1][j] { i += 1 } else { j += 1 }
            }
        }
        var out: [(Int?, Int?)] = []
        var i = 0, j = 0
        for (mi, mj) in matches + [(m, n)] {
            while i < mi { out.append((i, nil)); i += 1 }
            while j < mj { out.append((nil, j)); j += 1 }
            if mi < m { out.append((mi, mj)); i = mi + 1; j = mj + 1 }
        }
        return out
    }

    // MARK: Tokenisers

    public static func lines(_ s: String) -> [String] { rawLines(s).map(\.text) }

    /// One line and exactly how it ended ("\n", "\r\n", or "" for a last line without a newline), so a patch can say so.
    struct RawLine: Sendable, Equatable {
        var text: String
        var ending: String
        // Bytes again: "\r\n" neither starts with "\r" nor ends with "\n" as far as Characters go.
        var hasNewline: Bool { ending.utf8.last == 0x0A }
        var hasReturn: Bool { ending.utf8.first == 0x0D }
    }

    /// Scans bytes: Swift treats "\r\n" as one Character, so `hasSuffix("\n")` and `split` get Windows files wrong.
    static func rawLines(_ s: String) -> [RawLine] {
        var s = s
        return s.withUTF8 { buf in
            var out: [RawLine] = []
            var start = 0
            func text(_ end: Int) -> String { String(decoding: UnsafeBufferPointer(rebasing: buf[start..<end]), as: UTF8.self) }
            for i in 0..<buf.count where buf[i] == 0x0A {
                let cr = i > start && buf[i - 1] == 0x0D
                out.append(RawLine(text: text(cr ? i - 1 : i), ending: cr ? "\r\n" : "\n"))
                start = i + 1
            }
            if start < buf.count {
                let cr = buf[buf.count - 1] == 0x0D
                out.append(RawLine(text: text(cr ? buf.count - 1 : buf.count), ending: cr ? "\r" : ""))
            }
            return out
        }
    }

    /// "LF" or "CRLF" when every line ends the same way, nil when they are mixed or there is no line ending at all.
    static func lineEnding(_ lines: [RawLine]) -> String? {
        let kinds = Set(lines.filter(\.hasNewline).map(\.ending))
        guard kinds.count == 1, let only = kinds.first else { return nil }
        return only == "\n" ? "LF" : "CRLF"
    }

    // MARK: Lines

    /// What two lines must share to count as the same line.
    struct LineRules: Sendable, Equatable {
        var ignoreWhitespace = false
        var ignoreCase = false
        /// Formatted JSON: adding a last item puts a comma on the line before it, which is not a change anyone made, and
        /// 1.0 is the same number as 1.
        var isJSON = false

        func key(_ line: String) -> String {
            var t = line
            if ignoreWhitespace { t = Self.collapsed(t) }
            if ignoreCase { t = t.lowercased() }
            if isJSON {
                if t.utf8.last == 0x2C { t.removeLast() }
                t = Self.plainNumber(t)
            }
            return t
        }

        /// A line of formatted JSON that ends in a number, with the number written the plain way.
        private static func plainNumber(_ line: String) -> String {
            let u = line.utf8
            guard let last = u.last, last >= 0x30, last <= 0x39 else { return line }
            var start = u.endIndex
            while start > u.startIndex, case let c = u[u.index(before: start)], (c >= 0x30 && c <= 0x39) || [0x2B, 0x2D, 0x2E, 0x45, 0x65].contains(c) { start = u.index(before: start) }
            return line[..<start] + DiffEngine.plain(String(line[start...]))
        }

        /// Runs of whitespace become one space and the ends are trimmed. Not a regular expression: this runs for every line.
        private static func collapsed(_ s: String) -> String {
            var out = String.UnicodeScalarView()
            var gap = false
            for u in s.unicodeScalars {
                if u.properties.isWhitespace { gap = !out.isEmpty; continue }
                if gap { out.append(" "); gap = false }
                out.append(u)
            }
            return String(out)
        }
    }

    /// Line diff with each lone insertion or deletion moved to where a person would put it: the same lines can often be
    /// marked in several places, and "a whole new function" reads better than "a brace, a gap and most of a function".
    static func lineEdits(_ a: [String], _ b: [String], rules: LineRules = LineRules()) -> [Edit<String>] {
        var edits = diff(a.map(rules.key), b.map(rules.key))
        var s = 0
        while s < edits.count {
            let op = edits[s].op
            guard op != .equal else { s += 1; continue }
            var e = s
            var mixed = false
            while e < edits.count, edits[e].op != .equal { mixed = mixed || edits[e].op != op; e += 1 }
            let next = mixed ? e : slide(&edits, s, e)
            s = max(next, e)
        }
        return edits
    }

    /// Moves the run `s..<e` (all inserts or all deletes) within the equal lines around it. Returns its new end.
    private static func slide(_ edits: inout [Edit<String>], _ s: Int, _ e: Int) -> Int {
        let limit = 200
        var up = 0, down = 0
        while up < limit, s - 1 - up >= 0, edits[s - 1 - up].op == .equal, Exact(edits[s - 1 - up].token) == Exact(edits[e - 1 - up].token) { up += 1 }
        while down < limit, e + down < edits.count, edits[e + down].op == .equal, Exact(edits[e + down].token) == Exact(edits[s + down].token) { down += 1 }
        guard up + down > 0 else { return e }
        func isBlank(_ i: Int) -> Bool { edits[i].token.allSatisfy(\.isWhitespace) }
        func cost(_ d: Int) -> Int {
            let first = s + d
            let indent = isBlank(first) ? 1_000 : edits[first].token.prefix { $0 == " " || $0 == "\t" }.count
            return indent * 2 + (first == 0 || isBlank(first - 1) ? 0 : 1)
        }
        var best = down
        for d in stride(from: down, through: -up, by: -1) where cost(d) < cost(best) { best = d }
        guard best != 0 else { return e }
        let op = edits[s].op
        let from = s + Swift.min(best, 0), to = e + Swift.max(best, 0)
        guard var old = edits[from..<to].lazy.compactMap(\.oldIndex).first ?? (op == .insert ? nil : 0),
              var new = edits[from..<to].lazy.compactMap(\.newIndex).first ?? (op == .delete ? nil : 0) else { return e }
        for i in from..<to {
            let inRun = i >= s + best && i < e + best
            edits[i].op = inRun ? op : .equal
            edits[i].oldIndex = inRun && op == .insert ? nil : old
            edits[i].newIndex = inRun && op == .delete ? nil : new
            if edits[i].oldIndex != nil { old += 1 }
            if edits[i].newIndex != nil { new += 1 }
        }
        return e + best
    }

    /// Words and numbers, and every space and punctuation mark on its own: "])" in one text and "], x)" in the other share
    /// both brackets.
    public static func words(_ s: String) -> [String] {
        let c = Array(s)
        func isWord(_ i: Int) -> Bool { i < c.count && (c[i].isLetter || c[i].isNumber || c[i] == "_") }
        func isDigit(_ i: Int) -> Bool { i < c.count && c[i].isASCII && c[i].isNumber }
        var out: [String] = []
        var i = 0
        while i < c.count {
            var j = i + 1
            if isWord(i) {
                while isWord(j) { j += 1 }
                // 19.99 is one number; the parts of 1.2.3 and of 10.0.0.1 are not.
                if j < c.count, c[j] == ".", isDigit(j + 1), i == 0 || c[i - 1] != ".", (i..<j).allSatisfy(isDigit) {
                    var k = j + 1
                    while isDigit(k) { k += 1 }
                    if !isWord(k), !(k < c.count && c[k] == "." && isDigit(k + 1)) { j = k }
                }
            }
            out.append(String(c[i..<j]))
            i = j
        }
        return out
    }

    public static func characters(_ s: String) -> [String] { s.map { String($0) } }

    /// Unified diff text that `patch` and `git apply` accept, or "" when there is no difference.
    ///
    /// Applied to `a` it gives exactly `b`, line endings and a missing newline at the very end included. With a rule that
    /// ignores something, lines that only differ in that stay as they are in `a`; line endings are whitespace.
    public static func unified(_ a: String, _ b: String, nameA: String = "a", nameB: String = "b", context: Int = 3, ignoreWhitespace: Bool = false, ignoreCase: Bool = false) -> String {
        let la = rawLines(a), lb = rawLines(b)
        let rules = LineRules(ignoreWhitespace: ignoreWhitespace, ignoreCase: ignoreCase)
        func key(_ l: RawLine) -> String { ignoreWhitespace ? rules.key(l.text) : rules.key(l.text) + l.ending }
        var edits = lineEdits(la.map(key), lb.map(key))
        guard edits.contains(where: { $0.op != .equal }) else { return "" }
        // The last line of `a` has no newline but `b` goes on after it: it has to be rewritten with one, or whatever is
        // added next would be glued to it.
        if let last = la.last, !last.hasNewline, let i = edits.lastIndex(where: { $0.oldIndex == la.count - 1 }),
           edits[i].op == .equal, i < edits.count - 1 {
            let e = edits[i]
            edits.replaceSubrange(i...i, with: [Edit(op: .delete, token: e.token, oldIndex: e.oldIndex, newIndex: nil),
                                                Edit(op: .insert, token: e.token, oldIndex: nil, newIndex: e.newIndex)])
        }
        edits = removalsFirst(edits)
        let endingA = lineEnding(la), endingB = lineEnding(lb)
        let addedEnding: String? = ignoreWhitespace && endingA != nil && endingB != nil && endingA != endingB ? (endingA == "LF" ? "\n" : "\r\n") : nil

        var hunks: [Range<Int>] = []
        for (i, e) in edits.enumerated() where e.op != .equal {
            let lo = Swift.max(0, i - context), hi = Swift.min(edits.count, i + context + 1)
            if let last = hunks.last, lo <= last.upperBound { hunks[hunks.count - 1] = last.lowerBound..<hi } else { hunks.append(lo..<hi) }
        }
        // A name with a space in it ends at a tab, as git writes it; without one `patch` would stop at the space.
        func header(_ name: String) -> String { name.contains(" ") ? name + "\t" : name }
        var out = "--- \(header(nameA))\n+++ \(header(nameB))\n"
        var oldBefore = 0, newBefore = 0, at = 0
        func count(_ r: Range<Int>) -> (Int, Int) {
            var o = 0, n = 0
            for e in edits[r] { if e.op != .insert { o += 1 }; if e.op != .delete { n += 1 } }
            return (o, n)
        }
        for h in hunks {
            let skipped = count(at..<h.lowerBound)
            oldBefore += skipped.0; newBefore += skipped.1
            let (o, n) = count(h)
            // An empty side is numbered by the line before it, as `diff` does.
            out += "@@ -\(o == 0 ? oldBefore : oldBefore + 1),\(o) +\(n == 0 ? newBefore : newBefore + 1),\(n) @@\n"
            for e in edits[h] {
                var line: RawLine
                if e.op == .insert, let k = e.newIndex {
                    line = lb[k]
                    if line.hasNewline, let addedEnding { line.ending = addedEnding }
                } else if let k = e.oldIndex { line = la[k] } else { continue }
                out += (e.op == .equal ? " " : (e.op == .insert ? "+" : "-")) + line.text
                if line.hasReturn { out += "\r" }
                out += "\n"
                if !line.hasNewline { out += "\\ No newline at end of file\n" }
            }
            oldBefore += o; newBefore += n; at = h.upperBound
        }
        return out
    }

    /// Within each change, what went and then what came, the order every patch has. "No newline at end of file" belongs to
    /// the last line of its side, so nothing of the same side may follow it.
    private static func removalsFirst(_ edits: [Edit<String>]) -> [Edit<String>] {
        var out: [Edit<String>] = [], added: [Edit<String>] = []
        out.reserveCapacity(edits.count)
        for e in edits {
            switch e.op {
            case .delete: out.append(e)
            case .insert: added.append(e)
            case .equal: out += added; added = []; out.append(e)
            }
        }
        return out + added
    }

    // MARK: JSON structural diff

    public struct JSONChange: Sendable, Equatable {
        public enum Kind: String, Sendable { case added, removed, changed, typeChanged, moved }
        /// Where it is in the second document; for something removed, where it was in the first.
        public var path: String
        public var kind: Kind
        public var before: String?
        public var after: String?
        /// Where it was in the first document, when items added or removed before it have moved it since.
        public var oldPath: String?
    }

    public static func jsonDiff(_ a: JSONValue, _ b: JSONValue, path: String = "$", ignoreOrder: Bool = false) -> [JSONChange] {
        var out: [JSONChange] = []
        jsonDiff(a, b, old: path, new: path, ignoreOrder: ignoreOrder, into: &out)
        return out
    }

    private static func jsonDiff(_ a: JSONValue, _ b: JSONValue, old: String, new: String, ignoreOrder: Bool, into out: inout [JSONChange]) {
        func text(_ v: JSONValue) -> String { JSONSerializer.string(v, options: .minified) }
        let moved = old == new ? nil : old
        switch (a, b) {
        case (.object(let oa), .object(let ob)):
            // Dictionaries, not scans: an object can have thousands of keys.
            let inB = Dictionary(ob.map { (Exact($0.key), $0.value) }, uniquingKeysWith: { first, _ in first })
            let inA = Set(oa.map { Exact($0.key) })
            for (k, va) in oa {
                if let vb = inB[Exact(k)] { jsonDiff(va, vb, old: "\(old).\(k)", new: "\(new).\(k)", ignoreOrder: ignoreOrder, into: &out) }
                else { out.append(JSONChange(path: "\(old).\(k)", kind: .removed, before: text(va), after: nil)) }
            }
            for (k, vb) in ob where !inA.contains(Exact(k)) { out.append(JSONChange(path: "\(new).\(k)", kind: .added, before: nil, after: text(vb))) }
            if !ignoreOrder, oa.map({ Exact($0.key) }).filter({ inB[$0] != nil }) != ob.map({ Exact($0.key) }).filter({ inA.contains($0) }) {
                out.append(JSONChange(path: new, kind: .moved, before: "keys reordered", after: nil, oldPath: moved))
            }
        case (.array(let aa), .array(let ab)):
            /// Items that are not the same on both sides: one that is still recognisable was edited.
            func compare(_ went: [Int], _ came: [Int]) {
                for (i, j) in pair(went.count, came.count, atLeast: JSONLikeness.edited, likeness: { JSONLikeness.of(aa[went[$0]], ab[came[$1]]) }) {
                    switch (i.map { went[$0] }, j.map { came[$0] }) {
                    case (let x?, let y?): jsonDiff(aa[x], ab[y], old: "\(old)[\(x)]", new: "\(new)[\(y)]", ignoreOrder: ignoreOrder, into: &out)
                    case (let x?, nil): out.append(JSONChange(path: "\(old)[\(x)]", kind: .removed, before: text(aa[x]), after: nil))
                    case (nil, let y?): out.append(JSONChange(path: "\(new)[\(y)]", kind: .added, before: nil, after: text(ab[y])))
                    default: break
                    }
                }
            }
            let keysA = aa.map { text($0.sortedKeys()) }, keysB = ab.map { text($0.sortedKeys()) }
            var went: [Int] = [], came: [Int] = []
            if ignoreOrder {
                var places: [Exact: [Int]] = [:]
                for (j, k) in keysB.enumerated().reversed() { places[Exact(k), default: []].append(j) }
                for (i, k) in keysA.enumerated() where places[Exact(k)]?.popLast() == nil { went.append(i) }
                came = places.values.flatMap { $0 }.sorted()
            } else {
                for e in diff(keysA, keysB) {
                    switch (e.oldIndex, e.newIndex) {
                    case (let i?, let j?):
                        compare(went, came)
                        went = []; came = []
                        if case .object = aa[i] { jsonDiff(aa[i], ab[j], old: "\(old)[\(i)]", new: "\(new)[\(j)]", ignoreOrder: false, into: &out) }   // its keys may have moved
                    case (let i?, nil): went.append(i)
                    case (nil, let j?): came.append(j)
                    default: break
                    }
                }
            }
            compare(went, came)
        default:
            if !isSame(a, b) {
                let kind: JSONChange.Kind = a.typeName != b.typeName && !(a.typeName == "integer" && b.typeName == "number") && !(a.typeName == "number" && b.typeName == "integer") ? .typeChanged : .changed
                out.append(JSONChange(path: new, kind: kind, before: text(a), after: text(b), oldPath: moved))
            }
        }
    }

    /// Whether an item of a list is another one, edited.
    private enum JSONLikeness {
        static let edited = 0.3

        static func of(_ a: JSONValue, _ b: JSONValue) -> Double {
            switch (a, b) {
            case (.object(let oa), .object(let ob)):
                let inB = Dictionary(ob.map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
                var keys = 0.0, values = 0.0
                for (k, v) in oa { if let w = inB[k] { keys += 1; if v == w { values += 1 } } }
                let size = Double(Swift.max(oa.count, ob.count, 1))
                return 0.35 * keys / size + 0.65 * values / size
            case (.array(let aa), .array(let ab)):
                return 0.35 + 0.65 * Double(zip(aa, ab).count { $0 == $1 }) / Double(Swift.max(aa.count, ab.count, 1))
            case (.object, _), (.array, _), (_, .object), (_, .array): return 0
            default: return isSame(a, b) ? 1 : 0.35      // one value took the place of another
            }
        }
    }

    // MARK: JSON as comparable text

    /// Both sides formatted the same way, with the second in the first one's key order, so that a line diff of the two
    /// shows only real differences. nil when either side is not JSON.
    /// `lenient` also takes JSON5 (comments are dropped); otherwise both must be strict JSON objects or arrays, since a
    /// lone number or word is far more likely to be plain text.
    static func comparableJSON(_ a: String, _ b: String, lenient: Bool, ignoreOrder: Bool) -> (a: String, b: String, changes: [JSONChange])? {
        func parse(_ s: String) -> JSONValue? {
            if !lenient {
                guard let first = s.utf8.first(where: { ![0x20, 0x09, 0x0A, 0x0D].contains($0) }), first == 0x7B || first == 0x5B else { return nil }
            }
            return try? JSONParser.parse(s, options: lenient ? .json5 : .strict)
        }
        guard let va = parse(a), let vb = parse(b) else { return nil }
        let aligned = align(vb, to: va, ignoreOrder: ignoreOrder)
        // The list is made from the text as it was given, so its paths are the ones to look up there. Key order is not a
        // change here, so "keys reordered" never appears in it.
        let changes = jsonDiff(va, vb, ignoreOrder: ignoreOrder).filter { $0.kind != .moved }
        return (JSONSerializer.string(va) + "\n", JSONSerializer.string(aligned) + "\n", changes)
    }

    /// `b` with its object keys in `a`'s order. Keys only `b` has keep their place after the shared key they follow.
    static func align(_ b: JSONValue, to a: JSONValue, ignoreOrder: Bool = false) -> JSONValue {
        switch (a, b) {
        case (.object(let oa), .object(let ob)):
            let shared = Set(oa.map { Exact($0.key) }).intersection(ob.map { Exact($0.key) })
            var inB: [Exact: [JSONValue]] = [:]
            var extras: [Exact?: [(key: String, value: JSONValue)]] = [:]
            var anchor: Exact?
            for (k, v) in ob {
                if shared.contains(Exact(k)) { inB[Exact(k), default: []].append(v); anchor = Exact(k) } else { extras[anchor, default: []].append((key: k, value: v)) }
            }
            var out = extras[nil] ?? []
            var done = Set<Exact>()
            for (k, va) in oa where shared.contains(Exact(k)) && done.insert(Exact(k)).inserted {
                // A repeated key keeps every one of its values, so nothing in the text goes missing.
                for v in inB[Exact(k)] ?? [] { out.append((key: k, value: align(v, to: va, ignoreOrder: ignoreOrder))) }
                out += extras[Exact(k)] ?? []
            }
            return .object(out)
        case (.array(let aa), .array(let ab)):
            let keysA = aa.map { JSONSerializer.string($0.sortedKeys(), options: .minified) }
            let keysB = ab.map { JSONSerializer.string($0.sortedKeys(), options: .minified) }
            var places: [Exact: [Int]] = [:]
            for (i, k) in keysA.enumerated().reversed() { places[Exact(k), default: []].append(i) }
            guard ignoreOrder else {
                return .array(ab.enumerated().map { i, v in
                    if let same = places[Exact(keysB[i])]?.last { return align(v, to: aa[same]) }
                    return aa.isEmpty ? v : align(v, to: aa[Swift.min(i, aa.count - 1)])
                })
            }
            // Equal items take their place in `a`; what is left fills the gaps in order, then follows at the end.
            var placed = [JSONValue?](repeating: nil, count: aa.count)
            var rest: [JSONValue] = []
            for (i, v) in ab.enumerated() {
                if let at = places[Exact(keysB[i])]?.popLast() { placed[at] = align(v, to: aa[at], ignoreOrder: true) } else { rest.append(v) }
            }
            var out: [JSONValue] = []
            for (i, p) in placed.enumerated() {
                if let p { out.append(p) } else if !rest.isEmpty { out.append(align(rest.removeFirst(), to: aa[i], ignoreOrder: true)) }
            }
            return .array(out + rest)
        default:
            return b
        }
    }

    /// `==` compares numbers as doubles, which cannot tell large ids apart (9007199254740993 and 9007199254740992).
    private static func isSame(_ a: JSONValue, _ b: JSONValue) -> Bool {
        if case .number(let x) = a, case .number(let y) = b { return x == y || plain(x) == plain(y) }
        if case .string(let x) = a, case .string(let y) = b { return Exact(x) == Exact(y) }
        return a == b
    }

    /// A number the way most people write it: 1.0 and 1e0 are 1. Digits alone stay as they are, however many.
    fileprivate static func plain(_ number: String) -> String {
        if number.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || $0 == 0x2D }) { return number }
        guard let d = Double(number), d.isFinite else { return number }
        return d == d.rounded() && abs(d) < 1e15 ? String(Int64(d)) : String(d)
    }
}
