import Foundation

/// Things that are made (passwords, PINs, strings, ids, numbers, placeholder text, people), asked for with a number, a size
/// and what to leave in or out, in any order: "I need 3 random passwords, 24 characters each, no symbols".
///
/// Tried after the exact rules. As everywhere, every word has to be accounted for. A condition that no tool can meet
/// ("starting with a letter") does not stop a plain request: it is named as not done.
extension SmartBox {
    static func generated(_ text: String, tools: [String: AnyTool]) -> Command? {
        guard text.utf8.count <= 300, !text.contains(where: \.isNewline) else { return nil }
        // Every keystroke comes by here, and most of them have none of these things in them.
        let low = text.lowercased()
        guard nouns.contains(where: low.contains) else { return nil }
        // "12-character", "6-digit": a number and a word.
        let loose = text.replacing(/(\d)-(?=(?i:digit|char|letter|word|byte|sentence|paragraph))/) { "\($0.1) " }
        guard let sentence = Sentence(loose), !sentence.truncated, !sentence.isQuestion || sentence.isPolite else { return nil }
        var reader = Making(sentence: sentence, tools: tools)
        return reader.command()
    }

    /// What the tool makes at once, for the title. Asked for more, the tool itself says so.
    static let mostIDs = 100_000

    private static let nouns = ["prime", "multiple", "pass", "pin", "string", "code", "hex", "base64", "base 64", "token", "secret", "uuid", "guid", "ulid", "nano", "object", "random", "unique", "identifier", "numbers", "decimal", "integer", "lorem", "placeholder", "filler", "dummy", "fake", "mock", "test", "sample", "fictional", "made", "example"]

    // MARK: Permissions

    private static let who: [String: String] = ["i": "u", "me": "u", "myself": "u", "owner": "u", "user": "u", "group": "g", "team": "g", "others": "x", "other": "x", "world": "x", "public": "x", "everyone": "a", "everybody": "a", "anyone": "a", "anybody": "a", "all": "a"]
    private static let may: [String: Int] = ["read": 4, "readable": 4, "reading": 4, "see": 4, "view": 4, "write": 2, "writable": 2, "writeable": 2, "writing": 2, "edit": 2, "change": 2, "modify": 2, "run": 1, "execute": 1, "executable": 1, "exec": 1, "everything": 7, "anything": 7]
    private static let around: Set<String> = Set("chmod number code value octal mode permission permissions perms file files folder directory script so that can may to for by the a an of what which is are need give me i want should be able set sets makes make lets let with and have has access rights in it this only just please number's numeric use do but while one my on where".split(separator: " ").map(String.init))

    /// "chmod number so only I can read and write": 600.
    static func permissions(_ text: String, tools: [String: AnyTool]) -> Command? {
        guard text.utf8.count <= 200, ["chmod", "perm", "file mode"].contains(where: text.lowercased().contains), !text.contains(where: \.isNewline), let start = text.firstMatch(of: /(?i)\b(chmod|permissions?|perms|file mode)\b/) else { return nil }
        // "I need a chmod for …" says who asks. After that word, "I" is the owner.
        let words = (text[..<start.range.lowerBound].split(separator: " ").map { "\u{1}" + $0 } + text[start.range.lowerBound...].split(separator: " ").map(String.init)).map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ",.;:?!()")) }
        // Runs of people and of rights, in the order they were said: "owner read write, group read" or "read for everyone".
        enum Run { case people(Set<String>, no: Bool), rights(Int) }
        var runs: [Run] = [], i = 0
        while i < words.count {
            var w = words[i]; i += 1
            if w.isEmpty { continue }
            if w.first == "\u{1}" {
                w.removeFirst()
                if let p = who[w], !["i", "me", "myself"].contains(w), start.output.0.lowercased() != "permission" { runs.append(.people(p == "a" ? ["u", "g", "o"] : p == "x" ? ["g", "o"] : [p], no: false)); continue }
                // Before it, only what is to be done with it may be said.
                if let r = may[w] { runs.append(.rights(r)); continue }
                guard around.contains(w) || ["i'd", "like", "tell", "whats", "what's", "right", "correct", "get", "show"].contains(w) else { return nil }
                continue
            }
            if w == "nobody" || w == "none" || w == "no" && i < words.count && words[i] == "one" || w == "no-one" {
                if w == "no" { i += 1 }
                var set: Set<String> = ["u", "g", "o"]
                if i < words.count, words[i] == "else" { i += 1; set = ["g", "o"] }
                runs.append(.people(set, no: true)); continue
            }
            if var p = who[w] {
                if i < words.count, words[i] == "else" { i += 1; p = "x" }
                let set: Set<String> = p == "a" ? ["u", "g", "o"] : p == "x" ? (words.contains("group") ? ["o"] : ["g", "o"]) : [p]
                if case .people(let known, false)? = runs.last { runs[runs.count - 1] = .people(known.union(set), no: false) } else { runs.append(.people(set, no: false)) }
                continue
            }
            if let r = may[w] ?? (w == "full" ? 7 : nil) {
                if case .rights(let known)? = runs.last { runs[runs.count - 1] = .rights(known | r) } else { runs.append(.rights(r)) }
                continue
            }
            // "read/write", "rw"
            let pieces = w.split(whereSeparator: { "/-+&".contains($0) }).map(String.init)
            if pieces.count > 1, pieces.allSatisfy({ may[$0] != nil || $0 == "only" }) { for p in pieces { if let r = may[p] { if case .rights(let known)? = runs.last { runs[runs.count - 1] = .rights(known | r) } else { runs.append(.rights(r)) } } }; continue }
            guard around.contains(w) || w == "&" else { return nil }
        }
        // "and nobody else" at the end takes nothing away that was given.
        if case .people(_, true)? = runs.last { runs.removeLast() }
        guard runs.count >= 2, runs.count % 2 == 0 else { return nil }
        var mode = ["u": 0, "g": 0, "o": 0], denied: [(Set<String>, Int)] = []
        for k in stride(from: 0, to: runs.count, by: 2) {
            switch (runs[k], runs[k + 1]) {
            case (.people(let p, let no), .rights(let r)), (.rights(let r), .people(let p, let no)): if no { denied.append((p, r)); if !p.contains("u") { mode["u", default: 0] |= r } } else { for x in p { mode[x, default: 0] |= r } }
            default: return nil
            }
        }
        for (p, r) in denied { for x in p { mode[x, default: 0] &= ~r } }
        let u = mode["u"] ?? 0, g = mode["g"] ?? 0, o = mode["o"] ?? 0
        guard u + g + o > 0 else { return nil }
        func said(_ m: Int) -> String { m == 0 ? "nothing" : SmartBox.list([(4, "read"), (2, "write"), (1, "run")].filter { m & $0.0 != 0 }.map(\.1)) }
        let headline = u == g && g == o ? "Everyone: \(said(u))" : "Owner: \(said(u)); " + (g == o ? g == 0 ? "nobody else" : "everyone else: \(said(g))" : "group: \(said(g)); others: \(said(o))")
        guard var a = requested(tools["chmod.calc"], [:], input: "\(u)\(g)\(o)", title: "Permissions", headline: headline, reason: "Who may read, write and run") else { return nil }
        a.answerFact = "Octal"
        a.isWhole = true
        return Command(name: "chmod", actions: [a], isExact: true)
    }

    private struct Making {
        let sentence: Sentence
        let tools: [String: AnyTool]
        var words: [Word] { sentence.words }

        enum Thing: Equatable { case password, passphrase, pin, string, hex, base64, id(String), number, lorem, people }
        enum Polarity { case none, no, yes, only }
        enum Meaning: Sendable {
            case noise, copula, ask, random, each, them, long, thing(String), unit(String), fake
            case no, yes, only, and, but
            case letters, lower, upper, digits, symbols, ambiguous, vowels, hyphens, braces, repeats, decimals, places
            case least, kind(String), multiple
            case range, upTo, under, field(String), format(String), locale(String), character, separated
        }

        // MARK: What was said

        struct Said {
            var thing: Thing?, isPlural = false, count: Int?, size: Int?, sizeUnit = "", bytes: Int?
            var pending: (n: Int, at: Int)?
            var polarity = Polarity.none
            var only: Set<String> = [], without: Set<String> = [], with: Set<String> = [], bare: Set<String> = []
            var leftOut = "", leftOutSaid: [String] = [], keepsAmbiguous = false, alphabet: String?
            var low: Decimal?, high: Decimal?, decimals: Int?, isUnique = false
            /// "at least 3 digits": how many of a kind there have to be.
            var least: [String: Int] = [:], isLeast = false
            var only1: String?, multipleOf: Int?, except: [String] = []
            var uppercase: Bool?, noHyphens = false, braces = false, separator: String?
            var unit: String?, wordsEach: Int?, fields: [String] = [], noFields: [String] = [], format: String?, locale: String?
            var isAsked = false, isRandom = false, isFake = false, isEach = false, isCode = false
        }
        var s = Said()
        var unmet: [String] = []
        private var hasReason = false

        init(sentence: Sentence, tools: [String: AnyTool]) { self.sentence = sentence; self.tools = tools }

        private static let list = Lexicon<Meaning>([
            ("a|an|some|new|of|the|me|please|value|cryptographically|very|really|strong|secure|good|safe|unique|fresh|another|exactly|about|around|made|up|which|whole|having|long|total|also|all|every|worth|data|info|details|column|columns|field|fields|their|its|as|in|text|copy|any|used", .noise), ("should|must|be|have|has|is|are|it|they|them|use", .copula),
            ("at least", .least), ("minimum|min of?", .least), ("no|not less|fewer than", .least), ("or more", .least), ("at most", .noise), ("even", .kind("even")), ("odd", .kind("odd")), ("prime|primes", .kind("prime")), ("multiple|multiples of", .multiple), ("divisible by", .multiple), ("dividable by", .multiple), ("that|which is|are|have|has", .noise), ("made up", .fake), ("made out of", .yes), ("made of|from", .only), ("consisting of", .only), ("out of", .noise),
            ("give|make|get|show|create|generate|produce|print|build|roll|output|write|pick|choose|draw me|us?", .ask), ("random|randomly", .random), ("at random", .random), ("each|apiece|per", .each), ("each one", .each), ("of them|those|each", .them), ("in total", .them), ("times", .them),
            ("long", .long), ("length", .long), ("of length", .long), ("in length", .long), ("with a? length of", .long), ("size", .long),
            ("password", .thing("password")), ("passphrase", .thing("passphrase")), ("diceware", .thing("passphrase")), ("pin code|number?", .thing("pin")), ("string|strings", .thing("string")), ("code|codes", .thing("code")), ("alphanumeric string|strings|code|codes?", .thing("alnum")),
            ("hex string|strings|key|keys|token|secret|value|bytes?", .thing("hex")), ("base64 string|strings|key|keys|token|secret?", .thing("base64")), ("token", .thing("hex")), ("api|secret|session key|keys|token", .thing("hex")),
            ("uuid", .thing("uuid4")), ("uuid v4", .thing("uuid4")), ("uuid4", .thing("uuid4")), ("uuid v7", .thing("uuid7")), ("uuid7", .thing("uuid7")), ("v7 uuid", .thing("uuid7")), ("v4 uuid", .thing("uuid4")), ("ulid", .thing("ulid")), ("nanoid", .thing("nanoid")), ("objectid", .thing("objectid")), ("unique|random? id|identifier", .thing("id")),
            ("number|integer|integers|ints", .thing("number")), ("decimal|decimals|float|floats", .thing("decimal")), ("decimal number", .thing("decimal")),
            ("lorem text|copy?", .thing("lorem")), ("placeholder|filler|dummy text|copy|content", .thing("lorem")),
            ("user|person|customer|record|row|contact|contacts|employee|employees|profile|profiles|account|accounts", .thing("people")), ("test|sample|mock|fake data", .thing("data")),
            ("fake|mock|dummy|fictional|made-up|test|sample|example", .fake),
            ("character|char", .unit("characters")), ("letter|letters", .letters), ("alphabetic|alphabetical characters?", .letters), ("word|words", .unit("words")), ("byte|bytes", .unit("bytes")), ("sentence", .unit("sentences")), ("paragraph", .unit("paragraphs")),
            ("digit", .digits), ("numeric characters?", .digits), ("numeral|numerals", .digits), ("symbol|punctuation|specials", .symbols), ("special|non-alphanumeric character|char|symbol", .symbols), ("alphanumeric|alphanumerics", .unit("alnum")),
            ("lowercase|small letter|letters|character|char?", .lower), ("lower letters", .lower), ("lowercase", .lower), ("uppercase|capital letter|letters|character|char?", .upper), ("capitals|caps", .upper),
            ("ambiguous|confusing|similar|lookalike|look-alike|confusable character|char|letter|letters?", .ambiguous), ("similar looking character|char|letter|letters?", .ambiguous), ("vowel|vowels", .vowels), ("hyphen|dash", .hyphens), ("brace|curly|brackets braces?", .braces),
            ("repeat|repeats|duplicate|repetition|repetitions|doubles", .repeats), ("repeated|repeating|duplicate number|numbers|value|values", .repeats), ("different|distinct", .repeats), ("decimal place|places|points", .places), ("decimals places", .places),
            ("no|without|excluding|except|minus|not|nor|avoid|avoiding|omit|omitting|exclude|skip", .no), ("with no|out", .no), ("but no|not|without", .no), ("leaving|leave|left out", .no), ("free of", .no), ("not any", .no), ("without any|the", .no), ("don't include|use", .no), ("isn't|aren't", .no), ("other than", .no),
            ("with|including|include|includes|using|containing|contains|plus", .yes), ("only|just|purely", .only), ("nothing but", .only), ("with only|just", .only), ("using only|just", .only), ("containing only|just", .only), ("and|or", .and), ("but", .but), ("only|just with", .only),
            ("between", .range), ("from", .range), ("in the? range of?", .range), ("within", .range), ("up to", .upTo), ("no more|higher than", .upTo), ("under|below", .under), ("less than", .under),
            ("character|letter|char", .character), ("the letter|letters|character|digit|number", .character),
            ("separated|joined|divided by|with", .separated),
            ("email address?", .field("email")), ("name", .field("fullName")), ("full name", .field("fullName")), ("first name", .field("firstName")), ("last name", .field("lastName")), ("username", .field("username")), ("phone number?", .field("phone")), ("street? address", .field("street")), ("city", .field("city")),
            ("country", .field("country")), ("postcode|zip code?", .field("postcode")), ("company name?", .field("company")), ("job title?", .field("jobTitle")), ("iban", .field("iban")), ("ip address?", .field("ipv4")), ("birthday|birthdays|birthdate", .field("birthdate")), ("date of birth", .field("birthdate")), ("age|ages", .field("age")), ("creation|created|signup date?", .field("createdAt:dateTime")),
            ("json array|format?", .format("json")), ("csv format|file?", .format("csv")), ("sql inserts|insert|statements?", .format("sql")), ("ndjson|jsonl", .format("ndjson")), ("german", .locale("de")), ("french", .locale("fr")), ("spanish", .locale("es")), ("japanese", .locale("jp")), ("english|british|american", .locale("en")),
        ])

        /// Words that open a condition of their own, none of which any of the tools can meet.
        private static let conditions: Set<String> = ["that", "which", "starting", "starts", "beginning", "begins", "ending", "ends", "where", "whose"]
        private static let reasons: Set<String> = ["for", "so", "because", "to"]
        /// What can be said of a made thing before its name. Of anything else in that place nothing is known.
        private static func isQuality(_ w: String) -> Bool { w.count > 5 && (w.hasSuffix("able") || w.hasSuffix("ible")) || ["negative", "sequential", "consecutive", "rhyming"].contains(w) }

        private func endsWithComma(_ i: Int) -> Bool { let w = words[i]; return sentence.source[w.core.upperBound..<w.range.upperBound].contains(where: { ",;:".contains($0) }) }
        private func isPlural(_ i: Int, _ n: Int) -> Bool { let t = sentence.typed(i..<(i + n)).lowercased(); return t.hasSuffix("s") || t.contains("s ") || t.hasSuffix("people") }

        // MARK: Reading

        mutating func command() -> Command? {
            guard words.count >= 2, !words.contains(where: \.isData) else { return nil }
            s.isAsked = sentence.isPolite || Kit.asks.match(words, at: 0) != nil
            var i = 0
            // Where the clause being read began, and what was known before it.
            var clause: (at: Int, said: Said)?, opened = -1
            while i < words.count {
                let before = s
                if let n = take(at: i) {
                    let m = Self.list.match(words, at: i)?.meaning
                    switch m { case .no?, .yes?, .only?, .but?:
                        // "but no" is one opening, not two.
                        if clause == nil || opened != i { clause = (i, before) }
                        opened = i + n
                    default: break
                    }
                    // A size or a noun ends the clause: what follows it is not a part of it.
                    if s.size != before.size || s.thing != before.thing { clause = nil }
                    i += n
                    if endsWithComma(i - 1) { closeClause(); clause = (i, s) }
                    continue
                }
                let w = words[i].text
                if s.thing == nil, s.isAsked, Self.isQuality(w) { unmet.append(sentence.typed(i)); i += 1; continue }
                guard s.thing != nil else { return nil }
                // What it is for: up to the next comma, and nothing is asked in it.
                let isForUse = ["that", "which"].contains(w) && words[i...].prefix(5).contains { ["use", "used", "share", "send", "put", "give", "paste", "reuse"].contains($0.text) }
                if Self.reasons.contains(w) || isForUse {
                    closeClause()
                    hasReason = true
                    while i < words.count, !endsWithComma(i) { i += 1 }
                    i += 1; clause = (min(i, words.count), s)
                    continue
                }
                if Self.conditions.contains(w) { closeClause(); clause = (i, s) }
                guard let c = clause else { return nil }
                // Up to the next comma, or the next "but no …".
                var end = i
                while end < words.count, !endsWithComma(end), !(end > i && ["but", "without"].contains(words[end].text)) { end += 1 }
                end = min(end < words.count && endsWithComma(end) ? end + 1 : end, words.count)
                let part = words[c.at..<end].map(\.text)
                guard Set(part).isDisjoint(with: ["was", "were", "been", "my", "our", "his", "her", "we", "you", "before", "after"]), part.count <= 9 else { return nil }
                s = c.said; s.polarity = .none
                unmet.append(sentence.typed(c.at..<end))
                i = max(end, i + 1); clause = nil
            }
            // "a password without": the sentence is not finished.
            guard s.polarity != .no || opened != words.count else { return nil }
            closeClause()
            guard s.thing != nil else { return nil }
            // A condition nobody can meet is only worth naming in something that is plainly a request.
            if !unmet.isEmpty { guard s.isAsked || s.isRandom || s.isFake || s.size != nil else { return nil } }
            return made()
        }

        /// Everything after a comma starts afresh, and a number still waiting for its noun finds one.
        private mutating func closeClause() {
            if let p = s.pending, s.thing != nil {
                if s.count == nil, s.isPlural { s.count = p.n } else if s.size == nil { s.size = p.n }
                s.pending = nil
            }
            s.polarity = .none
        }

        /// Takes in what stands at `i` and says how many words it was. Nil when it means nothing here.
        private mutating func take(at i: Int) -> Int? {
            if s.thing == .number || s.thing == nil, let n = range(at: i) { return n }
            if s.polarity == .no, s.thing == .number, let n = exceptions(at: i) { return n }
            // "no 0", "without the letter e": single characters to leave out.
            if s.polarity == .no, let c = single(at: i) { s.leftOut += c.0; s.leftOutSaid.append("no " + c.1); return 1 }
            // "a password but one that rhymes": no number.
            if words[i].text == "one", s.thing != nil, i + 1 < words.count, ["that", "which", "i", "for", "to", "with"].contains(words[i + 1].text) { return 1 }
            if let n = words[i].number, !sentence.typed(i).contains("."), n > 0 {
                if let p = s.pending { guard s.count == nil else { return nil }; s.count = p.n }
                s.pending = (n, i)
                return 1
            }
            guard let m = Self.list.match(words, at: i) else { return nil }
            let number = s.pending?.n
            switch m.meaning {
            case .noise: break
            // "passwords must be 12 characters" is a rule someone wrote down, unless it was asked for.
            case .copula: guard s.isAsked else { return nil }
            case .ask: guard i == 0 || s.thing == nil else { return nil }; s.isAsked = s.isAsked || i == 0
            case .random: s.isRandom = true
            case .fake: s.isFake = true
            case .each: s.isEach = true
            case .them: if let n = number { guard s.count == nil else { return nil }; s.count = n; s.pending = nil }
            case .long: if let n = number { guard s.size == nil else { return nil }; s.size = n; s.pending = nil; if s.thing != .passphrase { s.sizeUnit = "characters" } }
            case .thing(let name): return noun(name, at: i, m.length)
            case .unit(let u): return unit(u, m.length)
            case .no: s.polarity = .no
            case .yes: s.polarity = .yes
            case .only:
                // "letters only": what stands before it.
                if !s.bare.isEmpty { s.only.formUnion(s.bare); s.bare = [] } else if !s.with.isEmpty, i + 1 == words.count || endsWithComma(i) { s.only = s.with; s.with = [] }
                else if s.polarity == .yes || i + 1 < words.count { s.polarity = .only; if !s.fields.isEmpty, i + 1 < words.count { return nil } }
            case .and: break
            case .but: s.polarity = .none
            case .letters:
                if number != nil {
                    if s.isLeast, s.polarity == .yes || s.size != nil { return tooFine(i, m.length) }
                    return measure("letters", m.length)
                }
                sort(["lower", "upper"])
            case .digits:
                if let n = number {
                    if s.polarity == .no { return nil }
                    if s.thing != .pin, s.isLeast || isLeast(at: i + m.length) || s.polarity == .yes && (s.size != nil || n <= 5) { return one("digits", m.length) }
                    return measure("digits", m.length)
                }
                sort(["digits"])
            case .lower, .upper:
                let isLower = if case .lower = m.meaning { true } else { false }
                if number != nil, s.polarity != .no { return isLower ? tooFine(i, m.length) : one("upper", m.length) }
                let plain = m.length == 1 && !sentence.typed(i).lowercased().hasSuffix("s")
                if case .id? = s.thing { guard s.polarity != .no else { return nil }; s.uppercase = !isLower; break }
                // "12 letter lowercase strings", "in uppercase": the letters it has are of that size.
                if s.polarity == .none || s.polarity == .yes && plain { if plain && s.bare.isEmpty { s.without.insert(isLower ? "upper" : "lower"); break } }
                sort([isLower ? "lower" : "upper"])
            case .symbols: if number != nil { return one("symbols", m.length) }; sort(["symbols"])
            case .ambiguous:
                if s.polarity == .no { s.leftOutSaid.append("no look-alikes"); s.keepsAmbiguous = false; s.leftOut += "0O1lI|" } else { guard s.polarity == .yes else { return nil }; s.keepsAmbiguous = true }
            case .vowels: guard s.polarity == .no else { return nil }; s.leftOut += "aeiouAEIOU"; s.leftOutSaid.append("no vowels")
            case .hyphens:
                if case .id(let k)? = s.thing, k.hasPrefix("uuid") { guard s.polarity != .only else { return nil }; s.noHyphens = s.polarity == .no; break }
                guard s.polarity == .no else { return nil }
                s.leftOut += "-"; s.leftOutSaid.append("no hyphens")
            case .braces: guard case .id? = s.thing, s.polarity == .yes || s.polarity == .none else { return nil }; s.braces = true
            case .repeats: guard s.thing == .number, s.polarity == .no || words[i].text == "different" || words[i].text == "distinct" else { return nil }; s.isUnique = true
            case .decimals, .places: guard s.thing == .number, let n = number, n <= 6 else { return nil }; s.decimals = n; s.pending = nil
            case .range, .upTo, .under: return nil
            // "3 digits minimum": the word before has seen to it.
            case .least: s.isLeast = true; if s.polarity == .no { s.polarity = .yes }
            case .kind(let k):
                guard s.thing == nil || s.thing == .number, s.only1 == nil, s.polarity != .no || k != "prime" else { return nil }
                s.only1 = s.polarity == .no ? (k == "even" ? "odd" : "even") : k
                if s.thing == nil, words[i].text == "primes" || isPlural(i, m.length) { return noun("number", at: i, m.length) }
            case .multiple:
                guard s.thing == nil || s.thing == .number, s.multipleOf == nil, s.polarity != .no, i + m.length < words.count, let n = words[i + m.length].number, n > 0 else { return nil }
                s.multipleOf = n
                if s.thing == nil { guard noun("number", at: i, m.length) != nil else { return nil }; s.isPlural = words[i].text == "multiples" }
                return m.length + 1
            case .character: guard s.polarity == .no || s.polarity == .only, i + m.length < words.count else { return nil }
            case .separated: return separated(at: i + m.length).map { $0 + m.length }
            case .field(let f):
                guard s.thing == .people || s.isFake else { return nil }
                if s.polarity == .no { s.noFields.append(f) } else { s.fields.append(f); if i + m.length < words.count, words[i + m.length].text == "only" { return m.length + 1 } }
            case .format(let f): s.format = f
            case .locale(let l): s.locale = l
            }
            return m.length
        }

        private mutating func noun(_ name: String, at i: Int, _ n: Int) -> Int? {
            // "no numbers", "letters and numbers": digits, once it is known what they are for.
            if name == "number", s.thing != nil && s.thing != .number || s.polarity != .none || !s.bare.isEmpty {
                if s.pending != nil { return s.thing == nil ? nil : one("digits", n) }
                sort(["digits"]); return n
            }
            if name == "decimal", s.thing == .number {
                if let p = s.pending, p.n <= 6 { s.decimals = p.n; s.pending = nil; return n }
                guard s.polarity == .no else { return nil }
                s.decimals = 0; return n
            }
            // "fake users without an id"
            if name == "id", s.thing == .people { if s.polarity == .no { s.noFields.append("id") } else { s.fields.append("id") }; return n }
            let thing: Thing
            switch name {
            case "password": thing = .password
            case "passphrase": thing = .passphrase
            case "pin": thing = .pin
            case "code": thing = .pin; s.isCode = true
            case "string": thing = .string
            case "alnum": thing = .string; s.only = ["lower", "upper", "digits"]
            case "hex": thing = .hex
            case "base64": thing = .base64
            case "number", "decimal": thing = .number; if name == "decimal" { s.decimals = s.decimals ?? 4 }
            case "lorem": thing = .lorem
            case "people", "data": thing = .people; if name == "data" { s.isFake = true }
            case "id": thing = .id("uuid4")
            default: thing = .id(name)
            }
            // "a string of random hex": one thing at a time, except that a string may be a hex string.
            if let known = s.thing { guard known == .string && thing == .hex || known == thing else { return nil } }
            s.thing = thing
            s.isPlural = s.isPlural || isPlural(i, n)
            if let p = s.pending { guard s.count == nil else { s.size = s.size ?? p.n; s.pending = nil; return n }; s.count = p.n; s.pending = nil }
            s.polarity = .none
            return n
        }

        private mutating func unit(_ u: String, _ n: Int) -> Int? {
            switch u {
            case "alnum": s.only.formUnion(["lower", "upper", "digits"]); return n
            case "characters": return s.pending == nil ? (s.polarity == .none ? nil : n) : measure(u, n)
            case "bytes": guard let p = s.pending else { return nil }; s.bytes = p.n; s.pending = nil; return n
            case "paragraphs", "sentences":
                guard s.unit == nil else { return nil }
                s.unit = u; s.count = s.count ?? s.pending?.n; s.pending = nil; return n
            default:
                guard let p = s.pending else { return nil }
                if s.unit != nil || s.thing == .lorem && s.count != nil { s.wordsEach = p.n } else if s.thing == .lorem { s.unit = u; s.count = p.n } else { return measure(u, n) }
                s.pending = nil; return n
            }
        }

        private mutating func measure(_ unit: String, _ n: Int) -> Int? {
            guard s.size == nil, let p = s.pending else { return nil }
            s.size = p.n; s.sizeUnit = unit; s.pending = nil; s.polarity = .none; s.isLeast = false
            return n
        }

        /// "3 and 7", "13": numbers that are not to come up.
        private mutating func exceptions(at i: Int) -> Int? {
            var k = i
            while k < words.count {
                let t = sentence.typed(k).replacingOccurrences(of: ",", with: "")
                guard t.wholeMatch(of: /-?\d+(\.\d+)?/) != nil || words[k].number != nil else { break }
                s.except.append(words[k].number.map(String.init) ?? t)
                k += 1
                if k + 1 < words.count, ["and", "or", "nor"].contains(words[k].text), words[k + 1].number != nil { k += 1 }
            }
            return k > i ? k - i : nil
        }

        private func isLeast(at i: Int) -> Bool { if i < words.count, case .least? = Self.list.match(words, at: i)?.meaning { true } else { false } }

        /// "at least 5 letters": nothing here counts those. Said, and never taken for the length.
        private mutating func tooFine(_ i: Int, _ n: Int) -> Int? {
            guard let p = s.pending else { return nil }
            unmet.append((s.isLeast ? "at least " : "") + sentence.typed(p.at..<(i + n)))
            s.pending = nil; s.isLeast = false; s.isAsked = true
            return n
        }

        /// So many of a kind. "at least one symbol" holds anyway.
        private mutating func one(_ set: String, _ n: Int) -> Int? {
            guard let p = s.pending, s.polarity != .no, p.n <= 64 else { return nil }
            s.pending = nil; s.isLeast = false; s.with.insert(set)
            if p.n > 1 { s.least[set] = p.n }
            return n
        }

        private mutating func sort(_ sets: Set<String>) {
            switch s.polarity {
            case .none: s.bare.formUnion(sets)
            case .no: s.without.formUnion(sets)
            case .yes: s.with.formUnion(sets)
            case .only: s.only.formUnion(sets)
            }
        }

        private func single(at i: Int) -> (String, String)? {
            let t = sentence.typed(i), low = t.lowercased()
            if ["zero", "zeros", "zeroes"].contains(low) { return ("0", "zeros") }
            let named = ["underscore": "_", "dot": ".", "period": ".", "comma": ",", "slash": "/", "backslash": "\\", "quote": "\"'", "ampersand": "&", "percent": "%", "bracket": "()[]{}<>", "space": " "]
            if let c = named[low] ?? named[String(low.dropLast())] ?? (low.hasSuffix("es") ? named[String(low.dropLast(2))] : nil) { return (c, low) }
            guard let first = low.first, first.isLetter || first.isNumber || first.isPunctuation || first.isSymbol, low.count == 1 || low.count == 3 && low.hasSuffix("'s") || low.count == 2 && first.isNumber && low.hasSuffix("s") else { return nil }
            // An article is only a letter when it is the last word, or stands in a list of them.
            if low == "a", i + 1 < words.count, !["and", "or"].contains(words[i + 1].text), !endsWithComma(i) { return nil }
            if i + 1 < words.count, case .unit? = Self.list.match(words, at: i + 1)?.meaning { return nil }
            return first.isLetter ? (first.lowercased() + first.uppercased(), "“\(first)”") : (String(first), "“\(first)”")
        }

        private mutating func separated(at i: Int) -> Int? {
            guard s.thing == .passphrase, i < words.count else { return nil }
            let marks = ["dash": "-", "hyphen": "-", "space": " ", "spaces": " ", "dot": ".", "dots": ".", "period": ".", "periods": ".", "underscore": "_", "underscores": "_", "comma": ",", "commas": ",", "slash": "/", "slashes": "/"]
            guard let mark = marks[words[i].text] else { return nil }
            s.separator = mark
            return 1
        }

        private mutating func range(at i: Int) -> Int? {
            func value(_ k: Int) -> Decimal? {
                guard k < words.count else { return nil }
                if let n = words[k].number { return Decimal(n) }
                let t = sentence.typed(k).replacingOccurrences(of: ",", with: "")
                return t.wholeMatch(of: /-?\d+(\.\d+)?/) == nil ? nil : Decimal(string: t)
            }
            func places(_ k: Int) -> Int { sentence.typed(k).split(separator: ".", omittingEmptySubsequences: false).dropFirst().first?.count ?? 0 }
            func set(_ a: Decimal, _ b: Decimal, _ d: Int) { s.low = min(a, b); s.high = max(a, b); if d > 0 { s.decimals = max(s.decimals ?? 0, d) }; s.polarity = .none }
            var k = i, opens = false
            if let m = Self.list.match(words, at: i) {
                switch m.meaning {
                case .range: k += m.length; opens = true
                case .upTo, .under:
                    guard s.thing == .number, let b = value(i + m.length) else { return nil }
                    let isUnder = if case .under = m.meaning { true } else { false }
                    s.low = s.low ?? 1; s.high = isUnder ? b - 1 : b
                    return m.length + 1
                default: break
                }
            }
            guard s.low == nil, k < words.count else { return nil }
            // "1-50"
            if let m = sentence.typed(k).wholeMatch(of: /(\d+)(?:-|–|\.\.)(\d+)/), let a = Decimal(string: String(m.1)), let b = Decimal(string: String(m.2)) { set(a, b, 0); return k + 1 - i }
            guard opens || s.thing == .number, let a = value(k), k + 2 < words.count, ["and", "to", "-", "–", "through"].contains(words[k + 1].text), let b = value(k + 2) else { return nil }
            set(a, b, max(places(k), places(k + 2)))
            return k + 3 - i
        }

        // MARK: Making

        private func plural(_ n: Int, _ one: String, _ many: String) -> String { n == 1 ? one : "\(n) \(many)" }

        private func made() -> Command? {
            guard let thing = s.thing else { return nil }
            // Settings that only other things have were meant for something, so they are not passed over.
            let hasSets = !s.only.isEmpty || !s.without.isEmpty || !s.with.isEmpty || !s.leftOut.isEmpty || !s.bare.isEmpty
            if s.low != nil || s.isUnique || s.decimals != nil || s.only1 != nil || s.multipleOf != nil || !s.except.isEmpty { guard thing == .number else { return nil } }
            if !s.fields.isEmpty || !s.noFields.isEmpty || s.locale != nil || s.format != nil { guard thing == .people else { return nil } }
            if s.unit != nil || s.wordsEach != nil { guard thing == .lorem else { return nil } }
            if s.uppercase != nil || s.noHyphens || s.braces { guard case .id = thing else { return nil } }
            let n = s.count ?? 1
            guard n >= 1 else { return nil }
            // "the uuid column", "an example user", "two tokens each for the arcade": named, and not asked for.
            let isSpecified = hasSets || s.size != nil || s.bytes != nil || s.low != nil || s.wordsEach != nil || s.uppercase != nil || s.noHyphens || !s.fields.isEmpty || !s.noFields.isEmpty || s.format != nil
            guard s.isAsked || s.isRandom || isSpecified || s.count != nil && !hasReason else { return nil }
            var a: Action?
            switch thing {
            case .password, .string, .pin: a = characters(thing, n)
            case .passphrase:
                guard !hasSets, s.bytes == nil, s.sizeUnit == "words" || s.size == nil || s.sizeUnit.isEmpty else { return nil }
                var o: OptionValues = ["kind": .string("passphrase"), "count": .int(n)]
                if let w = s.size { guard (2...20).contains(w) else { return nil }; o["words"] = .int(w) }
                if let j = s.separator { o["separator"] = .string(j) }
                a = make("random.string", o, plural(n, "Passphrase", "passphrases") + (s.size.map { ", \($0) words" } ?? "") + (s.separator.map { $0 == " " ? ", with spaces" : ", joined with “\($0)”" } ?? ""), "Passphrase")
            case .hex, .base64:
                // "25 and 30 in hex" is about the numbers: hex is made at random, by the byte, or as strings.
                guard s.isRandom || s.bytes != nil || !s.sizeUnit.isEmpty || s.isPlural, !hasSets else { return nil }
                let size = s.bytes ?? s.size.map { thing == .hex ? ($0 + 1) / 2 : $0 * 3 / 4 } ?? 32
                guard (1...1024).contains(size), thing != .hex || s.bytes != nil || (s.size ?? 0) % 2 == 0 else { return nil }
                let name = thing == .hex ? "Random hex" : "Random Base64"
                a = make("random.string", ["kind": .string(thing == .hex ? "hex" : "base64"), "bytes": .int(size), "count": .int(n)], (n == 1 ? name : "\(n) × \(name)") + ", \(size) bytes", name)
            case .id(let kind): a = identifier(kind, n)
            case .number:
                guard !hasSets, s.bytes == nil else { return nil }
                // "6 numbers" is said of many things.
                guard s.isRandom || (s.isEach || s.isUnique || s.isAsked) && s.low != nil else { return nil }
                var low = s.low ?? (s.decimals ?? 0 > 0 && s.high == nil ? 0 : 1), high = s.high ?? (s.decimals ?? 0 > 0 ? 1 : 100)
                // "four digit numbers"
                if let d = s.size { guard s.sizeUnit == "digits", s.low == nil, (1...15).contains(d) else { return nil }; low = d == 1 ? 0 : pow(Decimal(10), d - 1); high = pow(Decimal(10), d) - 1 }
                let k = s.count ?? (s.isPlural ? 5 : 1)
                guard low <= high else { return nil }
                var o: OptionValues = ["kind": .string("number"), "low": .string("\(low)"), "high": .string("\(high)"), "count": .int(k)]
                if let d = s.decimals, d > 0 { o["decimals"] = .int(d) }
                if s.isUnique { o["unique"] = .bool(true) }
                if let only = s.only1 { o["only"] = .string(only) }
                if let m = s.multipleOf { o["multipleOf"] = .int(m) }
                if !s.except.isEmpty { o["except"] = .string(s.except.joined(separator: ", ")) }
                let kind = s.only1.map { $0 + " " } ?? ""
                a = make("random.number", o, (k == 1 ? "Random \(kind)number" : "\(Reckoning.grouped("\(min(k, 10_000))")) random \(kind)numbers") + ", \(Reckoning.grouped("\(low)")) to \(Reckoning.grouped("\(high)"))" + (s.decimals.map { $0 > 0 ? ", \($0) decimal\($0 == 1 ? "" : "s")" : "" } ?? "") + (s.multipleOf.map { ", \(k == 1 ? "a multiple" : "multiples") of \($0)" } ?? "") + (s.isUnique ? ", no repeats" : "") + (s.except.isEmpty ? "" : ", without \(SmartBox.list(s.except))"), "Random")
            case .lorem:
                guard !hasSets, s.size == nil, s.bytes == nil, n <= 500 else { return nil }
                let u = s.unit ?? "paragraphs"
                var o: OptionValues = ["unit": .string(u), "count": .int(n)]
                if let w = s.wordsEach { guard u != "words", (1...1000).contains(w) else { return nil }; o["wordsEach"] = .int(w) }
                a = make("lorem.ipsum", o, "Placeholder text, \(n) \(n == 1 ? String(u.dropLast()) : u)" + (s.wordsEach.map { ", \($0) words\(n == 1 ? "" : " each")" } ?? ""), "Lorem ipsum")
            case .people: a = people(n)
            }
            guard var a else { return nil }
            a.isWhole = true
            if !unmet.isEmpty { a.unmet = unmet.joined(separator: ", ") }
            return Command(name: "generated", actions: [a], isExact: true)
        }

        private func make(_ id: String, _ o: OptionValues, _ headline: String, _ title: String, input: String? = nil) -> Action? {
            requested(tools[id], o, input: input, title: title, headline: headline, reason: id == "fake.data" ? "Made up on this Mac" : "Random, made on this Mac")
        }

        private static let every: Set<String> = ["lower", "upper", "digits", "symbols"]

        /// What it is made of, and how to say that.
        private func sets(_ usual: Set<String>) -> (Set<String>, [String])? {
            var only = s.only
            // "random string of letters and digits"; "letters" that no "only" followed say it as well.
            if only.isEmpty, !s.bare.isEmpty { only = s.bare } else { only.formUnion(only.isEmpty ? [] : s.bare) }
            // "20 letters" of a string are letters. Of a password they are characters: people say it of any.
            if only.isEmpty, s.thing == .string { if s.sizeUnit == "letters" { only = ["lower", "upper"] } else if s.sizeUnit == "digits" { only = ["digits"] } }
            if only.isEmpty, s.thing == .password, s.sizeUnit == "digits" { only = ["digits"] }
            let set = (only.isEmpty ? usual : only).union(s.with).subtracting(s.without)
            guard !set.isEmpty, s.with.isDisjoint(with: s.without) else { return nil }
            var said: [String] = []
            switch set {
            case usual: break
            case ["lower", "upper"]: said = ["letters only"]
            case ["lower"]: said = ["small letters only"]
            case ["upper"]: said = ["capitals only"]
            case ["digits"]: said = ["digits only"]
            case ["lower", "upper", "digits"]: said = [usual.contains("symbols") && s.only.isEmpty ? "no symbols" : "letters and digits"]
            default:
                let names = ["lower": "small letters", "upper": "capitals", "digits": "digits", "symbols": "symbols"], order = ["lower", "upper", "digits", "symbols"]
                said = order.filter { usual.contains($0) && !set.contains($0) }.compactMap { names[$0] }.map { "no \($0)" } + order.filter { !usual.contains($0) && set.contains($0) }.compactMap { names[$0] }.map { "with \($0)" }
            }
            return (set, said + s.leftOutSaid)
        }

        private func characters(_ thing: Thing, _ n: Int) -> Action? {
            guard s.bytes == nil, s.sizeUnit != "words" else { return nil }
            // "code" by itself is anything; one of six digits is a PIN.
            guard !s.isCode || s.sizeUnit == "digits" else { return nil }
            let isPIN = thing == .pin, usual: Set<String> = isPIN ? ["digits"] : thing == .string ? ["lower", "upper", "digits"] : Self.every
            guard let (set, said) = sets(usual) else { return nil }
            // Everyday words: a string has to be asked for as a random one, or with a size.
            if thing == .string { guard s.isRandom || s.size != nil else { return nil } }
            let fewest = s.least.values.reduce(0, +), size = s.size ?? max(isPIN ? 6 : 20, fewest)
            guard fewest <= size else { return nil }
            guard (1...1024).contains(size) else { return nil }
            var o: OptionValues = ["count": .int(n), "length": .int(size)]
            if isPIN { guard set == ["digits"] else { return nil }; o["kind"] = .string("pin") }
            else if thing == .string, set == usual, s.least.isEmpty { o["kind"] = .string("alnum") }
            else { o["kind"] = .string("password"); for k in Self.every where !set.contains(k) { o[k] = .bool(false) } }
            let least = [("digits", "minDigits", "digits"), ("symbols", "minSymbols", "symbols"), ("upper", "minCapitals", "capitals")].compactMap { set, key, name in s.least[set].map { (key, $0, name) } }
            for (key, n, _) in least { o[key] = .int(n) }
            if s.keepsAmbiguous { o["excludeAmbiguous"] = .bool(false) }
            if !s.leftOut.isEmpty { o["without"] = .string(s.leftOut) }
            let name = isPIN ? "PIN" : thing == .string ? "Random string" : "Password"
            let head = n == 1 ? name : "\(Reckoning.grouped("\(min(n, 1000))")) \(isPIN ? "PINs" : name.lowercased() + "s")"
            return make("random.string", o, ([head, "\(size) \(isPIN || set == ["digits"] ? "digits" : "characters")"] + said.filter { !(set == ["digits"] && $0 == "digits only") } + (least.isEmpty ? [] : ["at least " + SmartBox.list(least.map { "\($0.1) \($0.2)" })])).joined(separator: ", "), name)
        }

        private func identifier(_ kind: String, _ n: Int) -> Action? {
            guard s.bytes == nil else { return nil }
            let isUUID = kind.hasPrefix("uuid")
            var o: OptionValues = ["mode": .string("generate"), "kind": .string(kind), "count": .int(n)]
            let name = isUUID ? "UUID" : ["ulid": "ULID", "nanoid": "Nano ID"][kind] ?? "ObjectId"
            var said = [n == 1 ? name : "\(Reckoning.grouped("\(min(n, SmartBox.mostIDs))")) \(name)s"]
            if isUUID { said.append("version \(kind.dropFirst(4))") }
            // Only UUIDs have a setting for it; for the others it is a step of its own (`finished`).
            if let up = s.uppercase { guard isUUID else { return nil }; o["uppercase"] = .bool(up); said.append(up ? "in uppercase" : "in lowercase") }
            if s.noHyphens { o["hyphens"] = .bool(false); said.append("no hyphens") }
            if s.braces { guard isUUID else { return nil }; o["braces"] = .bool(true); said.append("in braces") }
            if kind == "nanoid" {
                if let size = s.size { guard (2...128).contains(size) else { return nil }; o["nanoLength"] = .int(size); said.append("\(size) characters") }
                if let (set, words) = sets(Self.every), set != Self.every || !s.leftOut.isEmpty {
                    let pools = [("lower", "abcdefghijklmnopqrstuvwxyz"), ("upper", "ABCDEFGHIJKLMNOPQRSTUVWXYZ"), ("digits", "0123456789"), ("symbols", "_-")]
                    let pool = pools.filter { set.contains($0.0) }.map(\.1).joined().filter { !s.leftOut.contains($0) }
                    guard pool.count >= 2 else { return nil }
                    o["nanoAlphabet"] = .string(pool); said += words
                }
            } else { guard s.size == nil, s.only.isEmpty, s.without.isEmpty, s.with.isEmpty, s.bare.isEmpty, s.leftOut.isEmpty else { return nil } }
            return make("id.generate", o, said.joined(separator: ", "), name, input: Kit.nothing)
        }

        private static let fieldNames = ["fullName": "name", "firstName": "first name", "lastName": "last name", "ipv4": "IP address", "iban": "IBAN", "street": "address", "jobTitle": "job title", "birthdate": "birth date", "createdAt:dateTime": "creation date", "id": "id"]

        private func people(_ n: Int) -> Action? {
            guard s.isFake || s.isRandom, s.size == nil, s.bytes == nil, s.only.isEmpty, s.bare.isEmpty, s.with.isEmpty, s.without.isEmpty, s.leftOut.isEmpty, n <= 10_000 else { return nil }
            let k = s.count ?? (s.isPlural ? 10 : 1), usual = ["id", "fullName", "email", "phone", "city", "country", "iban", "createdAt:dateTime"]
            var fields = s.fields.isEmpty ? usual : s.fields
            func isOut(_ f: String) -> Bool { s.noFields.contains(f) || f == "fullName" && s.noFields.contains("fullName") }
            fields.removeAll(where: isOut)
            guard !fields.isEmpty else { return nil }
            var o: OptionValues = ["count": .int(k), "format": .string(s.format ?? (fields.count == 1 ? "list" : "json")), "seed": .int(0)]
            if fields != usual { o["fields"] = .string(fields.joined(separator: ", ")) }
            if let l = s.locale { o["locale"] = .string(l) }
            func name(_ f: String) -> String { Self.fieldNames[f] ?? f }
            var head = k == 1 ? "Fake record" : "\(k) fake records"
            if !s.fields.isEmpty { head += ", " + SmartBox.list(fields.map(name)) + (fields.count > 2 ? "" : " only") }
            head += s.noFields.map { ", no \(name($0))" }.joined()
            return make("fake.data", o, head + (s.format.map { ", as \($0.uppercased())" } ?? ""), "Fake data")
        }
    }
}
