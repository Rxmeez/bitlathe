import Foundation

/// Names the differences between two texts that nobody can see: letters that are written in two ways, spaces that are not the space
/// bar's, characters of no width, letters of another alphabet that look the same.
enum UnseenDifferences {
    /// "é is U+00E9 in Original and e with U+0301 in Changed. A no-break space (U+00A0) in Original is a space in Changed".
    /// `pairs`: lines that were edited, before and after.
    static func note(_ pairs: [(String, String)], names: (String, String) = ("Original", "Changed")) -> String? {
        var found: [String] = [], places: [String: Int] = [:]
        func see(_ s: String) { if places[s] == nil { found.append(s) }; places[s, default: 0] += 1 }
        var budget = 400_000
        for (x, y) in pairs {
            let size = x.utf8.count + y.utf8.count
            guard size < 40_000 else { continue }
            // Letters, digits and signs of ASCII can all be seen. Only the space between them cannot.
            let isPlain = x.utf8.allSatisfy { $0 < 0x80 } && y.utf8.allSatisfy { $0 < 0x80 }, same = look(x) == look(y)
            guard same || !isPlain else { continue }
            budget -= size
            guard budget > 0 else { break }
            inLine(x, y, names, onlyOdd: !same, see)
        }
        guard !found.isEmpty else { return nil }
        let said = found.prefix(3).map { places[$0] == 1 ? $0 : "\($0) (\(places[$0] ?? 0) times)" }
        return (said + (found.count > 3 ? ["\(found.count - 3) more differences cannot be seen"] : [])).joined(separator: ". ")
    }

    /// The lines that went, each with the one that came in its place.
    static func pairs(_ edits: [DiffEngine.Edit<String>], _ a: [String], _ b: [String]) -> [(String, String)] {
        var out: [(String, String)] = [], went: [String] = [], came: [String] = []
        for e in edits {
            switch (e.oldIndex, e.newIndex) {
            case (let i?, nil): went.append(a[i])
            case (nil, let j?): came.append(b[j])
            default: out += zip(went, came); went = []; came = []
            }
        }
        return out + zip(went, came)
    }

    /// `onlyOdd`: the line changed in ways that can be seen too, so an ordinary space more or less is not worth a word.
    private static func inLine(_ x: String, _ y: String, _ names: (String, String), onlyOdd: Bool, _ see: (String) -> Void) {
        var out = String.UnicodeScalarView(), into = String.UnicodeScalarView()
        func settle() {
            defer { out = .init(); into = .init() }
            let went = String(out), came = String(into)
            guard !(went.isEmpty && came.isEmpty), look(went) == look(came), !onlyOdd || (went + came).unicodeScalars.contains(where: { !$0.isASCII || $0.value < 0x20 }) else { return }
            if went.isEmpty { see("\(name(came)) is only in \(names.1)") } else if came.isEmpty { see("\(name(went)) is only in \(names.0)") } else {
                see("\(name(went)) in \(names.0) is \(name(came)) in \(names.1)")
            }
        }
        // Whole characters, so that a letter and its accent stay together.
        for e in DiffEngine.diff(DiffEngine.characters(x), DiffEngine.characters(y)) {
            switch e.op {
            case .equal: settle()
            case .delete:
                // One character at a time reads best: é and then ü, not éü.
                if !out.isEmpty, !into.isEmpty { settle() }
                out.append(contentsOf: e.token.unicodeScalars)
            case .insert: into.append(contentsOf: e.token.unicodeScalars)
            }
        }
        settle()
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

    private static func name(_ s: String) -> String {
        let all = Array(s.unicodeScalars)
        if all.allSatisfy({ $0 == " " }) { return all.count == 1 ? "a space" : "\(all.count) spaces" }
        if all.allSatisfy({ $0 == "\t" }) { return all.count == 1 ? "a tab" : "\(all.count) tabs" }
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
