import Foundation

// What is not done. A tool may do most of a request and pass over a part of it: that part is said on the row before it is
// chosen and beside the result afterwards. And some requests are for no tool here at all: that is said too, with the reason
// where it is known. Neither needs a model.

extension SmartBox {
    /// "Bitlathe can't look things up online": what the screen says when nothing here can do what was asked.
    public struct Refusal: Sendable, Equatable {
        public let title: String
        public let detail: String
        /// A choice that is close to what was asked, where there is one.
        enum Instead: Sendable, Equatable { case nothing, checkPassword(hash: String), compare }
        let instead: Instead

        init(_ title: String, _ detail: String, instead: Instead = .nothing) { self.title = title; self.detail = detail; self.instead = instead }
    }
}

extension SmartBox.Advisor {

    // MARK: Parts of a request that an action passes over

    /// Words that open a part of their own: "and sum them", "where age > 30", "starting with c".
    private static let joints: Set<String> = [
        "and", "then", "but", "with", "without", "where", "that", "which", "whose", "who", "except", "excluding", "ignoring", "unless", "only", "just", "each", "per", "wrapped", "sorted", "using", "containing",
        "starting", "beginning", "ending", "starts", "begins", "ends", "in", "from", "by", "at", "to", "as", "for", "of", "on", "between", "before", "after", "above", "below", "under", "over", "all", "none", "so", "because",
    ]
    /// Joints after which something is asked for, whatever the words. After "for" or "of" stands mostly what it is about.
    private static let demanding: Set<String> = [
        "and", "then", "but", "with", "without", "where", "that", "which", "whose", "who", "except", "excluding", "ignoring", "unless", "only", "just", "each", "per", "wrapped", "sorted", "containing",
        "starting", "beginning", "ending", "starts", "begins", "ends", "all", "none", "before", "after", "above", "below", "under", "over",
    ]
    /// Words for the form of a result, or for which part of the data counts. They are never said by the way.
    private static let formal: Set<String> = Set([
        "uppercase", "lowercase", "capital", "capitals", "quoted", "quote", "quotes", "comma", "commas", "semicolon", "semicolons", "tab", "tabs", "pipe", "pipes", "bracket", "brackets", "heading", "headings", "header",
        "headers", "first", "last", "second", "third", "alphabetically", "alphabetical", "sorted", "reversed", "unique", "repeated", "smallest", "largest", "biggest", "highest", "lowest", "longest",
        "shortest", "padded", "wrap", "wrapped", "indented", "optional", "comments", "rename", "drop", "sum", "total", "average", "often", "yesterday", "tomorrow", "monday", "tuesday", "wednesday", "thursday", "friday",
        "saturday", "sunday", "month", "year", "separated", "ascending", "descending", "odd", "even",
    ].map(stem))

    /// Praise, not a setting: "with a decent cost".
    private static let loose: Set<String> = ["decent", "good", "nice", "proper", "legible", "readable", "neat", "safe", "safely", "strong", "secure", "real", "normal", "usual", "standard", "simple", "human", "humans", "phone", "phones", "everything", "once"]

    /// The part of a request an action does nothing about, in the person's words. Nil when all of it is used, or when what is
    /// left only says what it is for ("for the cafe", "so I can test").
    static func passedOver(in request: String, body: String, by action: SmartBox.Action) -> String? {
        if let condition = condition(in: request), !meets(action, condition) { return condition }
        // Opening a tool promises nothing, and the tool may well be able to.
        guard !action.opensTool else { return nil }
        let left = Set(leftOver(of: request, body: body, by: action))
        let input = Set(tokens((action.inputOverride ?? "") + " " + (action.secondaryInput ?? "")))
        let settings = action.options.filter { key, value in action.tool.optionFields.first { $0.key == key }?.defaultValue != value }.values.map(\.stringValue).joined(separator: " ")
        var used = Set(tokens(settings).map(stem))
        if action.options["length"] != nil { used.formUnion(["character", "char", "letter", "digit", "long"].map(stem)) }
        for field in action.tool.optionFields where action.options[field.key] != nil { used.formUnion(tokens(field.label + " " + field.key).map(stem)) }

        // The request in parts, each opened by a joint or a comma.
        struct Part { var opening = "", words: [(text: String, range: Range<String.Index>)] = [] }
        var parts = [Part()]
        var before: Character = " "
        // The data is no part of the wish: a web address has words, colons and numbers of its own.
        var masked = request
        for piece in ([action.inputOverride, action.secondaryInput].compactMap { $0 } + Finder.pieces(in: request).map(\.text)).sorted(by: { $0.count > $1.count }) where piece.count > 1 && !piece.contains("\n") && piece.contains(where: { !$0.isNumber && $0 != "." }) {
            masked = masked.replacingOccurrences(of: piece, with: String(repeating: "\u{2022}", count: piece.count))
        }
        guard masked.count == request.count else { return nil }
        for m in masked.matches(of: /[\p{L}\d][\p{L}\d'’._-]*|[<>=≥≤]+|[,;:]/) {
            let text = String(m.output).lowercased()
            let range = request.index(request.startIndex, offsetBy: masked.distance(from: masked.startIndex, to: m.range.lowerBound))..<request.index(request.startIndex, offsetBy: masked.distance(from: masked.startIndex, to: m.range.upperBound))
            if text.first.map({ ",;:".contains($0) }) == true { before = ","; continue }
            let isJoint = joints.contains(text)
            if isJoint || before == "," && !(parts.last?.words.isEmpty ?? true) { parts.append(Part(opening: isJoint ? text : ",")) }
            before = " "
            parts[parts.count - 1].words.append((text, range))
        }

        func isLeft(_ word: String) -> Bool { !joints.contains(word) && !loose.contains(word) && !used.contains(stem(word)) && !isMeant(word, by: action) && (left.contains(word) || tokens(word).contains(where: left.contains)) }
        func isAsked(_ part: Part, _ index: Int) -> Bool {
            let words = part.words.map(\.text)
            if words.contains(where: { "<>=≥≤".contains($0.first ?? " ") }) { return index > 0 && !words.allSatisfy(input.contains) }
            // What only the data says is data, and what an option was set by is done.
            let form = words.filter { w in tokens(w).map(stem).contains { formal.contains($0) && !used.contains($0) } && !input.contains(w) && !isMeant(w, by: action) }
            // "as a database column", "to capitals": what it should become, which is what the tool is for.
            if index > 0, !form.isEmpty, !["as", "to"].contains(part.opening) || !Set(form).isDisjoint(with: ["uppercase", "lowercase", "capitals"]) { return true }
            // "who can read a file with 640" is a question, not a choice of rows.
            if ["who", "which", "that", "whose"].contains(part.opening), !parts[..<index].contains(where: { !$0.words.isEmpty }) { return false }
            // "so I can test", "because my boss": reasons, not wishes.
            if ["so", "because"].contains(part.opening) || !Set(words).isDisjoint(with: ["i", "i'm", "i'd", "we", "my", "our", "you", "it's", "is", "are", "was", "says", "said", "needs", "wants", "has", "have"]) { return false }
            // "our old system only reads xml" says why, "only the first" says what.
            if part.opening == "only", words.count > 1, ["opens", "reads", "eats", "accepts", "takes", "understands", "speaks", "wants", "likes", "supports", "knows"].contains(words[1]) { return false }
            // "keys only": it stands after what it is about.
            if part.opening == "only", words.count == 1, index > 0 { return parts[index - 1].words.count <= 2 }
            let rest = words.filter { !input.contains($0) }
            let numbers = rest.contains { isLeft($0) && $0.first?.isNumber == true }
            if numbers { return true }
            guard rest.count == words.count, rest.contains(where: isLeft) else { return false }
            if part.opening == "," { return index > 0 && rest.count > 1 }
            // "in green", "in french"; not "in this ticket", "in the chat".
            if part.opening == "in" { return rest.count == 2 && !input.isEmpty || rest.count == 2 && action.tool.io.input == .none }
            return demanding.contains(part.opening)
        }
        var asked = parts.indices.filter { isAsked(parts[$0], $0) }
        // "alphabetical, z first": an adjective before the name of the thing counts as well.
        if asked.isEmpty { asked = parts.indices.filter { i in i == 0 && parts[i].words.contains { w in ["uppercase", "lowercase", "sorted", "unique", "quoted"].contains(w.text) && isLeft(w.text) } } }
        guard let from = asked.first, let to = asked.last else { return nil }
        // Up to the last of them: what stands between belongs to the same sentence.
        guard let start = parts[parts[from].words.count == 1 && parts[from].opening == "only" ? from - 1 : from].words.first?.range.lowerBound, var end = parts[to].words.last?.range.upperBound else { return nil }
        // "where age > 30 as json": the format is what was done.
        if to + 1 < parts.count, ["of", "for", "at", "to", "than", "between"].contains(parts[to + 1].opening), let more = parts[to + 1].words.last?.range.upperBound { end = more }
        var said = String(request[start..<end]).trimmingCharacters(in: CharacterSet(charactersIn: " .,;:!?"))
        for word in ["and ", "then "] where said.lowercased().hasPrefix(word) { said.removeFirst(word.count) }
        return said.count <= 70 ? said : said.prefix(68).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// "alphabetical" is Sort. A word that stands for an option which is set has been acted on.
    private static func isMeant(_ word: String, by action: SmartBox.Action) -> Bool {
        guard let means = vocabulary[action.tool.id]?.means else { return false }
        return means.contains { setting, words in
            let pair = setting.split(separator: "=", maxSplits: 1).map(String.init)
            return action.options[pair[0]]?.stringValue == pair[1] && tokens(words).map(stem).contains(stem(word))
        }
    }

    /// The action, saying what of the request it does not do.
    static func owningUp(_ action: SmartBox.Action, _ request: String, body: String) -> SmartBox.Action {
        guard action.unmet == nil, let part = passedOver(in: request, body: body, by: action) else { return action }
        var action = action
        action.unmet = part
        return action
    }

    // MARK: Requests for no tool here

    private struct Reason { let pattern: Regex<AnyRegexOutput>?, refusal: SmartBox.Refusal }

    private static func reason(_ pattern: String, _ title: String, _ detail: String) -> Reason {
        Reason(pattern: try? Regex("(?i)" + pattern), refusal: SmartBox.Refusal(title, detail))
    }

    private static let polite = "^(?:please |pls |hey |ok |can you |could you |would you |will you |i need you to |i want you to )*"
    private static let languages = "english|german|french|spanish|italian|portuguese|dutch|norwegian|swedish|danish|finnish|polish|czech|russian|ukrainian|turkish|arabic|hebrew|hindi|urdu|chinese|mandarin|japanese|korean|greek|welsh|irish|latin"
    private static let outside = "branch|pr|prs|pull request|server|servers|production|prod|staging|repo|repository|container|containers|docker|process|port|pod|pods|service|computer|laptop|mac|machine|app|site|website|pipeline|build|database|tests|release|cluster|changes|commit|package|wifi|bluetooth|lights?"

    nonisolated(unsafe) private static let reasons: [Reason] = [
        reason("\\btranslate\\b.*\\b(?:to|into|in) (?:\(languages))\\b|\(polite)(?:say|write) .* in (?:\(languages))\\b|^how do (?:you|i) say\\b", "Bitlathe can’t translate languages", "It changes how text is written, not what it says."),
        reason("\(polite)(?:draw|paint|generate|create|make|design)\\b.*\\b(?:picture|photo|drawing|painting|illustration|logo|artwork)\\b(?: of| for|$)", "Bitlathe can’t draw pictures", "It makes QR codes, barcodes and placeholder images."),
        reason("\\b(?:summari[sz]e|paraphrase|proofread)\\b|\(polite)(?:write|draft|compose)\\b.*\\b(?:tests?|essay|email|letter|poem|haiku|story|song|post|article|docs|documentation|report|speech|code|script|function|readme|joke)\\b", "Bitlathe can’t write or summarise", "It converts, checks and tidies the text you give it."),
        reason("\(polite)(?:(?:send|forward|email|mail|message|dm|slack|tweet) (?:this|it|that|these|them|him|her|my|the|everyone|a message|an email)|post (?:this|it|that|these) (?:to|on|in))\\b", "Bitlathe can’t send anything", "Copy the result and paste it where it should go."),
        reason("\(polite)(?:book|buy|order|reserve|call|phone) (?:me|a|an|two|some|the)\\b|\(polite)(?:remind me|set (?:a|an|my) (?:timer|alarm|reminder)|play (?:some|a|the|my)|schedule (?:a|the|my) (?:meeting|call|appointment))\\b|\\b(?:to|in|on) my calendar\\b", "No tool here does that", "Bitlathe works on the text in the box, and nothing outside it."),
        reason("\(polite)(?:deploy|merge|roll ?back|restart|reboot|shut ?down|kill|stop|start|install|uninstall|launch|push|publish|release|commit|delete|run|revert|scale|turn o(?:n|ff))\\b(?=.*\\b(?:my|this|the|whatever|our|to|on|production)\\b).*\\b(?:\(outside))\\b", "Bitlathe can’t deploy or run things", "It works on the text in the box, and nothing outside it."),
        reason("\\b(?:who|when) (?:last |has )?(?:changed|wrote|broke|deployed|committed|touched|edited)\\b|\\b(?:find|fix) the bug\\b|\\b(?:why|which|what|where|find|how many|fix|debug)\\b.*\\b(?:my|our) (?:[\\w-]+ ){0,3}(?:repo|repository|codebase|app|service|server|servers|cluster|pod|pods|container|containers|build|pipeline|website|site|branch|login page|machine|disk|deployment)\\b|\\b(?:on|in|from) my (?:clipboard|disk|mac|computer|repo|desktop|inbox)\\b|\\bon my clipboard\\b",
               "Bitlathe can’t see your code, files or servers", "Paste the part you mean, such as a log or an error."),
        reason("\\b(?:is|are) (?!(?:this|it|that|the)\\b)[\\w.-]+(?: [\\w.-]+)? (?:down|offline|online|up)\\b(?: right now| now| rn| today| for)?|\\b(?:outage|weather|forecast|headlines|stock price|share price|traffic)\\b|\\blatest (?:stable )?(?:version|release) of\\b|\\bwho (?:owns|registered|won)\\b|\\bhow much (?:is|are|does|do)\\b.*\\b(?:ticket|cost|flight|house|car|subscription|licen[cs]e)\\b|\\b(?:is|does|how fast is) (?:my|this|the|our) (?:web ?site|site|web ?page|page)\\b.*\\b(?:load|fast|slow|up|down)\\b",
               "Bitlathe works offline", "It can’t look things up or check websites."),
    ]

    /// A request that is known to be for no tool here, and why. Nil for anything else.
    static func knownRefusal(of text: String, tools: [AnyTool]) -> SmartBox.Refusal? {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let line = lines.first, line.count <= 220 else { return nil }
        let words = line.split(separator: " ").count
        guard (2...24).contains(words), !isNote(line) else { return nil }
        // A hash was made so that nobody can do this.
        if lines.count == 1, line.range(of: "(?i)\\b(?:reverse|decrypt|crack|undo|decode|unhash|dehash|break|recover)\\b", options: .regularExpression) != nil {
            if let r = line.range(of: "\\$(?:2[aby]?|argon2\\w*|scrypt|7)\\$\\S+", options: .regularExpression) {
                return SmartBox.Refusal("A hash can’t be reversed", "You can check a password against it.", instead: .checkPassword(hash: String(line[r])))
            }
            if line.range(of: "(?i)\\b(?:[0-9a-f]{32}|[0-9a-f]{40}|[0-9a-f]{64}|[0-9a-f]{96}|[0-9a-f]{128})\\b", options: .regularExpression) != nil, line.range(of: "(?i)\\b(?:sha|md5|hash|digest)", options: .regularExpression) != nil {
                return SmartBox.Refusal("A hash can’t be reversed", "You can hash a guess and compare the two.", instead: .compare)
            }
        }
        // Below the line there is something to work on, unless the wish is to send or to reword it.
        let found = reasons.first { r in r.pattern.map { line.firstMatch(of: $0) != nil } ?? false }?.refusal
        guard let found else { return nil }
        if lines.count > 1 {
            guard !readsAsText(lines.dropFirst().joined(separator: "\n"), tools: tools) || lines.count <= 4 else { return nil }
            return found.title.contains("send") || found.title.contains("translate") || found.title.contains("summarise") ? found : nil
        }
        // A sentence in a letter says such things as well, with a full stop.
        return line.hasSuffix(".") && !asks(line) ? nil : found
    }

    /// Something was plainly asked, no word of it belongs to a tool, and nobody found one: that is an answer too.
    /// With a word that does belong to one, it may only have been misunderstood, and "not sure" is the truth.
    public static func withNoTool(_ analysis: SmartBox.Analysis, for text: String, tools: [AnyTool]) -> SmartBox.Analysis {
        guard analysis.kind == .words, analysis.refusal == nil, analysis.formatKey == "words",
              let request = reading(of: text.trimmingCharacters(in: .whitespacesAndNewlines), tools: tools)?.request, request.split(separator: " ").count >= 3,
              Finder.pieces(in: request).isEmpty, !nativeTerms.keys.contains(where: { strength(of: $0, in: request) >= 1 }) else { return analysis }
        return refused(analysis, SmartBox.Refusal("No tool here does that", "These work on any text."), tools: tools)
    }

    /// The analysis with the refusal, and at most a few choices that are honest about it.
    static func refused(_ analysis: SmartBox.Analysis, _ refusal: SmartBox.Refusal, tools: [AnyTool]) -> SmartBox.Analysis {
        var result = analysis
        result.refusal = refusal
        var instead: [SmartBox.Action] = []
        switch refusal.instead {
        case .nothing: break
        case .checkPassword(let hash):
            if let tool = tools.first(where: { $0.id == "password.hash" }) {
                instead = [SmartBox.Action(key: "open:password.hash", tool: tool, options: ["mode": .string("verify"), "hash": .string(hash)], then: nil, inputOverride: "", opensTool: true,
                                           title: "Check a password against it", detail: "Open", reason: "Says whether the password is the one that was hashed", confidence: 0.6, learned: 0)]
            }
        case .compare:
            if let tool = tools.first(where: { $0.id == "hash.generate" }) {
                instead = [SmartBox.Action(key: "open:hash.generate", tool: tool, options: [:], then: nil, inputOverride: "", opensTool: true,
                                           title: "Hash a guess", detail: "Open", reason: "The same text always gives the same hash", confidence: 0.6, learned: 0)]
            }
        }
        result.actions = Array((instead + analysis.actions.filter { $0.reason == "Works on any text" }).prefix(max(2, instead.count + 1)))
        return result
    }
}
