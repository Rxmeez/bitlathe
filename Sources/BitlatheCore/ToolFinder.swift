import Foundation
import os

/// Finds tools by what they are for: "compare two texts" is the Text Diff, whatever it is called. The words come from the
/// same table the Smart Box shows its model (`SmartBox.Advisor.vocabulary`), with each tool's own name and keywords, so
/// that ⌘K, the sidebar and the box cannot disagree about what a tool is good for.
public enum ToolFinder {

    /// How a tool was found, best first. A match of a later kind never stands above one of an earlier kind.
    public enum Match: Int, Sendable, Comparable {
        /// Its name, or one of its keywords, starts with or contains what was typed.
        case name
        /// What was typed speaks of what it does.
        case purpose
        /// It would have been found without a slip of the finger.
        case typo
        public static func < (a: Match, b: Match) -> Bool { a.rawValue < b.rawValue }
    }

    public struct Hit: Sendable {
        public let tool: AnyTool
        public let match: Match
        public let score: Double
        /// How much of what was typed the tool knows, 0 to 1.
        var coverage = 1.0
        var known = 1
    }

    /// Everything that `query` can mean: tools called that, then tools for that, then what a slip of the finger hides.
    public static func find(_ query: String, in tools: [AnyTool], limit: Int = 50, boost: [String: Int] = [:]) -> [Hit] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        var hits = byName(q, in: tools, boost: boost)
        func add(_ more: [Hit]) { for new in more where !hits.contains(where: { $0.tool.id == new.tool.id }) { hits.append(new) } }
        // One letter names nothing, and what a long text speaks of is no search.
        guard q.count >= 2, q.utf8.count <= 200 else { return Array(hits.prefix(limit)) }
        let meant = plainly(q, in: tools, unfinished: true)
        // A guess is only made where no word starts as it was typed. Initials do not count: "encde" is ENCode/DEcode, and also
        // a slip for "encode". It has to make sense of every word: one in a sentence nobody understands is no lead.
        let isTyped = hits.contains { hit in
            let words = " " + hit.tool.searchText.split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
            return words.contains(" " + q.lowercased()) || hit.tool.name.lowercased().hasPrefix(q.lowercased())
        }
        if !isTyped, meant.first?.coverage ?? 0 < 1 {
            let guesses = corrected(q, in: tools).flatMap { guess in
                ordered(byName(guess, in: tools, boost: boost)) + plainly(guess, in: tools).filter { $0.coverage == 1 }
            }
            if !guesses.isEmpty {
                add(guesses.map { Hit(tool: $0.tool, match: .typo, score: $0.score, coverage: $0.coverage) })
                return Array(hits.prefix(limit))
            }
        }
        add(meant)
        return Array(hits.prefix(limit))
    }

    /// Whether every word of `query` is one slip away from a word of `text`, or is one: "setings" and "Settings…".
    public static func isNear(_ query: String, _ text: String) -> Bool {
        let known = Set(SmartBox.Advisor.tokens(text)), words = SmartBox.Advisor.tokens(query)
        return !words.isEmpty && words.allSatisfy { known.contains($0) || $0.count >= 3 && !nearest(to: $0, in: known).isEmpty }
    }

    static func byName(_ q: String, in tools: [AnyTool], boost: [String: Int] = [:]) -> [Hit] {
        ordered(tools.compactMap { tool in
            guard var score = Fuzzy.score(query: q, in: tool.name, secondary: tool.searchText) else { return nil }
            // A tool whose id starts with the query ("json" → json.format) is the canonical tool for that word,
            // so it outranks tools that merely mention it (JSON ⇄ CSV, YAML ⇄ JSON…).
            if tool.id.lowercased().hasPrefix(q.lowercased() + ".") { score += 100 }
            if ToolRegistry.everyday.contains(tool.id) { score += 12 }
            return Hit(tool: tool, match: .name, score: Double(score + (boost[tool.id] ?? 0)))
        })
    }

    // MARK: By purpose

    /// Tools that know the words of `query`, best first. A word says more the fewer tools it belongs to.
    /// - Parameter unfinished: the last word is still being typed, so its beginning is enough.
    static func byPurpose(_ query: String, in tools: [AnyTool], unfinished: Bool = false) -> [Hit] {
        let asked = SmartBox.Advisor.tokens(query)
        var words: [String] = []
        for w in asked.map(SmartBox.Advisor.stem) where w.count >= 2 && !isQuiet(w) && !words.contains(w) { words.append(w) }
        guard !words.isEmpty else { return [] }
        let terms = tools.map(terms(of:))
        // Words that no tool knows say nothing about which of them is meant, but they do count as not understood.
        var worth: [String: Double] = [:], beginning: String?
        for w in words {
            let owners = terms.reduce(0) { $0 + ($1.stems.contains(w) ? 1 : 0) }
            if owners > 0 { worth[w] = 1 + log(Double(tools.count) / Double(owners)) }
        }
        if unfinished, let last = asked.last, let w = words.last, worth[w] == nil, last.count >= 3 { beginning = last }
        let spoken = " " + asked.joined(separator: " ") + " "
        let hits = zip(tools, terms).compactMap { tool, terms -> Hit? in
            var score = 0.0, known = 0
            for w in words {
                if let value = worth[w], terms.stems.contains(w) { score += value; known += 1 }
                else if let beginning, w == words.last, terms.words.contains(where: { $0.hasPrefix(beginning) }) { score += 1; known += 1 }
            }
            for phrase in terms.phrases where spoken.contains(" " + phrase + " ") { score += 3; known = max(known, 1) }
            guard known > 0 else { return nil }
            return Hit(tool: tool, match: .purpose, score: score + (ToolRegistry.everyday.contains(tool.id) ? 0.5 : 0), coverage: Double(known) / Double(words.count), known: known)
        }
        return ordered(hits)
    }

    /// Tools the words speak of plainly enough to offer them to somebody who asked: most of the request is about them, and
    /// they are not far behind the best.
    static func plainly(_ query: String, in tools: [AnyTool], unfinished: Bool = false) -> [Hit] {
        let hits = byPurpose(query, in: tools, unfinished: unfinished)
        guard let best = hits.first else { return [] }
        return hits.filter { $0.coverage >= 0.5 && $0.score >= best.score * 0.55 }
    }

    // MARK: Slips of the finger

    /// `query` with each word that no tool knows changed into the one it was probably meant to be. Empty when there is
    /// nothing to change, or no word is near enough.
    static func corrected(_ query: String, in tools: [AnyTool]) -> [String] {
        let words = SmartBox.Advisor.tokens(query)
        guard !words.isEmpty, words.count <= 8 else { return [] }
        let known = tools.reduce(into: Set<String>()) { $0.formUnion(terms(of: $1).words) }
        var choices: [[String]] = [], changed = false
        for word in words {
            let near = isKnown(word, in: tools) ? [] : nearest(to: word, in: known)
            if near.isEmpty { choices.append([word]) } else { choices.append(near); changed = true }
        }
        guard changed else { return [] }
        // Two words may be equally near ("hsh" is hash, or ssh). For one word both are looked up; in a sentence the first will do.
        if choices.count == 1 { return choices[0] }
        return [choices.map { $0[0] }.joined(separator: " ")]
    }

    private static func isKnown(_ word: String, in tools: [AnyTool]) -> Bool {
        let stem = SmartBox.Advisor.stem(word)
        return word.count < 3 || isQuiet(stem) || tools.contains { terms(of: $0).stems.contains(stem) }
    }

    /// The words one slip away: a letter left out, doubled, wrong, or swapped with its neighbour. Two slips in a long word.
    static func nearest(to word: String, in known: Set<String>) -> [String] {
        let typed = Array(word.unicodeScalars), limit = typed.count >= 8 ? 2 : 1
        var best = limit, found: [String] = []
        for candidate in known where candidate.count >= 3 {
            let other = Array(candidate.unicodeScalars)
            // The first letter is hardly ever the wrong one, and in a short word there is little else to go by.
            guard typed.first == other.first || (typed.count >= 5 && other.count >= 5) else { continue }
            var slips = abs(other.count - typed.count) <= best ? distance(typed, other, atMost: best) : best + 1
            // Three letters are too few for a wrong one: "cat" is not a slip for "css".
            if typed.count == 3, slips > 0, other.count != 4 { slips = best + 1 }
            guard slips <= best else { continue }
            if slips < best { best = slips; found = [] }
            found.append(candidate)
        }
        if found.isEmpty, typed.count >= 5 {
            // The slip came before the word was finished: "timset" on its way to "timestamp".
            found = known.filter { word in
                let other = Array(word.unicodeScalars)
                return other.count > typed.count && other.first == typed.first && distance(typed, Array(other.prefix(typed.count)), atMost: 1) <= 1
            }
        }
        // A wrong or swapped letter keeps the length, so a word as long as the typed one is the likelier.
        return Array(found.sorted { (abs($0.count - word.count), $0) < (abs($1.count - word.count), $1) }.prefix(4))
    }

    /// How many slips lie between two words; more than `limit` is only said to be more.
    static func distance(_ a: [Unicode.Scalar], _ b: [Unicode.Scalar], atMost limit: Int) -> Int {
        guard abs(a.count - b.count) <= limit else { return limit + 1 }
        var beforeLast = [Int](repeating: 0, count: b.count + 1), last = Array(0...b.count)
        for i in a.indices {
            var row = [i + 1] + [Int](repeating: 0, count: b.count)
            for j in b.indices {
                row[j + 1] = min(last[j + 1] + 1, row[j] + 1, last[j] + (a[i] == b[j] ? 0 : 1))
                if i > 0, j > 0, a[i] == b[j - 1], a[i - 1] == b[j] { row[j + 1] = min(row[j + 1], beforeLast[j - 1] + 1) }
            }
            if row.min() ?? 0 > limit { return limit + 1 }
            (beforeLast, last) = (last, row)
        }
        return last[b.count]
    }

    // MARK: The words of a tool

    struct Terms: Sendable {
        /// As they are written, for beginnings and slips.
        var words: Set<String> = []
        /// Without their endings, so that "comparing" finds "compare".
        var stems: Set<String> = []
        var phrases: [String] = []
    }

    static func terms(of tool: AnyTool) -> Terms {
        // A built-in tool never changes; a script can be edited at any time.
        guard tool.kind == .native else { return makeTerms(tool) }
        if let known = cache.withLock({ $0[tool.id] }) { return known }
        let made = makeTerms(tool)
        cache.withLock { $0[tool.id] = made }
        return made
    }

    private static let cache = OSAllocatedUnfairLock<[String: Terms]>(initialState: [:])

    private static func makeTerms(_ tool: AnyTool) -> Terms {
        let entry = SmartBox.Advisor.vocabulary[tool.id]
        let text = ([tool.name, entry?.words ?? tool.summary, entry?.about ?? ""] + tool.keywords).joined(separator: " ")
        let words = SmartBox.Advisor.tokens(text).filter { $0.count >= 2 }
        return Terms(words: Set(words), stems: Set(words.map(SmartBox.Advisor.stem)).filter { !isQuiet($0) }, phrases: entry?.phrases ?? [])
    }

    /// "texts" and "files" say no more than "text" and "file" do: every tool takes them.
    private static func isQuiet(_ stem: String) -> Bool { quietStems.contains(stem) }
    private static let quietStems = Set(SmartBox.Advisor.quietWords.map(SmartBox.Advisor.stem)).union(SmartBox.Advisor.quietWords)

    static func ordered(_ hits: [Hit]) -> [Hit] {
        // Score, then name, so equal matches never change places between two keys.
        hits.sorted { $0.score != $1.score ? $0.score > $1.score : $0.tool.name.localizedStandardCompare($1.tool.name) == .orderedAscending }
    }
}
