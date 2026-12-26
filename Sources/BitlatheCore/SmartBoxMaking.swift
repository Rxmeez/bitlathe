import Foundation

/// How something that is made should come out ("3 uuids uppercase, comma separated", "5 random numbers, sorted"), and
/// requests written down as a curl command.
extension SmartBox {

    // MARK: How it should come out

    private struct Finish {
        var isSorted = false, isDescending = false, style: String?, isQuoted = false, joint: String?, isArray = false, fact: String?
        var isOneEach = false
        var said: [String] = []
    }

    /// The end of the request says how to write what is made. The rest has to be a request of its own, which makes several
    /// things and takes nothing in; then the line tool does what is left.
    static func finished(_ text: String, tools: [String: AnyTool], reading: (String) -> Command?) -> Command? {
        guard text.utf8.count <= 300, !text.contains(where: \.isNewline), !text.contains(": ") else { return nil }
        var rest = text.trimmingCharacters(in: .whitespaces), f = Finish()
        for _ in 0..<4 {
            guard let shorter = peel(rest, into: &f) else { return nil }
            rest = shorter
            // "without uppercase" is not "in uppercase".
            if rest.range(of: "(?i)\\b(?:without|no|not|non|any|except|excluding)$", options: .regularExpression) != nil { return nil }
            guard let c = reading(rest) else { continue }
            // Made-up records are a document, not lines: how they are written is a setting of their own.
            if c.actions.first?.tool.id == "fake.data" { return reading(text) }
            // "2 uuids in uppercase": a tool that has a setting for it uses that.
            if f.style != nil, f.said.count == 1, let whole = reading(text), let w = whole.actions.first, w.tool.id == c.actions.first?.tool.id, w.key != c.actions.first?.key { return whole }
            guard c.actions.count > 0, let a = c.actions.first, a.tool.io.input == .none || a.inputOverride?.allSatisfy(\.isWhitespace) == true, a.then == nil, !a.opensTool, let made = dressed(a, f, tools: tools) else { return nil }
            return Command(name: c.name, actions: [made], isExact: true)
        }
        return nil
    }

    /// Takes the last such clause off the end.
    private static func peel(_ text: String, into f: inout Finish) -> String? {
        let s = text.replacing(/(?i)[\s,]*(?:please|pls|thanks)?[.?!]*$/, with: "")
        for (re, read) in endings {
            let ns = String(s) as NSString
            guard let m = re.firstMatch(in: ns as String, range: NSRange(location: 0, length: ns.length)) else { continue }
            let groups = (2..<max(m.numberOfRanges, 2)).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
            var g = f
            guard read(&g, [""] + (groups + ["", "", ""])) else { return nil }
            f = g
            return ns.substring(with: m.range(at: 1)).replacing(/(?i)(?:,|\s(?:and|then|but|all|with))+$/, with: "")
        }
        return nil
    }

    /// Compiled once: every keystroke is asked about.
    private static let endings: [(NSRegularExpression, @Sendable (inout Finish, [String]) -> Bool)] = {
        let glue = "(?:,\\s*|\\s+)(?:and |then |and then |but |all |each |with |, )*"
        let ends: [(String, @Sendable (inout Finish, [String]) -> Bool)] = [
            ("(comma|semicolon|semi-colon|pipe|space|tab|dash|hyphen|slash)[- ](?:separated|delimited)", { f, m in f.joint == nil && joint(m[1], &f) }),
            ("(?:separated|joined|delimited|divided)(?: them)? (?:by|with|on|using) (?:an? )?(?:\"([^\"]+)\"|'([^']+)'|(\\S+))", { f, m in f.joint == nil && joint(m[1] + m[2] + m[3], &f) }),
            ("(?:on|in) (?:one|a single|the same) line", { f, _ in f.joint == nil && joint("comma", &f, says: "on one line") }),
            ("(?:one per line|(?:on )?(?:its|their) own lines?|(?:on )?separate lines|a new line)", { f, _ in f.isOneEach = true; return f.joint == nil && !f.isArray }),
            ("(?:as|in|into) (?:a |an )?json(?: array| list)?", { f, _ in guard !f.isArray, f.joint == nil else { return false }; f.isArray = true; f.said.insert("as a JSON array", at: 0); return true }),
            ("(?:in |as )?(uppercase|upper case|upper|capitals|capital letters|caps|lowercase|lower case|lower|small letters)", { f, m in guard f.style == nil else { return false }; f.style = m[1].hasPrefix("u") || m[1].hasPrefix("c") ? "upper" : "lower"; f.said.insert(f.style == "upper" ? "in uppercase" : "in lowercase", at: 0); return true }),
            ("(?:in |inside |wrapped in )?(?:double )?(?:quotes|quoted|quotation marks)", { f, _ in guard !f.isQuoted else { return false }; f.isQuoted = true; f.said.insert("in quotes", at: 0); return true }),
            ("(?:sorted|sort them|in order|ordered|order them)(?: (?:from )?(descending|desc|high(?:est)? to low(?:est)?|high(?:est)? first|larg(?:est)? first|ascending|asc|low(?:est)? to high(?:est)?|low(?:est)? first|small(?:est)? first|numerically|alphabetically))?|(?:in )?(descending|ascending)(?: order)?", { f, m in guard !f.isSorted else { return false }; f.isSorted = true; f.isDescending = (m[1] + m[2]).hasPrefix("d") || m[1].hasPrefix("h") || m[1].hasPrefix("lar"); f.said.insert(f.isDescending ? "sorted, largest first" : "sorted", at: 0); return true }),
            ("(?:sum|total|add)(?: them)?(?: all)?(?: up| together)?|(?:the|their|its) (?:sum|total)|(?:give me |show |tell me )?(?:the|their) (?:sum|total)", { f, _ in guard f.fact == nil else { return false }; f.fact = "Total"; return true }),
            ("average(?: them)?(?: out)?|(?:the|their) (?:average|mean)", { f, _ in guard f.fact == nil else { return false }; f.fact = "Average"; return true }),
        ]
        return ends.compactMap { pattern, read in (try? NSRegularExpression(pattern: "(?i)^(.*?\\S)" + glue + "(?:" + pattern + ")$")).map { ($0, read) } }
    }()

    private static func joint(_ name: String, _ f: inout Finish, says: String? = nil) -> Bool {
        let known: [String: (String, String)] = ["comma": (", ", "comma separated"), "semicolon": ("; ", "separated by semicolons"), "semi-colon": ("; ", "separated by semicolons"), "pipe": (" | ", "separated by pipes"), "space": (" ", "separated by spaces"), "tab": ("\\t", "separated by tabs"), "dash": ("-", "joined with dashes"), "hyphen": ("-", "joined with dashes"), "slash": ("/", "separated by slashes")]
        let bare = name.lowercased().hasSuffix("s") && known[String(name.lowercased().dropLast())] != nil ? String(name.lowercased().dropLast()) : name.lowercased()
        if let (mark, said) = known[bare] { f.joint = mark; f.said.insert(says ?? said, at: 0); return !f.isArray && !f.isOneEach }
        guard name.count <= 5, !name.contains(where: { $0.isLetter || $0.isNumber }) else { return false }
        f.joint = name; f.said.insert("joined with “\(name)”", at: 0)
        return !f.isArray && !f.isOneEach
    }

    private static func dressed(_ a: Action, _ f: Finish, tools: [String: AnyTool]) -> Action? {
        if let fact = f.fact {
            // The numbers and what they come to, side by side.
            guard a.tool.id == "random.number", f.joint == nil, !f.isArray, f.style == nil, !f.isSorted, (Int(a.options["count"]?.stringValue ?? "1") ?? 1) > 1 else { return nil }
            var o = a.options
            if o["kind"]?.stringValue != "dice" { o["total"] = .bool(true) } else if fact != "Total" { return nil }
            var made = requested(a.tool, o, input: a.inputOverride, title: a.title, headline: (a.headline ?? a.title) + (fact == "Total" ? ", added up" : ", and their average"), reason: a.reason, confidence: a.confidence)
            made?.answerFact = fact
            return made
        }
        var steps: [String] = [], o: OptionValues = [:]
        if f.isSorted { steps.append("sort"); o["sortMode"] = .string(a.tool.id == "random.number" ? (f.isDescending ? "numericDesc" : "numeric") : f.isDescending ? "alphaDesc" : "alpha") }
        if let s = f.style { steps.append(s) }
        if f.isQuoted, !f.isArray { steps.append("affix"); o["prefix"] = .string("\""); o["suffix"] = .string("\"") }
        if let j = f.joint { steps.append("join"); o["delimiter"] = .string(j) }
        // A PIN is a string even when it has no zero in front.
        if f.isArray { steps.append("array"); if a.tool.id == "random.string" || f.isQuoted { o["quoted"] = .bool(true) } }
        // "one per line" is how they come anyway.
        guard let first = steps.first else { return f.isOneEach ? a : nil }
        guard let lines = tools["text.lines"] else { return nil }
        o["operation"] = .string(first)
        if steps.count > 1 { o["also"] = .string(steps.dropFirst().joined(separator: ", ")) }
        var made = Action(key: a.key + ">" + key(lines.id, o), tool: a.tool, options: a.options, then: Step(tool: lines, options: o), inputOverride: a.inputOverride, opensTool: false, title: a.title, detail: a.detail,
                          reason: a.reason, confidence: a.confidence, learned: 0, headline: ([a.headline ?? a.title] + f.said).joined(separator: ", "))
        made.correction = a.correction
        return made
    }

    // MARK: Several values

    /// "255, 16, 10 to hex", "5 km, 3 km in miles": the request read once for every item. When each is the same request
    /// about another value, it is one request about a list.
    static func each(_ text: String, reading: (String) -> Command?) -> Command? {
        guard text.utf8.count <= 400, text.contains(where: { ",;".contains($0) }), text.contains(where: { $0.isNumber || $0 == "#" }), !text.contains(where: \.isNewline) else { return nil }
        let nouns = ["number.base": "numbers", "color.convert": "colours", "time.unix": "timestamps", "convert.units": "values"]
        var lead = "", rest = text.trimmingCharacters(in: .whitespaces)
        if rest.last == "?" { rest.removeLast() }
        if let colon = rest.range(of: ": ") { lead = String(rest[..<colon.lowerBound]) + ": "; rest = String(rest[colon.upperBound...]) }
        let words = rest.split(separator: " ")
        for k in (0...min(5, words.count - 1)).reversed() {
            let tail = words.suffix(k).joined(separator: " ")
            guard !tail.contains(where: { ",;".contains($0) }), lead.isEmpty || k == 0, let list = InlineList.read(words.dropLast(k).joined(separator: " "), ofValues: true), list.items.count <= 50 else { continue }
            func ask(_ item: String) -> Action? {
                guard let a = reading(lead + item + (tail.isEmpty ? "" : " " + tail))?.actions.first, nouns[a.tool.id] != nil, !a.opensTool, a.then == nil, let i = a.inputOverride, i.contains(where: \.isNumber) || a.tool.id == "color.convert" else { return nil }
                // Days in words have commas of their own: "march 3, 5pm in tokyo".
                return a.tool.id == "time.unix" && !i.allSatisfy(\.isNumber) ? nil : a
            }
            guard let first = ask(list.items[0]) else { continue }
            let all = list.items.map(ask)
            guard all.allSatisfy({ $0?.key == first.key && $0?.answerFact == first.answerFact }) else { continue }
            let inputs = all.compactMap { $0?.inputOverride }
            var o = first.options
            switch first.tool.id {
            case "convert.units": guard o["to"] != nil else { continue }; o["each"] = .string("first")
            case "time.unix": o["each"] = .string(first.answerFact ?? "Local")
            default: guard let fact = first.answerFact else { continue }; o["each"] = .string(fact)
            }
            if first.tool.id == "number.base" { o["grouping"] = .bool(false) }
            let several = "\(inputs.count) \(nouns[first.tool.id] ?? "values")"
            let said = first.headline ?? first.title, at = said.range(of: inputs[0], options: .caseInsensitive)
            let headline = first.tool.id == "time.unix" && first.answerFact == nil ? several + " as dates" : at.map { said.replacingCharacters(in: $0, with: several) } ?? several
            guard let a = requested(first.tool, o, input: list.joined(inputs), title: headline, headline: headline, reason: "Each on its own") else { return nil }
            return Command(name: "each", actions: [a], isExact: true)
        }
        return nil
    }

    // MARK: curl

    /// "curl to post json to localhost 3000/users": the request in words, written as a command.
    static func curl(_ text: String, tools: [String: AnyTool]) -> Command? {
        guard text.utf8.count <= 2000, let tool = tools["code.to-curl"] else { return nil }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.range(of: "curl", options: .caseInsensitive) != nil else { return nil }
        // The command itself: "curl https://example.com", "curl -s https://…".
        if t.range(of: "^curl(\\.exe)?\\s+\\S+$|\\s-{1,2}[A-Za-z]", options: .regularExpression) != nil { return nil }
        // The body first: what stands in braces is not read as words.
        var said = t, body: String?
        if let open = t.firstIndex(where: { "{[".contains($0) }), let close = t.lastIndex(where: { "}]".contains($0) }), open < close, (try? JSONParser.parse(String(t[open...close]), options: .json5)) != nil {
            body = String(t[open...close]).trimmingCharacters(in: .whitespacesAndNewlines)
            said = t[..<open] + " json " + t[t.index(after: close)...]
        }
        guard !said.contains(where: \.isNewline) || body != nil else { return nil }
        let place = "https?://[^\\s\"',]+|(?:localhost|127\\.0\\.0\\.1)(?:(?::|\\s+port\\s+|\\s+)\\d{2,5})?(?:/[^\\s\"',]*)?|(?:[a-z0-9-]+\\.)+[a-z]{2,}(?::\\d{2,5})?(?:/[^\\s\"',]*)?"
        guard let r = said.range(of: "(?i)(?<![\\w./-])(?:\(place))", options: .regularExpression) else { return nil }
        var url = said[r].trimmingCharacters(in: CharacterSet(charactersIn: "?.!"))
        url = url.replacingOccurrences(of: "\\s+port\\s+|\\s+", with: ":", options: .regularExpression)
        if !url.lowercased().hasPrefix("http") { url = (url.hasPrefix("localhost") || url.hasPrefix("127.") ? "http://" : "https://") + url }
        let words = (said[..<r.lowerBound] + " URL " + said[r.upperBound...]).lowercased().replacing(/[,.?!:"]/, with: " ").split(whereSeparator: \.isWhitespace).map(String.init)
        var method: String?, hasJSON = body != nil, hasBearer = false, hasBasic = false, hasForm = false
        var i = 0
        func phrase(_ p: String) -> Bool { let parts = p.split(separator: " ").map(String.init); guard i + parts.count <= words.count, Array(words[i..<(i + parts.count)]) == parts else { return false }; i += parts.count; return true }
        let methods = ["get": "GET", "gets": "GET", "fetch": "GET", "fetches": "GET", "download": "GET", "post": "POST", "posts": "POST", "send": "POST", "sends": "POST", "submit": "POST", "put": "PUT", "patch": "PATCH", "delete": "DELETE", "deletes": "DELETE", "head": "HEAD"]
        let filler: Set<String> = Set("curl command request call a an the to that which for from at on with using in as url and please pls me my some i need want give write show make build how do would via header can you could endpoint of it one body payload data against api".split(separator: " ").map(String.init))
        while i < words.count {
            if ["a bearer token", "bearer token", "bearer auth", "an auth token", "auth token", "a token", "bearer", "authorization header", "an auth header", "auth header"].contains(where: phrase) { hasBearer = true; continue }
            if ["basic auth", "basic authentication", "a username and password", "username and password"].contains(where: phrase) { hasBasic = true; continue }
            if ["form data", "a form"].contains(where: phrase) { hasForm = true; continue }
            if phrase("json") { hasJSON = true; continue }
            if let m = methods[words[i]] { guard method == nil || method == m || m == "POST" else { return nil }; method = method ?? m; i += 1; continue }
            guard filler.contains(words[i]) || words[i] == "url" else { return nil }
            i += 1
        }
        guard !(hasForm && hasJSON) else { return nil }
        // "data" alone says that something is sent, not what.
        let verb = method ?? (hasJSON || hasForm ? "POST" : "GET"), sends = !["GET", "HEAD", "DELETE"].contains(verb) || body != nil
        var raw = "\(verb) \(url) HTTP/1.1\n"
        if hasBearer { raw += "Authorization: Bearer TOKEN\n" }
        if hasBasic { raw += "Authorization: Basic BASE64\n" }
        if hasForm { raw += "Content-Type: application/x-www-form-urlencoded\n" } else if hasJSON { raw += sends ? "Content-Type: application/json\n" : "Accept: application/json\n" }
        if sends, hasJSON { raw += "\n" + (body ?? #"{"key": "value"}"#) } else if sends, hasForm { raw += "\nkey=value" }
        let shown = url.replacing(/^https?:\/\//, with: "")
        guard let a = requested(tool, [:], input: raw, title: "curl command", headline: "curl: \(verb) \(shown)" + (hasJSON && sends ? ", with JSON" : ""), reason: "A request in words, as a command", confidence: 0.96) else { return nil }
        return Command(name: "curl", actions: [a], isExact: true)
    }
}
