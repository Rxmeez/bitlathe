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

    public static func diff<T: Equatable & Sendable & Hashable>(_ a: [T], _ b: [T]) -> [Edit<T>] {
        // Intern tokens as dense integers so the inner loop compares Ints, not Strings.
        var ids: [T: Int] = [:]
        ids.reserveCapacity(a.count + b.count)
        func intern(_ t: T) -> Int {
            if let i = ids[t] { return i }
            let i = ids.count
            ids[t] = i
            return i
        }
        let ia = a.map(intern), ib = b.map(intern)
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
        /// Formatted JSON: adding a last item puts a comma on the line before it, which is not a change anyone made.
        var ignoreTrailingComma = false

        func key(_ line: String) -> String {
            var t = line
            if ignoreWhitespace { t = Self.collapsed(t) }
            if ignoreCase { t = t.lowercased() }
            if ignoreTrailingComma, t.utf8.last == 0x2C { t.removeLast() }
            return t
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
        while up < limit, s - 1 - up >= 0, edits[s - 1 - up].op == .equal, edits[s - 1 - up].token == edits[e - 1 - up].token { up += 1 }
        while down < limit, e + down < edits.count, edits[e + down].op == .equal, edits[e + down].token == edits[s + down].token { down += 1 }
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

    public static func words(_ s: String) -> [String] {
        var out: [String] = []
        var current = ""
        var currentIsWord: Bool?
        for c in s {
            let isWord = c.isLetter || c.isNumber || c == "_"
            if c.isWhitespace || c.isNewline {
                if !current.isEmpty { out.append(current); current = "" }
                out.append(String(c))
                currentIsWord = nil
                continue
            }
            if let w = currentIsWord, w != isWord, !current.isEmpty { out.append(current); current = "" }
            current.append(c)
            currentIsWord = isWord
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    public static func characters(_ s: String) -> [String] { s.map { String($0) } }

    /// Unified diff text that `patch` and `git apply` accept, or "" when no line differs.
    ///
    /// Line endings and a missing newline at the very end do not count as differences on their own, but the patch still
    /// states them where they matter, so applying it to `a` works for Windows files and files without a final newline.
    public static func unified(_ a: String, _ b: String, nameA: String = "a", nameB: String = "b", context: Int = 3, ignoreWhitespace: Bool = false, ignoreCase: Bool = false) -> String {
        let la = rawLines(a), lb = rawLines(b)
        var edits = lineEdits(la.map(\.text), lb.map(\.text), rules: LineRules(ignoreWhitespace: ignoreWhitespace, ignoreCase: ignoreCase))
        guard edits.contains(where: { $0.op != .equal }) else { return "" }
        // The last line of `a` has no newline but `b` goes on after it: it has to be rewritten with one, or whatever is
        // added next would be glued to it.
        if let last = la.last, !last.hasNewline, let i = edits.lastIndex(where: { $0.oldIndex == la.count - 1 }),
           edits[i].op == .equal, i < edits.count - 1 {
            let e = edits[i]
            edits.replaceSubrange(i...i, with: [Edit(op: .delete, token: e.token, oldIndex: e.oldIndex, newIndex: nil),
                                                Edit(op: .insert, token: e.token, oldIndex: nil, newIndex: e.newIndex)])
        }
        let endingA = lineEnding(la), endingB = lineEnding(lb)
        let addedEnding: String? = endingA != nil && endingB != nil && endingA != endingB ? (endingA == "LF" ? "\n" : "\r\n") : nil

        var hunks: [Range<Int>] = []
        for (i, e) in edits.enumerated() where e.op != .equal {
            let lo = Swift.max(0, i - context), hi = Swift.min(edits.count, i + context + 1)
            if let last = hunks.last, lo <= last.upperBound { hunks[hunks.count - 1] = last.lowerBound..<hi } else { hunks.append(lo..<hi) }
        }
        var out = "--- \(nameA)\n+++ \(nameB)\n"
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

    // MARK: JSON structural diff

    public struct JSONChange: Sendable, Equatable {
        public enum Kind: String, Sendable { case added, removed, changed, typeChanged, moved }
        public var path: String
        public var kind: Kind
        public var before: String?
        public var after: String?
    }

    public static func jsonDiff(_ a: JSONValue, _ b: JSONValue, path: String = "$", ignoreOrder: Bool = false) -> [JSONChange] {
        var out: [JSONChange] = []
        switch (a, b) {
        case (.object(let oa), .object(let ob)):
            // Dictionaries, not scans: an object can have thousands of keys.
            let inB = Dictionary(ob.map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
            let inA = Set(oa.map(\.key))
            for (k, va) in oa {
                let p = "\(path).\(k)"
                if let vb = inB[k] { out += jsonDiff(va, vb, path: p, ignoreOrder: ignoreOrder) }
                else { out.append(JSONChange(path: p, kind: .removed, before: JSONSerializer.string(va, options: .minified), after: nil)) }
            }
            for (k, vb) in ob where !inA.contains(k) {
                out.append(JSONChange(path: "\(path).\(k)", kind: .added, before: nil, after: JSONSerializer.string(vb, options: .minified)))
            }
            if !ignoreOrder, oa.map(\.key).filter({ inB[$0] != nil }) != ob.map(\.key).filter({ inA.contains($0) }) {
                out.append(JSONChange(path: path, kind: .moved, before: "keys reordered", after: nil))
            }
        case (.array(let aa), .array(let ab)):
            if ignoreOrder {
                var remaining = ab
                for (i, va) in aa.enumerated() {
                    if let idx = remaining.firstIndex(of: va) { remaining.remove(at: idx) }
                    else { out.append(JSONChange(path: "\(path)[\(i)]", kind: .removed, before: JSONSerializer.string(va, options: .minified), after: nil)) }
                }
                for vb in remaining { out.append(JSONChange(path: "\(path)[]", kind: .added, before: nil, after: JSONSerializer.string(vb, options: .minified))) }
            } else {
                let edits = diff(aa.map { JSONSerializer.string($0, options: .minified) }, ab.map { JSONSerializer.string($0, options: .minified) })
                var pendingDeletes: [(Int, JSONValue)] = []
                func flushDeletes() {
                    for d in pendingDeletes { out.append(JSONChange(path: "\(path)[\(d.0)]", kind: .removed, before: JSONSerializer.string(d.1, options: .minified), after: nil)) }
                    pendingDeletes.removeAll()
                }
                for e in edits {
                    switch e.op {
                    case .equal: flushDeletes()   // deletions not paired with an insert are real removals
                    case .delete: pendingDeletes.append((e.oldIndex!, aa[e.oldIndex!]))   // swiftlint:disable:this force_unwrapping
                    case .insert:
                        let vb = ab[e.newIndex!]   // swiftlint:disable:this force_unwrapping
                        if let (oi, va) = pendingDeletes.first, case .object = va, case .object = vb {
                            pendingDeletes.removeFirst()
                            out += jsonDiff(va, vb, path: "\(path)[\(oi)]", ignoreOrder: ignoreOrder)
                        } else {
                            out.append(JSONChange(path: "\(path)[\(e.newIndex!)]", kind: .added, before: nil, after: JSONSerializer.string(vb, options: .minified)))   // swiftlint:disable:this force_unwrapping
                        }
                    }
                }
                flushDeletes()
            }
        default:
            if !isSame(a, b) {
                let kind: JSONChange.Kind = a.typeName != b.typeName && !(a.typeName == "integer" && b.typeName == "number") && !(a.typeName == "number" && b.typeName == "integer") ? .typeChanged : .changed
                out.append(JSONChange(path: path, kind: kind, before: JSONSerializer.string(a, options: .minified), after: JSONSerializer.string(b, options: .minified)))
            }
        }
        return out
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
        // Key order is not a change here, so "keys reordered" never appears in the list either.
        let changes = jsonDiff(va, aligned, ignoreOrder: ignoreOrder).filter { $0.kind != .moved }
        return (JSONSerializer.string(va) + "\n", JSONSerializer.string(aligned) + "\n", changes)
    }

    /// `b` with its object keys in `a`'s order. Keys only `b` has keep their place after the shared key they follow.
    static func align(_ b: JSONValue, to a: JSONValue, ignoreOrder: Bool = false) -> JSONValue {
        switch (a, b) {
        case (.object(let oa), .object(let ob)):
            let shared = Set(oa.map(\.key)).intersection(ob.map(\.key))
            var inB: [String: [JSONValue]] = [:]
            var extras: [String?: [(key: String, value: JSONValue)]] = [:]
            var anchor: String?
            for (k, v) in ob {
                if shared.contains(k) { inB[k, default: []].append(v); anchor = k } else { extras[anchor, default: []].append((key: k, value: v)) }
            }
            var out = extras[nil] ?? []
            var done = Set<String>()
            for (k, va) in oa where shared.contains(k) && done.insert(k).inserted {
                // A repeated key keeps every one of its values, so nothing in the text goes missing.
                for v in inB[k] ?? [] { out.append((key: k, value: align(v, to: va, ignoreOrder: ignoreOrder))) }
                out += extras[k] ?? []
            }
            return .object(out)
        case (.array(let aa), .array(let ab)):
            let keysA = aa.map { JSONSerializer.string($0.sortedKeys(), options: .minified) }
            let keysB = ab.map { JSONSerializer.string($0.sortedKeys(), options: .minified) }
            var places: [String: [Int]] = [:]
            for (i, k) in keysA.enumerated().reversed() { places[k, default: []].append(i) }
            guard ignoreOrder else {
                return .array(ab.enumerated().map { i, v in
                    if let same = places[keysB[i]]?.last { return align(v, to: aa[same]) }
                    return aa.isEmpty ? v : align(v, to: aa[Swift.min(i, aa.count - 1)])
                })
            }
            // Equal items take their place in `a`; what is left fills the gaps in order, then follows at the end.
            var placed = [JSONValue?](repeating: nil, count: aa.count)
            var rest: [JSONValue] = []
            for (i, v) in ab.enumerated() {
                if let at = places[keysB[i]]?.popLast() { placed[at] = align(v, to: aa[at], ignoreOrder: true) } else { rest.append(v) }
            }
            var out: [JSONValue] = []
            for (i, p) in placed.enumerated() {
                if let p { out.append(p) } else if !rest.isEmpty { out.append(align(rest.removeFirst(), to: aa[i], ignoreOrder: true)) }
            }
            return .array(out + rest)
        default:
            return isSame(a, b) ? a : b   // 1.0 and 1 are the same number: show it one way
        }
    }

    /// `==` compares numbers as doubles, which cannot tell large ids apart (9007199254740993 and 9007199254740992).
    private static func isSame(_ a: JSONValue, _ b: JSONValue) -> Bool {
        if case .number(let x) = a, case .number(let y) = b, x != y {
            func isInteger(_ s: String) -> Bool { s.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || $0 == 0x2D } }
            if isInteger(x), isInteger(y) { return false }
        }
        return a == b
    }
}
