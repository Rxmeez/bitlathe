import Foundation

/// Requests about one kind of thing, each a short list of words and a check on the data: "is this token expired? eyJ…",
/// "strip the tracking from https://…", "http code for too many requests", "how many hosts in a /27".
///
/// The rule is the same as everywhere in the box: every word outside the data has to be in the list, and the data has to
/// be what the request is about. A sentence that only mentions a token or a port fails one or the other.
extension SmartBox {

    /// One way of cutting a sentence into the request and its data.
    struct Cut {
        let words: [Word]
        let data: String
        /// Quoted, after a colon, or on the lines below: said to be the data.
        let marked: Bool

        /// The data without the question mark or full stop of the sentence it ended.
        var token: String { data.trimmingCharacters(in: CharacterSet(charactersIn: " \n\t,;?!.\"“”")) }
        var isOneWord: Bool { !data.contains(where: \.isWhitespace) }

        static func all(_ s: Sentence) -> [Cut] {
            var out: [Cut] = []
            let words = s.words, source = s.source
            func text(from i: Int) -> String { source[words[i].range.lowerBound...].trimmingCharacters(in: .whitespacesAndNewlines) }
            func add(_ w: some Sequence<Word>, _ data: String, marked: Bool) { if !data.isEmpty { out.append(Cut(words: Array(w), data: data, marked: marked)) } }
            let blocks = words.indices.filter { words[$0].isData }
            if let body = s.body, !s.truncated, blocks.isEmpty { add(words, source[body].trimmingCharacters(in: .whitespacesAndNewlines), marked: true) }
            if blocks.count == 1, s.body == nil, let b = blocks.first { add(words[..<b] + words[(b + 1)...], String(source[words[b].core]), marked: true) }
            let limit = blocks.first ?? words.count
            if let c = words.indices.first(where: { words[$0].colon || words[$0].asks }), c + 1 < words.count, c < limit { add(words[...c], text(from: c + 1), marked: true) }
            for i in stride(from: min(limit, words.count - 1), through: 1, by: -1) { add(words[..<i], text(from: i), marked: false) }
            guard s.body == nil, !s.truncated, words.count > 1 else { return out }
            for i in 1..<words.count where blocks.allSatisfy({ $0 < i }) { add(words[i...], String(source[words[0].range.lowerBound..<words[i - 1].core.upperBound]), marked: false) }
            for i in 1..<max(1, words.count - 1) where blocks.isEmpty { add(words[..<i] + words[(i + 1)...], String(source[words[i].core]), marked: false) }
            return out
        }
    }

    /// What the words of a request say, or nil when one of them says something else.
    static func tags(_ list: Lexicon<String>, _ words: [Word]) -> Set<String>? {
        var out: Set<String> = [], i = 0
        while i < words.count {
            guard let m = list.match(words, at: i) else { return nil }
            out.insert(m.meaning); i += m.length
        }
        return out
    }

    struct Asked {
        let sentence: Sentence
        let tools: [String: AnyTool]

        func parse() -> (command: Command?, intent: Intent?)? {
            guard sentence.words.count <= 40 || sentence.truncated else { return nil }
            let said = Set(sentence.words.map(\.text))
            if !sentence.truncated, sentence.body == nil, let c = lookUp(said) { return (c, nil) }
            let families = Self.families.filter { !$0.needs.isDisjoint(with: said) }
            guard !families.isEmpty else { return nil }
            let cuts = Cut.all(sentence)
            for family in families {
                for cut in cuts {
                    guard let tags = SmartBox.tags(family.list, cut.words), let actions = family.answer(self, tags, cut), !actions.isEmpty else { continue }
                    return (nil, Intent(name: family.name, data: actions[0].inputOverride ?? cut.data, actions: actions))
                }
            }
            return nil
        }

        func act(_ id: String, _ options: OptionValues, _ input: String, _ title: String, _ headline: String, fact: String? = nil) -> Action? {
            var a = SmartBox.requested(tools[id], options, input: input, title: title, headline: headline, reason: "You asked for it: runs on \(SmartBox.quote(input))", confidence: 0.97)
            a?.answerFact = fact
            return a
        }
        func looks(_ id: String, _ s: String, atLeast: Double = 0.7) -> Bool { (tools[id]?.detect(s)?.confidence ?? 0) >= atLeast }

        // MARK: Requests with data

        struct Family: Sendable {
            let name: String
            /// One of these has to be in the sentence: a quick way out for everything else.
            let needs: Set<String>
            let list: Lexicon<String>
            let answer: @Sendable (Asked, Set<String>, Cut) -> [Action]?
        }

        private static func family(_ name: String, needs: String, _ rows: [(String, String)], _ answer: @escaping @Sendable (Asked, Set<String>, Cut) -> [Action]?) -> Family {
            Family(name: name, needs: Set(needs.split(separator: " ").map(String.init)), list: Lexicon(rows), answer: answer)
        }

        /// Words that begin the rest of a sentence and never a piece of text to work on: "reverse the string *of* losses".
        private static func goesOn(_ data: String) -> Bool {
            guard let first = data.split(whereSeparator: \.isWhitespace).first?.lowercased().trimmingCharacters(in: .punctuationCharacters) else { return true }
            return first.isEmpty || Order.goesOn.contains(first) || ["of", "for", "as", "it", "this", "that", "them", "these", "those", "me", "us", "you", "i", "we", "now", "later", "again", "please"].contains(first)
        }

        /// What people do backwards.
        private static func moves(_ w: String) -> Bool {
            w.hasSuffix("ing") || w.hasSuffix("ed") || ["go", "goes", "went", "gone", "bend", "bent", "step", "walk", "run", "runs", "ran", "lean", "fall", "fell", "look", "count", "move", "moves", "drive", "think", "work", "works", "scroll", "roll", "spin", "skip", "travel", "slide", "swim", "ride", "is", "it", "time", "time's", "all", "completely", "totally", "that's", "it's"].contains(w)
        }

        private static let families: [Family] = [
            family("token", needs: "expired expire expires expiry expiration exp valid", [
                ("is|has|does|did|do|when|will|was|this|the|my|a|it|that|if|still|yet|already|check|tell|me|whether|see|of|for|what|time|date|at|how|long|until|to|be|left|on|or|not|now|and|these|are|show|find|out|get|give", ""),
                ("access|bearer|id|auth? jwt|token|jwts|tokens", "token"), ("expired|expire|expires|expiry|expiration|exp|valid", "expiry"), ("run|runs out", "expiry"), ("out of date", "expiry"),
            ]) { a, tags, cut in
                guard tags.contains("expiry"), a.looks("jwt.debug", cut.token) else { return nil }
                let exp = SmartBox.expiry(ofToken: cut.token)
                let headline = exp.map { ($0 < Date() ? "Expired on " : "Expires on ") + SmartBox.day($0) } ?? "Never expires"
                return a.act("jwt.debug", [:], cut.token, "JWT", headline, fact: exp == nil ? nil : "exp · Expiration time").map { [$0] }
            },
            family("id", needs: "created made generated minted issued born old age version", [
                ("when|was|is|were|this|the|that|a|an|it|my|of|on|at|does|do|have|has|show|tell|me|get|find|out|what|which|in|from|to|and", ""), ("date|time|day|timestamp|how|old|age", "date"),
                ("uuid|ulid|objectid|identifier|id|key", "id"), ("created|made|generated|minted|issued|born|creation", "date"), ("version|kind|type|sort", "version"),
            ]) { a, tags, cut in
                let id = cut.token
                guard a.looks("id.generate", id, atLeast: 0.8), !id.contains("\n") else { return nil }
                let made = SmartBox.moment(inID: id)
                let digits = id.filter { $0 != "-" }
                let version = id.contains("-") && digits.count == 32 ? digits.dropFirst(12).first.map(String.init) : nil
                if tags.contains("version") {
                    return a.act("id.generate", ["mode": .string("decode")], id, "Identifier", version.map { "UUID, version \($0)" } ?? "What the ID says").map { [$0] }
                }
                guard tags.contains("date") else { return nil }
                return a.act("id.generate", ["mode": .string("decode")], id, "Identifier", made.map { "Created on " + SmartBox.day($0) } ?? "No date in this ID\(version.map { ": version \($0)" } ?? "")", fact: made == nil ? nil : "  Timestamp").map { [$0] }
            },
            family("clean", needs: "tracking tracker trackers utm querystring query analytics clean fbclid gclid", [
                ("the|a|this|that|my|all|any|from|of|in|out|off|on|with|and|it|up|me|give|show|get|address|parameter|parameters|params|param|tag|tags|stuff|junk|bits|codes|crap|garbage|rubbish|please|version", ""),
                ("strip|remove|delete|drop|take|cut|kill|lose|clean|without|minus|no", "remove"), ("get rid of", "remove"), ("url|link|uri|links", "url"),
                ("tracking|tracker|trackers|utm|utms|analytics|fbclid|gclid", "tracking"), ("querystring|query", "query"),
            ]) { a, tags, cut in
                let lines = cut.data.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                guard tags.contains("remove"), tags.contains("tracking") || tags.contains("query") || tags.contains("url"), (1...200).contains(lines.count),
                      lines.allSatisfy({ a.looks("url.parse", $0, atLeast: 0.6) }) else { return nil }
                let query = tags.contains("query") && !tags.contains("tracking")
                return a.act("url.parse", ["clean": .string(query ? "query" : "tracking")], cut.data, query ? "Remove the query" : "Remove tracking", query ? "Without the query" : "Without tracking", fact: "Address").map { [$0] }
            },
            family("extract", needs: "url link links uri uris email mail mails address ip ips number uuid ids id guid", [
                ("all|every|each|any|the|of|this|that|it|me|are|is|there|and|just|only|below|with|as|a|an|text|string|message|log|page|paragraph|lines|logs|document|following|block|blob|unique|different|please|appear|mentioned|contained|has|have|does|do", ""),
                ("pull|extract|find|get|list|grab|show|collect|pick|fish|give|return|isolate|scrape|harvest|keep|want|need", "verb"), ("care|interested about|in", "verb"), ("i|am|only|here", ""), ("what|which", "asks"), ("from|in|inside|within|out|contain|contains", "from"), ("out of", "from"),
                ("url|link|links|uri|uris|hyperlinks", "urls"), ("web address", "urls"), ("email|emails|mail address?", "emails"), ("email address", "emails"), ("ip|ips address?", "ips"), ("ipv4 address?", "ips"), ("number|numbers", "numbers"), ("uuid", "uuids"),
            ]) { a, tags, cut in
                let kinds = tags.intersection(["urls", "emails", "ips", "numbers", "uuids"])
                guard let kind = kinds.first, kinds.count == 1, tags.contains("verb") || tags.contains("asks"), tags.contains("from") || cut.marked else { return nil }
                let found = (try? NSRegularExpression(pattern: Asked.finders[kind] ?? "$^")).map { $0.numberOfMatches(in: String(cut.data.prefix(200_000)), range: NSRange(location: 0, length: String(cut.data.prefix(200_000)).utf16.count)) } ?? 0
                // Numbers are in half of all sentences, so those have to be asked for with the text set apart.
                guard found > 0, kind != "numbers" || cut.marked else { return nil }
                let said = ["urls": "Links", "emails": "Email addresses", "ips": "IP addresses", "numbers": "Numbers", "uuids": "UUIDs"][kind] ?? "Items"
                return a.act("text.lines", ["operation": .string("extract"), "find": .string(kind)], cut.data, "Pull out", said + " found").map { [$0] }
            },
            family("reverse", needs: "reverse reversed flip mirror backwards backward", [
                ("the|this|that|these|a|it|in|with|please|and|for|me|order|around|whole|all|to|make", ""), ("reverse|flip|mirror|reversed", "reverse"), ("spell|write|say|type|print|put|turn|show|read|give", "verb"), ("backwards|backward", "back"),
                ("string|text|word|phrase|name|sentence", "noun"), ("letters|letter|character of|in?", "noun"),
            ]) { a, tags, cut in
                let whole = tags.contains("reverse") && (tags.contains("noun") || cut.marked && cut.words.count == 1 && !cut.data.contains("\n") && !cut.data.contains(","))
                // "drawer backwards", but not "moving backwards".
                let bare = tags.contains("back") && !cut.marked && cut.isOneWord && cut.words.first?.text.hasPrefix("backward") == true && a.sentence.words.last?.text.hasPrefix("backward") == true && !Asked.moves(cut.data.lowercased())
                guard whole || bare || tags.contains("back") && tags.contains("verb"), cut.marked || !Asked.goesOn(cut.data) else { return nil }
                return a.act("text.case", ["target": .string("reverse")], cut.data, "Reverse the text", "\(SmartBox.quote(cut.data)) backwards").map { [$0] }
            },
            family("query", needs: "querystring query parameters parameter params param", [
                ("the|all|any|this|that|url|link|address|from|of|in|out|me|for|and|a|what|are|is|please|it|value|values|string|list", ""), ("get|show|list|extract|pull|parse|read|split|break|give|explain|decode|which", "verb"), ("up|down", ""), ("querystring|query|parameters|parameter|params|param", "query"),
            ]) { a, tags, cut in
                guard tags.contains("query"), tags.contains("verb") || a.sentence.isQuestion || cut.marked, cut.isOneWord, cut.token.contains("?"), a.looks("url.parse", cut.token, atLeast: 0.6) else { return nil }
                return a.act("url.parse", [:], cut.token, "Parts of the URL", "Query parameters of the URL").map { [$0] }
            },
            family("affix", needs: "comma commas semicolon semicolons quote quotes quoted bullet bullets bulleted bullet-point dash hyphen", [
                ("the|a|an|this|these|those|that|of|in|with|please|and|to|on|at|it|them|item|items|word|words|line|lines|one|1|double|as|make|turn|into|list|me|for|i|want|need|need", ""), ("each|every|all|everything", "each"), ("line|item each|per", "each"),
                ("put|add|stick|append|prepend|prefix|wrap|surround|enclose|give|start|end|place|insert", "verb"), ("after|end|behind", "after"), ("around|round|quoted", "around"), ("before|front|beginning|start of?", "before"), ("in front of?", "before"),
                ("comma|commas", ","), ("semicolon|semicolons", ";"), ("quote|quotes marks?", "\""), ("quoted", "\""), ("single quote|quotes", "'"), ("bullet|bullets points?", "- "), ("bulleted|bullet-point", "- "), ("bulleted", "- "), ("dash|hyphen", "- "),
            ]) { a, tags, cut in
                let marks = tags.intersection([",", ";", "\"", "'", "- "])
                guard let mark = marks.first, marks.count == 1, cut.data.contains("\n"), cut.marked, tags.contains("verb") || tags.contains("around") || mark == "- " && (a.sentence.isPolite || Intent.points(a.sentence)), tags.contains("each") || mark == "\"" || mark == "- " else { return nil }
                let isQuote = mark == "\"" || mark == "'", atEnd = isQuote || tags.contains("after") || !tags.contains("before") && [",", ";"].contains(mark), atStart = isQuote || !atEnd
                var options: OptionValues = ["operation": .string("affix")]
                if atStart { options["prefix"] = .string(mark) }
                if atEnd { options["suffix"] = .string(mark) }
                let name = [",": "a comma", ";": "a semicolon", "- ": "a bullet"][mark] ?? "quotes"
                return a.act("text.lines", options, cut.data, "Add to each line", isQuote ? "Each line in quotes" : "Each line \(atEnd ? "ends" : "starts") with \(name)").map { [$0] }
            },
            family("rot13", needs: "rot13", [
                ("decode|encode|decrypt|encrypt|apply|run|convert|do|undo|turn|put|translate|to|in|into|with|using|from|on|of|as|this|that|it|the|a|text|string|message|cipher|please|and|what|is", ""), ("rot13", "rot13"),
            ]) { a, tags, cut in
                guard tags.contains("rot13"), cut.marked || !Asked.goesOn(cut.data) && cut.data.split(separator: " ").count <= 12, !cut.data.lowercased().contains("rot13") else { return nil }
                return a.act("text.case", ["target": .string("rot13")], cut.data, "ROT13", "\(SmartBox.quote(cut.data)) in ROT13").map { [$0] }
            },
            family("bytes", needs: "binary hex base64 octal decimal bytes hexdump", [
                ("convert|turn|change|translate|transform|write|put|encode|show|give|get|the|a|this|that|my|it|me|please|following|what|is|how|do|say|spell|code", ""), ("of|for", "of"), ("text|string|ascii|word|phrase|sentence|letters", "text"),
                ("to|into|in|as", "to"), ("from", "from"), ("binary", "binary"), ("hex", "hex"), ("hex dump", "dump"), ("hexdump", "dump"), ("letter|character", "text"), ("base64", "base64"), ("octal", "octal"), ("decimal", "decimal"), ("binary|hex to|into|as|in plain? text|ascii|string|words|english|letters", "decode"),
            ]) { a, tags, cut in
                let data = cut.data
                if tags.contains("decode") || tags.contains("from") && tags.contains("text") && !tags.contains("to") {
                    let compact = data.filter { !$0.isWhitespace }
                    let binary = compact.count >= 8 && compact.count % 8 == 0 && compact.allSatisfy { "01".contains($0) }
                    guard binary || compact.count >= 2 && compact.count % 2 == 0 && compact.allSatisfy(\.isHexDigit) else { return nil }
                    return a.act("hex.text", ["mode": .string("decode"), "format": .string(binary ? "binary" : "hex")], data, "To text", binary ? "Decoded binary" : "Decoded hex").map { [$0] }
                }
                if tags.contains("dump"), cut.marked || !Asked.goesOn(data) && data.split(separator: " ").count <= 8 { return a.act("hex.text", ["mode": .string("encode"), "format": .string("hex")], data, "To hex", "\(SmartBox.quote(data)) in hex").map { [$0] } }
                let formats = tags.intersection(["binary", "hex", "base64", "octal", "decimal"])
                guard tags.contains("text"), tags.contains("to") || tags.contains("of"), let format = formats.first, formats.count == 1, cut.marked || !Asked.goesOn(data) && data.split(separator: " ").count <= 8 else { return nil }
                if format == "base64" { return a.act("base64.text", ["mode": .string("encode")], data, "Base64 encode", "\(SmartBox.quote(data)) in Base64").map { [$0] } }
                return a.act("hex.text", ["mode": .string("encode"), "format": .string(format)], data, "To \(format)", "\(SmartBox.quote(data)) in \(format)").map { [$0] }
            },
        ]

        /// Whether there is any of it, before promising to pull it out. The tool does the exact work.
        private static let finders = ["urls": "(?i)\\b(https?|ftp|wss?)://\\S", "emails": "[\\w.%+-]@[\\w-]+(\\.[\\w-]+)*\\.[A-Za-z]{2}", "ips": "(?<![\\d.])\\d{1,3}(\\.\\d{1,3}){3}(?![.\\d])", "numbers": "(?<![\\w.])\\d+", "uuids": "(?i)[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}"]

        // MARK: Looking things up

        private func lookUp(_ said: Set<String>) -> Command? {
            let words = sentence.words
            guard words.count <= 16, !words.contains(where: \.isData) || !said.isDisjoint(with: Self.lookUps) else { return nil }
            return knownPattern(said) ?? status(said) ?? block() ?? port(said) ?? character(said) ?? roman(said)
        }
        private static let lookUps: Set<String> = ["ascii", "unicode", "char", "character", "code"]

        private func command(_ name: String, _ action: Action?) -> Command? { action.map { Command(name: name, actions: [$0], isExact: true) } }

        /// "http code for too many requests".
        private func status(_ said: Set<String>) -> Command? {
            guard said.contains("code") || said.contains("codes") || said.contains("status") || said.contains("http") || said.contains("error") || said.contains("response") || sentence.words.contains { $0.number.map { [400, 401, 403, 404, 409, 422, 301, 302, 307, 308, 502, 503].contains($0) } ?? false } || sentence.words.count(where: { $0.number.map { (200...599).contains($0) } ?? false }) == 2, let tags = SmartBox.tags(Self.statusWords, sentence.words.filter { $0.number.map { !(100...599).contains($0) } ?? true }) else { return nil }
            let numbers = sentence.words.compactMap(\.number).filter { (100...599).contains($0) }, offered = numbers.isEmpty ? nil : numbers
            var codes = tags.compactMap(Int.init)
            // "is 422 right for failed validation", "401 or 403 when …": one of the codes said, if the words point at it.
            if !said.isEmpty, let offered { guard codes.isEmpty || codes.count == 1 && offered.contains(codes[0]) else { return nil }; if codes.isEmpty { guard offered.count == 1, tags.contains("asks") || tags.contains("http") else { return nil }; codes = offered } }
            if codes.isEmpty, tags.contains("redirect"), tags.contains("permanent") != tags.contains("temporary") { codes = [tags.contains("permanent") ? 301 : 302] }
            // "the code for forbidden" leaves open what code; "what's the code for forbidden" is still about HTTP for whoever asks here.
            guard let code = codes.first, codes.count == 1, tags.contains("http") || tags.contains("code") && (tags.contains("asks") || offered != nil) || (offered?.count ?? 0) > 1 else { return nil }
            return command("http", SmartBox.requested(tools["http.reference"], [:], input: String(code), title: "HTTP status", headline: "HTTP status \(code)", reason: "Found by its name"))
        }
        private static let statusWords = Lexicon<String>([
            ("the|a|an|is|for|of|to|in|on|as|if|should|i|we|return|send|use|used|give|get|got|getting|show|me|that|this|with|mean|means|meaning|does|do|it|resource|response|correct|right|proper|say|says|something|name|called|be|would|am|are|you|and|request|error|server|user|client|page|find|tell|throw|raise|respond|reply|logged|but|or|still|for|stand|stands|has|have|someone|somebody|anyone|they|their|they're|was|been|again|my|there|appropriate|best|one|goes|record|entry|item|upload|uploaded|file|body|api|site|service|call|caller|by|from|url|address|endpoint|number|no|already|so|or|back", ""),
            ("what|which|when|why", "asks"), ("http|https status|response|error? codes|code|status?", "http"), ("status|response|error codes|code", "http"), ("status", "http"), ("codes|code", "code"),
            ("ok|success|successful", "200"), ("created", "201"), ("accepted", "202"), ("no content", "204"), ("partial content", "206"), ("moved permanently", "301"), ("permanent redirect", "308"), ("temporary redirect", "307"), ("found", "302"), ("see other", "303"), ("not modified", "304"),
            ("bad request", "400"), ("unauthorized|unauthorised|unauthenticated", "401"), ("not logged in", "401"), ("payment required", "402"), ("forbidden", "403"), ("access denied", "403"), ("not found", "404"), ("missing page", "404"), ("method not allowed", "405"), ("not acceptable", "406"),
            ("request timeout", "408"), ("request timed out", "408"), ("conflict", "409"), ("gone", "410"), ("length required", "411"), ("precondition failed", "412"), ("payload|content|entity too large", "413"), ("request entity too large", "413"), ("uri too long", "414"), ("unsupported media type", "415"),
            ("i|i'm am? a? teapot", "418"), ("teapot", "418"), ("unprocessable entity|content?", "422"), ("validation failed|error", "422"), ("locked", "423"), ("upgrade required", "426"), ("too many requests", "429"), ("rate limited|limit|limiting", "429"), ("rate limit exceeded", "429"),
            // In the words of someone who does not know the name.
            ("permanent|permanently", "permanent"), ("temporary|temporarily", "temporary"), ("redirect|redirects|redirected|redirection|moved|move", "redirect"), ("for good|ever", "permanent"), ("overloaded|overload|maintenance|busy", "503"), ("down for? maintenance?", "503"), ("too busy", "503"),
            ("isn't|not logged|signed in", "401"), ("without logging|signing in", "401"), ("wrong|bad|invalid|missing|expired|no password|credentials|token|login", "401"), ("duplicate|duplicated", "409"), ("already exists|exist|there|taken", "409"), ("too big|large|long", "413"),
            ("not an? admin|administrator|owner|allowed", "403"), ("no|without|lacks|lacking|not|have the? permission|permissions|rights|access", "403"), ("not|isn't|aren't allowed", "403"), ("doesn't|don't|not exist", "404"), ("can't|cannot|not be? found|find", "404"), ("slow down", "429"), ("malformed|garbled", "400"), ("rubbish|garbage|nonsense|bad|broken|invalid json|input|data|body|syntax|parameters", "400"), ("sends|sent|gets|asks|trying|tries|calls|wants", ""), ("fails|failed|failing validation", "422"),
            ("nothing to return|send|say", "204"), ("empty response|body", "204"), ("new record|resource|item|entry created?", "201"), ("wrong|bad method|verb", "405"), ("wrong|bad|unsupported content|media? contenttype|type|format", "415"), ("crashed|crashes|crash|exploded", "500"), ("upstream|gateway|backend timed out", "504"), ("upstream|backend timeout", "504"), ("took|taking too long", "504"),
            ("internal server? error", "500"), ("server error", "500"), ("not implemented", "501"), ("bad gateway", "502"), ("service? unavailable", "503"), ("gateway timeout", "504"), ("gateway timed out", "504"),
        ])

        /// "regex for an email address", "give me a pattern that matches uk postcodes".
        private func knownPattern(_ said: Set<String>) -> Command? {
            guard said.contains("regex") || said.contains("pattern") || said.contains("regular"), let tags = SmartBox.tags(Self.patternWords, sentence.words) else { return nil }
            let things = tags.subtracting(["", "regex"])
            guard tags.contains("regex"), said.contains("regex") || said.contains("regular") || !said.isDisjoint(with: ["for", "match", "matches", "matching"]), things.count == 1, let thing = things.first, let known = Self.patterns[thing] else { return nil }
            var a = SmartBox.requested(tools["regex.test"], ["pattern": .string(known.pattern)], input: known.sample, title: "Regex", headline: "Pattern for \(known.name)", reason: "A common pattern, with something it matches")
            a?.answerFact = "Pattern"
            return command("regex", a)
        }
        private static let patternWords = Lexicon<String>([
            ("the|a|an|for|to|that|which|will|would|can|of|give|me|write|get|show|make|find|build|create|generate|what|is|i|do|you|have|use|used|good|simple|valid|validate|validates|validating|check|checks|checking|match|matches|matching|detect|detects|recognise|recognises|any|all|format|formatted|string|text|in|single|one|address|number|code|codes", ""), ("regex|pattern", "regex"), ("regular expression", "regex"), ("regex pattern", "regex"),
            ("email address?", "email"), ("url|link|links", "url"), ("web address", "url"), ("uk|british postcode|postcodes", "postcode"), ("us|american? zip|zipcode|zipcodes|zips code|codes?", "zip"), ("ip|ipv4 address?", "ipv4"), ("uuid", "uuid"), ("hex colour code|codes?", "hexcolour"), ("css colour", "hexcolour"),
            ("iso? date", "date"), ("24 hour time|times", "time"), ("time|times", "time"), ("whole|integer|integers number?", "integer"), ("integer|integers", "integer"), ("decimal|decimals number?", "decimal"), ("slug", "slug"), ("mac address", "mac"), ("semver", "semver"), ("semantic? version|versions number?", "semver"),
            ("html tag|tags", "tag"), ("hashtag|hashtags", "hashtag"), ("blank|empty lines|line", "blank"), ("username", "username"), ("international? phone number?", "phone"),
        ])
        static let patterns: [String: (name: String, pattern: String, sample: String)] = [
            "email": ("an email address", "[\\w.%+-]+@[\\w-]+(?:\\.[\\w-]+)+", "ann@example.com"), "url": ("a link", "https?://[^\\s<>\"]+", "https://example.com/a?b=1"), "postcode": ("a UK postcode", "\\b[A-Z]{1,2}\\d[A-Z\\d]? ?\\d[A-Z]{2}\\b", "SW1A 1AA"),
            "zip": ("a US zip code", "\\b\\d{5}(?:-\\d{4})?\\b", "94103-1234"), "ipv4": ("an IPv4 address", "\\b(?:(?:25[0-5]|2[0-4]\\d|1?\\d?\\d)(?:\\.(?!$)|\\b)){4}", "192.168.1.10"), "uuid": ("a UUID", "\\b[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\\b", "550e8400-e29b-41d4-a716-446655440000"),
            "hexcolour": ("a hex colour", "#(?:[0-9a-fA-F]{8}|[0-9a-fA-F]{6}|[0-9a-fA-F]{3,4})\\b", "#ff8800"), "date": ("a date such as 2024-03-10", "\\b\\d{4}-(?:0[1-9]|1[0-2])-(?:0[1-9]|[12]\\d|3[01])\\b", "2024-03-10"), "time": ("a 24-hour time", "\\b(?:[01]\\d|2[0-3]):[0-5]\\d(?::[0-5]\\d)?\\b", "18:30"),
            "integer": ("a whole number", "-?\\b\\d+\\b", "42"), "decimal": ("a decimal number", "-?\\d+(?:\\.\\d+)?", "3.14"), "slug": ("a slug", "^[a-z0-9]+(?:-[a-z0-9]+)*$", "my-first-post"), "mac": ("a MAC address", "\\b[0-9a-fA-F]{2}(?:[:-][0-9a-fA-F]{2}){5}\\b", "00:1a:2b:3c:4d:5e"),
            "semver": ("a version number", "\\bv?\\d+\\.\\d+\\.\\d+(?:-[\\w.-]+)?(?:\\+[\\w.-]+)?", "2.10.1-beta.1"), "tag": ("an HTML tag", "</?[a-zA-Z][^<>]*>", "<p class=\"a\">"), "hashtag": ("a hashtag", "#\\w+", "#release"), "blank": ("an empty line", "(?m)^[ \\t]*$", "a\n\nb"),
            "username": ("a username", "^[a-zA-Z0-9_]{3,20}$", "ann_82"), "phone": ("an international phone number", "\\+[1-9]\\d{0,2}[ -]?\\d(?:[ -]?\\d){5,12}", "+44 20 7946 0958"),
        ]

        /// "how many hosts in a /27".
        private func block() -> Command? {
            let words = sentence.words
            guard words.count > 1, let at = words.firstIndex(where: { $0.text.hasPrefix("/") }), let prefix = Int(words[at].text.dropFirst()), (0...32).contains(prefix), words[at].text == "/\(prefix)" else { return nil }
            var rest = words; rest.remove(at: at)
            guard let tags = SmartBox.tags(Self.blockWords, rest), !tags.isDisjoint(with: ["size", "mask", "asks", "total", "hosts"]) else { return nil }
            let (fact, headline) = tags.contains("mask") ? ("Netmask", "Netmask of a /\(prefix)") : tags.contains("total") ? ("Total addresses", "Addresses in a /\(prefix)") : tags.contains("hosts") ? ("Usable hosts", "Usable hosts in a /\(prefix)") : (nil, "A /\(prefix) block")
            var a = SmartBox.requested(tools["cidr.calc"], [:], input: "/\(prefix)", title: "Subnet", headline: headline, reason: "Mask, addresses and hosts")
            a?.answerFact = fact
            return command("net", a)
        }
        private static let blockWords = Lexicon<String>([
            ("a|an|the|in|of|for|does|do|have|has|there|are|fit|contain|contains|network|subnet|block|cidr|range|ipv4|prefix|me|show|give|get|to|with|available|number|inside|per|on|it|be|can|as|i|you|we|put|hold|holds|will|get|squeeze", ""),
            ("what|is|explain", "asks"), ("how many|big|large", "size"), ("size", "size"), ("ip|ips|address", "total"), ("ip address", "total"), ("usable|host|hosts|machines|devices", "hosts"), ("usable ip|ips|address address?", "hosts"), ("netmask|mask", "mask"), ("subnet|network mask", "mask"),
        ])

        /// "what port does postgres use", "what runs on port 22".
        private func port(_ said: Set<String>) -> Command? {
            guard said.contains("port") || said.contains("ports") || !said.isDisjoint(with: ["running", "listening", "listens"]) && said.contains("what") && sentence.words.contains(where: { $0.number.map { Self.numbered.contains($0) && $0 > 1000 } ?? false }) else { return nil }
            var service: String?, number: Int?, asks = false, i = 0
            // "smtp over tls" listens somewhere else than smtp.
            let secure = !said.isDisjoint(with: ["tls", "ssl"])
            let words = sentence.words.filter { !secure || !["over", "tls", "ssl", "secure"].contains($0.text) }
            while i < words.count {
                if let m = Self.portWords.match(words, at: i) { asks = asks || m.meaning; i += m.length; continue }
                if let n = words[i].number, number == nil, !words[i].isData { number = n; i += 1; continue }
                guard service == nil, !words[i].isData, Self.services.contains(words[i].text) else { return nil }
                service = words[i].text; i += 1
            }
            if secure { guard let s = service, Self.services.contains(s + "s") || s.hasSuffix("s") && Self.services.contains(String(s.dropLast())) else { return nil }; if Self.services.contains(s + "s") { service = s + "s" } }
            guard (service == nil) != (number == nil), number == nil || asks else { return nil }
            let known = tools["http.reference"]?.optionFields.contains { $0.key == "scope" } ?? false
            let input = service ?? number.map(String.init) ?? ""
            guard known, service != nil || Self.numbered.contains(number ?? 0) else { return nil }
            return command("port", SmartBox.requested(tools["http.reference"], ["scope": .string("ports")], input: input, title: "Port", headline: service.map { "Port for \($0)" } ?? "Port \(input)", reason: "Where services listen by default"))
        }
        private static let portWords = Lexicon<Bool>([
            ("the|a|is|are|does|do|for|on|by|of|tcp|udp|listen|listens|listening|run|runs|running|use|uses|used|using|number|it|server|service|database|db|protocol|connect|to|me|show|tell|give|get|port|ports|should|i|we|you|my|open|need|normally|usually|typically|normal|live|lives|sit|sits|expose|in|be|would|will|can|go|firewall", false), ("what|which|default|standard|usual|common", true),
        ])
        private static let services: Set<String> = Set("""
            ftp ssh sftp scp telnet smtp smtps dns dhcp http https kerberos pop3 pop3s ntp imap imaps snmp ldap ldaps smb syslog mssql sqlserver oracle mqtt nfs zookeeper docker etcd grafana mysql mariadb rdp nats flask \
            postgres postgresql rabbitmq amqp vnc redis kubernetes k8s tomcat jenkins minio sonarqube cassandra prometheus kafka elasticsearch memcached ollama minecraft mongodb mongo
            """.split(whereSeparator: \.isWhitespace).map(String.init))
        private static let numbered: Set<Int> = [21, 22, 23, 25, 53, 67, 80, 88, 110, 123, 143, 161, 389, 443, 445, 465, 514, 587, 636, 993, 995, 1433, 1521, 1883, 2049, 2181, 2375, 2376, 2379, 3000, 3306, 3389, 4222, 5000, 5432, 5672, 5900, 6379, 6443, 8080, 8443, 8883, 9000, 9042, 9090, 9092, 9200, 11211, 11434, 25565, 27017]

        /// "what character is U+1F600", "ascii 65", and the other way: "ascii code for A".
        private func character(_ said: Set<String>) -> Command? {
            // The character may be a comma or a question mark, which a sentence does not keep as a word.
            let pieces = sentence.source.split(whereSeparator: \.isWhitespace)
            guard pieces.count >= 2, sentence.body == nil else { return nil }
            let words = sentence.words
            if let at = words.firstIndex(where: { $0.text.hasPrefix("u+") || $0.text.hasPrefix("0x") || $0.number != nil }), words.count > 1, sentence.typed(at).count > 1 {
                let typed = sentence.typed(at), code = words[at].number.map(UInt32.init(clamping:)) ?? UInt32(typed.dropFirst(2), radix: 16)
                var rest = words; rest.remove(at: at)
                guard let tags = SmartBox.tags(Self.characterWords, rest).map({ $0.contains("unicode") ? $0.union(["code"]) : $0 }), let code, let scalar = UnicodeScalar(code), code > 32, code != 127 else { return nil }
                guard typed.lowercased().hasPrefix("u+") ? tags.contains("char") || tags.contains("asks") || tags.contains("code") : tags.contains("code") else { return nil }
                let name = "U+" + String(format: "%04X", code)
                return command("char", SmartBox.requested(tools["unicode.escape"], ["mode": .string("decode")], input: name, title: "Character", headline: scalar.properties.name.map { "\(name), \($0.lowercased())" } ?? "Character \(name)", reason: "The character with that code"))
            }
            if let c = named(words) { return c }
            var last = String(pieces[pieces.count - 1])
            let quotes = CharacterSet(charactersIn: "\"'“”‘’`")
            if last.count > 1, last.hasSuffix("?") { last.removeLast() }
            if last.count == 3 { last = last.trimmingCharacters(in: quotes) }
            guard last.count == 1, let c = last.first, !c.isWhitespace, let lead = Sentence(pieces.dropLast().joined(separator: " ")),
                  // "unicode for the euro sign €": its own name.
                  let tags = SmartBox.tags(Self.characterWords, lead.words.filter { w in !(c.unicodeScalars.first?.properties.name?.lowercased().split(separator: " ").contains { $0 == w.text } ?? false) || w.text == "character" }), tags.contains("code") || tags.contains("unicode") else { return nil }
            if !tags.contains("unicode"), c.isASCII {
                return command("char", SmartBox.requested(tools["hex.text"], ["mode": .string("encode"), "format": .string("decimal")], input: last, title: "ASCII code", headline: "ASCII code of “\(last)”", reason: "The character's number"))
            }
            return command("char", SmartBox.requested(tools["unicode.escape"], ["mode": .string("encode"), "format": .string("codepoint"), "scope": .string("all")], input: last, title: "Code point", headline: "Code point of “\(last)”", reason: "The character's number"))
        }
        /// "ascii code for tilde", "char code of a space": the character by its name.
        private func named(_ words: [Word]) -> Command? {
            for k in (1...min(4, words.count)).reversed() where k < words.count {
                let name = words.suffix(k).map(\.text).joined(separator: " ")
                guard let c = Self.characters[name] ?? (k == 2 && ["lowercase", "small", "uppercase", "capital"].contains(words[words.count - 2].text) && words[words.count - 1].text.count == 1 ? (["lowercase", "small"].contains(words[words.count - 2].text) ? words[words.count - 1].text : words[words.count - 1].text.uppercased()) : nil),
                      let tags = SmartBox.tags(Self.characterWords, Array(words.dropLast(k))), tags.contains("code") || tags.contains("unicode") else { continue }
                let shown = c.count == 1 && c.first.map { !$0.isWhitespace && $0.isASCII && $0 > " " && $0 != "\u{7F}" } ?? false ? "“\(c)”" : "a \(name)"
                if !tags.contains("unicode"), c.unicodeScalars.allSatisfy(\.isASCII) {
                    return command("char", SmartBox.requested(tools["hex.text"], ["mode": .string("encode"), "format": .string("decimal")], input: c, title: "ASCII code", headline: "ASCII code of \(shown)", reason: "The character's number"))
                }
                return command("char", SmartBox.requested(tools["unicode.escape"], ["mode": .string("encode"), "format": .string("codepoint"), "scope": .string("all")], input: c, title: "Code point", headline: "Code point of \(shown)", reason: "The character's number"))
            }
            return nil
        }
        private static let characters: [String: String] = [
            "tilde": "~", "at sign": "@", "at symbol": "@", "hash": "#", "hash sign": "#", "pound sign": "£", "number sign": "#", "ampersand": "&", "and sign": "&", "asterisk": "*", "star": "*", "space": " ", "newline": "\n", "new line": "\n", "line feed": "\n", "linefeed": "\n", "carriage return": "\r", "tab": "\t", "escape": "\u{1B}", "bell": "\u{07}", "backspace": "\u{08}",
            "backslash": "\\", "slash": "/", "forward slash": "/", "pipe": "|", "vertical bar": "|", "caret": "^", "backtick": "`", "grave accent": "`", "underscore": "_", "dash": "-", "hyphen": "-", "minus": "-", "minus sign": "-", "plus": "+", "plus sign": "+", "equals": "=", "equals sign": "=", "equal sign": "=", "percent": "%", "percent sign": "%", "dollar": "$", "dollar sign": "$",
            "exclamation mark": "!", "exclamation point": "!", "question mark": "?", "colon": ":", "semicolon": ";", "comma": ",", "full stop": ".", "period": ".", "dot": ".", "apostrophe": "'", "single quote": "'", "quote": "\"", "double quote": "\"", "quotation mark": "\"", "less than": "<", "less than sign": "<", "greater than": ">", "greater than sign": ">",
            "open paren": "(", "left paren": "(", "opening bracket": "(", "close paren": ")", "right paren": ")", "open bracket": "[", "left bracket": "[", "close bracket": "]", "right bracket": "]", "open brace": "{", "left brace": "{", "opening curly": "{", "close brace": "}", "right brace": "}", "closing curly": "}", "euro": "€", "euro sign": "€", "degree sign": "°", "section sign": "§", "copyright sign": "©",
        ]

        private static let characterWords = Lexicon<String>([
            ("is|the|a|an|for|of|with|does|do|mean|show|me|give|get|find|has|have|in|it|number|value|name|to|as|look|like|point", ""), ("what|which|whats", "asks"), ("character|char|letter|symbol|glyph|emoji|sign", "char"),
            ("ascii code|value|number|character?", "code"), ("character|char code|value|number", "code"), ("character|char with|for|from the? code|number", "code"), ("unicode", "unicode"), ("unicode character|char|symbol|emoji", "unicode"), ("unicode code? point|value|number|codepoint", "unicode"), ("code point", "unicode"), ("codepoint", "unicode"),
        ])

        /// "2024 in roman numerals", "what number is XLII".
        private func roman(_ said: Set<String>) -> Command? {
            let words = sentence.words
            var value: Int?, numeral: String?, rest: [Word] = []
            for (i, w) in words.enumerated() {
                let typed = sentence.typed(i)
                if value == nil, numeral == nil, let n = w.number, !w.isData { value = n }
                else if value == nil, numeral == nil, typed.count > 1 || typed == typed.uppercased() && typed != "I", typed == typed.uppercased(), Roman.read(typed) != nil { numeral = typed }
                else { rest.append(w) }
            }
            guard value != nil || numeral != nil, let tags = SmartBox.tags(Self.romanWords, rest) else { return nil }
            if let value {
                guard tags.contains("roman"), Roman.write(value) != nil else { return nil }
                var a = SmartBox.requested(tools["number.base"], ["inputBase": .string("10")], input: String(value), title: "Roman numerals", headline: "\(value) in Roman numerals", reason: "With the other bases")
                a?.answerFact = "Roman numeral"
                return command("base", a)
            }
            guard let numeral, Roman.read(numeral) != nil, tags.contains("roman") || tags.contains("number") else { return nil }
            var a = SmartBox.requested(tools["number.base"], ["inputBase": .string("roman")], input: numeral, title: "Roman numerals", headline: "\(numeral) as a number", reason: "Read as a Roman numeral")
            a?.answerFact = "Decimal"
            return command("base", a)
        }
        private static let romanWords = Lexicon<String>([
            ("what|is|the|a|as|in|to|into|from|for|of|write|convert|turn|change|show|me|give|get|does|do|mean|it|say|read|how|you|would|be", ""), ("roman numerals|numeral|number?", "roman"), ("decimal|digits", "number"), ("number|numbers|arabic", "number"), ("normal|regular number", "number"), ("roman way|style|form", "roman"), ("the? romans", "roman"),
        ])
    }

    // MARK: - Facts read out of data

    static func expiry(ofToken token: String) -> Date? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var middle = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while middle.count % 4 != 0 { middle += "=" }
        guard let data = Data(base64Encoded: middle), let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let exp = claims["exp"] as? Double else { return nil }
        return Date(timeIntervalSince1970: exp)
    }

    /// When an identifier was made, for the kinds that say so.
    static func moment(inID id: String) -> Date? {
        let hex = id.filter { $0 != "-" }.lowercased()
        if id.contains("-"), hex.count == 32 {
            if hex.dropFirst(12).first == "7" { return UInt64(hex.prefix(12), radix: 16).map { Date(timeIntervalSince1970: Double($0) / 1000) } }
            guard hex.dropFirst(12).first == "1", let ticks = UInt64(hex.dropFirst(13).prefix(3) + hex.dropFirst(8).prefix(4) + hex.prefix(8), radix: 16) else { return nil }
            return Date(timeIntervalSince1970: Double(ticks) / 1e7 - 12_219_292_800)
        }
        if hex.count == 24, hex.allSatisfy(\.isHexDigit) { return UInt32(hex.prefix(8), radix: 16).map { Date(timeIntervalSince1970: Double($0)) } }
        guard id.count == 26 else { return nil }
        let digits = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
        var ms: UInt64 = 0
        for c in id.uppercased().prefix(10) { guard let v = digits.firstIndex(of: c) else { return nil }; ms = ms * 32 + UInt64(v) }
        return Date(timeIntervalSince1970: Double(ms) / 1000)
    }

    static func day(_ date: Date) -> String { date.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "en_GB"))) }
}
