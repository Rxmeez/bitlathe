import Foundation

// Whether the model's pick may stand as the answer. A wrong answer given calmly is worse than none, so the model mostly
// ranks choices: its pick leads the list of suggestions, and becomes the answer only when nothing of the request is left over.

extension SmartBox.Advisor {

    /// The model's pick for a request, tried and working.
    public struct Pick: Sendable {
        public let action: SmartBox.Action
        /// Every word and number of the request is used, and the result is of the kind it asks for. Otherwise it is only a suggestion.
        public let isAnswer: Bool
    }

    /// "split 128.50 between 3 people" is not answered by a tool that saw 128.
    static func answers(_ action: SmartBox.Action, request: String, body: String) -> Bool {
        !action.opensTool && action.unmet == nil && action.reading == nil && action.reason == reason && givesWhatIsAsked(action, request)
            // "3 days after 2026-12-30" is not answered by 30 December.
            && !SmartBox.leavesNumbersOut(request, action) && leftOver(of: request, body: body, by: action).isEmpty
    }

    /// Words and numbers of the request that the tool, its options and its data do not account for.
    static func leftOver(of request: String, body: String, by action: SmartBox.Action) -> [String] {
        let input = (action.inputOverride ?? "") + " " + (action.secondaryInput ?? "")
        let chosen = action.options.values.map(\.stringValue).joined(separator: " ")
        // Column names and keys of the data below belong to it too: "sort by qty".
        let data = Set(tokens(input + " " + (body.isEmpty ? "" : String(body.prefix(20_000)))))
        var known = Set(tokens(chosen.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "/", with: " ")).map(stem))
        for field in action.tool.optionFields {
            guard let value = action.options[field.key]?.stringValue else { continue }
            known.formUnion(tokens(field.label + " " + field.key).map(stem))
            if case .segmented(let choices) = field.kind { known.formUnion(tokens(choices.first { $0.value == value }?.label ?? "").map(stem)) }
            if case .picker(let choices) = field.kind { known.formUnion(tokens(choices.first { $0.value == value }?.label ?? "").map(stem)) }
        }
        known.formUnion(tokens(action.tool.name + " " + action.tool.keywords.joined(separator: " ")).map(stem))
        let vocabulary = nativeTerms[action.tool.id]?.words ?? [:]
        // "between 1 and 6": the 1 is what the field says anyway, so it was not stated.
        let unstated = action.tool.optionFields.compactMap { f -> String? in if case .text = f.kind, action.options[f.key] == nil { f.defaultValue.stringValue } else { nil } }.joined(separator: " ")
        let given = numbers(in: input + " " + chosen + " " + unstated)

        // Numbers are read whole: "128.50" is not 128 and 50.
        var left = numbers(in: request).filter { n in !given.contains(n) && !(n == "1" && action.options["count"] == .int(1)) }.sorted()
        // "~2.3.0" is a range of versions, and "2.3.0" is one of them.
        let all = input + " " + chosen + " " + body.prefix(20_000)
        left += request.matches(of: /[~^<>=≥≤]+ ?\d[\w.]*/).map { String($0.output) }.filter { !all.contains($0) }
        // "a password I can remember" means a passphrase. A plain password has not used that word.
        let ignored = Set((SmartBox.Advisor.vocabulary[action.tool.id]?.means ?? [:]).filter { setting, _ in
            let pair = setting.split(separator: "=", maxSplits: 1).map(String.init)
            let set = action.options[pair[0]] ?? action.tool.optionFields.first { $0.key == pair[0] }?.defaultValue
            return set?.stringValue != pair[1]
        }.flatMap { tokens($0.value).map(stem) })
        for word in tokens(request) where word.contains(where: \.isLetter) {
            let w = stem(word)
            if ignored.contains(w), !data.contains(word), !quietWords.contains(word) { left.append(word); continue }
            if quietWords.contains(word) || smallTalk.contains(word) || data.contains(word) || known.contains(w) || vocabulary[w] != nil { continue }
            if let n = numberWords[word], given.contains(String(n)) { continue }
            // "sha-256" is said in two words and is one name.
            if known.contains(where: { $0.count > word.count && word.count >= 3 && $0.hasPrefix(word) }) { continue }
            left.append(word)
        }
        if action.options["timeZone"] != nil, Places.zone(in: request) != nil {
            // The place has been turned into a time zone that may be called something else ("berlin office", "cet").
            left.removeAll { Places.zone(in: "in " + $0) != nil }
        }
        return left
    }

    private static func numbers(in s: String) -> Set<String> {
        guard let regex = try? NSRegularExpression(pattern: "(?<![\\p{L}\\d.,])(?<!\\p{L}-)\\d+(?:[.,:]\\d+)*(?![\\p{L}\\d])") else { return [] }
        return Set(regex.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { Range($0.range, in: s).map { String(s[$0]) } })
    }

    /// A question for one figure is not answered by a table, a tidied document or something encoded.
    private static func givesWhatIsAsked(_ action: SmartBox.Action, _ request: String) -> Bool {
        let words = Set(plainWords(request)), spoken = " " + plainWords(request).joined(separator: " ") + " "
        let isTable = action.tool.id == "csv.viewer"
        let wantsFigure = !words.isDisjoint(with: ["total", "sum", "average", "mean", "median", "percentage", "difference"]) || spoken.contains(" how many ") || spoken.contains(" how much ")
        if wantsFigure, isTable || [.format, .encode, .convert].contains(action.tool.category) && !["convert.units", "convert.bytesize", "number.base"].contains(action.tool.id) { return false }
        let wantsTime = !words.isDisjoint(with: ["when", "when's", "whens"]) || spoken.contains(" what time ") || spoken.contains(" what day ")
        if wantsTime, !["time.unix", "cron.parse", "jwt.debug", "cert.x509", "id.generate"].contains(action.tool.id) { return false }
        return true
    }

    /// Who wants it, and the talk around it. It changes nothing about what is asked.
    static let smallTalk: Set<String> = [
        "someone", "somebody", "person", "people", "friend", "friends", "boss", "manager", "colleague", "colleagues", "client", "clients", "team", "designer", "developer", "everyone", "anyone", "nobody", "folks",
        "sent", "send", "sends", "said", "says", "told", "gave", "gives", "came", "comes", "found", "received", "got", "getting", "think", "thought", "believe", "guess", "trying", "try", "tried", "going", "goes", "go", "went",
        "really", "very", "still", "again", "only", "even", "maybe", "quick", "quickly", "bit", "kind", "exactly", "possibly", "possible", "properly", "simply", "nice", "nicely", "good", "better", "thanks", "ok", "okay", "hey", "hi",
        "myself", "yourself", "himself", "herself", "themselves", "own", "her", "him", "his", "their", "theirs", "mine", "way", "work", "works", "working", "supposed", "sense", "says", "say", "called", "opens", "open", "opened",
        "when's", "whens", "where", "where's", "who's", "how's", "it'll", "i'd", "i've", "won't", "wants", "needs", "needed", "wanted", "takes", "taking", "accepts", "accept", "eats", "prefers", "likes", "love", "loves",
        "fix", "instead", "into", "without", "rather", "word", "words", "thingy", "stuff", "bunch", "now", "when", "today",
    ]
}
