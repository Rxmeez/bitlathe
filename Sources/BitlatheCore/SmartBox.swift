import Foundation

/// The engine behind the Smart Box home screen. Given whatever was pasted or typed, it works out what the text is,
/// which actions make sense, and orders them by detection confidence plus what this person chose before for the
/// same kind of data. Pure and synchronous: the app runs the chosen action with the tool's own engine.
public enum SmartBox {

    /// One suggested action: run `tool` with `options` (optionally followed by a second step).
    public struct Action: Sendable, Identifiable, Equatable {
        public var id: String { key }
        /// Stable identity used for learning: "tool.id", "tool.id|mode=minify", or "tool.id>next.id" for chains.
        public let key: String
        public let tool: AnyTool
        public let options: OptionValues
        /// A second step for chained actions (Base64 decode, then format the JSON inside).
        public let then: Step?
        /// Text to run instead of the box contents (typed commands such as "now").
        public var inputOverride: String?
        /// True when the action only opens the tool's full screen (a word matched a tool that needs more input).
        public let opensTool: Bool
        /// Short label for the action chip ("JSON Formatter").
        public let title: String
        /// Secondary label (the chosen mode, "Minify"), if any.
        public let detail: String?
        /// Why it is suggested, from detection ("Valid JSON") or the command parser.
        public var reason: String
        public let confidence: Double
        /// How many times this person accepted this action for this kind of data.
        public var learned: Int
        /// What the answer is, in plain words, for the title over the result ("2 UUIDs, version 4", "Formatted JSON").
        /// Nil: the screen makes one from `title` and `detail`.
        public var headline: String? = nil
        /// Second text for tools that take two (comparing): "compare A with B" fills both sides.
        public var secondaryInput: String? = nil
        /// A condition of the request this does not meet ("but not the header"). Said wherever the action is offered or shown.
        public var unmet: String? = nil
        /// The rule that read the request accounted for every word of it: nothing is left to say about what it passed over.
        var isWhole = false
        /// How the input was read, where the request leaves that open: "101 read as hex".
        public var reading: String? = nil
        /// Of the facts a tool returns, the one that was asked for: "255 in hex" is answered by the row "Hex".
        public var answerFact: String? = nil
        /// What a slip of the keys was taken for, to show beside the answer: "Read as “uuids”".
        public var correction: String? = nil

        /// The data was taken out of a longer text: what stood around it, to show with the answer. Nil: nothing was left out.
        public var leftOut: String? = nil

        /// The answer is the same document, tidied: show it once, in place of the source, not underneath it.
        public var formatsInPlace: Bool { (tool.category == .format || tool.isViewer) && then == nil && inputOverride == nil && !opensTool }

        // 4 points per accept: one stray copy does not reorder things, two or three consistent choices do.
        public var score: Double { confidence * 100 + Double(min(learned, 40)) * 4 }
        public var isChain: Bool { then != nil }
    }

    public struct Step: Sendable, Equatable {
        public let tool: AnyTool
        public let options: OptionValues
        public init(tool: AnyTool, options: OptionValues = [:]) { self.tool = tool; self.options = options }
    }

    public enum Kind: Sendable, Equatable {
        /// Recognised data (JSON, a JWT, a timestamp…).
        case data
        /// A typed command ("3 uuid v7", "password", "now").
        case command
        /// Words that are not data: matching tools to open, plus general text tools.
        case words
    }

    /// How sure the box is, which decides what the screen says: an answer, an answer with a hint, or a question.
    public enum Certainty: Sendable, Equatable {
        /// Recognised data or an understood request: show the answer.
        case sure
        /// Probably this, but it could reasonably be something else: show the answer and say so.
        case likely
        /// Not recognised: say so and offer choices. Nothing is run as if it were the answer.
        case unsure
    }

    public struct Analysis: Sendable {
        public var kind: Kind
        /// Bucket for learning: the top detected tool's id ("jwt.debug"), "command:uuid", or "words".
        public var formatKey: String
        /// What it looks like, for people ("JSON Web Token").
        public var formatName: String
        public let confidence: Double
        public var actions: [Action]
        /// Credentials or keys: shown with a warning, and never handed to a model.
        public var isSensitive: Bool
        /// Short true statements for the "not sure" screen ("Stack trace", "12 lines"), what it looks like first. For
        /// data that was lifted out of something, one entry saying so ("JSON inside a log line").
        public var facts: [String] = []
        /// Said instead of "not sure" when nothing here can do what was asked.
        public var refusal: Refusal? = nil

        /// Confidence means the same everywhere: 0.9 and up parsed or could not be anything else, 0.7 and up strong,
        /// 0.5 and up probable. Fainter matches are never an answer: they become choices for unrecognised text.
        public var certainty: Certainty {
            switch kind {
            case .command: .sure
            case .data: confidence >= 0.7 ? .sure : .likely
            case .words: .unsure
            }
        }
    }

    /// formatKey → action key → times accepted.
    public typealias Learned = [String: [String: Int]]

    /// Tools that make sense for any plain text when nothing more specific matches.
    public static let textFallbackIDs = ["string.inspect", "text.case", "text.lines", "hash.generate", "url.encode", "base64.text"]

    // MARK: - Analysis

    public static func analyse(_ text: String, tools: [AnyTool], ignoring: Set<String> = [], learned: Learned = [:],
                               limit: Int = 6) -> Analysis? {
        // The rules look for "\n". What they take out of the text to run a tool on gets its own line endings back.
        guard let ending = LineEnding(of: text) else { return read(text, tools: tools, ignoring: ignoring, learned: learned, limit: limit) }
        var a = read(ending.removed(from: text), tools: tools, ignoring: ignoring, learned: learned, limit: limit)
        let actions = a?.actions ?? []
        a?.actions = actions.map { action in
            var action = action
            action.inputOverride = action.inputOverride.map(ending.restored(to:))
            action.secondaryInput = action.secondaryInput.map(ending.restored(to:))
            return action
        }
        return a
    }

    private static func read(_ text: String, tools: [AnyTool], ignoring: Set<String>, learned: Learned, limit: Int) -> Analysis? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let byID = Dictionary(tools.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        // Plain English and typed commands. Someone who said exactly what they want gets it first, whatever they usually pick.
        let request = request(in: trimmed, tools: byID)
        if let command = request.command {
            let key = "command:\(command.name)"
            let counts = command.isExact ? [:] : (learned[key] ?? [:]).filter { k, _ in command.actions.contains { $0.key == k } }
            return Analysis(kind: .command, formatKey: key, formatName: "Command", confidence: 0.95,
                            actions: rank(command.actions, learned: counts, tools: byID, limit: limit), isSensitive: false)
        }

        // A typed instruction ("sha256 hello", "to yaml {…}"): do that to the rest of the text. What the data
        // itself would get (the JSON formatter for JSON) stays one key away.
        if let intent = request.intent {
            let key = "intent:\(intent.name)"
            let dataTrimmed = intent.data.trimmingCharacters(in: .whitespacesAndNewlines)
            // "compare two texts" brings nothing yet, and there is nothing to count or to encode.
            let otherwise = dataTrimmed.isEmpty ? [] : plain(intent.data, trimmed: dataTrimmed, tools: tools, byID: byID, ignoring: ignoring, learned: [:], limit: limit)?.actions ?? []
            let offered = intent.actions + otherwise.filter { a in
                // The same tool again in its usual mode is only a choice for formatters ("Format" beside "Minify").
                !a.opensTool && a.inputOverride == nil && (a.tool.category == .format || !intent.actions.contains { $0.tool.id == a.tool.id })
            }.map { a in
                Action(key: a.key, tool: a.tool, options: a.options, then: nil, inputOverride: intent.data, opensTool: false,
                       title: a.title, detail: a.detail, reason: a.reason, confidence: min(a.confidence, 0.5), learned: 0, headline: a.headline)
            }
            // Only remembered choices that are on offer: a remembered "md5" must not reappear for "sha256 …".
            let counts = intent.isExact ? [:] : (learned[key] ?? [:]).filter { k, _ in offered.contains { $0.key == k } }
            return Analysis(kind: .command, formatKey: key, formatName: "Instruction", confidence: 0.97,
                            actions: rank(offered, learned: counts, tools: byID, limit: limit), isSensitive: looksSecret(intent.data))
        }
        let whole = plain(text, trimmed: trimmed, tools: tools, byID: byID, ignoring: ignoring, learned: learned, limit: limit)
        if whole?.actions.first.map({ $0.inputOverride == nil || $0.options["inputMode"] != nil }) ?? true, whole?.confidence ?? 0 < 0.95 || whole?.formatName.contains("mistake") == true,
           let inside = lifted(trimmed, reading: { plain($0, trimmed: $0, tools: tools, byID: byID, ignoring: ignoring, learned: learned, limit: limit) }) { return inside }
        // A tool's name, then data for it ("jwt eyJ…", "qr https://…"), when the text as a whole is not data.
        if whole?.kind != .data,
           let named = namedTool(trimmed, tools: tools, rest: { plain($0, trimmed: $0, tools: tools, byID: byID, ignoring: ignoring, learned: [:], limit: limit) }) {
            let key = "intent:tool"
            let offered = [named.action] + named.otherwise.filter { !$0.opensTool && $0.inputOverride == nil && $0.key != named.action.key }.map { a in
                Action(key: a.key, tool: a.tool, options: a.options, then: nil, inputOverride: named.data, opensTool: false,
                       title: a.title, detail: a.detail, reason: a.reason, confidence: min(a.confidence, 0.5), learned: 0, headline: a.headline)
            }
            let counts = (learned[key] ?? [:]).filter { k, _ in offered.contains { $0.key == k } }
            return Analysis(kind: .command, formatKey: key, formatName: "Instruction", confidence: 0.96,
                            actions: rank(offered, learned: counts, tools: byID, limit: limit), isSensitive: looksSecret(named.data))
        }
        return whole
    }

    /// Recognised data, or words (tool names, prose). `depth` counts wrappings already taken off.
    static func plain(_ text: String, trimmed: String, tools: [AnyTool], byID: [String: AnyTool], ignoring: Set<String>,
                      learned: Learned, limit: Int, depth: Int = 0) -> Analysis? {
        let trimmed = trimmed.utf8.contains(0x0D) ? trimmed.replacingOccurrences(of: "\r\n", with: "\n") : trimmed

        // "3/4/2026" and "03-04-2026" can be two dates, so how one was read is said, and the other is offered.
        if depth == 0, trimmed.utf8.count <= 24, !trimmed.contains("."), !ignoring.contains("time.unix"), let tool = byID["time.unix"], case let dates = slashed(trimmed, tool, confidence: 0.75), !dates.isEmpty {
            let learned = (learned[tool.id] ?? [:]).filter { $0.key.hasSuffix("&other") }
            return Analysis(kind: .data, formatKey: tool.id, formatName: "Date", confidence: 0.75, actions: rank(dates, learned: learned, tools: byID, limit: limit), isSensitive: false)
        }

        // The Base64 image tool takes pictures, but reads one from text as well.
        let usable = tools.filter { ($0.io.input == .text || $0.id == "base64.image") && !$0.sideEffects && $0.kind != .pipeline }
        var report = DetectionEngine.detect(text, tools: usable, ignoring: ignoring)
        // Tools are shown the start of a long text, where a JSON document is cut off and can only look like one. Here it
        // is read to its end, and a parse that succeeds settles the matter.
        if report.truncated, isWholeJSON(trimmed), !ignoring.contains("json.format"), let json = byID["json.format"] {
            report.results.removeAll { $0.tool.id == json.id }
            report.results.insert(DetectionResult(tool: json, score: DetectionScore(0.95, "Valid JSON")), at: 0)
        }
        // A user script claims text with a regex alone ("has a capital in it"), at a fixed 60 %. A built-in tool that
        // recognises the same text has looked harder, so it leads and the script follows.
        func weight(_ r: DetectionResult) -> Double { r.score.confidence - (r.tool.kind == .script ? 0.25 : 0) }
        if report.results.contains(where: { $0.tool.kind != .script }) {
            report.results = report.results.enumerated().sorted { weight($0.element) != weight($1.element) ? weight($0.element) > weight($1.element) : $0.offset < $1.offset }.map(\.element)
        }

        // Data inside something else. Pure wrapping (quotes, a code block) always comes off; otherwise only when the
        // whole is not something in its own right.
        if depth < 2 {
            let known = (report.results.first { $0.tool.kind != .script && !$0.tool.isViewer }?.score.confidence ?? 0) >= 0.7
            for wrapped in unwrappings(of: trimmed, tools: tools) where wrapped.firm || !known {
                guard !wrapped.inner.isEmpty, var inside = plain(wrapped.inner, trimmed: wrapped.inner.trimmingCharacters(in: .whitespacesAndNewlines), tools: tools, byID: byID,
                                                                 ignoring: ignoring, learned: learned, limit: limit, depth: depth + 1) else { continue }
                let fits = inside.kind == .data && inside.confidence >= wrapped.minimum && (wrapped.only?.contains(inside.formatKey) ?? true)
                // A block of Swift on its own: nothing to open it with, but it is that Swift and not a Markdown page.
                guard fits || (inside.kind == .words && wrapped.place == "in a code block" && trimmed.hasPrefix("```") && Detect.shape(wrapped.inner) != nil) else { continue }
                // {"a":1, is an object that is not finished: its comma is part of it, not something put after it.
                if inside.formatName.hasSuffix("with a mistake"), wrapped.place.hasPrefix("without the ") { continue }
                let already = inside.actions.contains { $0.inputOverride != nil }
                for i in inside.actions.indices where inside.actions[i].inputOverride == nil {
                    if !inside.actions[i].opensTool { inside.actions[i].inputOverride = wrapped.inner }
                }
                if fits, !already {
                    let what = "\(inside.formatName) \(wrapped.place)"
                    for i in inside.actions.indices where inside.actions[i].tool.id == inside.formatKey { inside.actions[i].reason = what }
                    inside.facts = [what]
                    let rest = wrapped.rest ?? Self.rest(of: trimmed, without: wrapped.inner)
                    for i in inside.actions.indices where !inside.actions[i].opensTool { inside.actions[i].leftOut = rest }
                }
                inside.isSensitive = inside.isSensitive || looksSecret(trimmed)
                return inside
            }
        }

        // Broken JSON is not valid JSON, so the formatter barely claims it (or not at all), yet it is the tool that
        // shows where the mistake is, and can usually mend it. Without this the best match is whatever regex fits.
        let nearMiss = "JSON with a mistake", fragment = "JSON fragment"
        var repairAction: Action?
        let pair = twoDocuments(trimmed)
        if looksLikeBrokenJSON(trimmed), !ignoring.contains("json.format"), let json = byID["json.format"],
           (report.results.first { $0.tool.id == "json.format" }?.score.confidence ?? 0) < 0.8, (report.results.first?.score.confidence ?? 0) < 0.8 {
            report.results.removeAll { $0.tool.id == "json.format" }
            // A "---" between two documents is not something the repair reads, so it gets them already joined.
            let joined = pair.map { "[\($0.0),\n\($0.1)]" }
            let repaired = trimmed.utf8.count <= 1_000_000 ? JSONRepair.repair(trimmed) : nil
            // One valid value per line is JSON Lines, not a mistake: say so, and lead with joining them.
            let isLines = pair != nil || (repaired.map { $0.fixes.count == 1 && $0.fixes[0].hasPrefix("joined") } ?? false)
            let name = isLines ? (pair == nil ? "JSON Lines" : "Two JSON documents") : trimmed.hasPrefix("\"") ? fragment : nearMiss
            report.results.insert(DetectionResult(tool: json, score: DetectionScore(isLines ? 0.9 : repaired == nil ? 0.6 : 0.8, name)), at: 0)
            report.results.sort { weight($0) > weight($1) }
            if repaired != nil || joined != nil {
                let options: OptionValues = ["inputMode": .string("repair")]
                repairAction = Action(key: key(json.id, options) + (isLines ? "&lines" : ""), tool: json, options: options, then: nil, inputOverride: joined,
                                      opensTool: false, title: isLines ? "Join into an array" : name == fragment ? "Format as JSON" : "Repair JSON", detail: nil,
                                      reason: pair != nil ? "Joined 2 values into one array" : repaired?.summary ?? "", confidence: isLines ? 0.97 : 0.82, learned: 0,
                                      headline: name == fragment ? "Formatted JSON" : nil)
            }
        }
        if let best = report.best, best.score.confidence >= 0.5 {
            // Weak guesses (a Base64 string "could be" an identifier for the case converter) only add noise.
            // User scripts match on a regex alone, so they count as alternatives only when they are as sure as the best.
            let floor = max(0.4, best.score.confidence - 0.3)
            let strong = report.results.filter {
                $0.tool.id == best.tool.id || ($0.score.confidence >= floor && ($0.tool.kind != .script || $0.score.confidence >= best.score.confidence))
            }
            var actions: [Action] = strong.prefix(limit + 2).map { r in
                action(r.tool, options: r.score.options, reason: r.score.reason, confidence: r.score.confidence)
            }
            let name = formatName(for: best)
            if ![nearMiss, fragment, "JSON Lines", "Two JSON documents"].contains(name) { actions.insert(contentsOf: modeVariants(of: best), at: min(1, actions.count)) }
            if best.tool.id == "env.inspect" {
                let options: OptionValues = ["output": .string("json")]
                actions.insert(Action(key: SmartBox.key(best.tool.id, options), tool: best.tool, options: options, then: nil, inputOverride: nil, opensTool: false, title: "As JSON", detail: nil,
                                      reason: "The same names and values as a JSON object", confidence: best.score.confidence - 0.05, learned: 0), at: min(1, actions.count))
            }
            // A pattern has nothing to be tried on yet. Tried on itself it "matches nothing", which says nothing.
            for i in actions.indices where actions[i].tool.id == "regex.test" && actions[i].options["pattern"] != nil { actions[i].inputOverride = "" }
            // What a server sent, on its own, for whoever wants to work with it.
            if best.tool.id == "http.reference", depth == 0, let body = Detect.httpBody(of: trimmed),
               let inside = plain(body, trimmed: body, tools: tools, byID: byID, ignoring: ignoring, learned: [:], limit: limit, depth: depth + 1), inside.kind == .data, let own = inside.actions.first, !own.opensTool {
                var alone = Action(key: "body|" + own.key, tool: own.tool, options: own.options, then: own.then, inputOverride: own.inputOverride ?? body, opensTool: false, title: "Only the \(inside.formatName)", detail: nil,
                                   reason: "\(inside.formatName) in the body", confidence: best.score.confidence - 0.05, learned: 0, headline: own.headline)
                alone.leftOut = Self.rest(of: trimmed, without: body)
                actions.insert(alone, at: min(1, actions.count))
            }
            if best.tool.isViewer { actions += viewerActions(for: trimmed, best: best, tools: byID).filter { !ignoring.contains($0.tool.id) } }
            if let repairAction {
                // For JSON Lines, and for a piece of an object, the plain formatter can only report an error; the join or
                // the added braces replace it.
                if repairAction.title != "Repair JSON" { actions.removeAll { $0.tool.id == "json.format" } }
                actions.insert(repairAction, at: 0)
            }
            if best.tool.id == "json.format", let diff = byID["text.diff"], let (first, second) = pair {
                // Its own key: a remembered "compare" must not come back for text that has nothing to compare.
                actions.insert(Action(key: "text.diff&two", tool: diff, options: [:], then: nil, inputOverride: first, opensTool: true, title: "Compare the two", detail: nil,
                                      reason: "Two JSON documents in one paste", confidence: best.score.confidence - 0.01, learned: 0, headline: "Changes", secondaryInput: second),
                               at: min(1, actions.count))
            }
            let key = best.tool.id
            // Part of a log is never what a paste opens with, however often it was chosen: the rest would be missing unseen.
            // An .env file's answer was JSON once, and is remembered so.
            // Neither is the other reading of a date, which only a date with slashes has.
            let learned = (learned[key] ?? [:]).filter { !$0.key.contains("|level=") && !$0.key.hasSuffix("&other") && $0.key != "env.inspect" }
            let sensitive = !best.tool.historyEnabledByDefault || looksSecret(trimmed)
            return Analysis(kind: .data, formatKey: key, formatName: name, confidence: best.score.confidence,
                            actions: headlined(rank(actions, learned: learned, tools: byID, limit: limit)), isSensitive: sensitive)
        }

        // Not data. Say what it looks like, and offer what helps with that kind of text.
        let shape = Detect.shape(trimmed)
        if shape == .number, let number = NumberFacts.plain(trimmed), !ignoring.contains("math.calc"), let tool = byID["math.calc"] {
            var about = Action(key: "math.calc", tool: tool, options: [:], then: nil, inputOverride: trimmed, opensTool: false, title: "About this number", detail: nil, reason: "A number by itself", confidence: 0.75, learned: 0, headline: trimmed)
            about.answerFact = NumberFacts.names(for: number)
            let others = textActions(for: trimmed, shape: shape, isList: false, tools: byID).filter { !ignoring.contains($0.tool.id) }
            return Analysis(kind: .data, formatKey: "number", formatName: "Number", confidence: 0.75, actions: headlined(rank([about] + others, learned: learned["number"] ?? [:], tools: byID, limit: limit)), isSensitive: false)
        }
        let emoji = Emoji.all(in: trimmed)
        if shape == .emoji, !emoji.isEmpty, emoji.count <= 12, !ignoring.contains("string.inspect"), let tool = byID["string.inspect"] {
            var about = Action(key: "string.inspect&emoji", tool: tool, options: [:], then: nil, inputOverride: trimmed, opensTool: false, title: "About \(emoji.count == 1 ? "this" : "these") emoji", detail: nil, reason: "Emoji", confidence: 0.75, learned: 0, headline: "Emoji")
            about.answerFact = emoji.map { String($0.character) }.joined(separator: "\n")
            let others = textActions(for: trimmed, shape: shape, isList: false, tools: byID).filter { !ignoring.contains($0.tool.id) }
            return Analysis(kind: .data, formatKey: "emoji", formatName: "Emoji", confidence: 0.75, actions: headlined(rank([about] + others, learned: learned["emoji"] ?? [:], tools: byID, limit: limit)), isSensitive: false)
        }
        let list = shape == nil || shape == .urlList || shape == .emailList ? listFacts(trimmed) : nil
        var actions: [Action] = []
        // A sentence that happens to mention a format is not looking for its tool.
        if shape == nil, isShortPhrase(trimmed), !Advisor.isNote(trimmed), trimmed.split(separator: " ").count <= 4 || Advisor.asks(trimmed) {
            for (i, tool) in searchTools(trimmed, in: tools.filter { $0.kind != .pipeline }, limit: 4).filter({ trimmed.count > 2 || startsAName(trimmed, of: $0) }).enumerated() {
                let runnable = tool.io.input == .none
                actions.append(Action(key: "open:" + tool.id, tool: tool, options: [:], then: nil, inputOverride: runnable ? "" : nil,
                                      opensTool: !runnable, title: tool.name, detail: runnable ? nil : "Open",
                                      reason: tool.summary, confidence: 0.6 - Double(i) * 0.02, learned: 0))
            }
        }
        // A list (several short lines): say what is wrong with it, and offer the fix, before the general text tools.
        if let list, let lines = byID["text.lines"], !ignoring.contains("text.lines") {
            func line(_ operation: String, _ title: String, _ reason: String, _ confidence: Double) -> Action {
                let options: OptionValues = ["operation": .string(operation)]
                return Action(key: SmartBox.key(lines.id, options), tool: lines, options: options, then: nil, inputOverride: nil, opensTool: false,
                              title: title, detail: nil, reason: reason, confidence: confidence, learned: 0)
            }
            if list.repeated > 0 {
                actions.append(line("dedupe", "Remove duplicates", list.repeated == 1 ? "1 line is repeated" : "\(list.repeated) lines are repeated", 0.58))
            }
            if !list.sorted { actions.append(line("sort", "Sort lines", "\(list.count) lines, not in order", 0.56)) }
        }
        // Faint matches are worth a try, not an answer. A digest or a language we can name is not one of them.
        switch shape {
        case nil, .number:
            for r in report.results.prefix(2) where r.tool.kind != .script {
                var a = action(r.tool, options: r.score.options, reason: "Might be: \(formatName(for: r))", confidence: min(0.5, r.score.confidence + 0.05))
                a = Action(key: a.key, tool: a.tool, options: a.options, then: nil, inputOverride: nil, opensTool: false, title: tryTitle(r), detail: nil,
                           reason: a.reason, confidence: a.confidence, learned: 0)
                actions.append(a)
            }
        default: break
        }
        actions += textActions(for: trimmed, shape: shape, isList: list != nil, tools: byID).filter { !ignoring.contains($0.tool.id) }
        let key = list == nil ? "words" : "lines"
        // What was chosen for other text counts for what is on offer here, but does not add to it: a phone number is not
        // changed into binary because a number once was.
        let offered = Set(actions.map(\.key))
        let counts = (learned[key] ?? [:]).filter { offered.contains($0.key) }
        let isSearch = shape == nil && list == nil && actions.first?.opensTool == true
        return Analysis(kind: .words, formatKey: key, formatName: isSearch ? "Tool search" : shape?.name ?? (list == nil ? "Text" : "List"),
                        confidence: 0.4, actions: headlined(eachOnce(rank(actions, learned: counts, tools: byID, limit: limit * 2)).prefix(limit).map { $0 }),
                        isSensitive: looksSecret(trimmed), facts: facts(trimmed, shape: shape, isList: list != nil))
    }

    /// One choice for each thing that can be done. Two for one tool only where they do different things to a list.
    private static func eachOnce(_ actions: [Action]) -> [Action] {
        var seen = Set<String>()
        return actions.filter { a in a.tool.id == "text.lines" || seen.insert(a.tool.id).inserted }
    }

    /// "qr" and "js" name tools. "OK" only shares letters with some.
    private static func startsAName(_ word: String, of tool: AnyTool) -> Bool {
        ([tool.id, tool.name] + tool.keywords).contains { $0.lowercased().split { !$0.isLetter && !$0.isNumber }.contains { $0 == word.lowercased() || word.count > 2 && $0.hasPrefix(word.lowercased()) } }
    }

    /// Fills in the title of each answer that does not have one.
    /// What to offer after "Not right?": everything but the tool that was not right, the next best first, and what works on
    /// any text where little else is left.
    public static func otherChoices(for text: String, in analysis: Analysis, rejecting rejected: Action, tools: [AnyTool], limit: Int = 6) -> [Action] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let byID = Dictionary(tools.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // Another mode of the same formatter is another answer; another row about the same tool is not.
        func isSame(_ a: Action) -> Bool { a.key == rejected.key || a.tool.id == rejected.tool.id && (analysis.kind == .words || a.title == a.tool.name) }
        var choices = analysis.actions.filter { !isSame($0) }
        if choices.count < 3 {
            let have = Set(choices.map(\.tool.id)).union([rejected.tool.id])
            choices += headlined(textActions(for: trimmed, shape: Detect.shape(trimmed), isList: listFacts(trimmed) != nil, tools: byID)).filter { !have.contains($0.tool.id) }
        }
        return Array(choices.prefix(limit))
    }

    private static func headlined(_ actions: [Action]) -> [Action] {
        actions.map { a in
            var a = a
            // "Swift code", "Stack trace": what it is says more than that it is code.
            if a.headline == nil, a.tool.isViewer, a.options.isEmpty { a.headline = a.reason }
            if a.headline == nil { a.headline = headline(a) }
            return a
        }
    }

    /// After the first step ran: if its output is itself structured data (Base64 that hides JSON), returns a
    /// chained action that runs both. `nil` when the output is not worth a second step.
    public static func chain(after action: Action, output: String, tools: [AnyTool]) -> Action? {
        // Someone who asked for YAML has YAML: tidying what was asked for is a step nobody mentioned.
        guard action.then == nil, !action.opensTool, action.tool.category != .convert, !output.isEmpty, output.utf8.count < DetectionEngine.maxInputBytes else { return nil }
        // What was just made is as it was asked for. "Password: x#1" is no YAML with a remark at its end.
        guard !isMade(action) else { return nil }
        // "[]" or "{}" is valid JSON with nothing in it: formatting it adds a step and shows nothing.
        guard output.trimmingCharacters(in: .whitespacesAndNewlines).count > 2 else { return nil }
        let structured: Set<String> = ["json.format", "yaml.format", "xml.format", "toml.format"]
        let candidates = tools.filter { structured.contains($0.id) }
        guard let best = DetectionEngine.detect(output, tools: candidates).best, best.score.confidence >= 0.9,
              best.tool.id != action.tool.id else { return nil }
        // Already pretty (multi-line, indented)? Then a second step adds nothing.
        if output.contains("\n  ") { return nil }
        return Action(key: action.key + ">" + best.tool.id, tool: action.tool, options: action.options,
                      then: Step(tool: best.tool, options: best.score.options), inputOverride: nil, opensTool: false,
                      title: "\(action.title) → \(best.tool.name)", detail: nil,
                      reason: "Then \(best.tool.name) on the result", confidence: action.confidence + 0.001, learned: 0)
    }

    /// Learning key for an action stored as text (`tool.id|k=v&k=v`), back to an action.
    public static func action(fromKey key: String, tools: [String: AnyTool], reason: String = "You chose this before") -> Action? {
        let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
        guard let first = parts.first, !first.contains(">"), !first.hasPrefix("open:"), let tool = tools[first],
              tool.io.input == .text else { return nil }
        var options: OptionValues = [:]
        if parts.count == 2 {
            for pair in parts[1].split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
                guard kv.count == 2, let field = tool.optionFields.first(where: { $0.key == kv[0] }) else { continue }
                options[kv[0]] = OptionValue.parse(kv[1], like: field)
            }
        }
        return action(tool, options: options, reason: reason, confidence: 0.35)
    }

    // MARK: - Helpers

    static func action(_ tool: AnyTool, options: OptionValues, reason: String, confidence: Double) -> Action {
        Action(key: key(tool.id, options), tool: tool, options: options, then: nil, inputOverride: nil, opensTool: false,
               title: tool.name, detail: modeLabel(tool, options), reason: reason, confidence: confidence, learned: 0)
    }

    static func key(_ toolID: String, _ options: OptionValues) -> String {
        guard !options.isEmpty else { return toolID }
        return toolID + "|" + options.keys.sorted().map { "\($0)=\(options[$0]!.stringValue)" }.joined(separator: "&") // swiftlint:disable:this force_unwrapping
    }

    /// The label of the chosen "mode" (or first segmented field) value, e.g. "Decode".
    static func modeLabel(_ tool: AnyTool, _ options: OptionValues) -> String? {
        for field in tool.optionFields {
            guard let value = options[field.key] else { continue }
            switch field.kind {
            case .segmented(let choices), .picker(let choices):
                if field.key == "mode" || field.key == "kind" || field.key == "direction" {
                    return choices.first { $0.value == value.stringValue }?.label
                }
            default: continue
            }
        }
        return nil
    }

    /// For the best match, the other values of its mode switch ("Minify", "Validate") when detection did not pick one.
    static func modeVariants(of best: DetectionResult) -> [Action] {
        // Only formatters: their modes are different views of the same data (Format, Minify, Validate). For encoders
        // and the like the other mode is the inverse (Encode for something already encoded), which is noise.
        guard best.tool.category == .format, best.score.options["mode"] == nil,
              let field = best.tool.optionFields.first(where: { $0.key == "mode" }) else { return [] }
        let choices: [OptionChoice]
        switch field.kind {
        case .segmented(let c), .picker(let c): choices = c
        default: return []
        }
        return choices.filter { $0.value != field.defaultValue.stringValue }.prefix(2).enumerated().map { i, choice in
            var opts = best.score.options
            opts["mode"] = .string(choice.value)
            return Action(key: key(best.tool.id, opts), tool: best.tool, options: opts, then: nil, inputOverride: nil, opensTool: false,
                          title: choice.label, detail: nil, reason: "\(choice.label) with \(best.tool.name)",
                          confidence: best.score.confidence - 0.05 - Double(i) * 0.01, learned: 0)
        }
    }

    /// Orders by score (detection plus learning), adds remembered actions detection did not offer, de-duplicates.
    static func rank(_ actions: [Action], learned: [String: Int], tools: [String: AnyTool], limit: Int) -> [Action] {
        var all = actions
        for (key, _) in learned where !all.contains(where: { $0.key == key }) {
            if let a = action(fromKey: key, tools: tools) { all.append(a) }
        }
        var seen = Set<String>()
        let unique = all.filter { seen.insert($0.key).inserted }
        // Two chips that read the same ("JSON Formatter" as detected, and as remembered with other options) are one
        // choice to the person: keep the better-ranked one.
        func label(_ a: Action) -> String { a.title + "\u{1}" + (a.detail ?? "") + "\u{1}" + (a.then?.tool.id ?? "") + (a.opensTool ? "\u{1}open" : "") }
        let withLearning = unique.enumerated().map { i, a -> (Int, Action) in
            var a = a
            a.learned = learned[a.key] ?? 0
            return (i, a)
        }
        var labels = Set<String>()
        return withLearning
            .sorted { $0.1.score != $1.1.score ? $0.1.score > $1.1.score : $0.0 < $1.0 }
            .map(\.1)
            .filter { labels.insert(label($0)).inserted }
            .prefix(limit)
            .map { $0 }
    }

    /// A JSON object or array that parses from start to end. For texts too long for `AnyTool.detect`.
    static func isWholeJSON(_ s: String) -> Bool {
        guard let first = s.utf8.first, let last = s.utf8.last, s.utf8.count <= DetectionEngine.maxInputBytes,
              first == UInt8(ascii: "{") && last == UInt8(ascii: "}") || first == UInt8(ascii: "[") && last == UInt8(ascii: "]") else { return false }
        return (try? JSONSerialization.jsonObject(with: Data(s.utf8))) != nil
    }

    /// Starts like JSON and has JSON's punctuation, whether or not it parses. Also a piece out of the middle of an
    /// object: `"name": "x", "age": 3`.
    static func looksLikeBrokenJSON(_ s: String) -> Bool {
        guard let first = s.first, "{[\"".contains(first) else { return false }
        let sample = String(s.prefix(4096))
        guard !sample.contains("=>") else { return false }                                       // PHP
        let quote = "[\"'\u{201C}\u{201D}\u{2018}\u{2019}]"
        if first == "\"" { return Detect.matches("^\"(?:[^\"\\\\\\n]|\\\\.)*\"\\s*:\\s*(?:[\\[{\"\\d-]|true|false|null)", sample) }
        if first == "{" {
            return Detect.matches("^\\{\\s*(?:\(quote)[^\\n]*?\(quote)?\\s*[:,}\\d\"]|[\\w$-]+\\s*:\\s*(?:\(quote)|[\\[{\\d-]|true|false|null|[Tt]rue|[Ff]alse|None))", sample)
        }
        return Detect.matches("^\\[\\s*(?:\(quote)|[\\[{]\\s*(?:\(quote)|\\w+\\s*:))|^\\[[\\d\\s,.+-]+\\]$", sample) && (sample.contains(",") || sample.contains(":"))
    }

    /// For text that is a list (three or more short lines): how many lines repeat an earlier one, and whether it is in order.
    static func listFacts(_ s: String) -> (count: Int, repeated: Int, sorted: Bool)? {
        let lines = s.split(whereSeparator: \.isLineBreak).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard lines.count >= 3, lines.count <= 50_000, lines.allSatisfy({ $0.count <= 200 }) else { return nil }
        // Prose wrapped over lines is not a list: most list items are a few words.
        let wordy = lines.filter { $0.split(separator: " ").count > 6 }.count
        // Nor is a letter: a sentence or two between short lines ("Hi Sam," "Best," "Ann").
        guard !lines.contains(where: { $0.split(separator: " ").count > 6 && ".!?".contains($0.last ?? " ") }) else { return nil }
        guard wordy * 4 <= lines.count else { return nil }
        // "We shipped it, finally." is no item either, however short.
        let sample = String(s.prefix(Detect.shapeSample))
        if lines.count(where: { $0.contains(", ") || ".!?".contains($0.last ?? " ") }) * 5 >= lines.count * 3, Detect.isWriting(sample) { return nil }
        let repeated = lines.count - Set(lines).count
        let sorted = zip(lines, lines.dropFirst()).allSatisfy { $0.localizedStandardCompare($1) != .orderedDescending }
        return (lines.count, repeated, sorted)
    }

    /// A few words, as a person would type a request. An address, a path or an assignment is one token of data.
    static func isShortPhrase(_ s: String) -> Bool {
        !s.hasNewline && s.count <= 80 && s.split(separator: " ").count <= 8 && s.contains(where: \.isLetter)
            && !s.contains(where: { "@/\\=<>{}[]|&%$#;~^".contains($0) })
    }

    /// Credentials and keys that should be marked in the UI (and never leave the Mac).
    /// Looks at the beginning of a long text; before anything is stored, at `all` of it.
    public static func looksSecret(_ s: String, all: Bool = false) -> Bool {
        let patterns = [
            "-----BEGIN [A-Z ]*PRIVATE KEY-----", "(?i)authorization:\\s*(bearer|basic)\\s+\\S+", "\\bsk_(live|test)_[A-Za-z0-9]{6,}",
            "\\bgh[pousr]_[A-Za-z0-9]{20,}", "\\bAKIA[0-9A-Z]{16}\\b", "\\bxox[baprs]-[A-Za-z0-9-]{10,}",
            "(?m)^[ \\t]*(export\\s+)?[A-Z0-9_]*(PASS|PASSWORD|PASSWD|SECRET|TOKEN|API_?KEY|PRIVATE_KEY|ACCESS_KEY)(_[A-Z0-9_]*)?\\s*=\\s*\\S",
            "\\bASIA[0-9A-Z]{16}\\b", "\\bgithub_pat_\\w{40,}", "\\bglpat-[\\w-]{20,}", "\\brk_(live|test)_\\w{6,}", "\\bAIza[\\w-]{35}\\b", "\\bsk-(ant-|proj-)?[A-Za-z0-9][\\w-]{19,}", "\\bnpm_[A-Za-z0-9]{36}\\b", "\\bhf_[A-Za-z0-9]{30,}", "\\bwhsec_\\w{16,}",
            "(?i)\\b(password|passwd|secret|api[_-]?key|token)\\s*[=:]\\s*\\S{6,}", "^eyJ[\\w-]+\\.eyJ[\\w-]+\\.[\\w-]*$",
            // A login in an address, and one given to curl.
            "\\b[a-z][a-z0-9+.-]{1,20}://[^/\\s:@]{1,200}:[^@/\\s]{1,200}@", "\\bcurl\\b.*\\s(-u|--user|-U|--proxy-user)[\\s=]*[\"']?[^\\s:\"']+:[^\\s\"']+",
            // A quoted name, as in JSON: the quote stands between it and the colon. "string" is a description, not a password.
            "(?i)[\"'][\\w-]*(password|passwd|secret|api[_-]?key|token|private[_-]?key)[\"']\\s*:\\s*[\"'][^\"'\\s]{7,}[\"']",
        ]
        let sample = all ? s : String(s.prefix(16_384))
        return patterns.contains { sample.range(of: $0, options: .regularExpression) != nil }
    }
}
