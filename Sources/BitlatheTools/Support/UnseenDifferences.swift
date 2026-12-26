import Foundation

/// Names the differences between two texts that nobody can see: letters that are written in two ways, spaces that are not the space
/// bar's, characters of no width, letters of another alphabet that look the same.
enum UnseenDifferences {
    /// A line that was edited, before and after, and where it stands. No places when there is only one line.
    struct Pair {
        var a: String, b: String, lines: (Int, Int)?
        init(_ a: String, _ b: String, lines: (Int, Int)? = nil) { (self.a, self.b, self.lines) = (a, b, lines) }
    }

    /// "Changed has 2 more spaces at the start of line 2 and a space at the end of line 3. “é” (U+00E9) in Original is …"
    static func note(_ pairs: [Pair], names: (String, String) = ("Original", "Changed")) -> String? {
        var found: [Finding] = [], places: [Finding: [Int]] = [:]
        var budget = 400_000
        for p in pairs {
            let size = p.a.utf8.count + p.b.utf8.count
            guard size < 40_000 else { continue }
            // Letters, digits and signs of ASCII can all be seen. Only the space between them cannot.
            let isPlain = p.a.utf8.allSatisfy { $0 < 0x80 } && p.b.utf8.allSatisfy { $0 < 0x80 }, same = look(p.a) == look(p.b)
            guard same || !isPlain else { continue }
            budget -= size
            guard budget > 0 else { break }
            inLine(p.a, p.b, onlyOdd: !same) { f in
                if places[f] == nil { found.append(f) }
                places[f, default: []].append(p.lines.map { f.isInFirst ? $0.0 : $0.1 } ?? 0)
            }
        }
        guard !found.isEmpty else { return nil }
        var said: [(owner: Bool?, text: String)] = []
        for f in found.prefix(3) {
            let lines = places[f] ?? [], owner = f.isInFirst ? names.0 : names.1
            if let other = f.other {
                said.append((nil, "\(f.what) in \(names.0) is \(other) in \(names.1)".capitalizedFirst() + (lines.count > 1 ? " (\(lines.count) times)" : "")))
            } else if said.last?.owner == f.isInFirst {
                said[said.count - 1].text += " and \(f.what)\(place(f, lines))"
            } else { said.append((f.isInFirst, "\(owner) has \(f.what)\(place(f, lines))".capitalizedFirst())) }
        }
        return (said.map(\.text) + (found.count > 3 ? ["\(found.count - 3) more differences cannot be seen"] : [])).joined(separator: ". ")
    }

    private struct Finding: Hashable {
        enum Place { case start, inside, end }
        var what: String
        /// What stands there on the other side; nil when nothing does.
        var other: String?
        var isInFirst = true
        var place = Place.inside
    }

    /// " at the start of line 2", " in lines 4 and 9", " at the end of 14 lines"
    private static func place(_ f: Finding, _ lines: [Int]) -> String {
        let all = Set(lines).sorted()
        let which = all.count == 1 ? "line \(all[0])" : all.count == 2 ? "lines \(all[0]) and \(all[1])" : "\(all.count) lines"
        if all == [0] { return switch f.place { case .start: " at the start"; case .end: " at the end"; case .inside: "" } }
        return switch f.place { case .start: " at the start of \(which)"; case .end: " at the end of \(which)"; case .inside: " in \(which)" }
    }

    /// The lines that went, each with the one that came in its place.
    static func pairs(_ edits: [DiffEngine.Edit<String>], _ a: [String], _ b: [String]) -> [Pair] {
        var out: [Pair] = [], went: [Int] = [], came: [Int] = []
        func settle() { out += zip(went, came).map { Pair(a[$0], b[$1], lines: max(a.count, b.count) == 1 ? nil : ($0 + 1, $1 + 1)) }; went = []; came = [] }
        for e in edits {
            switch (e.oldIndex, e.newIndex) {
            case (let i?, nil): went.append(i)
            case (nil, let j?): came.append(j)
            default: settle()
            }
        }
        settle()
        return out
    }

    /// `onlyOdd`: the line changed in ways that can be seen too, so an ordinary space more or less is not worth a word.
    private static func inLine(_ x: String, _ y: String, onlyOdd: Bool, _ see: (Finding) -> Void) {
        var out = String.UnicodeScalarView(), into = String.UnicodeScalarView(), before: String?
        func settle(next: String?) {
            defer { out = .init(); into = .init() }
            let went = String(out), came = String(into)
            guard !(went.isEmpty && came.isEmpty), look(went) == look(came), !onlyOdd || (went + came).unicodeScalars.contains(where: { !$0.isASCII || $0.value < 0x20 }) else { return }
            guard went.isEmpty || came.isEmpty else { see(Finding(what: name(went), other: name(came))); return }
            let s = went + came
            func isSpace(_ t: String?) -> Bool { t?.unicodeScalars.allSatisfy(\.properties.isWhitespace) ?? false }
            // At the start also when it comes after the indent that was there.
            let isStart = before.map { b in b.unicodeScalars.allSatisfy(\.properties.isWhitespace) } ?? true
            see(Finding(what: name(s, isMore: isSpace(before.map { String($0.suffix(1)) }) || isSpace(next)), isInFirst: came.isEmpty, place: isStart ? .start : next == nil ? .end : .inside))
        }
        // Whole characters, so that a letter and its accent stay together.
        for e in DiffEngine.diff(DiffEngine.characters(x), DiffEngine.characters(y)) {
            switch e.op {
            case .equal: settle(next: e.token); before = (before ?? "") + e.token
            case .delete:
                // One character at a time reads best: é and then ü, not éü.
                if !out.isEmpty, !into.isEmpty { settle(next: e.token) }
                out.append(contentsOf: e.token.unicodeScalars)
            case .insert: into.append(contentsOf: e.token.unicodeScalars)
            }
        }
        settle(next: nil)
    }

    /// What a text looks like on screen.
    private static func look(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for u in s.precomposedStringWithCanonicalMapping.unicodeScalars {
            if isWidthless(u) || u == "\r" { continue }
            if u.properties.isWhitespace { if out.last != " " { out.append(" ") }; continue }
            out.append(lookalikes[u] ?? u)
        }
        return String(out).trimmingCharacters(in: [" "]).precomposedStringWithCanonicalMapping
    }

    private static func isWidthless(_ u: Unicode.Scalar) -> Bool {
        switch u.value {
        case 0xAD, 0x34F, 0x61C, 0x180E, 0x200B...0x200F, 0x202A...0x202E, 0x2060...0x206F, 0xFE00...0xFE0F, 0xFEFF, 0xE0000...0xE01EF, 0x00...0x08, 0x0E...0x1F, 0x7F: true
        default: false
        }
    }

    /// `isMore`: there is space beside it already.
    private static func name(_ s: String, isMore: Bool = false) -> String {
        let all = Array(s.unicodeScalars)
        for (sign, word) in [(" " as Unicode.Scalar, "space"), ("\t", "tab")] where all.allSatisfy({ $0 == sign }) {
            return all.count == 1 ? (isMore ? "one more \(word)" : "a \(word)") : "\(all.count)\(isMore ? " more" : "") \(word)s"
        }
        func code(_ u: Unicode.Scalar) -> String { String(format: "U+%04X", u.value) }
        guard all.count <= 4 else { return "“\(s.prefix(12))” written with \(all.prefix(6).map(code).joined(separator: " "))…" }
        let shown = all.filter { !isWidthless($0) && !$0.properties.isWhitespace }
        let hidden = all.filter { isWidthless($0) || $0.properties.isWhitespace }
        func called(_ u: Unicode.Scalar) -> String {
            let word = known[u.value] ?? u.properties.name?.lowercased() ?? "control character"
            return (["a", "e", "i", "o", "u"].contains(word.first) ? "an " : "a ") + "\(word) (\(code(u)))"
        }
        let letters = shown.isEmpty ? nil : "“\(String(String.UnicodeScalarView(shown)))” (\(shown.map(code).joined(separator: " + ")))"
        return ([letters].compactMap { $0 } + hidden.map(called)).joined(separator: " with ")
    }

    private static let known: [UInt32: String] = [
        0xA0: "no-break space", 0x202F: "narrow no-break space", 0x200B: "zero-width space", 0x200C: "zero-width non-joiner", 0x200D: "zero-width joiner", 0x2060: "word joiner",
        0xFEFF: "byte order mark", 0xAD: "soft hyphen", 0x20: "space", 0x09: "tab", 0x0D: "carriage return", 0x3000: "full-width space", 0x200E: "left-to-right mark", 0x200F: "right-to-left mark",
        0x0C: "form feed", 0x0B: "vertical tab", 0x85: "next-line character",
    ]

    /// Cyrillic and Greek letters, and dashes, that are drawn like ones on the keyboard.
    private static let lookalikes: [Unicode.Scalar: Unicode.Scalar] = Dictionary(uniqueKeysWithValues:
        zip("аеорсухіјѕһԁԛԝАВЕКМНОРСТХІЈЅԌοΑΒΕΖΗΙΚΜΝΟΡΤΥΧ‐‑−".unicodeScalars, "aeopcyxijshdqwABEKMHOPCTXIJSGoABEZHIKMNOPTYX---".unicodeScalars))
}
