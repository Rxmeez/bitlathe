import Foundation

/// More than one part in a request. "a uuid and also a 16 char password" are two wishes, and both are answered.
/// "format this json but sort the keys" is one with a condition: what the rules know is done, and what they do not is named.
/// A part that nobody understood never makes the rest of the request unsure, and is never passed over without a word.
extension SmartBox {

    // MARK: Two wishes

    /// The tool id of an answer made of several (`Action.tool`). It is in no list of tools.
    public static let wishesID = "several.wishes"
    /// The option that names the tool to open in place of one.
    public static let opensKey = "opens"

    nonisolated(unsafe) private static let joint = /(?i)\s*,?\s+(?:and|plus|&|as well as|along with)(?:\s+(?:also|then|another))*\s+|\s*,\s+(?:also\s+)?/
    /// A second wish says that something is to be made ("a password", "3 ulids", "random pin") or brings its own data.
    nonisolated(unsafe) private static let opensWish = /(?i)(?:give me |make me |i need |i want |get me |show me |generate |what is |what's )?(?:(?:an?|another|one|some|two|three|four|five|six|ten|\d+|random|the)\s+\S.*|(?:md5|sha-?\d\S*|crc32|blake\S+|base64|base32|hex|url encode|rot13)\s+(?:hash )?(?:of|for)\s+\S.*)/

    static func wishes(_ text: String, tools: [String: AnyTool], reading: (String) -> Understood) -> Command? {
        guard (9...240).contains(text.utf8.count), !text.contains(where: { $0.isNewline || "{}<>".contains($0) }), [" and ", " plus ", ",", " & ", " as well as ", " along with "].contains(where: text.contains) else { return nil }
        let cuts = text.matches(of: joint).map(\.range)
        guard (1...5).contains(cuts.count) else { return nil }
        func pieces(_ cuts: [Range<String.Index>]) -> [String] {
            var out: [String] = [], from = text.startIndex
            for c in cuts { out.append(String(text[from..<c.lowerBound])); from = c.upperBound }
            return (out + [String(text[from...])]).map { $0.trimmingCharacters(in: .whitespaces) }
        }
        // All of them, or one cut and the rest belongs to one side: "a password with 2 digits and a symbol, and a uuid".
        for cuts in cuts.count == 1 ? [cuts] : [cuts] + cuts.reversed().map({ [$0] }) {
            let said = pieces(cuts)
            guard said.dropFirst().allSatisfy({ $0.wholeMatch(of: opensWish) != nil }) else { continue }
            var parts: [Action] = []
            for piece in said {
                guard piece.count >= 3, case let r = reading(piece), let a = r.command?.actions.first ?? r.intent?.actions.first,
                      !a.opensTool, a.unmet == nil, a.correction == nil, a.secondaryInput == nil, a.tool.id != wishesID else { break }
                // "the user and a password": one word of prose is no wish, and half a sum is none either.
                guard isMade(a) || (r.intent != nil || r.command != nil) && piece.split(separator: " ").count >= 3 && !(a.inputOverride ?? "").isEmpty else { break }
                parts.append(a)
            }
            guard parts.count == said.count, parts.contains(where: isMade) || Set(parts.map(\.key)).count == parts.count else { continue }
            return together(parts)
        }
        return nil
    }

    static func isMade(_ a: Action) -> Bool { a.tool.io.input == .none || a.tool.id == "id.generate" && a.options["mode"]?.stringValue != "decode" }

    /// "2 UUIDs, version 4" → "UUID"; "Password, 16 characters" → "Password".
    private static func name(of a: Action, isMany: Bool) -> String {
        let head = String((a.headline ?? a.title).split(separator: ",").first ?? "").trimmingCharacters(in: .whitespaces)
        guard isMade(a) else { return head }
        var words = head.split(separator: " ").map(String.init)
        if words.count > 1, let first = words.first, first.replacingOccurrences(of: ",", with: "").allSatisfy(\.isNumber) { words.removeFirst() }
        if isMany, let last = words.last, last.hasSuffix("s"), !last.hasSuffix("ss") { words[words.count - 1] = String(last.dropLast()) }
        let name = words.joined(separator: " ")
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    /// One answer out of several requests: each is run by its own tool, and shown on lines of its own.
    private static func together(_ parts: [Action]) -> Command? {
        guard let first = parts.first else { return nil }
        // Known before anything runs, so that the screen can ask for them by name.
        var labels: [[String]] = [], used: [String: Int] = [:]
        for a in parts {
            let n = isMade(a) ? max(a.options["count"]?.intValue ?? 1, 1) : 1
            let name = name(of: a, isMany: n > 1)
            guard n <= 12 else { labels.append([]); continue }
            labels.append((0..<n).map { _ in used[name, default: 0] += 1; return "\(name) \(used[name] ?? 1)" })
        }
        labels = labels.map { $0.map { l in used[String(l.dropLast(2))] == 1 && l.hasSuffix(" 1") ? String(l.dropLast(2)) : l } }
        let isList = labels.allSatisfy { !$0.isEmpty } && labels.joined().count <= 12
        let named = labels
        let tool = AnyTool(id: wishesID, name: first.tool.name, summary: first.tool.summary, category: first.tool.category, symbol: first.tool.symbol,
                           io: ToolIO(input: .none), kind: .native) { _, _ in
            var rows: [MetaRow] = [], blocks: [String] = [], warnings: [String] = []
            for (a, labels) in zip(parts, named) {
                var output = try await a.tool.run(ToolInput(.text(a.inputOverride ?? ""), secondary: a.secondaryInput.map { .text($0) }), options: a.options)
                warnings += output.warnings
                if let step = a.then { output = try await step.tool.run(ToolInput(.text(output.payload.text ?? "")), options: step.options); warnings += output.warnings }
                let last = a.then?.tool ?? a.tool
                let answer = isMade(a) ? nil : SmartBox.answer(output, tool: last, input: a.inputOverride ?? "", wants: a.answerFact)
                let text = answer?.copyText ?? output.payload.text ?? ""
                let lines = text.split(separator: "\n").map(String.init)
                if isList, lines.count == labels.count { rows += zip(labels, lines).map { MetaRow($0, $1, style: .mono) } }
                else { rows.append(MetaRow(labels.first ?? a.title, answer?.headline ?? text, style: .mono, copy: text)) }
                blocks.append("\(a.headline ?? a.title):\n\(text)")
            }
            return ToolOutput(text: isList ? rows.map { "\($0.label): \($0.copyText)" }.joined(separator: "\n") : blocks.joined(separator: "\n\n"), metadata: isList ? rows : [], warnings: warnings)
        }
        let heads = parts.map { a in (a.headline ?? a.title).split(separator: ",").first.map(String.init) ?? a.title }
        func low(_ s: String) -> String { s.dropFirst().first?.isLowercase == true ? s.prefix(1).lowercased() + s.dropFirst() : s }
        var action = Action(key: wishesID + "|" + parts.map(\.key).joined(separator: "+"), tool: tool, options: [opensKey: .string(first.tool.id)], then: nil, inputOverride: "", opensTool: false,
                            title: "Both", detail: nil, reason: "Everything you asked for", confidence: 0.96, learned: 0, headline: list(heads.enumerated().map { $0 == 0 ? $1 : low($1) }))
        action.answerFact = isList ? several(labels.flatMap { $0 }) : nil
        action.isWhole = true
        return Command(name: "wishes", actions: [action], isExact: true)
    }

    // MARK: A clause

    nonisolated(unsafe) private static let seam = /(?i)\s*[,;]\s*|\s*\?\s+|\s+(?=(?:but|and|with|without|using|while|then|plus|so|because|except)\s)/

    /// Without data in brackets "and" mostly joins what belongs together: "every 7 hours and 10 minutes".
    nonisolated(unsafe) private static let looseSeam = /(?i)\s*[,;]\s*|\s*\?\s+|\s+(?=but\s|and\s+(?:is|does|do|are|can|will|would)\s)/

    /// What the longest part of the request that the rules know gives, with the rest of it: done with the same words said another
    /// way, seen to by the answer, or named.
    static func clauses(_ text: String, tools: [String: AnyTool], reading: (String) -> Understood) -> Understood? {
        guard text.utf8.count <= 200_000 else { return nil }
        let beside = beside(text) ?? inline(text), hasBlock = beside.map { b in b.data.first.map { "{[<".contains($0) } ?? false } ?? false
        let isAbove = beside.map { b in text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(b.words) } ?? true
        let line = (beside?.words ?? text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.contains(where: \.isNewline), line.count <= 200, (4...26).contains(line.split(separator: " ").count), !Advisor.isNote(line) else { return nil }
        guard beside != nil || line.contains(where: { ",;?".contains($0) }) || line.contains("but ") || line.contains(" and ") else { return nil }
        func whole(_ words: String) -> String {
            guard let data = beside?.data else { return words }
            if inline(text) != nil, !text.contains(where: \.isNewline), !hasBlock { return words + ": " + data }
            let gap = hasBlock && !text.contains("\n" + data) && !text.contains(data + "\n") ? " " : "\n"
            return isAbove ? words + (gap == " " ? " " : ":\n") + data : data + gap + words
        }
        for cut in beside == nil ? Array(line.matches(of: looseSeam).reversed().prefix(2)) : Array(line.matches(of: seam).reversed().prefix(5)) {
            let main = line[..<cut.range.lowerBound].trimmingCharacters(in: .whitespaces), rest = line[cut.range.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " .,;:!?"))
            guard main.split(separator: " ").count >= 2, !rest.isEmpty, rest.split(separator: " ").count <= 14 else { continue }
            // "3 march, room 12": more of a note, and no wish.
            if beside == nil, rest.split(separator: " ").count <= 3, rest.contains(where: \.isNumber) { continue }
            let r = reading(whole(main))
            guard let a = r.command?.actions.first ?? r.intent?.actions.first, !a.opensTool, a.unmet == nil, a.tool.id != wishesID else { continue }
            // Without a block of its own the data is words as well, and the clause may be more of it: "hash browns, eggs and toast".
            guard beside != nil || r.command != nil || (r.intent?.data ?? "").contains(where: { !$0.isLetter && !$0.isWhitespace }) else { continue }
            let clause = rest.replacing(/(?i)^(?:(?:but|and|then|also|plus)\s+)+/, with: "")
            // "but sort the keys": the same thing said with "and" is known.
            // Not where it holds something back: "with except the first" would look for those words, and "and keep the blank
            // lines" is the opposite of what the rules know about blank lines.
            for link in ["and", "with"] where beside != nil && !holdsBack(clause) {
                if case let r = reading(whole("\(main) \(link) \(clause)")), let b = r.command?.actions.first ?? r.intent?.actions.first, b.unmet == nil, !b.opensTool, b.key != a.key, !looks(for: clause, b) { return r }
            }
            return saying(isSeenTo(clause, by: a) ? nil : clause, r)
        }
        return nil
    }

    /// "format this sql but with lowercase keywords: SELECT …": the words, a colon, and the data on one line.
    private static func inline(_ text: String) -> (words: String, data: String)? {
        guard text.utf8.count <= 20_000, text.contains(": "), let m = text.trimmingCharacters(in: .whitespacesAndNewlines).wholeMatch(of: /([A-Za-z][^:{}<>=\n]{8,160}):\s+(\S.*)/), !m.1.contains("://") else { return nil }
        return (String(m.1), String(m.2))
    }

    /// "with drop the ones with foo" is read as lines that have those words in them. What is to be done is never what to look for.
    private static func looks(for clause: String, _ a: Action) -> Bool {
        clause.contains(" ") && a.options.values.contains { $0.stringValue.caseInsensitiveCompare(clause) == .orderedSame }
    }

    private static func holdsBack(_ clause: String) -> Bool {
        clause.contains(/(?i)^(?:except|excluding|unless|ignoring|ignore|apart from|other than|only|not|no|never|don't|dont|do not|without|keep|keeping|leave|leaving|preserve|preserving|skip|skipping)\b/)
    }

    private static func isSeenTo(_ clause: String, by a: Action) -> Bool {
        let low = clause.lowercased()
        // Every answer about contrast says what it is enough for.
        if a.answerFact == "Contrast vs ", low.contains(/\b(?:aa|aaa|wcag|accessib\w*|a11y|readable|legible|pass|passes|fail|fails|enough|ok|okay|good)\b/) { return true }
        // "but keep the key order": nothing here changes it unless it was asked to.
        if low.contains(/^(?:keep|leave|preserve|don't change|do not change)\b.*\border\b/), a.options["sortKeys"] != .bool(true), a.tool.category == .format { return true }
        // What it is for, and why: nothing to do about that.
        return low.contains(/^(?:so(?: that)?|because|cause|since|it's for|its for|for) (?:i|we|it|my|our|the|a|an|me|us|they|he|she|testing|tests|work|production|dev|development)\b/) && !low.contains(/\d|\b(?:column|line|row|key)s?\b/)
    }

    static func saying(_ unmet: String?, _ r: Understood) -> Understood {
        func said(_ actions: [Action]) -> [Action] {
            guard var first = actions.first else { return actions }
            first.unmet = unmet
            first.isWhole = true
            return [first] + actions.dropFirst()
        }
        if let c = r.command { return (Command(name: c.name, actions: said(c.actions), isExact: c.isExact), nil) }
        return (nil, r.intent.map { var i = Intent(name: $0.name, data: $0.data, actions: said($0.actions)); i.isExact = $0.isExact; return i })
    }

    // MARK: Words beside data

    /// `{"name":"api"} but for a java dev`: the JSON is sound, and the words after it are no mistake in it. The data gets its
    /// answer, and the words are named.
    static func lifted(_ trimmed: String, reading: (String) -> Analysis?) -> Analysis? {
        guard trimmed.utf8.count <= 500_000, let (words, data) = beside(trimmed), data.first.map({ "{[".contains($0) }) == true, isWholeJSON(data),
              !words.contains(where: \.isNumber) || words.split(separator: " ").count >= 3, var inside = reading(data), inside.kind == .data else { return nil }
        for i in inside.actions.indices where inside.actions[i].inputOverride == nil && !inside.actions[i].opensTool { inside.actions[i].inputOverride = data }
        // "response body: {…}" is a label.
        if words.split(separator: " ").count >= 2, Advisor.asks(words) || words.contains(/(?i)^(?:but|for|as|in|to|with|without|only|and|then|now|make|explain|why)\b/), !inside.actions.isEmpty {
            inside.actions[0].unmet = words
        }
        return inside
    }
}
