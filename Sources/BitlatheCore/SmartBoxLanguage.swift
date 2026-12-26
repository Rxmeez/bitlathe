import Foundation

/// Requests in plain English ("give me 2 uuids", "what time is it in tokyo", "turn this into yaml …"), understood by
/// rules, at once, with no model.
///
/// One principle keeps this safe on pasted text: **every word must be accounted for.** A request is a verb, an object,
/// parameters and courtesies, all from small word lists, plus at most one stretch of data. A single word outside the
/// lists ("I need to give two weeks *notice*") means it is not a request, and the text is treated as what it is.
///
/// `Sentence` cuts the first line into words and strips the courtesies. `Command` reads requests that make something or
/// ask about one value; `Intent` reads requests that do something to a piece of text.
extension SmartBox {

    /// Everything the box understands as a request: a command, or an instruction with its data. Both nil for data and prose.
    static func request(in text: String, tools: [String: AnyTool]) -> (command: Command?, intent: Intent?) {
        // "wats http 429": put right for every rule, some of which read the text and not its words.
        if let first = text.prefix(8).split(separator: " ").first, let word = questions[first.lowercased()] { return request(in: word + text.dropFirst(first.count), tools: tools) }
        // Said on their own these are data: "sha256:ba78…" is a digest with its label and "SHA256:nThb…" a key's
        // fingerprint, not text to hash; "10:30" may be a time, a duration or a score.
        if text.utf8.count <= 200, text.contains(":"), !text.contains("\n") {
            switch Detect.shape(text) {
            case .digest, .keyFingerprint: return (nil, nil)
            default: if text.wholeMatch(of: /\d{1,2}:\d{2}/) != nil { return (nil, nil) }
            }
        }
        // Both of two wishes, before one of them is taken for more of the other: "md5 of cat and a uuid".
        if let both = wishes(text, tools: tools, reading: { understood($0, tools: tools) }), generated(text, tools: tools)?.actions.first.map({ $0.unmet != nil }) ?? true { return (both, nil) }
        let answer = understood(text, tools: tools)
        if isWaiting(answer) { return (nil, nil) }
        if answer.command == nil && answer.intent == nil || leavesSomethingOut(text, answer, reading: { understood($0, tools: tools) }) {
            return clauses(text, tools: tools, reading: { part in
                let r = understood(part, tools: tools)
                return leavesSomethingOut(part, r, reading: { understood($0, tools: tools) }) ? (nil, nil) : r
            }) ?? (nil, nil)
        }
        if let i = answer.intent, i.actions.first?.unmet == nil {
            // "sha256 of hello, as base64": the comma belongs to the sentence.
            if i.data.count > 1, i.data.hasSuffix(","), !i.data.contains("\n"), let r = text.range(of: i.data), text[r.upperBound...].contains(where: \.isLetter) {
                let again = understood(text.replacingCharacters(in: r, with: i.data.dropLast()), tools: tools)
                if again.intent?.data == String(i.data.dropLast()) { return again }
            }
            // "format this and explain it {…}": a second order that no tool takes is not passed over.
            if let words = beside(text)?.words, let m = words.firstMatch(of: /(?i)(?:\b(?:and|then|but|also)|,)\s+((?:explain|translate|summari[sz]e|email|send|post|upload|save|review|improve|describe|publish|commit|share|tell)\b.*)$/) {
                return saying(String(m.1), answer)
            }
        }
        return (answer.command.map { withBothDates($0, for: text) { understood($0, tools: tools).command } }, answer.intent)
    }

    /// "sha256 of": the text is still to come. The word that leads to it is not the text.
    private static func isWaiting(_ answer: Understood) -> Bool {
        guard let data = answer.intent?.data.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " :.")) else { return false }
        return ["of", "for", "of the", "of this", "the", "of a", "encode", "decode", "hash", "from", "into"].contains(data)
    }

    private static let questions = ["wats": "what is", "wat's": "what is", "whts": "what is", "wots": "what is", "wat": "what", "wut": "what", "wht": "what", "whta": "what", "waht": "what"]

    private static func understood(_ text: String, tools: [String: AnyTool]) -> Understood {
        if let c = each(text, reading: { Command.chance($0, tools: tools) ?? reading(of: $0, tools: tools)?.command }) { return (c, nil) }
        // First, because a generator that knows nothing of "comma separated" would answer without it.
        if let c = finished(text, tools: tools, reading: { Command.chance($0, tools: tools) ?? making(of: $0, tools: tools)?.command }) { return (c, nil) }
        if let c = Command.chance(text, tools: tools) ?? Command.reckoned(text, tools: tools) ?? Command.sum(text, tools: tools) { return (c, nil) }
        if let c = column(in: text, tools: tools) { return (nil, c) }
        if let r = picked(text, tools: tools) { return r }
        if let c = curl(text, tools: tools) ?? permissions(text, tools: tools) { return (c, nil) }
        return making(of: text, tools: tools) ?? (nil, nil)
    }

    /// The exact rules, and the one for things that are made with conditions: whichever took in more of what was said.
    private static func making(of text: String, tools: [String: AnyTool]) -> Understood? {
        let r = intoFormat(text, tools: tools) ?? reading(of: text, tools: tools) ?? theWord(text, tools: tools) ?? quotedInside(text, tools: tools)
        if let c = generated(text, tools: tools), let made = c.actions.first {
            // The rules for passwords and ids know fewer conditions, and other kinds to offer beside the answer.
            guard let known = r?.command, let first = known.actions.first else { return (c, nil) }
            if first.tool.id == made.tool.id, made.unmet != nil || ["count", "length", "lower", "upper", "digits", "symbols", "minDigits", "minSymbols", "minCapitals", "without", "nanoAlphabet"].contains(where: { made.options[$0] != first.options[$0] }) {
                return (Command(name: known.name, actions: [made] + known.actions.dropFirst(), isExact: true), nil)
            }
        }
        return r
    }

    // MARK: - Word lists

    /// A list of phrases and what each means. In a phrase, `a|b` is a choice and a trailing `?` makes the word (or the
    /// whole choice) optional: "without|no dashes|hyphens". The longest phrase that fits wins.
    struct Lexicon<Meaning: Sendable>: Sendable {
        private var entries: [String: [(words: [String], meaning: Meaning)]] = [:]

        init(_ rows: [(String, Meaning)]) {
            for (phrase, meaning) in rows {
                var expanded: [[String]] = [[]]
                for part in phrase.split(separator: " ") {
                    let optional = part.hasSuffix("?")
                    let choices = (optional ? part.dropLast() : part).split(separator: "|").map(String.init)
                    expanded = expanded.flatMap { head in choices.map { head + [$0] } + (optional ? [head] : []) }
                }
                for words in expanded { if let first = words.first { entries[first, default: []].append((words, meaning)) } }
            }
            entries = entries.mapValues { $0.enumerated().sorted { ($1.element.words.count, $0.offset) < ($0.element.words.count, $1.offset) }.map(\.element) }
        }

        /// The longest phrase starting at `i`.
        func match(_ words: [Word], at i: Int) -> (meaning: Meaning, length: Int)? {
            guard i < words.count, !words[i].isData, let candidates = entries[words[i].text] else { return nil }
            for (phrase, meaning) in candidates where i + phrase.count <= words.count {
                // A colon ends a phrase: "convert: to yaml" is not the phrase "convert to".
                if (0..<phrase.count).allSatisfy({ words[i + $0].text == phrase[$0] && !words[i + $0].isData && ($0 == phrase.count - 1 || !words[i + $0].colon) }) {
                    return (meaning, phrase.count)
                }
            }
            return nil
        }

        func contains(_ word: String) -> Bool { entries[word]?.contains { $0.words.count == 1 } ?? false }
    }

    // MARK: - Words

    struct Word: Sendable {
        /// Lowercase, singular where the lists use the singular, spelled as the lists spell it.
        var text: String
        /// The word as typed, with the punctuation around it.
        var range: Range<String.Index>
        /// The word as typed, without it.
        var core: Range<String.Index>
        /// "2", "two", "a couple of", "1,000".
        var number: Int?
        /// Something quoted, or a bracketed block: data, never part of the instruction.
        var isData = false
        /// Followed by a colon.
        var colon = false
        /// Ends a question that began the sentence, with more after it: "is this token expired? eyJ…".
        var asks = false
        /// A common misspelling that the lists put right, as typed and as read. Not set for abbreviations.
        var mended: (typed: String, read: String)?
    }

    struct Sentence: Sendable {
        let source: String
        private(set) var words: [Word] = []
        /// The first line was longer than is worth reading as a request: only its start is in `words`.
        private(set) var truncated = false
        /// Everything after the first line.
        private(set) var body: Range<String.Index>?
        /// A blank line follows the first one, as in a commit message or an email.
        private(set) var bodyIsApart = false
        /// Opened with "can you", "please", "I need", or closed with "please" or "thanks": addressed to someone.
        private(set) var isPolite = false
        private(set) var isQuestion = false

        static let longestLine = 600
        static let mostWords = 48

        init?(_ text: String) {
            let source = text.trimmingCharacters(in: .whitespacesAndNewlines)
            self.source = source
            guard !source.isEmpty else { return nil }
            // A document starts with a bracket and ends with one; so does nothing anyone types as a request.
            if let first = source.utf8.first, let last = source.utf8.last {
                if first == UInt8(ascii: "{") && last == UInt8(ascii: "}") || first == UInt8(ascii: "[") && last == UInt8(ascii: "]")
                    || first == UInt8(ascii: "<") && last == UInt8(ascii: ">") { return nil }
            }
            let limit = source.utf8.index(source.startIndex, offsetBy: Self.longestLine, limitedBy: source.endIndex) ?? source.endIndex
            read(upTo: limit)
            guard !words.isEmpty else { return nil }
            strip()
            guard !words.isEmpty else { return nil }
            normalise()
        }

        func typed(_ i: Int) -> String { String(source[words[i].core]) }
        func typed(_ r: Range<Int>) -> String {
            r.isEmpty ? "" : String(source[words[r.lowerBound].core.lowerBound..<words[r.upperBound - 1].core.upperBound])
        }
        /// The words from `r`, joined as the lists spell them.
        func plain(_ r: Range<Int>) -> String { words[r].map(\.text).joined(separator: " ") }

        /// The same sentence with a short second line read as part of the first ("what is this in tokyo", then "1700000000").
        var joined: Sentence? {
            guard let body, !truncated else { return nil }
            let rest = source[body].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rest.isEmpty, rest.utf8.count <= 100, !rest.contains("\n") else { return nil }
            return Sentence(source[..<body.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines) + " " + rest)
        }

        // MARK: Reading

        private mutating func read(upTo limit: String.Index) {
            let s = source
            var i = s.startIndex
            func isSpace(_ c: Character) -> Bool { c == " " || c == "\t" || c == "\u{a0}" }
            while i < limit {
                let c = s[i]
                if c.isNewline { finishLine(at: i); return }
                if isSpace(c) { i = s.index(after: i); continue }
                if words.count >= Self.mostWords { truncated = true; return }
                if startsBlock(at: i) {
                    let end = blockEnd(from: i)
                    words.append(Word(text: "\u{1}", range: i..<end, core: i..<end, isData: true))
                    i = end
                    continue
                }
                if let close = Self.quotes[c], let end = quoteEnd(from: i, close: close, limit: limit) {
                    var after = s.index(after: end)
                    let colon = after < s.endIndex && s[after] == ":"
                    if colon { after = s.index(after: after) }
                    words.append(Word(text: "\u{1}", range: i..<after, core: s.index(after: i)..<end, isData: true, colon: colon))
                    i = after
                    continue
                }
                // A word runs to the next space, except inside brackets: rgb(61, 123, 255).
                let start = i
                var depth = 0
                while i < limit, !s[i].isNewline {
                    if s[i] == "(" { depth += 1 } else if s[i] == ")" { depth = max(0, depth - 1) }
                    if isSpace(s[i]) && (depth == 0 || s.distance(from: start, to: i) > 80) { break }
                    // "json:{…}" and "this:{…}": the block starts right after the colon.
                    if i > start, s[s.index(before: i)] == ":", s[i] == "{" || s[i] == "[" { break }
                    i = s.index(after: i)
                }
                if i >= limit, limit < s.endIndex { truncated = true }
                append(start..<i)
            }
            if limit < s.endIndex, i < s.endIndex { truncated = true }
        }

        private mutating func finishLine(at newline: String.Index) {
            let after = source.index(after: newline)
            guard after < source.endIndex else { return }
            body = after..<source.endIndex
            bodyIsApart = source[after...].first { $0 != " " && $0 != "\t" && $0 != "\r" }?.isNewline ?? false
        }

        private static let quotes: [Character: Character] = ["\"": "\"", "“": "”", "'": "'", "‘": "’", "`": "`", "«": "»"]

        private func quoteEnd(from i: String.Index, close: Character, limit: String.Index) -> String.Index? {
            var j = source.index(after: i)
            while j < source.endIndex, j < limit || source.distance(from: j, to: source.endIndex) < 4 {
                if source[j].isNewline { return nil }
                if source[j] == close {
                    let next = source.index(after: j)
                    if next == source.endIndex || !(source[next].isLetter || source[next].isNumber) { return j }
                }
                j = source.index(after: j)
            }
            return nil
        }

        private func startsBlock(at i: String.Index) -> Bool {
            let rest = source[i...]
            switch source[i] {
            case "{", "[": return true
            case "<":
                guard let next = rest.dropFirst().first else { return false }
                return next.isLetter || next == "!" || next == "?" || next == "/"
            case "-": return rest.hasPrefix("-----BEGIN ") || rest.hasPrefix("---\n")
            default: return false
            }
        }

        /// A block runs to the end of the text, unless a few words follow its last bracket (`{…} to yaml`).
        private func blockEnd(from i: String.Index) -> String.Index {
            let closers: [Character] = source[i] == "{" ? ["}"] : source[i] == "[" ? ["]"] : source[i] == "<" ? [">"] : []
            guard !closers.isEmpty else { return source.endIndex }
            let tail = source.suffix(80)
            guard let close = tail.lastIndex(where: { closers.contains($0) }), close > i else { return source.endIndex }
            let end = source.index(after: close)
            return source[end...].contains(where: \.isNewline) ? source.endIndex : end
        }

        private mutating func append(_ range: Range<String.Index>) {
            let s = source
            var low = range.lowerBound, high = range.upperBound
            var colon = false, asks = false
            while high > low {
                let last = s[s.index(before: high)]
                asks = asks || last == "?"
                if last == ":" { colon = true } else if !",;?!.".contains(last) { break }
                if last == "?" { isQuestion = true }
                high = s.index(before: high)
            }
            // "..." or "?" by itself says nothing; "(this)" is "this".
            guard high > low else {
                if colon, !words.isEmpty { words[words.count - 1].colon = true }
                return
            }
            if s[low] == "(", s[s.index(before: high)] == ")", s.distance(from: low, to: high) > 2 { low = s.index(after: low); high = s.index(before: high) }
            let core = low..<high
            let text = s[core].count > 64 ? "\u{2}" : s[core].lowercased().replacingOccurrences(of: "’", with: "'")
            func add(_ t: String, _ r: Range<String.Index>, colon: Bool = false) {
                words.append(Word(text: t, range: r, core: r, number: Self.number(t), colon: colon))
            }
            if let parts = Self.contractions[text] {
                for (n, p) in parts.enumerated() { add(p, core, colon: colon && n == parts.count - 1) }
            } else if let split = Self.quantity(text) {
                // "20-character", "32bytes", "10MB": a number and its unit.
                let digits = s.index(low, offsetBy: split.number.count)
                add(split.number, low..<digits)
                add(split.unit, s.index(digits, offsetBy: split.gap)..<high, colon: colon)
            } else {
                words.append(Word(text: text, range: range, core: core, number: Self.number(text), colon: colon))
            }
            if asks { words[words.count - 1].asks = true }
        }

        static func number(_ s: String) -> Int? {
            // "uuid x3"
            if s.utf8.count <= 3, s.hasPrefix("x"), let n = Int(s.dropFirst()), n > 0 { return n }
            guard let c = s.utf8.first, (48...57).contains(c), s.utf8.count <= 12 else { return nil }
            return Int(s.replacingOccurrences(of: ",", with: ""))
        }

        /// "16px" → 16 and px, "6-digit" → 6 and digit. Only for known units: "5d41402a" stays whole.
        static func quantity(_ s: String) -> (number: String, gap: Int, unit: String)? {
            guard let c = s.utf8.first, (48...57).contains(c), s.utf8.count <= 24 else { return nil }
            let digits = s.prefix { $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") }
            var unit = s[digits.endIndex...]
            guard !unit.isEmpty else { return nil }
            let gap = unit.first == "-" ? 1 : 0
            unit = unit.dropFirst(gap)
            guard glued.contains(String(unit)) || Command.unit(String(unit)) != nil else { return nil }
            return (String(digits), gap, String(unit))
        }
        private static let glued: Set<String> = ["char", "chars", "character", "characters", "digit", "digits", "word", "words", "letter", "letters", "paragraph",
                                                 "paragraphs", "sentence", "sentences", "line", "lines", "row", "rows", "space", "spaces", "am", "pm", "col", "column"]

        private static let contractions: [String: [String]] = [
            "what's": ["what", "is"], "whats": ["what", "is"],  "when's": ["when", "is"], "whens": ["when", "is"], "how's": ["how", "is"],
            "it's": ["it", "is"], "i'd": ["i", "would"], "i'm": ["i", "am"], "i've": ["i", "have"], "let's": ["let", "us"], "gimme": ["give", "me"],
            "lemme": ["let", "me"], "today's": ["today"], "todays": ["today"], "tomorrow's": ["tomorrow"], "urlencode": ["url", "encode"], "urldecode": ["url", "decode"], "unbase64": ["base64", "decode"], "debase64": ["base64", "decode"], "b64decode": ["base64", "decode"], "b64encode": ["base64", "encode"], "wanna": ["want", "to"], "gonna": ["going", "to"], "that's": ["that", "is"], "thats": ["that", "is"], "json->yaml": ["json", "to", "yaml"],
        ]

        // MARK: Courtesies

        private static let opening = Lexicon<Bool>([
            // True: speaking to someone. False: only noise.
            ("hey|hi|hello bitlathe|there", true), ("hey|ok|okay|yo|um|uh|erm|hmm|so|well|mate|dude|bro|buddy|guys|folks|friend", false), ("hey|hi|yo mate|dude|bro|buddy|guys|folks|friend|again", true), ("please|pls|plz|kindly", true), ("quickly|just|so", false),
            ("can|could|would|will you|u|ya please? help? me? to?", true), ("can|could|may i|we please? have|get", true), ("can|could|may i|we", true),
            ("i|we would like you? to?", true), ("i|we would like to have", true), ("i would love", true), ("i|we need|want you? to", true), ("i|we need|want", true), ("i am looking for", true),
            ("i am trying to", true), ("i have to", true), ("help me to?", true), ("let me|us have|see|get", true), ("let us", true),
            ("have? you? got any", true), ("i|we have got to", true), ("do|does anyone|anybody|somebody have|know?", true), ("i|we could|can do with|use?", true), ("i|we could use", true), ("would love|like", true), ("need|want", true), ("i|we am? after", true), ("i|we am in need of", true), ("i|we was|were wondering|hoping if? you? could?", true), ("any chance of|you? could|can?", true), ("do me a favour|favor and?", true), ("quick one|question", false), ("is there a way|any way to", true), ("throw|chuck|hit|fetch|find|grab me", true), ("knock|whip|spit up|out me?", true), ("got any", true),
            ("do you have", true), ("is it possible to", true), ("how do|can|would i|you|we", true), ("how to", true), ("would you mind", true),
        ])
        private static let closing = Lexicon<Bool>([
            ("please|pls|plz|thanks|thx|ty|cheers", true), ("thank you", true), ("many thanks", true), ("for me please?", true), ("if you can|could", true),
            ("if possible", true), ("asap", false), ("real? quick|quickly", false), ("right now", false), ("ok|okay", false),
        ])

        private mutating func strip() {
            var changed = true
            while changed, !words.isEmpty {
                changed = false
                // "hello in hex": a greeting only when something else follows that is not about it, so not listed alone.
                if let m = Self.opening.match(words, at: 0), m.length < words.count, !words[..<m.length].contains(where: \.colon) {
                    words.removeFirst(m.length)
                    isPolite = isPolite || m.meaning
                    changed = true
                }
            }
            guard !truncated else { return }
            changed = true
            while changed {
                changed = false
                for n in [3, 2, 1] where words.count > n {
                    guard let m = Self.closing.match(words, at: words.count - n), m.length == n else { continue }
                    // "what time is it right now": still a whole question without it.
                    let colon = words[words.count - 1].colon
                    words.removeLast(n)
                    if colon { words[words.count - 1].colon = true }
                    isPolite = isPolite || m.meaning
                    changed = true
                    break
                }
            }
        }

        // MARK: Spelling

        /// Two words that are one name, and numbers said in words.
        private static let compounds = Lexicon<String>([
            ("base 64", "base64"), ("base 32", "base32"), ("base 58", "base58"), ("base 85", "base85"), ("sha", "sha256"), ("sha 1", "sha1"), ("sha 256", "sha256"), ("sha 384", "sha384"),
            ("sha 512", "sha512"), ("sha2 256", "sha256"), ("sha2 512", "sha512"), ("sha 2", "sha256"), ("sha3 256", "sha3-256"), ("sha3 512", "sha3-512"), ("sha 3", "sha3"), ("md 5", "md5"), ("crc 32", "crc32"), ("rot 13", "rot13"),
            ("pass phrase", "passphrase"), ("pass word", "password"), ("pass code", "pin"), ("nano id", "nanoid"), ("object id", "objectid"), ("mongo object? objectid|id", "objectid"),
            ("lorem ipsum", "lorem"), ("place holder", "placeholder"), ("q r", "qr"), ("bar code", "barcode"), ("url safe", "urlsafe"), ("query string", "querystring"),
            ("url params|parameters", "querystring"), ("query params|parameters", "querystring"),
            ("time stamp", "timestamp"), ("time zone", "timezone"), ("type script", "typescript"), ("java script", "javascript"), ("mark down", "markdown"), ("git ignore", "gitignore"),
            ("user agent", "useragent"), ("property list", "plist"), ("json schema", "jsonschema"), ("c sharp", "csharp"), ("title case", "titlecase"), ("upper case", "uppercase"),
            ("lower case", "lowercase"), ("camel case", "camelcase"), ("snake case", "snakecase"), ("kebab case", "kebabcase"), ("dash case", "kebabcase"), ("pascal case", "pascalcase"),
            ("constant case", "constantcase"), ("screaming snake snakecase?", "constantcase"), ("screaming snakecase", "constantcase"), ("screaming snake case", "constantcase"), ("sentence case", "sentencecase"), ("dot case", "dotcase"),
            ("path case", "pathcase"), ("swap case", "swapcase"), ("header case", "headercase"), ("train case", "headercase"), ("graph ql", "graphql"), ("web token", "webtoken"),
            ("json webtoken", "jwt"), ("data uri|url", "datauri"), ("all caps", "uppercase"), ("python|ruby|rust|php variable name?", "snakecase"), ("javascript|js|java|swift|typescript|ts|go|kotlin variable|property name?", "camelcase"), ("css class name", "kebabcase"), ("class|component name", "pascalcase"), ("new line", "newline"), ("line break", "newline"), ("ed 25519", "ed25519"),
        ])
        private static let numbers = Lexicon<Int>([
            ("one", 1), ("two", 2), ("three", 3), ("four", 4), ("five", 5), ("six", 6), ("seven", 7), ("eight", 8), ("nine", 9), ("ten", 10), ("eleven", 11), ("twelve", 12),
            ("thirteen", 13), ("fourteen", 14), ("fifteen", 15), ("sixteen", 16), ("seventeen", 17), ("eighteen", 18), ("nineteen", 19), ("twenty", 20), ("thirty", 30),
            ("forty", 40), ("fifty", 50), ("sixty", 60), ("seventy", 70), ("eighty", 80), ("ninety", 90), ("a|one? hundred", 100), ("a|one? thousand", 1000),
            ("a? couple of?", 2), ("a pair of", 2), ("a? few", 3), ("a? handful of?", 5), ("a? half dozen", 6), ("half a dozen", 6), ("a|one? dozen", 12), ("two dozen", 24),
        ])
        private static let spelling: [String: String] = [
            "pasword": "password", "passwrod": "password", "pssword": "password", "passord": "password", "passwd": "password", "pwd": "password", "passcode": "pin", "paswword": "password",
            "guuid": "uuid", "uudi": "uuid", "uiid": "uuid", "uuids": "uuid", "guids": "uuid", "guid": "uuid", "md5sum": "md5", "sha1sum": "sha1", "sha256sum": "sha256", "sha512sum": "sha512", "uuidv4": "uuid4", "v4s": "v4", "v7s": "v7", "uuidv7": "uuid7", "uuidv1": "uuid1",
            "jason": "json", "jsno": "json", "josn": "json", "jsn": "json", "yml": "yaml", "ymal": "yaml", "yamel": "yaml", "xlm": "xml", "cvs": "csv", "md": "markdown", "querystrings": "querystring",
            "hsh": "hash", "hahs": "hash", "hsah": "hash", "haash": "hash", "chmd": "chmod", "chomd": "chmod",
            "fromat": "format", "escpae": "escape", "esacpe": "escape", "ecsape": "escape", "formt": "format", "foramt": "format", "covnert": "convert", "conver": "convert", "convet": "convert", "covert": "convert", "converty": "convert",
            "deocde": "decode", "decod": "decode", "dcode": "decode", "endcode": "encode", "enocde": "encode", "encod": "encode", "lorum": "lorem", "loerm": "lorem", "ipsom": "ipsum",
            "hexadecimal": "hex", "hexidecimal": "hex", "hexa": "hex", "color": "colour", "colors": "colour", "colours": "colour", "timestmap": "timestamp", "timestap": "timestamp",
            "timstamp": "timestamp", "qrcode": "qr", "qrcodes": "qr", "b64": "base64", "bas64": "base64", "bse64": "base64", "base46": "base64", "base-64": "base64", "sha-256": "sha256", "sha-1": "sha1",
            "sha-384": "sha384", "sha-512": "sha512", "sha265": "sha256", "sah256": "sha256", "sha2": "sha256", "md-5": "md5", "crc-32": "crc32", "keccak-256": "keccak256", "barcod": "barcode", "genrate": "generate", "generat": "generate",
            "genarate": "generate", "gen": "generate", "valdiate": "validate", "validte": "validate", "minfy": "minify", "minimise": "minify", "minimize": "minify", "prettyfy": "prettify",
            "prettifiy": "prettify", "beutify": "beautify", "uppercased": "uppercase", "lowercased": "lowercase", "upercase": "uppercase", "uppercasing": "uppercase", "snake_case": "snakecase",
            "kebab-case": "kebabcase", "camel-case": "camelcase", "pascal-case": "pascalcase", "title-case": "titlecase", "constant_case": "constantcase", "lower-case": "lowercase", "upper-case": "uppercase", "sentence-case": "sentencecase",
            "analyse": "analyze", "visualise": "visualize", "optimise": "optimize", "serialise": "serialize", "unserialise": "unserialize", "randomise": "randomize",
            "alphabetise": "alphabetize", "summarise": "summarize", "colourise": "colorize", "capitalise": "capitalize", "capitalised": "titlecase", "capitalized": "titlecase",
            ".gitignore": "gitignore", ".env": "env", "dotenv": "env", "envfile": "env", "user-agent": "useragent", "ua": "useragent", "url-safe": "urlsafe", "query-string": "querystring", "regexp": "regex",
            "content-type": "contenttype", "mimetype": "mime", "c#": "csharp", "ts": "typescript", "js": "javascript", "golang": "go", "py": "python", "tz": "timezone", "json-schema": "jsonschema",
            "placeholer": "placeholder", "rot-13": "rot13", "e-mail": "email", "e-mails": "email", "placehodler": "placeholder", "epoc": "epoch", "cronjob": "cron", "crontab": "cron", "cronjobs": "cron", "adress": "address", "adresses": "address", "addresses": "address",
            "dupes": "duplicate", "duplicated": "duplicate", "companies": "company", "countries": "country", "cities": "city", "currencies": "currency", "utc": "utc", "&": "and", "+": "and", "→": "to", "->": "to", "=>": "to",
        ]
        static let misspelt: Set<String> = Set("""
            hsh hahs hsah haash chmd chomd pasword passwrod pssword passord paswword guuid uudi uiid jason jsno josn jsn ymal yamel xlm cvs fromat formt foramt covnert conver convet covert converty deocde decod dcode endcode enocde encod lorum loerm ipsom hexidecimal \
            timestmap timestap timstamp bas64 bse64 base46 sha265 sah256 barcod genrate generat genarate valdiate validte minfy prettyfy prettifiy beutify upercase placeholer placehodler epoc adress adresses
            """.split(whereSeparator: \.isWhitespace).map(String.init))
        /// Nouns whose plural means the same to every rule. ("lines", "words" and "keys" have their own meanings.)
        private static let singular: Set<String> = [
            "ulid", "nanoid", "objectid", "password", "passphrase", "pin", "token", "secret", "paragraph", "sentence", "email", "user", "person", "customer", "name", "phone", "address", "iban", "uuid",
            "character", "char", "digit", "byte", "bit", "barcode", "timestamp", "placeholder", "image", "permission", "tint", "shade", "dash", "hyphen", "brace", "symbol", "record", "row", "company", "card",
            "number", "template", "duplicate", "hash", "price", "slug", "url", "ip", "identifier", "id", "username", "product", "order", "date", "job", "country", "entity",
        ]

        private mutating func normalise() {
            for i in words.indices where !words[i].isData {
                let t = words[i].text
                // "9am + 2 hours" is a sum; "letters + digits" a list.
                if t == "+", i + 2 < words.count, words[i + 1].number != nil || words[i + 1].text.contains("."), Moment.isUnit(words[i + 2].text) { continue }
                if let known = Self.spelling[t] { words[i].text = known; if Self.misspelt.contains(t) { words[i].mended = (t, known) } } else if t.count > 2, t.hasSuffix("s"), Self.singular.contains(String(t.dropLast())) { words[i].text = String(t.dropLast()) }
                else if t == "dashes" || t == "hashes" { words[i].text = String(t.dropLast(2)) }
                else if t == "people" { words[i].text = "person" }
            }
            var out: [Word] = []
            var i = 0
            func merged(_ n: Int, text: String?, number: Int?) -> Word {
                let a = words[i], b = words[i + n - 1]
                return Word(text: text ?? "\(number ?? 0)", range: a.range.lowerBound..<b.range.upperBound, core: a.core.lowerBound..<b.core.upperBound, number: number, colon: b.colon, asks: b.asks, mended: words[i..<(i + n)].compactMap(\.mended).first)
            }
            while i < words.count {
                if let m = Self.compounds.match(words, at: i) {
                    out.append(merged(m.length, text: m.meaning, number: nil)); i += m.length
                } else if let m = Self.numbers.match(words, at: i) {
                    var n = m.meaning
                    var length = m.length
                    // "twenty five"
                    if (20...90).contains(n), n % 10 == 0, let unit = Self.numbers.match(words, at: i + length), unit.meaning < 10 { n += unit.meaning; length += unit.length }
                    out.append(merged(length, text: nil, number: n)); i += length
                } else { out.append(words[i]); i += 1 }
            }
            words = out
        }
    }

    // MARK: - Showing data in a title

    /// The data as a title can show it: one line, in quotes, about 28 characters.
    static func quote(_ data: some StringProtocol) -> String {
        let start = data.prefix(60).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let short = start.count > 28 ? String(start.prefix(27)).trimmingCharacters(in: .whitespaces) + "…" : start + (data.prefix(61).count > 60 ? "…" : "")
        return "“\(short)”"
    }
}

// MARK: - Places

extension SmartBox {

    /// City, country and abbreviation → IANA time zone.
    enum Places {
        /// What people call places, where that is not the IANA name itself. Countries with several zones get the one of
        /// their largest city.
        private static let table: [String: String] = {
            let rows: [(String, String)] = [
                ("UTC", "utc|gmt|z|zulu|zulu time|greenwich|universal time|coordinated universal time"),
                ("America/New_York", "new york|nyc|ny|new york city|est|edt|et|eastern|eastern time|us east|us east coast|east coast|boston|washington|washington dc|dc|miami|atlanta|philadelphia|usa|us|united states|america|orlando|charlotte|baltimore|pittsburgh|cleveland"),
                ("America/Chicago", "chicago|cst|cdt|ct|central|central time|texas|dallas|houston|austin|san antonio|minneapolis|new orleans|st louis|kansas city|nashville|memphis|milwaukee"),
                ("America/Denver", "denver|mst|mdt|mt|mountain|mountain time|salt lake city|colorado|utah|boulder"),
                ("America/Phoenix", "phoenix|arizona"),
                ("America/Los_Angeles", "los angeles|la|pst|pdt|pt|pacific|pacific time|california|san francisco|sf|seattle|portland|san diego|san jose|silicon valley|las vegas|us west|us west coast|west coast|palo alto|cupertino|oakland|sacramento"),
                ("America/Anchorage", "alaska|akst"), ("Pacific/Honolulu", "hawaii|hst"),
                ("America/Toronto", "canada|ottawa|montreal|quebec"), ("America/Vancouver", "vancouver|british columbia"), ("America/Edmonton", "calgary|alberta"), ("America/Halifax", "atlantic|nova scotia"),
                ("America/Mexico_City", "mexico"), ("America/Sao_Paulo", "brazil|rio|rio de janeiro|brasilia"), ("America/Argentina/Buenos_Aires", "argentina"), ("America/Santiago", "chile"),
                ("America/Bogota", "colombia|medellin"), ("America/Lima", "peru"), ("America/Caracas", "venezuela"),
                ("Europe/London", "uk|united kingdom|great britain|britain|england|bst|scotland|wales|manchester|edinburgh|birmingham|glasgow|leeds|bristol|liverpool|cardiff|cambridge|oxford|british time|uk time"),
                ("Europe/Dublin", "ireland|cork"), ("Europe/Lisbon", "portugal|porto|wet"), ("Europe/Madrid", "spain|barcelona|valencia|seville|malaga"), ("Europe/Paris", "france|lyon|marseille|nice|toulouse|cet|cest|central european time"),
                ("Europe/Berlin", "germany|munich|hamburg|frankfurt|cologne|stuttgart|dusseldorf|leipzig"), ("Europe/Amsterdam", "netherlands|holland|rotterdam|the hague|utrecht|the netherlands"),
                ("Europe/Brussels", "belgium|antwerp"), ("Europe/Zurich", "switzerland|geneva|basel|bern"), ("Europe/Vienna", "austria"), ("Europe/Rome", "italy|milan|naples|turin|florence|venice"),
                ("Europe/Stockholm", "sweden|gothenburg|malmo"), ("Europe/Oslo", "norway|bergen"), ("Europe/Copenhagen", "denmark"), ("Europe/Helsinki", "finland|eet|eest"), ("Europe/Warsaw", "poland|krakow|wroclaw|gdansk"),
                ("Europe/Prague", "czechia|czech republic|brno"), ("Europe/Budapest", "hungary"), ("Europe/Bucharest", "romania|cluj"), ("Europe/Sofia", "bulgaria"), ("Europe/Athens", "greece|thessaloniki"),
                ("Europe/Kiev", "kyiv|ukraine|lviv|kiev"), ("Europe/Istanbul", "turkey|ankara|turkiye"), ("Europe/Moscow", "russia|st petersburg|msk"), ("Europe/Belgrade", "serbia"), ("Europe/Zagreb", "croatia"), ("Atlantic/Reykjavik", "iceland|reykjavik"),
                ("Europe/Tallinn", "estonia"), ("Europe/Riga", "latvia"), ("Europe/Vilnius", "lithuania"),
                ("Asia/Kolkata", "india|ist|mumbai|delhi|new delhi|bangalore|bengaluru|chennai|hyderabad|kolkata|calcutta|pune|ahmedabad|bombay"), ("Asia/Karachi", "pakistan|lahore|islamabad|pkt"), ("Asia/Dhaka", "bangladesh"),
                ("Asia/Colombo", "sri lanka"), ("Asia/Kathmandu", "nepal"), ("Asia/Dubai", "uae|abu dhabi|emirates|united arab emirates"), ("Asia/Riyadh", "saudi arabia|saudi|jeddah"), ("Asia/Qatar", "doha"),
                ("Asia/Jerusalem", "israel|tel aviv"), ("Asia/Tehran", "iran"), ("Asia/Bangkok", "thailand"), ("Asia/Ho_Chi_Minh", "vietnam|hanoi|saigon"), ("Asia/Jakarta", "indonesia"), ("Asia/Kuala_Lumpur", "malaysia"),
                ("Asia/Singapore", "sgt"), ("Asia/Manila", "philippines"), ("Asia/Hong_Kong", "hkt|hk"), ("Asia/Shanghai", "china|beijing|shenzhen|guangzhou|hangzhou|chengdu"), ("Asia/Taipei", "taiwan"),
                ("Asia/Seoul", "korea|south korea|kst"), ("Asia/Tokyo", "japan|jst|osaka|kyoto|yokohama|tokio"),
                ("Australia/Sydney", "australia|canberra|aest|aedt"), ("Australia/Perth", "awst|western australia"), ("Pacific/Auckland", "new zealand|nz|nzst|nzdt|wellington|christchurch"),
                ("Africa/Cairo", "egypt"), ("Africa/Johannesburg", "south africa|cape town|sast|durban|pretoria"), ("Africa/Lagos", "nigeria|abuja"), ("Africa/Nairobi", "kenya|eat"), ("Africa/Casablanca", "morocco"), ("Africa/Accra", "ghana"),
            ]
            var out: [String: String] = [:]
            for id in TimeZone.knownTimeZoneIdentifiers {
                guard let city = id.split(separator: "/").last, id.contains("/") else { continue }
                out[city.replacingOccurrences(of: "_", with: " ").lowercased()] = id
                out[id.lowercased()] = id
            }
            for (id, names) in rows { for name in names.split(separator: "|") { out[String(name)] = id } }
            return out
        }()

        private static let acronyms: Set<String> = ["utc", "gmt", "uk", "us", "usa", "nyc", "ny", "la", "sf", "dc", "uae", "hk", "nz", "est", "edt", "et", "cst", "cdt", "ct", "mst", "mdt", "mt", "pst", "pdt", "pt",
                                                    "bst", "cet", "cest", "eet", "eest", "wet", "ist", "pkt", "sgt", "hkt", "kst", "jst", "aest", "aedt", "awst", "nzst", "nzdt", "sast", "msk", "hst", "akst", "eat", "z"]
        /// Clear enough to be a zone without "in" before it: "15:00 utc".
        static func isAbbreviation(_ word: String) -> Bool { acronyms.contains(word) && word.count >= 2 && !["us", "la", "pt", "et", "mt", "ct", "eat", "wet", "ist"].contains(word) || word == "ist" }

        /// The place that starts at word `i`: its zone, its name as a title shows it, and how many words it takes.
        static func match(_ words: [Word], at i: Int) -> (zone: String, name: String, length: Int)? {
            for n in stride(from: min(4, words.count - i), through: 1, by: -1) {
                let part = words[i..<(i + n)]
                guard !part.contains(where: \.isData) else { continue }
                let typed = part.map(\.text).joined(separator: " ")
                let key = typed.allSatisfy(\.isASCII) ? typed : typed.folding(options: .diacriticInsensitive, locale: nil)
                guard let zone = table[key] else { continue }
                return (zone, name(typed), n)
            }
            return nil
        }

        static func name(_ typed: String) -> String {
            if typed.contains("/") { return typed.split(separator: "/").last.map { name($0.replacingOccurrences(of: "_", with: " ")) } ?? typed }
            return typed.split(separator: " ").map { w in
                acronyms.contains(String(w)) ? w.uppercased() : ["of", "de", "and"].contains(w) ? String(w) : w.prefix(1).uppercased() + w.dropFirst()
            }.joined(separator: " ")
        }
    }
}

// MARK: - Suggestions

extension SmartBox {
    /// Complete requests that go on from what is typed so far, each of which runs as it stands. With nothing typed, a
    /// fixed and varied set, so the list does not change under someone's eyes.
    ///
    /// What was typed is kept as it was typed: "Give me 5 u" → "Give me 5 uuids".
    public static func suggestions(for prefix: String, limit: Int = 6) -> [String] {
        let typed = String(prefix.drop(while: \.isWhitespace))
        guard limit > 0, typed.utf8.count <= 60, !typed.contains(where: \.isNewline) else { return [] }
        if typed.isEmpty { return examples.prefix(limit).map(\.text) }

        // "give me a ", "can you ": courtesies stay, and what comes after them is completed.
        let low = typed.lowercased()
        let lead = leads.first { low.hasPrefix($0) } ?? ""
        let rest = String(typed.dropFirst(lead.count))
        var found: [String] = []
        func add(_ s: String) { if s.lowercased() != low.trimmingCharacters(in: .whitespaces), !found.contains(s) { found.append(s) } }

        let fits = examples.filter { lead.isEmpty || $0.isThing }
        // A number of one's own: "7 u" → "7 uuids". A bare number may be the start of something longer, so it comes later.
        let digits = rest.prefix(while: \.isASCIIDigit)
        let after = rest.dropFirst(digits.count).lowercased()
        func numbered() {
            guard let n = Int(digits), (1...99).contains(n) else { return }
            for e in fits { if let tail = e.afterNumber, tail.lowercased().hasPrefix(after) { add(typed + tail.dropFirst(after.count)) } }
        }
        if !after.isEmpty { numbered() }
        for e in examples where e.text.lowercased().hasPrefix(low) { add(typed + e.text.dropFirst(typed.count)) }
        numbered()
        if !lead.isEmpty { for e in fits where e.text.lowercased().hasPrefix(rest.lowercased()) { add(typed + e.text.dropFirst(rest.count)) } }
        // Words from anywhere in a request, in order: "tok" → "what time is it in tokyo".
        let words = rest.lowercased().split(whereSeparator: \.isWhitespace)
        if found.count < limit, let last = words.last, last.count >= 2 {
            for e in fits {
                var left = words[...]
                for w in e.text.lowercased().split(whereSeparator: { $0.isWhitespace || $0 == "/" }) { if let next = left.first, w.hasPrefix(next) { left = left.dropFirst() } }
                if left.isEmpty { add(String(typed.prefix(lead.count)) + e.text) }
            }
        }
        return Array(found.prefix(limit))
    }

    /// Every request `suggestions` can offer, for the tests.
    static var allSuggestions: [String] { examples.map(\.text) }

    /// Longest first, so "give me a " is not read as "give me ".
    static let leads: [String] = ["can you give me ", "could you give me ", "please give me ", "give me ", "i need ", "i want ", "i'd like ", "get me ", "make me ", "generate ", "create ", "please "].sorted { $0.count > $1.count }

    private struct Example: Sendable {
        let text: String
        /// Something that can be asked for: "give me" fits before it.
        let isThing: Bool
        /// The rest of the text when any small number may stand first.
        let afterNumber: String?

        /// `+` in front marks a thing; `#` after that, a number that can be changed.
        init(_ row: String) {
            var row = row[...]
            isThing = row.first == "+"
            if isThing { row = row.dropFirst() }
            let free = row.first == "#"
            if free { row = row.dropFirst() }
            text = String(row)
            afterNumber = free ? String(row.drop(while: \.isASCIIDigit)) : nil
        }
    }

    /// The first ones are what an empty box shows: one of each kind of thing it can do.
    private static let examples: [Example] = [
        "+#2 uuids", "what time is it in tokyo", "+a password 20 characters long", "sha256 hello", "255 in hex", "qr code for https://example.com",
        "10 MB in bytes", "convert #3D7BFF to oklch", "cron for weekdays at 9am", "json to yaml {\"name\": \"Ada\"}", "+#10 fake users as csv", "how many ips in 10.0.0.0/22",
        // Making things
        "+#5 uuid v7", "uuid without dashes", "uuid v7", "+#3 ulids", "ulid", "nanoid", "password without symbols", "+passphrase with 5 words", "+#6 digit pin", "random 32 byte hex key", "random string of 24 characters",
        "+#3 paragraphs of lorem ipsum", "+some placeholder text", "placeholder image 800x600", "+a fake email", "test credit card numbers", "gitignore for node and swift", "+an rsa key", "+an ssh key", "+a pkce pair",
        // Time
        "what time is it", "time in new york", "current time in utc", "unix time now", "1700000000 in new york", "when is 1700000000", "how long until friday", "two weeks from now", "in 2 hours", "tomorrow at 9am", "next friday", "unix time for 1 jan 2027", "days until christmas", "what day is 25 december 2026",
        // Values
        "0xff to decimal", "convert 1010 from binary", "how many bytes is 2gib", "#16px in rem", "#90 minutes in seconds", "how many seconds in a day", "what colour is rgb(61, 123, 255)", "hex to rgb #3D7BFF",
        "explain this cron */5 * * * *", "every 5 minutes cron", "what does chmod 755 mean", "755 permissions", "subnet 192.168.1.0/24", "is 10.0.0.5 in 10.0.0.0/22", "what does 404 mean", "http status 418", "mime type for .webp", "1.2.3 vs 1.10.0", "does 1.4.2 satisfy ^1.2.0",
        // Text
        "hash hello with sha256", "md5 of hello", "bcrypt hash of hunter2", "base64 encode hello", "decode aGVsbG8= from base64", "url encode hello world", "url decode hello%20world", "escape this for sql: it's", "title case the quick brown fox", "uppercase hello", "slug for My Blog Post", "helloWorld to snake case",
        "count the words in the quick brown fox", "sort these: pear, apple, fig", "barcode for 5901234123457", "diff \"kitten\" and \"sitting\"", "compare two texts", "compare 1.2.3 and 1.10.0",
        // Documents
        "format this json {\"b\": 1, \"a\": 2}", "minify this json {\"a\": 1}", "sort the keys of {\"b\": 1, \"a\": 2}", "json to csv [{\"a\": 1, \"b\": 2}]", "json to toml {\"a\": 1}", "typescript interface for {\"id\": 1}", "format this sql: select * from users where id = 1", "convert this markdown to html: # Hello",
    ].map(Example.init)
}

private extension Character { var isASCIIDigit: Bool { isASCII && isNumber } }
