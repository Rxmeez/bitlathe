import Foundation

/// "sort and dedupe", "trim, sort and remove duplicates", "minify and base64 encode": several things to do, one after
/// the other. All of them are done, or none: an answer that leaves one out looks finished and is not.
extension SmartBox {

    enum Several {
        /// One thing to do, or nothing that reads as a list of them.
        case no
        /// Several, and this does all of them.
        case done(Intent)
        /// Several that do not go together here.
        case refused
    }

    static func several(_ text: String, tools: [String: AnyTool]) -> Several {
        guard text.utf8.count <= 500_000 else { return .no }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let s = Sentence(t), t.prefix(200).contains(",") || s.words.prefix(24).contains(where: { ["and", "then", "plus", "also"].contains($0.text) }) {
            for cut in Cut.all(s) where cut.marked || cut.isOneWord && Int(cut.data) == nil && cut.data.contains(where: { !$0.isLetter }) {
                if let r = steps(pieces(of: cut.words, in: s), on: cut.data, tools: tools) { return r }
            }
        }
        guard let (line, above) = lastLine(of: t), let s = Sentence(line), !s.words.contains(where: { $0.colon || $0.isData }), !endsWithInstruction(above) else { return .no }
        let apart = t.dropLast(line.count).hasSuffix("\n\n")
        if apart, !s.isPolite, !Intent.points(s) { return .no }
        return steps(pieces(of: s.words, in: s), on: above, tools: tools) ?? .no
    }

    /// The words between "and", "then" and commas.
    private static func pieces(of words: [Word], in s: Sentence) -> [[Word]] {
        var out: [[Word]] = [[]]
        for w in words where !w.isData {
            if ["and", "then", "plus", "also", "after", "afterwards"].contains(w.text), !(w.text == "after" && out.last?.isEmpty == false) { if out.last?.isEmpty == false { out.append([]) }; continue }
            out[out.count - 1].append(w)
            if s.source[w.core.upperBound..<w.range.upperBound].contains(",") { out.append([]) }
        }
        return out.filter { !$0.isEmpty }
    }

    /// What one piece says to do.
    private static func order(_ piece: [Word], data: String) -> Order? {
        func read(_ words: [Word]) -> Order? {
            var order = Order(), i = 0
            while i < words.count { guard let n = order.read(words, at: i) else { return nil }; i += n }
            guard order.canEnd else { return nil }
            // "… and give me yaml"
            if order.jobs.isEmpty, order.mentioned.count == 1, words.contains(where: { ["give", "want", "need", "get", "make"].contains($0.text) }) { order.target = order.mentioned.removeFirst() }
            // "strip whitespace" is about the lines when there is no document to minify.
            if order.jobs == ["minify"], !isBlock(data), words.contains(where: { ["whitespace", "spaces"].contains($0.text) }) { order = Order(); order.line = "trim" }
            return order.jobs.isEmpty ? nil : order
        }
        if let o = read(piece) { return o }
        guard let said = plainly(piece, data: data), let s = Sentence(said) else { return nil }
        return read(s.words)
    }

    private static func isBlock(_ data: String) -> Bool { data.first { !$0.isWhitespace }.map { "{[<".contains($0) } ?? false }

    private static func steps(_ pieces: [[Word]], on data: String, tools: [String: AnyTool]) -> Several? {
        guard (2...5).contains(pieces.count) else { return nil }
        var orders: [Order] = []
        for p in pieces { guard let o = order(p, data: data) else { return nil }; orders.append(o) }
        let jobs = orders.map(\.jobs).reduce(into: Set<String>()) { $0.formUnion($1) }
        // "encode in base64 and url encode": the same word, and two jobs.
        let codecs = Set(orders.filter { $0.verb == .encode }.compactMap { $0.target ?? $0.mentioned.first })
        guard jobs.count > 1 || codecs.count > 1, orders.allSatisfy({ !$0.isTorn(on: data) }) else { return nil }
        // "validate and format" is one run of one tool.
        if codecs.count < 2, Order.goTogether(jobs, isBlock: isBlock(data)) { return nil }

        // "upper and lower": one undoes the other.
        if orders.filter({ $0.style != nil }).count > 1 { return .refused }
        let algorithms = orders.flatMap(\.algorithms).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if orders.allSatisfy({ $0.algorithm != nil }), let both = hashes(algorithms, tools: tools), var a = requested(tools["hash.generate"], [:], input: data, title: "Hash", headline: "\(both.names) of \(quote(data))", reason: "You asked for more than one", confidence: 0.97) {
            a.answerFact = both.fact
            return .done(Intent(name: "hash", data: data, actions: [a]))
        }
        if let a = onLines(orders, data: data, tools: tools) { return .done(Intent(name: "lines", data: data, actions: [a])) }
        guard pieces.count == 2 else { return .refused }
        // "convert to yaml and sort the keys": the keys first, while it is still JSON.
        let swapped = orders[1].sortKeys && orders[0].target != nil && data.first.map { "{[".contains($0) } ?? false
        guard let a = twoTools(swapped ? orders.reversed() : orders, swapped ? pieces.reversed() : pieces, on: data, tools: tools) else { return .refused }
        return .done(Intent(name: "several", data: data, actions: [a]))
    }

    // MARK: On lines

    private static let done = ["sort": "sorted", "dedupe": "without duplicates", "reverse": "in reverse", "shuffle": "shuffled", "trim": "trimmed", "removeEmpty": "without empty lines", "number": "numbered", "join": "joined", "upper": "in uppercase", "lower": "in lowercase", "title": "in title case", "sentence": "in sentence case"]

    /// Any number of line jobs is one run of the line tool.
    private static func onLines(_ orders: [Order], data: String, tools: [String: AnyTool]) -> Action? {
        var text = data
        if !data.contains(where: \.isNewline) {
            let items = data.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard items.count > 1 else { return nil }
            text = items.joined(separator: "\n")
        }
        var steps: [String] = [], options: OptionValues = [:]
        for (i, o) in orders.enumerated() {
            options.merge(o.options.filter { ["sortMode", "caseInsensitive"].contains($0.key) }) { a, _ in a }
            if let line = o.line, done[line] != nil {
                // Joined, there are no lines left to work on.
                guard line != "join" || i == orders.count - 1 else { return nil }
                if line == "join" { let d = o.delimiter ?? ","; options["delimiter"] = .string([",": ", ", ";": "; ", "|": " | "][d] ?? d) }
                steps.append(line)
            } else if let style = o.style, done[style] != nil { steps.append(style) }
            // The tool counts the lines in any case.
            else if o.verb == .count, orders.count > 1 { continue }
            else { return nil }
        }
        if options["sortMode"] == .string("alpha") { options["sortMode"] = nil }
        guard let tool = tools["text.lines"], tool.optionFields.contains(where: { $0.key == "also" }), let first = steps.first else { return nil }
        options["operation"] = .string(first)
        if steps.count > 1 { options["also"] = .string(steps.dropFirst().joined(separator: ", ")) }
        let said = steps.compactMap { done[$0] }.joined(separator: ", ")
        return requested(tool, options, input: text, title: "Lines", headline: said.prefix(1).uppercased() + said.dropFirst(), reason: "Each of the things you asked for, in that order", confidence: 0.97)
    }

    // MARK: Two tools

    private static func twoTools(_ orders: [Order], _ pieces: [[Word]], on data: String, tools: [String: AnyTool]) -> Action? {
        func run(_ words: [Word], on data: String) -> Action? {
            guard let s = Sentence(words.map(\.text).joined(separator: " ") + ":\n" + data) else { return nil }
            return Intent.parse(s, tools: tools)?.actions.first ?? Asked(sentence: s, tools: tools).parse()?.intent?.actions.first ?? plainly(words, data: data).flatMap { Sentence($0 + ":\n" + data) }.flatMap { Intent.parse($0, tools: tools)?.actions.first }
        }
        guard let first = run(pieces[0], on: data), first.then == nil else { return nil }
        // A decoded document is laid out by itself; see `chain(after:)`.
        if orders[0].verb == .decode, orders[1].verb == .format { return first }
        // The second step works on what the first one makes, which is not there yet: a stand-in of the same kind shows which
        // tool it is and with what options.
        let makesJSON = first.tool.id == "json.format" || (first.options["direction"]?.stringValue ?? "").hasSuffix("2json")
        let json = #"{"a":1,"b":[2]}"#
        guard let second = run(pieces[1], on: makesJSON ? json : "Sample text") ?? (orders[0].verb == .decode ? run(pieces[1], on: json) : nil), second.then == nil, second.secondaryInput == nil else { return nil }
        func lower(_ s: String) -> String { s.prefix(2).allSatisfy(\.isUppercase) ? s : s.prefix(1).lowercased() + s.dropFirst() }
        // Its own headline may quote the stand-in.
        let after = second.tool.id == "text.case" ? (second.title == "UPPERCASE" ? "uppercase" : second.title) : SmartBox.headline(second.tool, options: second.options) ?? second.title
        let title = lower(second.title)
        return Action(key: key(first.tool.id, first.options) + ">" + key(second.tool.id, second.options), tool: first.tool, options: first.options, then: Step(tool: second.tool, options: second.options), inputOverride: first.inputOverride ?? data,
                      opensTool: false, title: "\(first.title), then \(title)", detail: nil, reason: first.options["inputMode"] == .string("repair") ? first.reason : "Both of the things you asked for, in that order", confidence: 0.97, learned: 0, headline: "\(first.headline ?? first.title), then \(lower(after))")
    }
}
