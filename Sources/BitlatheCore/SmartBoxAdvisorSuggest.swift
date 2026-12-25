import Foundation

// What stands on the "not sure" screen under a request, and in which order. The words of a request often name the tool even
// where nothing can say what exactly to do with it. Those tools come before the things that work on any text, with or
// without a model.

extension SmartBox.Advisor {

    /// Seconds after an answer comes up in which another thing to do may still join in front of the others.
    public static let freshFor = 1.2

    // MARK: Suggestions from the words

    /// Tools the request speaks of, that do something with the data it brings, best first.
    public static func suggestions(for query: Query, tools: [AnyTool], limit: Int = 2) async -> [SmartBox.Action] {
        guard query.kind == .request else { return [] }
        var found: [(action: SmartBox.Action, strength: Double)] = []
        // "ignoring the vowels" speaks of what to leave out, and not of ignore files.
        let condition = condition(in: query.request)
        let wish = condition.map { query.request.replacingOccurrences(of: $0, with: " ") } ?? query.request
        for id in query.shortlist {
            let strength = strength(of: id, in: wish)
            guard strength >= 1, let tool = tools.first(where: { $0.id == id }) else { continue }
            // With nothing to work on, a tool is only worth opening when more than one word speaks of it.
            let isWorthOpening = wordsNaming(id, in: wish).count >= 2
            var chosen = action(fromReply: "{\"tool\":\"\(id)\"}", query: query, tools: tools)
            if let action = chosen, action.opensTool && action.inputOverride == nil ? !isWorthOpening : await !works(action) { chosen = nil }
            if chosen == nil, isWorthOpening, strength >= 2, tool.io.input != .none {
                chosen = SmartBox.Action(key: "open:" + id, tool: tool, options: [:], then: nil, inputOverride: nil, opensTool: true, title: tool.name, detail: "Open", reason: reason, confidence: 0.5, learned: 0)
            }
            if let chosen { found.append((withCondition(plainly(chosen), query.request), strength)) }
        }
        return found.enumerated().sorted { ($1.element.strength, $0.offset) < ($0.element.strength, $1.offset) }.prefix(condition == nil ? limit : 1).map(\.element.action)
    }

    /// Named after what it gives ("PIN, 6 digits"), and explained in the words the model gets to read.
    private static func plainly(_ a: SmartBox.Action) -> SmartBox.Action {
        let about = about(a.tool)
        var named = SmartBox.Action(key: a.key, tool: a.tool, options: a.options, then: a.then, inputOverride: a.inputOverride, opensTool: a.opensTool, title: a.headline ?? a.title, detail: nil,
                                    reason: about.prefix(1).uppercased() + about.dropFirst(), confidence: 0.5, learned: 0)
        named.headline = a.headline
        named.secondaryInput = a.secondaryInput
        named.answerFact = a.answerFact
        return named
    }

    private static func wordsNaming(_ id: String, in request: String) -> Set<String> {
        // "opens" is what the boss does, not what a code to scan is for.
        let idle = Set(smallTalk.map(stem))
        return vocabularyHits(request, for: [id]).filter { $0.contains(where: \.isLetter) && !idle.contains($0) }
    }

    /// How plainly the request speaks of a tool: "bcrypt" belongs to one tool and says it all, "read" to many and says little.
    static func strength(of id: String, in request: String) -> Double {
        var sum = 0.0
        for word in wordsNaming(id, in: request) {
            let owners = owners[word] ?? 1
            sum += owners <= 3 ? 1 : owners <= 7 ? 0.5 : 0.2
        }
        let spoken = " " + tokens(request).joined(separator: " ") + " "
        if nativeTerms[id]?.phrases.contains(where: { spoken.contains(" " + $0 + " ") }) == true { sum += 1 }
        return sum
    }

    /// How many tools a word belongs to.
    private static let owners: [String: Int] = nativeTerms.values.reduce(into: [:]) { all, terms in for w in terms.words.keys { all[w, default: 0] += 1 } }

    // MARK: Conditions

    /// "but not the header", "only the first word": the part of a request that limits it. Nil when there is none.
    static func condition(in request: String) -> String? {
        let pattern = "(?i)\\b(?:but\\s+(?:not|only|keep|leave|without|skip|ignore)|except|excluding|ignoring|unless|apart from|other than|without|leav(?:e|ing)\\s+out|skip(?:ping)?\\s+the|keep(?:ing)?\\s+the|only\\s+(?:the|for|if|when|those|lines|words)|not\\s+the)\\b[^:;\\n]*"
        guard let r = request.range(of: pattern, options: .regularExpression) else { return nil }
        let said = request[r].trimmingCharacters(in: CharacterSet(charactersIn: " .,!?"))
        // "can I have this without the yaml" asks for another format. It limits nothing.
        guard Set(plainWords(said)).isDisjoint(with: ["json", "yaml", "xml", "csv", "toml", "html", "markdown"]) else { return nil }
        return said
    }

    /// Says on the action what of the request it does not do.
    static func withCondition(_ action: SmartBox.Action, _ request: String) -> SmartBox.Action {
        guard let condition = condition(in: request), !meets(action, condition) else { return action }
        var action = action
        action.unmet = condition
        return action
    }

    /// "red%20kite%3F in plain letters", broken JSON with "where is the mistake" below it: the rules saw the data and took the
    /// whole text for it. A decoded or repaired request is no part of an answer.
    private static func withoutTheRequest(_ analysis: SmartBox.Analysis, in text: String, tools: [AnyTool]) -> SmartBox.Analysis {
        guard analysis.kind == .data, let answer = analysis.actions.first, answer.inputOverride == nil, text.utf8.count <= 100_000, let read = reading(of: text, tools: tools) else { return analysis }
        let data: String
        if !read.body.isEmpty {
            guard answer.tool.detect(read.body) != nil || answer.tool.id == "json.format" && SmartBox.looksLikeBrokenJSON(read.body) else { return analysis }
            data = read.body
        } else {
            let pieces = Finder.pieces(in: text).filter { $0.kind.tools.contains(answer.tool.id) }.map(\.text)
            guard answer.tool.category == .encode, let first = pieces.first, let last = pieces.last, let from = text.range(of: first), let to = text.range(of: last, options: .backwards) else { return analysis }
            data = String(text[from.lowerBound..<max(from.upperBound, to.upperBound)])
            // "unescape Tom &amp; Jerry": Tom belongs to the data. Only words that ask are left out of it.
            let asking = Set(["turn", "back", "into", "real", "normal", "plain", "letter", "letters", "character", "characters", "readable", "english", "text", "sign", "symbol", "mean", "means", "say", "says", "words"])
            let around = tokens(text.replacingOccurrences(of: data, with: " "))
            guard !around.isEmpty, around.allSatisfy({ asking.contains($0) || quietWords.contains($0) || smallTalk.contains($0) || !vocabularyHits($0, for: [answer.tool.id]).isEmpty }) else { return analysis }
        }
        var result = analysis
        for i in result.actions.indices where result.actions[i].inputOverride == nil { result.actions[i].inputOverride = data }
        return result
    }

    /// The words of a short text that is an order: its one line, or the line above or below the data.
    private static func requestLine(of text: String) -> String? {
        let lines = text.prefix(20_000).split(whereSeparator: \.isNewline).filter { $0.contains { !$0.isWhitespace } }
        let ends = [lines.first, lines.last].compactMap { $0 }.map(String.init)
        return ends.first { $0.count <= 160 && condition(in: $0) != nil && $0.split(separator: " ").count >= 3 && !$0.contains(where: { "{}<>[]=".contains($0) }) }
    }

    /// Only an option can meet a condition. That a tool knows the word "line" does not mean it leaves one out.
    private static func meets(_ action: SmartBox.Action, _ condition: String) -> Bool {
        var known = Set<String>()
        for field in action.tool.optionFields {
            let value = action.options[field.key] ?? field.defaultValue
            if case .toggle = field.kind, value == .bool(true) || action.options[field.key] != nil { known.formUnion(tokens(field.label).map(stem)) }
            if case .text = field.kind, let given = action.options[field.key]?.stringValue { known.formUnion(tokens(given).map(stem)) }
        }
        let limits: Set<String> = ["but", "not", "only", "keep", "keeping", "leave", "leaving", "without", "skip", "skipping", "ignore", "ignoring", "except", "excluding", "unless", "apart", "other", "any", "line", "lines", "character", "characters", "touching", "out"]
        return tokens(condition).filter { !limits.contains($0) && !quietWords.contains($0) }.map(stem).allSatisfy(known.contains)
    }

    // MARK: The screen

    /// The analysis with the tools a request speaks of put where they are seen: first among choices, second beside data that
    /// has an answer of its own. Unchanged when the text asks for nothing.
    public static func withSuggestions(_ analysis: SmartBox.Analysis, for text: String, tools: [AnyTool], limit: Int = 6) async -> SmartBox.Analysis {
        var analysis = withoutTheRequest(analysis, in: text.trimmingCharacters(in: .whitespacesAndNewlines), tools: tools)
        // "prettify this except the nested part": the order was understood, and a part of the request passed over.
        if analysis.kind != .words, let answer = analysis.actions.first, let line = requestLine(of: text), let condition = condition(in: line),
           condition.range(of: "(?i)^(?:but|except|excluding|apart from|other than|without touching|leav)", options: .regularExpression) != nil, !meets(answer, condition) {
            analysis.actions[0].unmet = condition
        }
        if analysis.kind == .data, let answer = analysis.actions.first, let request = reading(of: text.trimmingCharacters(in: .whitespacesAndNewlines), tools: tools)?.request {
            analysis.actions[0] = withCondition(answer, request)
        }
        guard let query = query(for: text, analysis: analysis, tools: tools) else { return analysis }
        let found = await suggestions(for: query, tools: tools)
        var result = analysis
        // The data keeps its answer. When the request says nothing of that tool, or speaks more plainly of another, the answer
        // owns up to not being about it.
        let other = found.first.map { strength(of: $0.tool.id, in: query.request) } ?? 0
        if analysis.kind == .data, let answer = result.actions.first, found.first?.tool.id != answer.tool.id,
           query.unfit.contains(answer.tool.id) || wordsNaming(answer.tool.id, in: query.request).isEmpty || other >= strength(of: answer.tool.id, in: query.request) + 1 { result.actions[0].unmet = query.request }
        guard !found.isEmpty else { return result }
        if analysis.kind == .data {
            if let more = found.first(where: { $0.key != analysis.actions.first?.key }) {
                // "crush it to a single line": the same tool, set another way than the answer has it.
                if let mode = more.options["mode"], more.tool.id == analysis.actions.first?.tool.id, mode != analysis.actions[0].options["mode"] { result.actions[0].unmet = query.request }
                result.actions = beside(result.actions, with: more, isFresh: true, limit: limit)
            }
        } else {
            result.actions = found + analysis.actions.filter { a in !found.contains { $0.tool.id == a.tool.id } }
        }
        result.actions = Array(result.actions.prefix(max(limit, analysis.actions.count)))
        return result
    }

    /// Data that has its answer, with the model's pick right behind it, or, once someone may be reading, where nothing moves.
    public static func beside(_ actions: [SmartBox.Action], with pick: SmartBox.Action, isFresh: Bool, limit: Int = 6) -> [SmartBox.Action] {
        // The same tool set another way ("take the whitespace out" is Minify) is another thing to do.
        guard let answer = actions.first, answer.key != pick.key else { return actions }
        let there = actions.contains { $0.key == pick.key }
        guard isFresh else { return there || actions.count >= limit ? actions : actions + [pick] }
        return Array(([answer, pick] + actions.dropFirst().filter { $0.key != pick.key }).prefix(max(limit, actions.count)))
    }

    /// The choices once the model has spoken. Its pick leads, unless the request says nothing of that tool and speaks plainly of
    /// another: "something my phone camera can open" is about a code to scan, whatever was picked.
    public static func choices(_ actions: [SmartBox.Action], with pick: SmartBox.Action, request: String, limit: Int = 6) -> [SmartBox.Action] {
        var rest = actions.filter { $0.tool.id != pick.tool.id }
        let yields = strength(of: pick.tool.id, in: request) < 0.5 && (rest.first.map { !$0.reason.hasPrefix("Works on") && strength(of: $0.tool.id, in: request) >= 1.5 } ?? false)
        rest.insert(pick, at: yields ? 1 : 0)
        return Array(rest.prefix(limit))
    }
}
