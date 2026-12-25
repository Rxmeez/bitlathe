import Foundation

// What stands on the "not sure" screen under a request, and in which order. The words of a request often name the tool even
// where nothing can say what exactly to do with it. Those tools come before the things that work on any text, with or
// without a model.

extension SmartBox.Advisor {

    // MARK: Suggestions from the words

    /// Tools the request speaks of, that do something with the data it brings, best first.
    public static func suggestions(for query: Query, tools: [AnyTool], limit: Int = 2) async -> [SmartBox.Action] {
        guard query.kind == .request else { return [] }
        var found: [(action: SmartBox.Action, strength: Double)] = []
        for id in query.shortlist {
            let strength = strength(of: id, in: query.request)
            guard strength >= 1, let action = action(fromReply: "{\"tool\":\"\(id)\"}", query: query, tools: tools) else { continue }
            // With nothing to work on, a tool is only worth opening when more than one word speaks of it.
            if action.opensTool, action.inputOverride == nil, wordsNaming(id, in: query.request).count < 2 { continue }
            guard await works(action) else { continue }
            found.append((withCondition(plainly(action), query.request), strength))
        }
        return found.enumerated().sorted { ($1.element.strength, $0.offset) < ($0.element.strength, $1.offset) }.prefix(limit).map(\.element.action)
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

    private static func wordsNaming(_ id: String, in request: String) -> Set<String> { vocabularyHits(request, for: [id]).filter { $0.contains(where: \.isLetter) } }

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

    /// Only an option can meet a condition. That a tool knows the word "line" does not mean it leaves one out.
    private static func meets(_ action: SmartBox.Action, _ condition: String) -> Bool {
        var known = Set<String>()
        for field in action.tool.optionFields {
            let value = action.options[field.key] ?? field.defaultValue
            if case .toggle = field.kind, value == .bool(true) { known.formUnion(tokens(field.label).map(stem)) }
            if case .text = field.kind, let given = action.options[field.key]?.stringValue { known.formUnion(tokens(given).map(stem)) }
        }
        let limits: Set<String> = ["but", "not", "only", "keep", "keeping", "leave", "leaving", "without", "skip", "skipping", "ignore", "ignoring", "except", "excluding", "unless", "apart", "other", "any"]
        return tokens(condition).filter { !limits.contains($0) && !quietWords.contains($0) }.map(stem).allSatisfy(known.contains)
    }

    // MARK: The screen

    /// The analysis with the tools a request speaks of put where they are seen: first among choices, second beside data that
    /// has an answer of its own. Unchanged when the text asks for nothing.
    public static func withSuggestions(_ analysis: SmartBox.Analysis, for text: String, tools: [AnyTool], limit: Int = 6) async -> SmartBox.Analysis {
        guard let query = query(for: text, analysis: analysis, tools: tools) else { return analysis }
        let found = await suggestions(for: query, tools: tools)
        guard !found.isEmpty else { return analysis }
        var result = analysis
        if analysis.kind == .data {
            let more = found.filter { s in !analysis.actions.contains { $0.tool.id == s.tool.id } }.prefix(1)
            result.actions.insert(contentsOf: more, at: min(1, result.actions.count))
        } else {
            result.actions = found + analysis.actions.filter { a in !found.contains { $0.tool.id == a.tool.id } }
        }
        result.actions = Array(result.actions.prefix(max(limit, analysis.actions.count)))
        return result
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
