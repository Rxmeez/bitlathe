import Foundation

// Whether a text asks for anything, and which part of it does the asking.
//
// Most text that nobody recognises is simply text: a note, a sentence from an email, a commit message. Handing it to a
// model that must choose a tool gets a tool chosen. So the model is only asked when there is a sign that somebody wants
// something, and silence is the answer whenever that is in doubt.

extension SmartBox.Advisor {

    /// A text read as "do this" and "to that". `body` is empty when the request stands on its own line.
    struct Reading: Equatable {
        var request: String
        var body: String
    }

    /// Nil when nothing in the text asks for anything. With several lines, the first or the last one is the instruction
    /// only if it says so itself; otherwise every line is data, and data is never set aside.
    static func reading(of text: String, tools: [AnyTool]) -> Reading? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let newline = trimmed.firstIndex(of: "\n") else {
            return asks(trimmed) ? Reading(request: trimmed, body: "") : nil
        }
        let first = trimmed[..<newline].trimmingCharacters(in: .whitespaces), rest = trimmed[newline...]
        let below = String(rest).trimmingCharacters(in: .whitespacesAndNewlines)
        // A blank line after the first one is how commit messages and emails are written.
        let isApart = rest.dropFirst().prefix { $0 != "\n" }.allSatisfy(\.isWhitespace)
        if asks(first, over: below, isApart: isApart, tools: tools) { return Reading(request: first, body: below) }
        if let last = trimmed.lastIndex(of: "\n") {
            let line = trimmed[last...].trimmingCharacters(in: .whitespacesAndNewlines), above = trimmed[..<last].trimmingCharacters(in: .whitespacesAndNewlines)
            // People also paste first and say what they want afterwards.
            if !readsAsText(above, tools: tools), !isTaskList(above), isPlain(line), !isNote(line) {
                let isAsking = signs(in: line, overData: true).contains { $0 == .question || $0 == .order || $0 == .wish }, isFormat = (DetectionEngine.detect(above, tools: tools).best?.score.confidence ?? 0) >= 0.6
                // "Sort the recycling" under three other chores is one more of them: under a list, more than the first word
                // has to be about it ("get rid of the dupes").
                let isAboutIt = !remarks(isFormat ? line : line.split(separator: " ").dropFirst().joined(separator: " "), on: above, tools: tools).isEmpty
                // Under a log, code or a stack trace the last line is more of the same, unless it is plainly a question.
                if Detect.shape(above) != nil, !line.hasSuffix("?") { return nil }
                // The end of a list looks like this too, so more is asked of it than of a first line: it has to
                // speak of the data, and a mere remark ("my boss only opens spreadsheets") only counts under a format.
                guard isAsking && (pointsAtData(line) || isAboutIt || SmartBox.looksLikeBrokenJSON(above)) || isAboutIt && line.split(separator: " ").count >= 3 else { return nil }
                return Reading(request: line, body: above)
            }
        }
        return nil
    }

    // MARK: One line

    enum Sign: Equatable {
        /// "what is …", "… , when is that", or anything that ends in a question mark.
        case question
        /// "turn it into …", "make me a …".
        case order
        /// "I need …", "my designer wants …".
        case wish
        /// "five unique ids", "md5 sum for the word banana": the thing itself, named.
        case thing
        /// A sentence about a piece of data with the words of a tool that reads it: "people should be able to scan https://…".
        case about
    }

    static func asks(_ line: String) -> Bool {
        isPlain(line) && !isNote(line) && !signs(in: line).isEmpty
    }

    private static func asks(_ line: String, over body: String, isApart: Bool, tools: [AnyTool]) -> Bool {
        guard isPlain(line), !isNote(line) else { return false }
        // Below an instruction there is data. Running text is only that when the instruction points at it.
        if isApart || readsAsText(body, tools: tools) { return !signs(in: line).isEmpty && pointsAtData(line) && !line.hasSuffix(",") }
        if isTaskList(body), !pointsAtData(line) { return false }
        if signs(in: line, overData: true).contains(where: { $0 != .about }) { return true }
        // "my boss only opens spreadsheets" over some JSON: a remark, and the data makes clear what about.
        guard line.split(separator: " ").count >= 3, !line.hasSuffix(":"), !["here", "attached", "see", "from", "output"].contains(plainWords(line).first ?? "") else { return false }
        return !remarks(line, on: body, tools: tools).isEmpty
    }

    /// The words of the line that belong to a tool which reads the data beside it.
    private static func remarks(_ line: String, on data: String, tools: [AnyTool]) -> Set<String> {
        guard isShape(data, tools: tools) else { return [] }
        let found = Finder(request: "", body: data, tools: tools)
        return vocabularyHits(line, for: tools.filter { found.reads($0) }.map(\.id))
    }

    /// "buy milk / fix the bike / clean the kitchen": orders, one per line, and none of them for us.
    private static func isTaskList(_ s: String) -> Bool {
        let lines = s.split(whereSeparator: \.isLineBreak).prefix(20)
        return lines.filter { orders.contains(plainWords(String($0)).first ?? "") && $0.split(separator: " ").count > 1 }.count * 4 >= max(lines.count, 1)
    }

    /// Ordinary words, apart from the data in it. Code, logs and markup are not.
    static func isPlain(_ line: String) -> Bool {
        let words = line.split(separator: " ")
        guard words.count >= 2, words.count <= 24, line.count <= 220, line.contains(where: \.isLetter) else { return false }
        // One line of a log starts with a time too, but does not go on with "for" or "in".
        guard Detect.shape(line) == nil || line.range(of: "^\\d{4}-\\d{2}-\\d{2}T\\S+ (for|in|to|as) ", options: .regularExpression) != nil else { return false }
        let rest = Finder.withoutPieces(line).split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,:;?!'\"()“”‘’`")) }.filter { !$0.isEmpty }
        // "sha-256" and "utf8" are words here.
        let plain = rest.filter { w in w.first?.isLetter == true && w.count <= 24 && w.allSatisfy { $0.isLetter || $0 == "'" || $0 == "’" || $0 == "-" || $0.isNumber } }.count
        return plain >= 1 && plain * 3 >= rest.count * 2
    }

    /// A sentence of ordinary words and nothing else. "AB-1023-XZ / lot 77 / rev C" is not one.
    static func isProse(_ line: String) -> Bool {
        let words = line.split(whereSeparator: \.isWhitespace)
        let plain = words.filter { w in
            let t = w.trimmingCharacters(in: CharacterSet(charactersIn: ".,:;?!'\"()“”‘’"))
            return !t.isEmpty && t.allSatisfy { $0.isLetter || $0 == "'" || $0 == "’" || $0 == "-" }
        }.count
        return words.count >= 5 && plain * 5 >= words.count * 4
    }

    /// Written for somebody else, or to oneself: a commit message, a to-do, a message to a colleague.
    static func isNote(_ line: String) -> Bool {
        let low = line.lowercased()
        if low.range(of: "^(todo|fixme|hack|xxx|note|nb|fix|feat|feature|chore|docs|refactor|tests?|ci|build|perf|style|revert|bug|re|fwd?|warning|error|info)(\\([^)]*\\))?!?:", options: .regularExpression) != nil { return true }
        if low.range(of: "^(hi|hello|hey|dear|morning|good (morning|afternoon|evening))\\b[^,]{0,24},?$", options: .regularExpression) != nil { return true }
        if low.range(of: "\\(#\\d+\\)$", options: .regularExpression) != nil { return true }
        let spoken = " " + plainWords(line).joined(separator: " ") + " "
        return toAPerson.contains { spoken.contains(" " + $0 + " ") }
    }
    private static let toAPerson = [
        "send me", "send us", "send it over", "let me know", "let us know", "remind me", "call me", "email me", "ping me", "get back to me", "when you get", "when you have", "see you",
        "can we", "could we", "shall we", "should we", "are you", "do you", "did you", "have you", "were you", "thanks for", "thank you for", "looking forward",
    ]

    static func signs(in line: String, overData: Bool = false) -> [Sign] {
        // More than one sentence is a message; a request has one, perhaps with a few words of background before it.
        let sentences = line.components(separatedBy: CharacterSet(charactersIn: ".!?")).count > 2 && line.range(of: "[.!?] +[A-Z]", options: .regularExpression) != nil
        let isQuestion = line.trimmingCharacters(in: CharacterSet(charactersIn: " \"')")).hasSuffix("?")
        if sentences, !isQuestion || line.split(separator: " ").count > 16 { return [] }
        var signs: [Sign] = []
        let ended = line.hasSuffix(".")
        // "the server keeps answering 429, why": the last part does the asking.
        let clauses = line.replacingOccurrences(of: "[,;:](?= )| [-–—] | (and|but|so|because)(?= )", with: "\u{1}", options: .regularExpression).split(separator: "\u{1}").map { plainWords(String($0)) }.filter { !$0.isEmpty }
        for (i, whole) in clauses.enumerated() {
            let words = Array(whole.drop { opening.contains($0) })
            guard let first = words.first else { continue }
            let joined = words.joined(separator: " ")
            if isQuestion && i == clauses.count - 1 || questionWords.contains(first) && !ended && (i > 0 || clauses.count == 1 || !["when", "where"].contains(first)) { signs.append(.question) }
            if ["can", "could", "would", "will"].contains(first), !ended { signs.append(.question) }
            if orders.contains(first), !ended || i == 0 {
                // "Remove unused imports" is a commit message; "remove the spaces in this" and "remove these" are not.
                let makes = makers.contains(first) && (words.dropFirst().contains { ["a", "an", "me", "some", "up", "another", "new"].contains($0) || number($0) != nil })
                let pointed = pointsAtData(joined) || !Set(words.dropFirst()).isDisjoint(with: ["me", "my"])
                if overData || makes || pointed || !Finder.pieces(in: line).isEmpty || line.contains(": ") { signs.append(.order) }
            }
            if joined.range(of: "^(i|i'd|i'm|im) (\\w+ )?(need|want|like|have to|trying|looking for|can't|cannot|cant|wish|forgot)\\b|^(need|want|wanna|looking for|gimme|lemme|help)\\b|^run .+ (over|through|on) ", options: .regularExpression) != nil { signs.append(.wish) }
        }
        let words = plainWords(line), pieces = Finder.pieces(in: line)
        // "mint a ulid for me", "a passphrase would be great": said to whoever is to do it. It has to name something of ours.
        if signs.isEmpty, !ended, words.count <= 14, Set(words).isDisjoint(with: done), words.contains(where: isToolWord) || !pieces.isEmpty,
           line.range(of: "(?i)\\bwould be (?:great|nice|lovely|good|handy|perfect|useful|helpful|enough)\\b|\\b(?:for me|please|pls|thanks|thank you|thx)\\b", options: .regularExpression) != nil { signs.append(.wish) }
        // "Z29vZA== reads what once decoded": the question comes after the data.
        if signs.isEmpty, !ended, let first = pieces.first, line.hasPrefix(first.text), words.contains(where: { ["what", "which", "when", "who", "why", "how"].contains($0) }) { signs.append(.question) }
        // "sha256 sum, input is hedgehog": a few words that name a tool, and then what it is for.
        if signs.isEmpty, !ended, clauses.count > 1, let head = clauses.first, (2...4).contains(head.count), isToolWord(head[0]),
           nativeTerms.keys.contains(where: { vocabularyHits(head.joined(separator: " "), for: [$0]).count >= 2 }) { signs.append(.thing) }
        if !ended, overData || !pieces.isEmpty, !Set(words).isDisjoint(with: ["needs", "wants"]) { signs.append(.wish) }
        // Only a name for something, not a statement about it.
        if signs.isEmpty, !ended, line.split(separator: " ").count <= (words.first.flatMap(number) == nil ? 10 : 14), Set(words.dropLast()).isDisjoint(with: statementWords), let first = words.first {
            let named = !vocabularyHits(line).isEmpty
            let opensWithData = pieces.first.map { line.hasPrefix($0.text) } ?? false
            if named, ["a", "an", "some", "new", "another"].contains(first) || number(first) != nil { signs.append(.thing) }
            else if named, !orders.contains(first), words.contains(where: { ["for", "of", "from", "in", "as", "to", "with"].contains($0) }), isToolWord(first) { signs.append(.thing) }
            // "tomato colour but 20% lighter": two words of one tool and a figure to go with them.
            else if line.contains(where: \.isNumber), !orders.contains(first), nativeTerms.keys.contains(where: { vocabularyHits(line, for: [$0]).filter { $0.contains(where: \.isLetter) }.count >= 2 }) { signs.append(.thing) }
            else if words.count <= 6, !orders.contains(first), nativeTerms.keys.contains(where: { vocabularyHits(line, for: [$0]).filter { $0.contains(where: \.isLetter) }.count >= 3 }) { signs.append(.thing) }
            else if named, !overData, !line.contains(":"), !pieces.isEmpty, !orders.contains(first), words.count <= 4, isToolWord(first) { signs.append(.thing) }
            else if opensWithData, words.contains(where: { ["for", "in", "on", "as", "to"].contains($0) }) { signs.append(.thing) }
        }
        if signs.isEmpty, !ended, !pieces.isEmpty, Set(words).isDisjoint(with: done) {
            var fitting = pieces.flatMap(\.kind.tools)
            fitting.removeAll { ["base64.text", "text.case", "number.base"].contains($0) }     // anything can look like these
            if vocabularyHits(line, for: fitting).count >= 2 { signs.append(.about) }
        }
        return signs
    }

    /// "this", "these lines": the instruction is about what stands next to it.
    static func pointsAtData(_ line: String) -> Bool {
        let words = plainWords(line)
        return line.hasSuffix(":") || words.enumerated().contains { i, w in
            // "check that the build passes" points at nothing.
            w == "that" ? i == words.count - 1 || !["the", "a", "an", "we", "i", "it", "no", "all", "every", "our"].contains(words[i + 1]) : pointing.contains(w)
        }
    }

    /// Sentences: a letter, an article, a note. Not a list, not rows, not code.
    static func readsAsText(_ s: String, tools: [AnyTool]) -> Bool {
        if isShape(s, tools: tools) { return false }
        let words = s.prefix(4000).split(whereSeparator: \.isWhitespace).count
        let sentences = s.prefix(4000).split(whereSeparator: { ".!?\n".contains($0) }).filter { $0.split(separator: " ").count >= 5 }.count
        return words >= 8 && sentences >= 1
    }

    /// Something in its own right: a format, code, a log, a list, a table.
    private static func isShape(_ s: String, tools: [AnyTool]) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return Detect.shape(t) != nil || SmartBox.looksLikeBrokenJSON(t) || SmartBox.listFacts(t) != nil
            || (DetectionEngine.detect(t, tools: tools).best?.score.confidence ?? 0) >= 0.6
    }

    // MARK: Words

    static func plainWords(_ s: String) -> [String] { tokens(s).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }.filter { !$0.isEmpty } }

    private static let opening: Set<String> = ["ok", "okay", "kindly", "so", "and", "but", "then", "please", "pls", "hey", "hi", "hello", "um", "just", "now", "also", "quickly", "quick", "maybe", "actually", "oh"]
    private static let questionWords: Set<String> = [
        "what", "what's", "whats", "when", "when's", "whens", "where", "where's", "why", "why's", "how", "how's", "which", "who", "who's", "whose",
        "is", "are", "was", "were", "does", "do", "did", "should", "any",
    ]
    /// Things people tell a tool to do.
    private static let orders: Set<String> = makers.union([
        "turn", "show", "put", "get", "find", "convert", "format", "decode", "encode", "sort", "order", "remove", "compare", "extract", "count", "translate", "read", "shrink", "squash", "squeeze", "clean", "tidy",
        "fix", "repair", "check", "tell", "explain", "flip", "reverse", "keep", "pull", "strip", "take", "split", "join", "merge", "shout", "hash", "encrypt", "decrypt", "lock", "unlock", "escape", "unescape", "swap",
        "rename", "change", "rewrite", "calculate", "work", "spot", "drop", "hide", "break", "capitalise", "capitalize", "lowercase", "uppercase", "shorten", "compress", "expand", "unpack", "parse", "validate", "test",
        "trim", "number", "shuffle", "mix", "round", "scramble", "unscramble", "store", "view", "open", "look", "see", "describe", "identify", "replace", "highlight", "mask", "bring", "wrap", "render", "preview", "print",
    ])
    /// Things people tell a tool to make.
    private static let makers: Set<String> = ["make", "give", "create", "generate", "write", "think", "roll", "draw", "pick", "set", "fill", "build", "invent", "come", "produce", "design", "choose", "mock"]
    private static let pointing: Set<String> = ["this", "these", "those", "it", "below", "above", "following", "here", "them"]
    /// With one of these a line says that something is so, and nobody asked.
    private static let statementWords: Set<String> = Set([
        "is", "are", "was", "were", "has", "had", "have", "must", "should", "will", "would", "shall", "may", "might", "we", "he", "she", "they", "you", "isn't", "wasn't", "aren't", "been", "being",
    ]).union(done)
    /// Said of something that happened.
    private static let done: Set<String> = [
        "got", "went", "failed", "broken", "missing", "expired", "added", "removed", "changed", "moved", "updated", "fixed", "shipped", "released", "deployed", "merged", "closed", "landed", "reported", "signed", "started",
        "stopped", "finished", "sent", "ordered", "paid",
    ]

    private static func number(_ w: String) -> Int? { Int(w) ?? numberWords[w] }

    /// The words of the line that belong to a tool, or to one of `ids`.
    static func vocabularyHits(_ line: String, for ids: [String]? = nil) -> Set<String> {
        let words = Set(tokens(line).filter { !quietWords.contains($0) }.map(stem))
        let known = ids.map { $0.compactMap { nativeTerms[$0] } } ?? Array(nativeTerms.values)
        return words.filter { w in known.contains { $0.words[w] != nil } }
    }

    /// A word that names a tool's subject outright ("uuid", "md5"), rather than one that many tools share ("text", "read").
    private static func isToolWord(_ word: String) -> Bool {
        let w = stem(word)
        guard !quietWords.contains(word) else { return false }
        let owners = nativeTerms.values.filter { $0.words[w] != nil }.count
        return owners >= 1 && owners <= 3
    }

    /// Somebody wants a new thing made. The tools that make things out of nothing need to hear that: a sentence that merely
    /// mentions passwords must not produce one.
    static func wantsSomethingMade(_ request: String) -> Bool {
        let signs = signs(in: request), words = plainWords(request)
        if signs.contains(.wish) || signs.contains(.thing) || signs.contains(.question) && !Set(words).isDisjoint(with: ["can", "could", "need", "use", "get", "have", "got", "room"]) { return true }
        return signs.contains(.order) && !Set(words).isDisjoint(with: makers.union(["get", "need", "want", "put", "show"]))
    }
}
