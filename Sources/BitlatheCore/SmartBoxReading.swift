import Foundation

/// Finding the request in what was typed. Most start with it; it may also come after its data, on the last line or at
/// the end of the only one, and it may have a slip in the word that matters.
extension SmartBox {

    typealias Reading = (command: Command?, intent: Intent?)

    /// The request in `text`, wherever it stands. Each way of reading is tried only when the ones before found nothing.
    static func reading(of text: String, tools: [String: AnyTool]) -> Reading? {
        if let r = understood(text, tools: tools) {
            // "base64 decdoe aGk=": a request, but not to encode a misspelt "decode".
            if let i = r.intent, let word = i.data.split(whereSeparator: \.isWhitespace).first?.lowercased(), i.data.count > word.count, word != "decode", word != "encode", !real.contains(word),
               // … nor "lower case tihs: HI" to work on "tihs: HI".
               ["decode", "encode"].contains(where: { slip(word, $0) != nil }) || word.hasSuffix(":") && ["this", "these", "text", "string"].contains(where: { $0.sorted() == word.dropLast().sorted() && $0 != word.dropLast() }),
               let better = respelled(text, tools: tools) { return better }
            return noted(r, in: text)
        }
        return respelled(text, tools: tools)
    }

    private static func understood(_ text: String, tools: [String: AnyTool]) -> Reading? {
        switch several(text, tools: tools) {
        case .done(let i): return (nil, i)
        case .refused: return nil
        case .no: break
        }
        if let r = inCapitals(text, tools: tools) ?? quotesInside(text, tools: tools) ?? pastItsName(text, tools: tools) { return r }
        for read in [forward(text, tools: tools), afterItsData(text, tools: tools), pointed(text, tools: tools), loosely(text, tools: tools)] {
            if let read { return leavesOut(read, of: text) ? nil : read }
        }
        return nil
    }

    /// "escape the quotes: say "hi"": the colon marks where the data starts, and the quotes are part of it.
    private static func quotesInside(_ text: String, tools: [String: AnyTool]) -> Reading? {
        guard text.utf8.count <= 4000, !text.contains(where: \.isNewline), let colon = text.prefix(160).range(of: ": ") else { return nil }
        let head = text[..<colon.lowerBound], data = text[colon.upperBound...].trimmingCharacters(in: .whitespaces)
        guard let first = data.first, first.isLetter || first.isNumber, data.contains("\""), !head.contains("\""), head.split(separator: " ").count <= 8 else { return nil }
        let named = head.replacing(/(?i)\s+(?:the|all the|any)\s+(?:double |single )?quotes?(?:\s+in(?:\s+(?:this|here|it))?)?$/, with: " this")
        guard let r = forward(named + ":\n" + data, tools: tools), r.intent?.data == data else { return nil }
        return r
    }

    /// "md5 of hello in uppercase": the hash is in capitals, and the text is "hello".
    private static func inCapitals(_ text: String, tools: [String: AnyTool]) -> Reading? {
        guard text.utf8.count <= 400, let m = text.wholeMatch(of: /(?i)(.+\S)\s+in\s+(?:uppercase|upper case|capitals|caps)\s*/), let i = forward(String(m.1), tools: tools)?.intent, i.data.count < 200,
              let a = i.actions.first, a.tool.id == "hash.generate", a.then == nil, a.options["algorithm"] != nil else { return nil }
        var options = a.options
        options["uppercase"] = .bool(true)
        return requested(a.tool, options, input: i.data, title: a.title, headline: a.headline.map { $0 + ", in capitals" }, reason: a.reason, confidence: a.confidence).map { (nil, Intent(name: i.name, data: i.data, actions: [$0], isExact: i.isExact)) }
    }

    /// "sort these but not the header", "encode only the first word: …": a condition no rule has read ends up in front of
    /// the data. Every word of a request has to count, so this is not an answer.
    private static func leavesOut(_ r: Reading, of text: String) -> Bool {
        guard let data = r.intent?.data, !data.isEmpty, let start = text.range(of: data)?.lowerBound ?? text.range(of: data.prefix(40))?.lowerBound, start > text.startIndex else { return false }
        let before = text[..<start]
        // On a line of its own, after a colon or in quotes: marked as data by whoever wrote it.
        guard !before.contains(where: \.isNewline), let last = before.last(where: { !$0.isWhitespace }), !":\"'“‘`=>".contains(last) else { return false }
        let line = data.prefix(300).prefix { !$0.isNewline }
        func has(_ s: Substring, _ words: Set<String>) -> Bool { s.lowercased().split { !$0.isLetter && $0 != "'" }.contains { words.contains(String($0)) } }
        let limits: Set<String> = ["only", "except", "excluding", "ignoring", "unless", "but", "without", "everything", "anything", "just"]
        if let colon = line.range(of: ":"), line[colon.upperBound...].contains(where: { !$0.isWhitespace }) || data.count > line.count {
            let head = line[..<colon.lowerBound]
            if head.split(separator: " ").count <= 9, has(head, limits), !head.contains(where: { "{[<\"=/".contains($0) }) { return true }
        }
        if data.count > line.count, line.split(separator: " ").count <= 9, has(line.split(separator: " ").first ?? "", limits) { return true }
        return line.firstMatch(of: /(?i)\s(?:but\s+(?:only|not|keep|leave|without)|except\s+(?:for|the|that)|excluding\s+the|ignoring\s+(?:the|case))\b/) != nil && line.split(separator: " ").count <= 14
    }

    /// "sha256 of this file name: report.pdf", "url encode a plus sign: +": the words before the colon only name the data.
    private static func pastItsName(_ text: String, tools: [String: AnyTool]) -> Reading? {
        guard text.utf8.count <= 4000, !text.contains(where: \.isNewline), let r = text.prefix(160).range(of: ": "), let m = text[..<r.lowerBound].firstMatch(of: /^(\S.*?)\s+(?:a|an|the|this|my|these|our|following)(?:\s+[a-zA-Z'-]+){1,4}$/), let lead = Sentence(String(m.1)), lead.words.count <= 6,
              !["on", "in", "at", "by", "with", "from", "near", "under", "over"].contains(lead.words.last?.text) else { return nil }
        guard forward(String(text), tools: tools).map({ $0.intent.map { ($0.data.contains(": ") || $0.data.hasSuffix(":")) && $0.data.count > text[r.upperBound...].count } ?? false }) ?? true else { return nil }
        guard let found = forward(m.1 + ": " + text[r.upperBound...], tools: tools), found.intent?.data == text[r.upperBound...].trimmingCharacters(in: .whitespaces) else { return nil }
        return found
    }

    /// The common misspellings are in the word lists; the answer says how one was read all the same.
    private static func noted(_ r: Reading, in text: String) -> Reading {
        guard let end = lineEnd(of: text, within: 400) else { return r }
        let line = text[..<end]
        guard let sentence = Sentence(String(line)) else { return r }
        let fixed = sentence.words.compactMap(\.mended).filter { !(r.intent?.data.contains($0.typed) ?? false) }
        return fixed.isEmpty ? r : corrected(r, fixed.map(\.read))
    }

    /// Says beside the answer what was read, and nothing about it on answers that need no such note.
    private static func corrected(_ r: Reading, _ words: [String]) -> Reading {
        let note = "Read as " + words.map { "“\($0)”" }.joined(separator: words.count == 2 ? " and " : ", ")
        func mark(_ a: Action) -> Action { var a = a; if a.options["inputMode"]?.stringValue != "repair" { a.reason = note }; a.correction = note; return a }
        return (r.command.map { Command(name: $0.name, actions: $0.actions.map(mark), isExact: $0.isExact) }, r.intent.map { Intent(name: $0.name, data: $0.data, actions: $0.actions.map(mark), isExact: $0.isExact) })
    }

    /// The request first and its data after it, or no data at all. With `whole`, every word of the first line has to
    /// belong to the request: the line was picked because it might be one.
    static func forward(_ text: String, tools: [String: AnyTool], whole: Bool = false) -> Reading? {
        if let c = pattern(in: text, tools: tools) { return c.data == Kit.nothing ? (Command(name: c.name, actions: c.actions, isExact: true), nil) : (nil, c) }
        if let i = quotedTexts(in: text, tools: tools) { return (nil, i) }
        guard let sentence = Sentence(text) else { return nil }
        if let c = Command.parse(sentence, tools: tools) { return (c, nil) }
        if let r = Asked(sentence: sentence, tools: tools).parse(), !whole || r.intent.map({ sentence.source.hasSuffix($0.data) && sentence.body != nil }) ?? true { return r }
        if !whole, let i = pair(in: sentence, tools: tools) { return (nil, i) }
        return Intent.parse(sentence, tools: tools, whole: whole).map { (nil, $0) }
    }

    // MARK: The request after its data

    /// The last line of a text, when it could be what someone typed under the data they pasted: a few plain words, not a
    /// list item, a comment or a key. The rest is the data.
    static func lastLine(of text: String) -> (line: String, above: String)? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let end = t.utf8.lastIndex(of: 10) else { return nil }
        let line = t[t.index(after: end)...].trimmingCharacters(in: .whitespaces), above = t[..<end].trimmingCharacters(in: .newlines)
        guard (2...120).contains(line.utf8.count), !above.isEmpty, let first = line.first, first.isLetter, !line.contains(where: { "{}<>;=\\".contains($0) }), t[t.index(after: end)] != " ", t[t.index(after: end)] != "\t" else { return nil }
        return (line, above)
    }

    private static func afterItsData(_ text: String, tools: [String: AnyTool]) -> Reading? {
        guard text.utf8.count <= 500_000 else { return nil }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let (line, above) = lastLine(of: t) {
            guard let said = Sentence(line), !said.words.contains(where: \.colon), !isLoneName(said) else { return nil }
            guard !endsWithInstruction(above) else { return nil }
            let apart = above.last?.isNewline == true || t.dropLast(line.count).hasSuffix("\n\n")
            // Under a blank line it could be the body of a message, unless it points at the data or the data is plainly that.
            if apart, !said.isPolite, !Intent.points(said) {
                let native = tools.values.filter { $0.io.input == .text && $0.kind == .native }
                guard (DetectionEngine.detect(above, tools: native).best?.score.confidence ?? 0) >= 0.7 else { return nil }
            }
            return forward(line + "\n" + above, tools: tools, whole: true)
        }
        // On one line: `aGkgdGhlcmU= unbase64 this`. The data is one piece that is clearly not a word of the sentence.
        guard !t.contains(where: \.isNewline), t.utf8.count <= 4000, let cut = firstPiece(of: t) else { return nil }
        let data = String(t[..<cut]).trimmingCharacters(in: CharacterSet(charactersIn: " ,:")), rest = t[cut...].trimmingCharacters(in: .whitespaces)
        guard !rest.isEmpty, rest.first?.isLetter == true, let said = Sentence(rest), said.words.count <= 14, !isLoneName(said) else { return nil }
        guard let r = forward(rest + "\n" + data, tools: tools, whole: true) else { return nil }
        // "http://… look at this" is said to a colleague.
        if r.intent?.name == "tool", !said.isQuestion { return nil }
        return r
    }

    /// "format dates / sort lines / remove duplicates" is a list of things to do, and so is a list of names.
    static func endsWithInstruction(_ above: String) -> Bool {
        let previous = above.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
        return Sentence(previous.trimmingCharacters(in: CharacterSet(charactersIn: "-*•# "))).map(Intent.isInstruction) ?? false
    }

    /// "sort", "md5", "json" by themselves are words in a list more often than a request about the list.
    private static func isLoneName(_ s: Sentence) -> Bool {
        guard s.words.count == 1, let w = s.words.first else { return false }
        return !["minify", "prettify", "beautify", "uppercase", "lowercase", "titlecase", "dedupe", "deduplicate", "unescape", "decode", "alphabetize", "reformat", "slugify", "minified", "prettified"].contains(w.text)
    }

    /// Where the first piece of a line ends, if that piece is data: a bracketed block, or one word that is no word.
    private static func firstPiece(of t: String) -> String.Index? {
        guard let first = t.first else { return nil }
        if "{[<".contains(first) {
            let close: Character = first == "{" ? "}" : first == "[" ? "]" : ">"
            guard let end = t.lastIndex(of: close) else { return nil }
            return t.index(after: end)
        }
        guard let space = t.firstIndex(where: \.isWhitespace) else { return nil }
        let word = t[..<space]
        let bare = word.trimmingCharacters(in: .punctuationCharacters)
        let isPlain = bare.allSatisfy { $0.isLetter || $0 == "'" || $0 == "’" || $0 == "-" } && (bare.dropFirst().allSatisfy { !$0.isUppercase } || bare == bare.uppercased())
        return word.count < 3 || isPlain && !word.hasSuffix("=") && !word.hasPrefix("&") ? nil : space
    }

    // MARK: "Someone sent me 1700000000, when's that?"

    private static let pointing = Lexicon<Bool>([
        ("what|when is|was this|that|it", true), ("what|whats|whens this|that|it", true), ("what does|do this|that|it|these mean|say|contain", true), ("what this|that|it means|is|says", true), ("any idea|ideas what this|that|it is", true), ("what am i looking at", true), ("what is this|that thing|string|value|number|code|id", true), ("what is hiding|hidden|inside|in|within? in|inside|within? this|that|the? token|thing|string|value|blob|jwt|one", true),
    ])

    /// A sentence around one unmistakable piece of data that ends, or starts, by asking what that is.
    private static func pointed(_ text: String, tools: [String: AnyTool]) -> Reading? {
        guard text.utf8.count <= 4000, !text.contains(where: \.isNewline) else { return nil }
        let pieces = text.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ",;:?!.\"'()“”")) }.filter { !$0.isEmpty }
        guard (3...24).contains(pieces.count), let sentence = Sentence(text) else { return nil }
        let w = sentence.words
        guard let start = (0..<w.count).first(where: { i in Self.pointing.match(w, at: i).map { i + $0.length == w.count || i == 0 && (w[$0.length - 1].asks || $0.length >= 4 && $0.length == w.count - 1) } ?? false }), start > 0 || w.count > 3 else { return nil }
        let native = tools.values.filter { $0.io.input == .text && !$0.sideEffects && $0.kind == .native && $0.id != "url.parse" && $0.id != "text.case" }
        let found = pieces.filter { p in p.contains(where: { !$0.isLetter }) || p.count > 20 }.compactMap { p in
            DetectionEngine.detect(p, tools: native).best.flatMap { $0.score.confidence >= 0.75 ? (p, $0) : nil }
        }
        guard found.count == 1, let (data, best) = found.first else { return nil }
        guard let a = requested(best.tool, best.score.options, input: data, title: best.tool.name, headline: formatName(for: best), reason: "The part of the sentence you asked about", confidence: 0.95) else { return nil }
        return (nil, Intent(name: "tool", data: data, actions: [a], isExact: false))
    }

    // MARK: Two texts on one line

    /// "diff these two: foo bar vs foo baz", "compare these: cat | car".
    private static func pair(in s: Sentence, tools: [String: AnyTool]) -> Intent? {
        guard s.body == nil, !s.truncated, let first = s.words.first?.text, ["compare", "diff", "difference", "differences", "what", "spot", "find", "show"].contains(first) else { return nil }
        var i = 0, said = false, points = false
        while i < s.words.count, let m = Intent.comparing.match(s.words, at: i) {
            said = said || m.meaning; i += m.length
            points = points || s.words[(i - m.length)..<i].contains { ["these", "this", "two", "2", "strings", "texts", "following", "here"].contains($0.text) }
            if s.words[i - 1].colon { break }
        }
        guard said, i < s.words.count else { return nil }
        let marked = s.words[i - 1].colon, isDiff = first == "diff"
        let rest = String(s.source[s.words[i].range.lowerBound..<s.words[s.words.count - 1].core.upperBound])
        func halves(_ separators: [String]) -> (String, String)? {
            for sep in separators {
                let parts = rest.components(separatedBy: sep)
                guard parts.count == 2 else { continue }
                let (a, b) = (parts[0].trimmingCharacters(in: CharacterSet(charactersIn: " ,")), parts[1].trimmingCharacters(in: .whitespaces))
                if !a.isEmpty, !b.isEmpty { return (a, b) }
            }
            return nil
        }
        var found = halves([" vs. ", " vs ", " versus ", " -> ", " → ", " => ", " | "])
        if let f = found, !marked {
            // "compare Postgres vs MySQL" is about databases, "diff looks good vs main" about a branch.
            let a = f.0.split(separator: " "), b = f.1.split(separator: " ")
            guard isDiff, a.count == 1 && b.count == 1 || !Set(a).isDisjoint(with: b) else { return nil }
        }
        if found == nil, marked, points || isDiff { found = halves([" / ", " and ", " with ", ", "]) }
        guard let (a, b) = found else { return nil }
        return compared(a, b, tools: tools)
    }

    /// `compare "…" and "…"` with line breaks inside the quotes, which a sentence, read by the line, cannot hold.
    private static func quotedTexts(in text: String, tools: [String: AnyTool]) -> Intent? {
        guard text.utf8.count <= 500_000, let open = text.utf8.prefix(120).firstIndex(where: { $0 == UInt8(ascii: "\"") || $0 == UInt8(ascii: "`") || $0 == 0xE2 }), text.utf8[open...].contains(10),
              let quote = text[open...].first, let close = ["\"": "\"", "`": "`", "“": "”"][String(quote)], let lead = Sentence(String(text[..<open])), lead.body == nil else { return nil }
        var i = 0, said = false
        while i < lead.words.count { guard let m = Intent.comparing.match(lead.words, at: i) else { return nil }; said = said || m.meaning; i += m.length }
        let rest = text[text.index(after: open)...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard said, rest.hasSuffix(close), let regex = try? NSRegularExpression(pattern: "\(close)\\s+(?:(?:and|with|to|vs\\.?|against|versus)\\s+)?\(quote)", options: .caseInsensitive) else { return nil }
        // Quotes inside the texts could make a second place to cut, and then nobody knows which was meant.
        let cuts = regex.matches(in: rest, range: NSRange(rest.startIndex..., in: rest))
        guard cuts.count == 1, let cut = Range(cuts[0].range, in: rest) else { return nil }
        let a = String(rest[..<cut.lowerBound]), b = String(rest[cut.upperBound...].dropLast())
        return a.isEmpty || b.isEmpty ? nil : compared(a, b, tools: tools)
    }

    private static func compared(_ a: String, _ b: String, tools: [String: AnyTool]) -> Intent? {
        let lines = a.contains(where: \.isNewline) || b.contains(where: \.isNewline), short = !lines && a.count + b.count < 24
        return requested(tools["text.diff"], lines ? [:] : ["granularity": .string("word")], input: a, title: "Compare", headline: short ? "\(quote(a)) and \(quote(b)) compared" : "Two texts compared", reason: "Side by side, with the differences marked",
                         confidence: 0.97, opens: true, second: b).map { Intent(name: "compare", data: a, actions: [$0]) }
    }

    /// Where the first line ends, if it is that short. Counts bytes, so a long document costs nothing.
    private static func lineEnd(of text: String, within limit: Int) -> String.Index? {
        let head = text.utf8.prefix(limit + 1)
        return head.firstIndex(of: 10) ?? (head.count <= limit ? text.endIndex : nil)
    }

    // MARK: Regular expressions

    /// "test regex \d+ against abc123", "does ^\d{4}$ match 2024", "explain regex ^\w+$". Read from the text as typed: a
    /// pattern has brackets, dots and question marks that would not survive being cut into words.
    static func pattern(in text: String, tools: [String: AnyTool]) -> Intent? {
        guard let end = lineEnd(of: text, within: 600), let tool = tools["regex.test"] else { return nil }
        var line = String(text[..<end]).trimmingCharacters(in: .whitespaces)
        let body = text[end...].trimmingCharacters(in: .newlines)
        if let r = line.range(of: "^(please |can you |could you |hey |i want to |help me )+", options: [.regularExpression, .caseInsensitive]) { line = String(line[r.upperBound...]) }
        guard line.range(of: "(?i)\\b(regexp?|regular expression|pattern|match(es)?|find)\\b", options: .regularExpression) != nil else { return nil }

        func result(_ found: (pattern: String, flags: String), on subject: String?, explains: Bool = false) -> Intent? {
            var options: OptionValues = ["pattern": .string(found.pattern)]
            if !found.flags.isEmpty { options["flags"] = .string(found.flags.contains("g") ? found.flags : found.flags + "g") }
            let subject = subject.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            let on = subject.isEmpty ? Kit.nothing : subject
            var a = requested(tool, options, input: on, title: "Regex", headline: explains ? "What \(quote(found.pattern)) matches" : "Matches of \(quote(found.pattern))", reason: "Runs the pattern on your text", confidence: 0.97)
            if explains { a?.answerFact = "Explanation" }
            return a.map { Intent(name: "regex", data: on, actions: [$0]) }
        }
        func groups(_ re: String) -> [String]? {
            guard let r = try? NSRegularExpression(pattern: re, options: [.caseInsensitive]), let m = r.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { return nil }
            return (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: line).map { String(line[$0]) } ?? "" }
        }
        func unasked(_ s: String) -> String { s.hasSuffix("?") ? String(s.dropLast()) : s }

        // "what does the regex … match", "explain regex …"
        if body.isEmpty, let g = groups(#"^(?:what (?:does|is|do)|explain|describe|break down)\s+(?:the |this |my )?(?:regexp?|regular expression|pattern)?:?\s*(\S+?)(?:\s+(?:match|matches|mean|do|find))?\s*\??$"#), let p = strongPattern(g[0]) {
            return result(p, on: nil, explains: true)
        }
        // "does X match Y", with the pattern on either side
        if let g = groups(#"^(?:does|do|did|will|would|check if|check whether|see if|test if|check that|whether|if)\s+(?:the |this )?(?:regexp? |pattern |string |text )?(.+?)\s+match(?:es)?\s+(?:the |this )?(?:regexp? |pattern |string |text )?(.+)$"#) {
            if let p = strongPattern(g[0]) { return result(p, on: unasked(g[1])) }
            if let p = strongPattern(g[1]) ?? strongPattern(unasked(g[1])) { return result(p, on: g[0]) }
        }
        // "find all \d+ in …", "match /\d+/ in …"
        if let g = groups(#"^(?:match|find|find all|find every|test|try|get all)\s+(\S+)\s+(?:in|against|on|over|with)(?::|\s)\s*(.+)$"#), let p = strongPattern(g[0]) { return result(p, on: g[1]) }
        // "test regex … against …", "regex … in …", and with the text on the lines below
        guard let g = groups(#"^(?:(?:test|try|run|check|use|apply|match|evaluate)\s+)?(?:out\s+)?(?:the |this |my |a )?(?:regexp?|regular expression|pattern)(?:\s+test|\s+for me|\s+match(?:es)?)?:?\s+(.+)$"#) else { return nil }
        let tail = g[0]
        if let q = tail.first, "\"'`".contains(q), let close = tail.dropFirst().firstIndex(of: q) {
            let rest = tail[tail.index(after: close)...]
            guard let p = strongPattern(String(tail[tail.index(after: tail.startIndex)..<close]), quoted: true) else { return nil }
            if rest.allSatisfy(\.isWhitespace) { return body.isEmpty ? result(p, on: nil, explains: true) : result(p, on: body) }
            return joined(String(rest)).flatMap { result(p, on: $0) }
        }
        if !body.isEmpty { return strongPattern(tail).flatMap { result($0, on: body) } }
        let space = tail.firstIndex(where: \.isWhitespace) ?? tail.endIndex
        guard let p = strongPattern(String(tail[..<space])) ?? strongPattern(String(tail[..<space].dropLast(tail[..<space].hasSuffix(":") ? 1 : 0))) else { return nil }
        if space == tail.endIndex { return result(p, on: nil, explains: true) }
        return joined(String(tail[space...])).flatMap { result(p, on: $0) }

        /// " against abc" → "abc"
        func joined(_ s: String) -> String? {
            guard let r = s.range(of: "^\\s*(against|on|in|with|over|to|matches|match|for)(:|\\s)\\s*", options: [.regularExpression, .caseInsensitive]) else { return nil }
            let text = String(s[r.upperBound...])
            return text.isEmpty ? nil : text
        }
    }

    /// The pattern in a word, if it is one beyond doubt: it has something only patterns have, and it compiles.
    private static func strongPattern(_ s: String, quoted: Bool = false) -> (pattern: String, flags: String)? {
        var p = s, flags = ""
        if let m = s.wholeMatch(of: /\/(.+)\/([gimsux]*)/) { p = String(m.1); flags = String(m.2) }
        guard !p.isEmpty, p.utf8.count <= 500, quoted || p != s || p.contains(where: { "\\[](){}^$*+?|".contains($0) }), (try? NSRegularExpression(pattern: p)) != nil else { return nil }
        // C:\Users\dan is a folder; "(again)" and "what?" are words with punctuation.
        if p == s, !quoted {
            // "… before you publish the release?" has spaces and a question mark, and nothing else of a pattern.
            if s.contains(where: \.isWhitespace), !s.contains(where: { "\\[]^$*|{".contains($0) }) { return nil }
            if s.range(of: #"^[A-Za-z]:\\|^\([\w ]+\)$|^\[[A-Za-z ]+\]$|^\w+[?*+$]$|^\$\d"#, options: .regularExpression) != nil { return nil }
        }
        return (p, flags)
    }

    // MARK: Slips

    /// The words that name a thing or a job so exactly that one wrong letter still says which.
    private static let named = ["uuid", "ulid", "nanoid", "password", "passphrase", "base64", "base32", "json", "yaml", "toml", "markdown", "timestamp", "lorem", "ipsum", "paragraph", "barcode", "uppercase", "lowercase", "camelcase", "snakecase", "titlecase",
                                "decode", "encode", "convert", "minify", "prettify", "generate", "validate", "unescape", "deduplicate", "duplicate", "sha256", "sha512", "bcrypt", "cron", "regex", "typescript", "javascript", "gzip", "decompress", "placeholder", "gitignore", "certificate", "permission", "querystring", "binary", "decimal", "octal"]
    /// Words one letter away from those that people mean as they are.
    private static let real: Set<String> = ["covert", "convent", "converts", "decoder", "encoder", "decor", "jason", "corn", "crown", "iron", "crow", "permissions", "passports", "passwords", "passes", "generates", "generated", "validated", "decoded", "encoded", "converted", "minified", "octave", "decimate", "decided", "decade",
                                            "yams", "loren", "loram", "lore", "toms", "tomb", "tome", "gems", "zipped", "banana", "minute", "notify", "unify"]

    /// Everyday words of requests. They are close to many others, so only two letters swapped count, or one slip in a long one.
    private static let everyday = ["fix", "hex", "the", "and", "for", "this", "sort", "make", "turn", "into", "with", "from", "lines", "words", "random", "remove", "reverse", "number", "numbers", "character", "characters", "symbol", "symbols", "every", "minute", "minutes", "hour", "hours", "letters", "digits", "comma", "separated", "email",
                                   "address", "format", "compare", "difference", "colour", "alphabetical", "alphabetically", "please", "capital", "capitals", "length", "backwards", "readable", "validate", "checksum", "weekday", "text", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "morning", "evening", "status", "code", "convert"]

    /// Reads the first line again with its misspelt words put right, when nothing understood it as it is.
    private static func respelled(_ text: String, tools: [String: AnyTool]) -> Reading? {
        guard text.utf8.count <= 500_000, let end = lineEnd(of: text, within: 400) else { return nil }
        var line = String(text[..<end])
        var changes: [(String, String)] = []
        for piece in line.split(whereSeparator: \.isWhitespace).prefix(12) {
            let word = piece.trimmingCharacters(in: CharacterSet(charactersIn: ",.:;?!"))
            let typed = word.lowercased()
            guard (3...14).contains(typed.count), typed.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }), typed.contains(where: \.isLetter), !real.contains(typed) else { continue }
            let single = typed.hasSuffix("s") ? String(typed.dropLast()) : typed
            if named.contains(typed) || named.contains(single) || everyday.contains(typed) || everyday.contains(single) || Sentence.misspelt.contains(typed) { continue }
            if typed.count > 3, let best = named.compactMap({ n in slip(single, n).map { (n, $0) } }).min(by: { $0.1 < $1.1 })?.0 {
                changes.append((word, best + (typed.hasSuffix("s") && best.count < typed.count ? "s" : "")))
            } else if let best = everyday.first(where: { n in slip(typed, n) != nil && (n.count >= 8 || n.count >= 6 && n.count != typed.count || n.sorted() == typed.sorted()) }) {
                changes.append((word, best))
            }
        }
        guard (1...3).contains(changes.count) else { return nil }
        for (from, to) in changes { if let r = line.range(of: from) { line.replaceSubrange(r, with: to) } }
        let mended = line + text[end...]
        guard let r = understood(mended, tools: tools) else { return nil }
        // A word the lists already put right ("pasword") is a correction like the others.
        let known = Sentence(String(text[..<end]))?.words.compactMap(\.mended).filter { m in !(r.intent?.data.contains(m.typed) ?? false) }.map(\.read) ?? []
        return corrected(r, changes.map(\.1) + known)
    }

    /// How many slips apart two words are (a letter wrong, missing, extra, or two swapped), when that is few enough.
    private static func slip(_ a: String, _ b: String) -> Int? {
        let most = b.count >= 8 ? 2 : 1
        guard abs(a.count - b.count) <= most, a.first == b.first || a.prefix(2) == String(b.prefix(2).reversed()) else { return nil }
        let x = Array(a), y = Array(b)
        var d = Array(repeating: Array(repeating: 0, count: y.count + 1), count: x.count + 1)
        for i in 0...x.count { d[i][0] = i }
        for j in 0...y.count { d[0][j] = j }
        for i in 1...x.count { for j in 1...y.count {
            d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            if i > 1, j > 1, x[i - 1] == y[j - 2], x[i - 2] == y[j - 1] { d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1) }
        } }
        let n = d[x.count][y.count]
        // Two slips only when they are the right letters in the wrong order: "gerenate", but not "passport" for "password".
        guard n <= most, n < 2 || a.sorted().difference(from: b.sorted()).count <= 2 else { return nil }
        return n
    }
}

extension SmartBox.Intent {
    /// Every word is part of an instruction that could stand by itself.
    static func isInstruction(_ s: SmartBox.Sentence) -> Bool { whole(s).map { $0.canEnd } ?? false }
    /// "this", "these": about something that is there.
    static func points(_ s: SmartBox.Sentence) -> Bool { s.words.contains { ["this", "these", "that", "those", "it", "them", "above"].contains($0.text) } }

    static func whole(_ s: SmartBox.Sentence) -> SmartBox.Order? {
        var order = SmartBox.Order(), i = 0
        while i < s.words.count { guard !s.words[i].isData, let n = order.read(s.words, at: i) else { return nil }; i += n }
        return order
    }

    /// "capitalise every word: …", "make every letter uppercase: …": the words between what to do and the colon that only
    /// say how much of the text it is about.
    static func order(before colon: Int, in s: SmartBox.Sentence) -> SmartBox.Order? {
        let much: Set<String> = ["every", "each", "all", "whole", "entire", "of", "the", "letter", "letters", "word", "words", "character", "first", "single", "in", "on", "line", "lines", "sentence", "here", "it"]
        let head = Array(s.words[...colon])
        guard head.count <= 12, !head.contains(where: \.isData) else { return nil }
        let kept = head.enumerated().filter { i, w in !much.contains(w.text) || w.text == "in" && i + 1 < head.count && !much.contains(head[i + 1].text) }.map(\.element)
        guard kept.count < head.count, !kept.isEmpty else { return nil }
        var order = SmartBox.Order(), i = 0
        while i < kept.count { guard let n = order.read(kept, at: i) else { return nil }; i += n }
        guard order.canEnd, order.style != nil || order.verb == .count else { return nil }
        // "Capital: Paris": one everyday word says too little.
        guard order.isSure || kept.count > 1 else { return nil }
        let said = Set(head.map(\.text))
        if order.style == "title", said.contains("first"), said.isDisjoint(with: ["every", "each", "all"]) { order.style = "sentence" }
        return order
    }
}
