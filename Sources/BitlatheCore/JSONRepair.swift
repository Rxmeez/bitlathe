import Foundation

/// Mends JSON that is nearly right: the mistakes people and programs actually make (a missing comma, a wrong or missing
/// bracket, single quotes, Python's `True`/`None`, a log line cut off half-way). Rules only, so the same input always
/// gives the same output.
///
/// Two promises. Every key and value of the source is in the result, in the same order; text that cannot be read that way
/// is not repaired at all. (A key that breaks off in the middle has no value and is no key yet: it is left out, by name.)
/// And every change is reported, with its place.
///
/// How: the text is cut into tokens, and the cheapest set of changes to the punctuation that makes the whole of it JSON
/// is looked for. Reading on to the end is what tells a mistyped bracket (`[1,2,3}, "d": 4}`) from a missing one.
public enum JSONRepair {

    /// One change, and where it shows.
    public struct Mark: Sendable, Equatable {
        /// UTF-16 offsets in the source: what was changed or taken out, or the character something was added after.
        public let source: Range<Int>
        /// Which token of the result it is, counting brackets, commas and colons too. Nil for what was taken out.
        public let token: Int?
        /// "Added a missing comma"
        public let note: String
    }

    public struct Result: Sendable, Equatable {
        /// Strict JSON (compact). Format it with the JSON formatter.
        public let json: String
        /// What was changed, for people: "removed a trailing comma on line 3", "added 2 missing commas on lines 4 and 7".
        public let fixes: [String]
        public let marks: [Mark]
        /// How many tokens `json` has: a text formatted from it has as many, in the same order.
        public let tokenCount: Int
        public var summary: String {
            guard !fixes.isEmpty else { return "Nothing to repair" }
            return JSONRepair.capitalised(fixes.joined(separator: ", "))
        }
    }

    /// Returns nil when the text is not JSON-shaped (does not start with `{`, `[` or a `"key":`), needed no repair, or
    /// could not be brought to valid JSON with everything that is in it.
    public static func repair(_ text: String) -> Result? {
        // A piece copied out of the middle of an object (`"name": "x", "age": 3`): give it its braces back.
        let isPiece = text.range(of: #"^\s*"(?:[^"\\\n]|\\.)*"\s*:"#, options: .regularExpression) != nil
        let source = Array(text.unicodeScalars)
        // Nothing is wrong with it but that it stops too early. Then nothing before the end is touched.
        if let (parts, notes) = CutOff.closed(source) { return result(parts, notes, source) }
        var best: Reading?
        if let tokens = Lexer.tokens(of: source, linesEndStrings: false) {
            best = Reading(tokens: tokens.tokens, comments: tokens.comments, isPiece: isPiece)
            // A string that runs over the end of a line was perhaps not meant to: try it closed there as well.
            if best == nil || tokens.hasLongString, let other = Lexer.tokens(of: source, linesEndStrings: true),
               let reading = Reading(tokens: other.tokens, comments: other.comments, isPiece: isPiece), reading.cost < best?.cost ?? .infinity { best = reading }
        } else if let other = Lexer.tokens(of: source, linesEndStrings: true) {
            best = Reading(tokens: other.tokens, comments: other.comments, isPiece: isPiece)
        }
        guard let best else { return nil }
        let (parts, notes) = best.write()
        return result(parts, notes, source)
    }

    private static func result(_ parts: [String], _ notes: [Note], _ source: [Unicode.Scalar]) -> Result? {
        guard !notes.isEmpty else { return nil }
        let json = parts.joined()
        guard let data = json.data(using: .utf8), (try? JSONSerialization.jsonObject(with: data)) != nil else { return nil }
        let report = Report(source: source, notes: notes)
        return Result(json: json, fixes: report.fixes, marks: report.marks, tokenCount: parts.count)
    }

    static func capitalised(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    /// Where each token of valid JSON is, in UTF-16 offsets. Counts as `Mark.token` does.
    public static func tokenRanges(in json: String) -> [Range<Int>] {
        let u = Array(json.utf16)
        var found: [Range<Int>] = [], i = 0
        func isEnd(_ c: UInt16) -> Bool { c <= 32 || [44, 58, 91, 93, 123, 125, 34].contains(c) }
        while i < u.count {
            let start = i
            switch u[i] {
            case 0...32: i += 1; continue
            case 34:
                i += 1
                while i < u.count, u[i] != 34 { i += u[i] == 92 ? 2 : 1 }
                i = min(i + 1, u.count)
            case 44, 58, 91, 93, 123, 125: i += 1
            default: while i < u.count, !isEnd(u[i]) { i += 1 }
            }
            found.append(start..<i)
        }
        return found
    }

    // MARK: - What was changed

    fileprivate enum Fix: Hashable {
        case joined(Int), braces, comma, colon, semicolon, equals, trailingComma, strayComma, strayColon, strayBracket(String), added(String), addedAtEnd(String)
        case swapped(String, String), quotes, key, read(String, String), openString, innerQuote, lineBreak, backslash, null, comment, ellipsis, bare
        case halfKey(String), halfEscape
    }

    fileprivate struct Note {
        let fix: Fix
        /// Scalar offsets in the source.
        let place: Range<Int>
        var token: Int?
    }

    private struct Report {
        var fixes: [String] = []
        var marks: [Mark] = []

        init(source s: [Unicode.Scalar], notes: [Note]) {
            // In the order of the text, each kind once.
            let notes = notes.enumerated().sorted { ($0.element.place.lowerBound, $0.offset) < ($1.element.place.lowerBound, $1.offset) }.map(\.element)
            var order: [Fix] = [], groups: [Fix: [Int]] = [:]
            for note in notes {
                if groups[note.fix] == nil { order.append(note.fix) }
                groups[note.fix, default: []].append(note.place.lowerBound)
            }
            // What the whole text was turned into comes first.
            func isFirst(_ fix: Fix) -> Bool { if case .joined = fix { true } else { fix == .braces } }
            order = order.filter(isFirst) + order.filter { !isFirst($0) }
            let last = s.lastIndex { !$0.properties.isWhitespace } ?? 0
            let hasLines = s[..<last].contains("\n")
            fixes = order.map { fix in
                let found = groups[fix]!
                return Self.text(fix, count: found.count) + (Self.isWhole(fix) ? "" : Self.places(found, in: s, last: last, hasLines: hasLines, isAfter: Self.isInsertion(fix)))
            }
            // Offsets in the unit the editor counts in.
            var at = 0, utf16 = 0
            func offset(_ i: Int) -> Int {
                if i < at { at = 0; utf16 = 0 }
                while at < min(i, s.count) { utf16 += s[at].value > 0xFFFF ? 2 : 1; at += 1 }
                return utf16
            }
            marks = notes.prefix(500).filter { !Self.isWhole($0.fix) || $0.token != nil }.map { note in
                let start = offset(note.place.lowerBound)
                return Mark(source: start..<offset(note.place.upperBound), token: note.token, note: JSONRepair.capitalised(Self.text(note.fix, count: 1)))
            }
        }

        private static func isWhole(_ fix: Fix) -> Bool {
            switch fix {
            case .joined, .braces, .addedAtEnd: true
            default: false
            }
        }

        private static func isInsertion(_ fix: Fix) -> Bool {
            switch fix {
            case .comma, .colon, .null, .added: true
            default: false
            }
        }

        /// " on line 3", " on lines 3 and 7", " at character 12" where there is only one line, " in 9 places".
        private static func places(_ found: [Int], in s: [Unicode.Scalar], last: Int, hasLines: Bool, isAfter: Bool) -> String {
            var at: [Int] = []
            if hasLines {
                var line = 1, i = 0
                for p in found {
                    while i < min(p, s.count) { if s[i] == "\n" { line += 1 }; i += 1 }
                    if at.last != line { at.append(line) }
                }
            } else {
                at = found.map { min(isAfter ? $0 + 1 : $0, last) + 1 }
            }
            let one = hasLines ? " on line " : " at character "
            if at.count == 1 { return one + String(at[0]) }
            guard at.count <= 3 else { return " in \(found.count) places" }
            return one.dropLast() + "s " + at.dropLast().map(String.init).joined(separator: ", ") + " and \(at[at.count - 1])"
        }

        private static func text(_ fix: Fix, count c: Int) -> String {
            func n(_ one: String, _ many: String) -> String { c == 1 ? one : many.replacingOccurrences(of: "#", with: "\(c)") }
            switch fix {
            case .joined(let n): return "joined \(n) values into one array"
            case .braces: return "added the outer braces"
            case .comma: return n("added a missing comma", "added # missing commas")
            case .colon: return n("added a missing colon", "added # missing colons")
            case .semicolon: return n("changed ; to a comma", "changed # semicolons to commas")
            case .equals: return n("changed = to a colon", "changed # equals signs to colons")
            case .trailingComma: return n("removed a trailing comma", "removed # trailing commas")
            case .strayComma: return n("removed an extra comma", "removed # extra commas")
            case .strayColon: return n("removed an extra colon", "removed # extra colons")
            case .strayBracket(let b): return n("removed an extra \(b)", "removed # extra \(b)")
            case .added(let b): return n("added a missing \(b)", "added # missing \(b)")
            case .addedAtEnd(let b): return "added the missing \(b) at the end"
            case .swapped(let a, let b): return n("changed \(a) to \(b)", "changed # \(a) to \(b)")
            case .quotes: return n("changed 1 string to double quotes", "changed # strings to double quotes")
            case .key: return n("quoted 1 key", "quoted # keys")
            case .read(let a, let b): return "read \(a) as \(b)"
            case .openString: return n("closed a string left open", "closed # strings left open")
            case .innerQuote: return n("escaped a quote inside a string", "escaped # quotes inside strings")
            case .lineBreak: return n("escaped a line break inside a string", "escaped # line breaks inside strings")
            case .backslash: return n("escaped a backslash inside a string", "escaped # backslashes inside strings")
            case .null: return n("put null where a value was missing", "put null where # values were missing")
            case .comment: return n("removed 1 comment", "removed # comments")
            case .ellipsis: return n("left out “…”", "left out “…” # times")
            case .halfKey(let name): return name.isEmpty ? "left out a key that was only begun" : "left out the half-written key “\(name.count > 40 ? name.prefix(40) + "…" : name)”"
            case .halfEscape: return "left out half a character at the end"
            case .bare: return n("quoted 1 bare word", "quoted # bare words")
            }
        }
    }

    // MARK: - Cut off

    /// JSON that is right as far as it goes. It is read strictly, and where it stops says what is open.
    private struct CutOff {
        private let s: [Unicode.Scalar]
        private var i = 0
        private var parts: [String] = [], notes: [Note] = []
        /// Open brackets, and how far in the line stands that each was opened on.
        private var open: [(isObject: Bool, indent: Int)] = []
        private var indent = 0, isLineStart = true
        /// Where the string that breaks off has half a character at its end.
        private var halfEscape: Int?

        private init(_ s: [Unicode.Scalar]) { self.s = s }

        /// Nil for text that is whole, or has something else wrong with it.
        static func closed(_ s: [Unicode.Scalar]) -> (parts: [String], notes: [Note])? {
            var c = CutOff(s)
            guard c.read() else { return nil }
            return (c.parts, c.notes)
        }

        private enum Expect { case value, itemOrEnd, key, keyOrEnd, colon, commaOrEnd }

        private mutating func read() -> Bool {
            var expect = Expect.value
            while skipSpace() {
                let start = i, c = s[i]
                // A document that is laid out says by its indentation when a bracket is missing further up.
                if isLineStart, let last = open.last, "}]".unicodeScalars.contains(c) ? indent != last.indent : open.count > 1 && indent <= last.indent { return false }
                isLineStart = false
                switch (c, expect) {
                case ("{", .value), ("{", .itemOrEnd), ("[", .value), ("[", .itemOrEnd):
                    open.append((c == "{", indent)); add(start)
                    expect = c == "{" ? .keyOrEnd : .itemOrEnd
                case ("}", .keyOrEnd), ("}", .commaOrEnd), ("]", .itemOrEnd), ("]", .commaOrEnd):
                    guard open.last?.isObject == (c == "}") else { return false }
                    open.removeLast(); add(start)
                    // Whole, or followed by something that does not belong to it.
                    if open.isEmpty { return false }
                    expect = .commaOrEnd
                case (",", .commaOrEnd): add(start); expect = open.last?.isObject == true ? .key : .value
                case (":", .colon): add(start); expect = .value
                case ("\"", .key), ("\"", .keyOrEnd):
                    guard let isWhole = string() else { return false }
                    guard isWhole else { return finishKey(start) }
                    parts.append(text(start..<i)); expect = .colon
                case ("\"", .value), ("\"", .itemOrEnd):
                    guard !open.isEmpty, let isWhole = string() else { return false }
                    guard isWhole else { return finishString(start) }
                    parts.append(text(start..<i)); expect = .commaOrEnd
                case (_, .value), (_, .itemOrEnd):
                    guard !open.isEmpty else { return false }
                    while i < s.count, !s[i].properties.isWhitespace, !",:{}[]\"".unicodeScalars.contains(s[i]) { i += 1 }
                    guard let value = word(text(start..<i), isLast: i == s.count) else { return false }
                    if value != text(start..<i) { notes.append(Note(fix: .read(text(start..<i), value), place: start..<i, token: parts.count)) }
                    parts.append(value); expect = .commaOrEnd
                default: return false
                }
            }
            guard !open.isEmpty else { return false }
            switch expect {
            case .key: takeBackComma(isReported: true)
            case .value where parts.last == ",": takeBackComma(isReported: true)
            case .colon: parts.append(":"); null()
            case .value: null()
            default: break
            }
            return close()
        }

        private mutating func skipSpace() -> Bool {
            while i < s.count, [" ", "\t", "\n", "\r"].contains(s[i]) {
                if s[i] == "\n" { isLineStart = true; indent = 0 } else { indent += isLineStart || parts.isEmpty ? 1 : 0 }
                i += 1
            }
            return i < s.count
        }

        private func text(_ range: Range<Int>) -> String { String(String.UnicodeScalarView(s[range])) }
        private mutating func add(_ at: Int) { parts.append(String(s[at])); i = at + 1 }

        /// Past the string that starts here. False when the text stops inside it, nil when it is not one.
        private mutating func string() -> Bool? {
            i += 1
            halfEscape = nil
            var high: Int?          // the first half of a pair such as \ud83d\ude42, right before `i`
            while i < s.count {
                if s[i] == "\"" { i += 1; return true }
                if s[i].value < 32 { return nil }
                guard s[i] == "\\" else { i += 1; high = nil; continue }
                let start = i
                guard i + 1 < s.count else { i = s.count; halfEscape = high ?? start; return false }
                guard "\"\\/bfnrtu".unicodeScalars.contains(s[i + 1]) else { return nil }
                guard s[i + 1] == "u" else { i += 2; high = nil; continue }
                let digits = s[(i + 2)..<min(i + 6, s.count)]
                guard digits.allSatisfy(\.properties.isASCIIHexDigit) else { return nil }
                i += 2 + digits.count
                guard digits.count == 4 else { halfEscape = high ?? start; return false }
                high = high == nil && (0xD800...0xDBFF).contains(Int(text(digits.indices), radix: 16) ?? 0) ? start : nil
            }
            halfEscape = high
            return false
        }

        private func word(_ w: String, isLast: Bool) -> String? {
            if ["true", "false", "null"].contains(w) { return w }
            if w.range(of: #"^-?(0|[1-9]\d*)(\.\d+)?([eE][+-]?\d+)?$"#, options: .regularExpression) != nil { return w }
            guard isLast, !w.isEmpty else { return nil }
            if let whole = ["true", "false", "null"].first(where: { $0.hasPrefix(w) }) { return whole }
            if w == "-" { return "null" }
            // "1." and "1e+" are numbers up to there.
            guard let r = w.range(of: #"^-?(0|[1-9]\d*)(\.\d+)?(?=(\.|[eE][+-]?)$)"#, options: .regularExpression) else { return nil }
            return String(w[r])
        }

        private mutating func finishKey(_ start: Int) -> Bool {
            notes.append(Note(fix: .halfKey(text((start + 1)..<s.count)), place: start..<s.count))
            if parts.last == "," { takeBackComma(isReported: false) }
            return close()
        }

        private mutating func finishString(_ start: Int) -> Bool {
            // `\`, `\u00` and the first half of a pair are no characters.
            if let halfEscape { notes.append(Note(fix: .halfEscape, place: halfEscape..<s.count, token: parts.count)) }
            notes.append(Note(fix: .openString, place: start..<s.count, token: parts.count))
            parts.append(text(start..<(halfEscape ?? s.count)) + "\"")
            return close()
        }

        private mutating func takeBackComma(isReported: Bool) {
            parts.removeLast()
            guard isReported, let at = s.lastIndex(of: ",") else { return }
            notes.append(Note(fix: .trailingComma, place: at..<(at + 1)))
        }

        private var end: Range<Int> {
            let last = s.lastIndex { !$0.properties.isWhitespace } ?? 0
            return last..<(last + 1)
        }
        private mutating func null() { notes.append(Note(fix: .null, place: end, token: parts.count)); parts.append("null") }

        private mutating func close() -> Bool {
            let closers = open.reversed().map { $0.isObject ? "}" : "]" }
            parts += closers
            notes.append(Note(fix: .addedAtEnd(closers.joined()), place: end, token: parts.count - 1))
            return true
        }
    }

    // MARK: - Tokens

    fileprivate struct Token {
        enum Kind { case open, close, comma, colon, scalar, ellipsis }
        let kind: Kind
        /// Scalar offsets in the source.
        let range: Range<Int>
        /// As JSON: a bracket (always square or curly), or a value.
        let text: String
        /// As JSON where a key belongs, if that is different: `true` is a value, `"true"` a key.
        var keyText: String?
        /// What had to change to read it, whatever the text around it is.
        var fixes: [Note] = []
        /// What had to change to read it as a value, or as a key.
        var valueFix: Fix?, keyFix: Fix?
        /// How far the line it stands on is indented, and whether it is the first thing there.
        var indent = 0, isFirst = false
    }

    private struct Lexer {
        let s: [Unicode.Scalar]
        let linesEndStrings: Bool
        var i = 0
        var tokens: [Token] = []
        var comments: [Note] = []
        var hasLongString = false
        var indent = 0, isFirst = true

        /// Nil for what no change of punctuation makes JSON: a call (`datetime(2024, 1, 5)`), a stray quote.
        static func tokens(of s: [Unicode.Scalar], linesEndStrings: Bool) -> Lexer? {
            var lexer = Lexer(s: s, linesEndStrings: linesEndStrings)
            return lexer.run() ? lexer : nil
        }

        private mutating func add(_ kind: Token.Kind, from start: Int, _ text: String, _ change: (inout Token) -> Void = { _ in }) {
            var token = Token(kind: kind, range: start..<i, text: text)
            token.indent = indent; token.isFirst = isFirst
            isFirst = false
            change(&token)
            tokens.append(token)
        }

        private mutating func run() -> Bool {
            while true {
                skipSpace()
                guard i < s.count else { return true }
                let start = i, c = s[i]
                switch c {
                case "{", "[": i += 1; add(.open, from: start, String(c))
                case "}", "]": i += 1; add(.close, from: start, String(c))
                // A Python tuple is a list to JSON.
                case "(": i += 1; add(.open, from: start, "[") { $0.fixes = [Note(fix: .swapped("(", "["), place: start..<start + 1)] }
                case ")": i += 1; add(.close, from: start, "]") { $0.fixes = [Note(fix: .swapped(")", "]"), place: start..<start + 1)] }
                case ",": i += 1; add(.comma, from: start, ",")
                case ";": i += 1; add(.comma, from: start, ",") { $0.fixes = [Note(fix: .semicolon, place: start..<start + 1)] }
                case ":": i += 1; add(.colon, from: start, ":")
                case "=":
                    i += i + 1 < s.count && s[i + 1] == ">" ? 2 : 1
                    let end = i
                    add(.colon, from: start, ":") { $0.fixes = [Note(fix: .equals, place: start..<end)] }
                case "\"", "'", "`", "\u{201C}", "\u{201D}", "\u{2018}", "\u{2019}": string()
                default: guard word() else { return false }
                }
            }
        }

        private mutating func skipSpace() {
            while i < s.count {
                let c = s[i]
                if c == "\n" {
                    i += 1
                    indent = 0; isFirst = true
                    while i < s.count, s[i] == " " || s[i] == "\t" { indent += s[i] == "\t" ? 4 : 1; i += 1 }
                    continue
                }
                if c.properties.isWhitespace || c == "\u{FEFF}" { i += 1; continue }
                let start = i
                let next = i + 1 < s.count ? s[i + 1] : nil
                if c == "#" || (c == "/" && next == "/") {
                    while i < s.count, s[i] != "\n" { i += 1 }
                } else if c == "/", next == "*" {
                    i += 2
                    while i + 1 < s.count, !(s[i] == "*" && s[i + 1] == "/") { i += 1 }
                    i = min(i + 2, s.count)
                } else { break }
                comments.append(Note(fix: .comment, place: start..<i))
            }
        }

        // MARK: Strings

        private mutating func string() {
            let start = i, quote = s[i]
            let closers: Set<Unicode.Scalar> = switch quote {
            case "\"": ["\""]
            case "'": ["'"]
            case "`": ["`"]
            case "\u{201C}", "\u{201D}": ["\u{201C}", "\u{201D}", "\""]
            default: ["\u{2018}", "\u{2019}", "'"]
            }
            i += 1
            var body = String.UnicodeScalarView()
            var fixes: [Note] = []
            var closed = false
            func escaped(_ x: String) { body.append(contentsOf: x.unicodeScalars) }
            while i < s.count {
                let c = s[i]
                if c == "\\" {
                    let next = i + 1 < s.count ? s[i + 1] : nil
                    func hex(_ count: Int) -> String? {
                        guard i + 2 + count <= s.count else { return nil }
                        let digits = s[(i + 2)..<(i + 2 + count)]
                        return digits.allSatisfy(\.properties.isASCIIHexDigit) ? String(String.UnicodeScalarView(digits)) : nil
                    }
                    switch next {
                    case "'"?, "`"?: body.append(next!); i += 2                      // not an escape in JSON, and not needed
                    case "\n"? where !linesEndStrings: i += 2                         // the string goes on in the next line
                    case "u"? where hex(4) != nil: escaped("\\u" + hex(4)!); i += 6
                    case "x"? where hex(2) != nil: escaped("\\u00" + hex(2)!); i += 4  // Python
                    case let n? where "\"\\/bfnrt".unicodeScalars.contains(n): body.append(c); body.append(n); i += 2
                    default: escaped("\\\\"); fixes.append(Note(fix: .backslash, place: i..<i + 1)); i += 1
                    }
                    continue
                }
                if closers.contains(c) {
                    if closes(at: i, closers) { closed = true; i += 1; break }
                    escaped(c == "\"" ? "\\\"" : String(c))
                    fixes.append(Note(fix: .innerQuote, place: i..<i + 1))
                    i += 1
                    continue
                }
                switch c {
                case "\"": escaped("\\\"")
                case "\n":
                    hasLongString = true
                    if linesEndStrings {
                        // The comma after the string is not part of it.
                        while let last = body.last, last == " " || last == "\r" { body.removeLast(); i -= 1 }
                        if body.last == ",", body.count > 1 { body.removeLast(); i -= 1 }
                        add(.scalar, from: start, "\"" + String(body) + "\"") { token in
                            token.fixes = fixes + [Note(fix: .openString, place: start..<token.range.upperBound)]
                            if quote != "\"" { token.fixes.append(Note(fix: .quotes, place: token.range)) }
                        }
                        return
                    }
                    escaped("\\n"); fixes.append(Note(fix: .lineBreak, place: i..<i + 1))
                case "\r": escaped("\\r")
                case "\t": escaped("\\t")
                default: if c.value < 0x20 { escaped(String(format: "\\u%04x", c.value)) } else { body.append(c) }
                }
                i += 1
            }
            add(.scalar, from: start, "\"" + String(body) + "\"") { token in
                token.fixes = fixes
                if !closed { token.fixes.append(Note(fix: .openString, place: token.range)) }
                if quote != "\"" { token.fixes.append(Note(fix: .quotes, place: token.range)) }
            }
        }

        /// Whether the quote at `at` ends the string. One in the middle of a sentence ("he said "hi" to me") is followed by
        /// more words, one at the end by punctuation or by the next key.
        private func closes(at: Int, _ quotes: Set<Unicode.Scalar>) -> Bool {
            var j = at + 1
            func skip() { while j < s.count, s[j] == " " || s[j] == "\t" || s[j] == "\r" { j += 1 } }
            /// The words from here on are no key and no value, and another quote follows them on this line.
            func goesOn() -> Bool {
                let from = j
                while j < s.count, s[j].properties.isAlphabetic || s[j].properties.numericType != nil || "_$-.".unicodeScalars.contains(s[j]) { j += 1 }
                let word = String(String.UnicodeScalarView(s[from..<j]))
                skip()
                let next = j < s.count ? s[j] : "\n"
                if next == ":" || next == "=" { return false }
                if Self.value(word) != nil || (word.isEmpty && ",}])\n;".unicodeScalars.contains(next)) { return false }
                while j < s.count, s[j] != "\n" { if quotes.contains(s[j]) { return true }; j += 1 }
                return false
            }
            guard j < s.count else { return true }
            let touches = !s[j].properties.isWhitespace
            skip()
            guard j < s.count else { return true }
            switch s[j] {
            case "\n", ":", "}", "]", ")", "{", "[", "(", ";", "\"", "'", "`", "\u{201C}", "\u{2018}": return true
            case ",":
                // "he said "hi", then left"
                j += 1
                skip()
                guard j < s.count, s[j].properties.isAlphabetic else { return true }
                let from = j
                while j < s.count, s[j].properties.isAlphabetic { j += 1 }
                skip()
                // A single bare word is a value of its own.
                if j >= s.count || ",:}])=\n\"'".unicodeScalars.contains(s[j]) { return true }
                j = from
                return !goesOn()
            case "/", "#": return !touches || (j + 1 < s.count && (s[j + 1] == "/" || s[j + 1] == "*"))
            default: return !goesOn()
            }
        }

        // MARK: Words and numbers

        private static func isBreak(_ c: Unicode.Scalar) -> Bool { c.properties.isWhitespace || ",:;{}[]()\"'".unicodeScalars.contains(c) }

        private mutating func word() -> Bool {
            let start = i
            while i < s.count, !Self.isBreak(s[i]) { i += 1 }
            var w: String { String(String.UnicodeScalarView(s[start..<i])) }
            // u'text' and b'text', as Python prints them.
            if i < s.count, "\"'".unicodeScalars.contains(s[i]) {
                guard ["u", "b", "r", "U", "B", "R"].contains(w) else { return false }
                string()
                return true
            }
            if i < s.count, s[i] == "(" { return false }
            // Colons that belong to the word: https://…, and the time of day.
            if i + 2 < s.count, s[i] == ":", s[i + 1] == "/", s[i + 2] == "/" {
                while i < s.count, !s[i].properties.isWhitespace, !",{}[]()\"'".unicodeScalars.contains(s[i]) { i += 1 }
            } else if tokens.last?.kind == .colon || w.contains("T") {
                while i + 1 < s.count, s[i] == ":", s[i + 1].properties.numericType != nil, s[i - 1].properties.numericType != nil {
                    i += 1
                    while i < s.count, !Self.isBreak(s[i]) { i += 1 }
                }
            }
            if w.allSatisfy({ $0 == "." || $0 == "…" }) {
                // The writer's "and so on", not data.
                add(.ellipsis, from: start, "")
                return true
            }
            let first = w
            if Self.value(first) == nil {
                // Words that follow each other are one text, unless the last of them is the next key.
                while i < s.count, s[i] == " " {
                    var j = i
                    while j < s.count, s[j] == " " { j += 1 }
                    let from = j
                    while j < s.count, !Self.isBreak(s[j]) { j += 1 }
                    let next = String(String.UnicodeScalarView(s[from..<j]))
                    guard let letter = next.unicodeScalars.first, letter.properties.isAlphabetic, Self.value(next) == nil else { break }
                    if j < s.count, "\"'(".unicodeScalars.contains(s[j]) { return false }
                    while j < s.count, s[j] == " " { j += 1 }
                    if j < s.count, s[j] == ":" || s[j] == "=" { break }
                    i = from + next.unicodeScalars.count
                }
            }
            let raw = w
            let quoted = "\"" + raw.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
            let isLast = !s[i...].contains { !$0.properties.isWhitespace }
            let value = Self.value(raw) ?? (isLast && raw.count == 2 ? ["true", "false", "null"].first { $0.hasPrefix(raw) } : nil)
            add(.scalar, from: start, value ?? quoted) { token in
                token.keyText = quoted
                token.keyFix = .key
                token.valueFix = value == nil ? .bare : value == raw ? nil : .read(raw, value!)
            }
            return true
        }

        /// The JSON value a bare word stands for. A number written with leading zeros is an identifier or a postcode, and
        /// would lose them: that one becomes a string.
        private static func value(_ w: String) -> String? {
            guard let first = w.unicodeScalars.first, w.utf8.count <= 400 else { return nil }
            if w == "true" || w == "false" || w == "null" { return w }
            if first.properties.isAlphabetic {
                if let known = ["true": "true", "false": "false", "null": "null", "none": "null", "nil": "null", "undefined": "null", "nan": "null"][w.lowercased()] { return known }
                return ["tru": "true", "fals": "false", "fal": "false", "nul": "null"][w]          // cut off
            }
            guard "+-.0123456789".unicodeScalars.contains(first) else { return nil }
            func isNumber(_ t: String) -> Bool { t.range(of: #"^-?(0|[1-9]\d*)(\.\d+)?([eE][+-]?\d+)?$"#, options: .regularExpression) != nil }
            if isNumber(w) { return w }
            if w.lowercased().hasPrefix("0x") { return UInt64(w.dropFirst(2), radix: 16).map(String.init) }
            var t = w
            if t.range(of: #"\d_\d"#, options: .regularExpression) != nil { t = t.replacingOccurrences(of: "_", with: "") }
            if t.hasPrefix("+") { t.removeFirst() }
            if t.hasPrefix(".") { t = "0" + t }
            if t.hasPrefix("-.") { t = "-0" + t.dropFirst() }
            if t.hasSuffix(".") { t.removeLast() }
            return isNumber(t) ? t : nil
        }
    }

    // MARK: - Finding the cheapest reading

    private struct Reading {
        let tokens: [Token]
        let comments: [Note]
        let isPiece: Bool
        private(set) var cost = 0.0
        private var edits: [Edit] = []

        private enum Expect { case value, item, itemOrEnd, key, keyOrEnd, colon, commaOrEnd, done }

        private enum Edit {
            case close(before: Int, String), comma(before: Int), colon(before: Int), null(before: Int)
            case drop(Int, Fix), swap(Int, String), join(before: Int)
            case end(String)
        }

        /// An open bracket and those around it.
        private final class Frame {
            let isObject: Bool, opener: Int, parent: Frame?, shape: Int
            init(isObject: Bool, opener: Int, parent: Frame?) {
                self.isObject = isObject; self.opener = opener; self.parent = parent
                shape = (parent?.shape ?? 7) &* 31 &+ (isObject ? 1 : 2)
            }
        }

        private final class Trail {
            let edit: Edit, before: Trail?
            init(_ edit: Edit, before: Trail?) { self.edit = edit; self.before = before }
        }

        private struct State {
            var frame: Frame?
            var expect: Expect
            var cost = 0.0
            var trail: Trail?
            /// The comma just read.
            var comma = 0
            /// The last bracket was taken out because more came after it. Then a later one has to close the document:
            /// putting it back at the end would be moving what follows a finished document into it.
            var needsEnd = false

            func adding(_ edit: Edit, _ price: Double) -> State {
                var s = self
                s.trail = Trail(edit, before: trail)
                s.cost += price
                return s
            }
            mutating func pop() {
                frame = frame?.parent
                expect = frame == nil ? .done : .commaOrEnd
            }
            mutating func push(_ isObject: Bool, _ opener: Int) {
                frame = Frame(isObject: isObject, opener: opener, parent: frame)
                expect = isObject ? .keyOrEnd : .itemOrEnd
            }
        }

        /// Readings followed at a time. They meet again soon after a mistake, so few are ever needed.
        private static let widest = 24
        private static let slack = 5.0

        init?(tokens: [Token], comments: [Note], isPiece: Bool) {
            self.tokens = tokens; self.comments = comments; self.isPiece = isPiece
            guard let first = tokens.first, isPiece || first.kind == .open else { return nil }
            var states = [State(frame: nil, expect: isPiece ? .keyOrEnd : .value)]
            if isPiece { states[0].frame = Frame(isObject: true, opener: -1, parent: nil) }
            var next: [State] = []
            for i in tokens.indices {
                next.removeAll(keepingCapacity: true)
                for state in states { read(i, state, into: &next) }
                guard !next.isEmpty else { return nil }
                if next.count > 1 { next = Self.pruned(next) }
                swap(&states, &next)
            }
            guard let best = states.compactMap(finish).min(by: { $0.cost < $1.cost }) else { return nil }
            cost = best.cost + (tokens.contains { $0.fixes.contains { $0.fix == .openString } } ? 0.5 : 0)
            var trail = best.trail
            while let t = trail { edits.append(t.edit); trail = t.before }
            edits.reverse()
        }

        /// The cheapest of those that have come to the same place, and none that are far behind.
        private static func pruned(_ states: [State]) -> [State] {
            let sorted = states.enumerated().sorted { ($0.element.cost, $0.offset) < ($1.element.cost, $1.offset) }.map(\.element)
            var kept: [State] = []
            for s in sorted where s.cost <= sorted[0].cost + slack && kept.count < widest {
                if !kept.contains(where: { $0.expect == s.expect && $0.needsEnd == s.needsEnd && $0.frame?.shape == s.frame?.shape }) { kept.append(s) }
            }
            return kept
        }

        private func isKey(_ i: Int) -> Bool { i + 1 < tokens.count && tokens[i + 1].kind == .colon }
        private func openerIndent(_ frame: Frame?) -> Int { frame.map { $0.opener < 0 ? -1 : tokens[$0.opener].indent } ?? 0 }

        /// Every sensible way to read token `i` from here.
        private func read(_ i: Int, _ state: State, into found: inout [State], depth: Int = 0) {
            let token = tokens[i]
            var s = state
            switch token.kind {
            case .ellipsis:
                found.append(s.adding(.drop(i, .ellipsis), 0.5))

            case .open:
                let isObject = token.text == "{"
                switch s.expect {
                case .value, .item, .itemOrEnd: s.push(isObject, i); found.append(s)
                case .colon: s = s.adding(.colon(before: i), 2); s.push(isObject, i); found.append(s)
                case .commaOrEnd:
                    if s.frame?.isObject == false { var t = s.adding(.comma(before: i), 1); t.push(isObject, i); found.append(t) }
                    closeFirst(i, s, into: &found, depth: depth)
                case .key, .keyOrEnd:
                    if i > 0, tokens[i - 1].kind == .open, tokens[i - 1].text == token.text { found.append(s.adding(.drop(i, .strayBracket(token.text)), 1.5)) }
                    closeFirst(i, s, into: &found, depth: depth)
                // Another document after the first.
                case .done: s = s.adding(.join(before: i), 1); s.push(isObject, i); found.append(s)
                }

            case .close:
                let unwanted = s.adding(.drop(i, .strayBracket(source(token))), 1.5)
                switch s.expect {
                case .done: found.append(unwanted); return
                case .colon: found.append(unwanted); return
                case .key, .item: s = s.adding(.drop(s.comma, .trailingComma), 0.5)
                case .value: s = s.adding(.null(before: i), 3)
                default: break
                }
                guard let frame = s.frame else { return }
                // In a laid-out document a bracket stands as far in as the line it was opened on.
                let isAskew = token.isFirst && token.indent != openerIndent(frame)
                if (token.text == "}") == frame.isObject {
                    // The last bracket, with more to come: one too many.
                    if frame.parent == nil, i + 1 < tokens.count { var t = unwanted; t.needsEnd = true; found.append(t) }
                    s.cost += isAskew ? 0.4 : 0
                    s.pop()
                    found.append(s)
                } else {
                    var swapped = s.adding(.swap(i, frame.isObject ? "}" : "]"), isAskew ? 1.4 : 1)
                    swapped.pop()
                    found.append(swapped)
                    found.append(unwanted)
                    closeFirst(i, s, into: &found, depth: depth, isSettled: true)
                }

            case .comma:
                switch s.expect {
                case .commaOrEnd:
                    s.expect = s.frame?.isObject == true ? .key : .item
                    s.comma = i
                    found.append(s)
                case .key, .keyOrEnd, .item, .itemOrEnd: found.append(s.adding(.drop(i, .strayComma), 1))
                case .value:
                    guard s.frame != nil else { return }
                    s = s.adding(.null(before: i), 3)
                    s.expect = .key; s.comma = i
                    found.append(s)
                case .colon: return
                // `{…},{…}` is said once, by the joining.
                case .done: found.append(s.adding(.drop(i, i + 1 < tokens.count ? .joined(0) : .strayComma), 0.2))
                }

            case .colon:
                switch s.expect {
                case .colon: s.expect = .value; found.append(s)
                case .value where s.frame != nil: found.append(s.adding(.drop(i, .strayColon), 1))
                default: return
                }

            case .scalar:
                let isKey = isKey(i)
                switch s.expect {
                case .value:
                    guard s.frame != nil else { return }
                    if isKey { s = s.adding(.null(before: i), 3).adding(.comma(before: i), 1); s.expect = .colon } else { s.expect = .commaOrEnd }
                    found.append(s)
                case .item, .itemOrEnd:
                    if isKey {
                        // `["a": 1]`: the wrong bracket at the start.
                        if s.expect == .itemOrEnd, let frame = s.frame, frame.opener >= 0 {
                            var t = s.adding(.swap(frame.opener, "{"), 1)
                            t.frame = Frame(isObject: true, opener: frame.opener, parent: frame.parent)
                            t.expect = .colon
                            found.append(t)
                        }
                        closeFirst(i, s, into: &found, depth: depth)
                    } else {
                        if isDedented(token, s) { closeFirst(i, s, into: &found, depth: depth) }
                        s.expect = .commaOrEnd
                        found.append(s)
                    }
                case .key, .keyOrEnd:
                    // The text stops inside a key. It is not an item of the list around the object.
                    if i == tokens.count - 1, i > 0, token.fixes.contains(where: { $0.fix == .openString }) {
                        found.append(s.adding(.drop(i, .halfKey(String(token.text.dropFirst().dropLast()))), 0.5))
                        return
                    }
                    if !isKey || isDedented(token, s) { closeFirst(i, s, into: &found, depth: depth) }
                    // Without a colon it is a key only if a value follows, or the text stops here.
                    let next = i + 1 < tokens.count ? tokens[i + 1].kind : nil
                    let isCutOff = next == nil && token.text == (token.keyText ?? token.text) && s.comma >= 0
                    // A bare word there is more likely not part of the document at all.
                    let lacksColon = token.keyText == nil && (next == .scalar || next == .open)
                    guard isKey || isCutOff || lacksColon else { return }
                    s.expect = .colon
                    found.append(s)
                case .commaOrEnd:
                    var t = s.adding(.comma(before: i), 1)
                    t.expect = s.frame?.isObject == true ? .key : .item
                    t.comma = -1
                    read(i, t, into: &found, depth: depth + 1)
                    closeFirst(i, s, into: &found, depth: depth)
                case .colon:
                    guard !isKey else { return }
                    s = s.adding(.colon(before: i), 2)
                    s.expect = .commaOrEnd
                    found.append(s)
                case .done: return
                }
            }
        }

        private func isDedented(_ token: Token, _ s: State) -> Bool { token.isFirst && s.frame?.parent != nil && token.indent <= openerIndent(s.frame) }
        /// What the source has there: `)` is read as `]`.
        private func source(_ token: Token) -> String {
            if case .swapped(let was, _)? = token.fixes.first?.fix { return was }
            return token.text
        }

        /// The bracket that is open should have been closed before token `i`.
        private func closeFirst(_ i: Int, _ state: State, into found: inout [State], depth: Int, isSettled: Bool = false) {
            guard depth < 16, let frame = state.frame else { return }
            let isOutermost = frame.parent == nil
            var s: State
            switch state.expect {
            case .key, .item:
                // Before the comma, which then belongs to what is around it. A comma that is not there was tried already.
                if isSettled { s = state.adding(.close(before: i, frame.isObject ? "}" : "]"), 1); s.pop(); break }
                guard !isOutermost, state.comma >= 0 else { return }
                s = state.adding(.close(before: state.comma, frame.isObject ? "}" : "]"), 1)
                s.frame = frame.parent
                s.expect = frame.parent!.isObject ? .key : .item
            case .commaOrEnd, .itemOrEnd, .keyOrEnd:
                guard !isOutermost || tokens[i].kind == .open else { return }
                s = state.adding(.close(before: i, frame.isObject ? "}" : "]"), 1)
                s.pop()
            case .value where isSettled:
                s = state.adding(.close(before: i, frame.isObject ? "}" : "]"), 1)
                s.pop()
            default: return
            }
            guard s.frame != nil || tokens[i].kind == .open else { return }
            read(i, s, into: &found, depth: depth + 1)
        }

        /// The text is over: close what is open.
        private func finish(_ state: State) -> State? {
            var s = state
            guard s.expect != .done else { return s }
            guard !s.needsEnd else { return nil }
            switch s.expect {
            case .key, .item: s = s.adding(.drop(s.comma, .trailingComma), 0.5)
            case .value, .colon: guard s.frame != nil else { return nil }; s = s.adding(.null(before: tokens.count), 3)
            default: break
            }
            var closers = ""
            while let frame = s.frame {
                closers += frame.isObject ? "}" : "]"
                s.cost += 1
                s.frame = frame.parent
            }
            return s.adding(.end(closers), 0)
        }

        // MARK: Writing it down

        func write() -> (parts: [String], notes: [Note]) {
            var out: [String] = [], notes = comments
            var before: [Int: [Edit]] = [:], dropped: [Int: Fix] = [:], swapped: [Int: String] = [:]
            var closers: String?, documents = 1
            for edit in edits {
                switch edit {
                case .close(let i, _), .comma(let i), .colon(let i), .null(let i): before[i, default: []].append(edit)
                case .join(let i): before[i, default: []].append(edit); documents += 1
                case .drop(let i, let fix): dropped[i] = fix
                case .swap(let i, let text): swapped[i] = text
                case .end(let text): closers = text
                }
            }
            /// The character something is added after.
            func gap(_ i: Int) -> Range<Int> {
                guard i > 0, let end = tokens.indices.contains(i - 1) ? tokens[i - 1].range.upperBound : nil else { return 0..<1 }
                return (end - 1)..<end
            }
            if documents > 1 { out.append("["); notes.append(Note(fix: .joined(documents), place: 0..<1)) }
            if isPiece { out.append("{"); notes.append(Note(fix: .braces, place: 0..<1)) }
            var isColonNext = false
            func insert(_ i: Int) {
                for edit in before[i] ?? [] {
                    switch edit {
                    case .close(_, let text): notes.append(Note(fix: .added(text), place: gap(i), token: out.count)); out.append(text)
                    case .comma: notes.append(Note(fix: .comma, place: gap(i), token: out.count)); out.append(",")
                    case .colon: notes.append(Note(fix: .colon, place: gap(i), token: out.count)); out.append(":"); isColonNext = false
                    case .null:
                        if isColonNext { out.append(":"); isColonNext = false }
                        notes.append(Note(fix: .null, place: gap(i), token: out.count)); out.append("null")
                    case .join: out.append(",")
                    default: break
                    }
                }
            }
            var inObject: [Bool] = isPiece ? [true] : [], isAfterColon = false
            for (i, token) in tokens.enumerated() {
                insert(i)
                for case .close in before[i] ?? [] { _ = inObject.popLast() }
                if before[i]?.contains(where: { if case .colon = $0 { true } else { false } }) == true { isAfterColon = true }
                if before[i]?.contains(where: { if case .null = $0 { true } else { false } }) == true { isAfterColon = false }
                if let fix = dropped[i] {
                    if case .joined = fix { continue }
                    notes.append(Note(fix: fix, place: token.range))
                    continue
                }
                notes += token.fixes.map { Note(fix: $0.fix, place: $0.place, token: out.count) }
                switch token.kind {
                case .scalar:
                    let isKey = inObject.last == true && !isAfterColon
                    if let fix = isKey ? token.keyFix : token.valueFix { notes.append(Note(fix: fix, place: token.range, token: out.count)) }
                    out.append(isKey ? token.keyText ?? token.text : token.text)
                    isColonNext = isKey
                    isAfterColon = false
                case .colon: out.append(":"); isAfterColon = true; isColonNext = false
                case .open, .close:
                    let text = swapped[i] ?? token.text
                    if text != token.text {
                        // `(1, 2}`: one change to one character, however it came about.
                        notes.removeAll { $0.place == token.range }
                        notes.append(Note(fix: .swapped(source(token), text), place: token.range, token: out.count))
                    }
                    if token.kind == .open { inObject.append(text == "{") } else { _ = inObject.popLast() }
                    isAfterColon = false
                    out.append(text)
                case .comma: out.append(","); isAfterColon = false
                case .ellipsis: break
                }
            }
            insert(tokens.count)
            if let closers {
                for bracket in closers { out.append(String(bracket)) }
                let added = isPiece ? String(closers.dropLast()) : closers
                if !added.isEmpty { notes.append(Note(fix: .addedAtEnd(added), place: gap(tokens.count), token: out.count - 1)) }
            }
            if documents > 1 { out.append("]") }
            return (out, notes)
        }
    }
}
