import Foundation

/// Requests in words of someone's own: a story in front, a reason behind, the parts in any order. Tried only when the
/// rules made nothing of the sentence as it stands.
///
/// Nothing here answers. It finds what is asked for and says it again in words the rules know ("i have some csv here and
/// want json" → "convert this to json"), and then the rules, with all their checks of the data, decide. Every word still
/// has to be accounted for: as a part of the request, as filler, or as the purpose behind it, and a purpose has a shape
/// too ("for my seed file", "so i can test the login") that a sentence telling something breaks.
extension SmartBox {

    static func loosely(_ text: String, tools: [String: AnyTool]) -> Reading? {
        guard text.utf8.count <= 500_000 else { return nil }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let sentence = Sentence(t), !sentence.truncated || sentence.words.last?.isData == true {
            if sentence.body == nil, let c = making(sentence, tools: tools) { return (c, nil) }
            for cut in Cut.all(sentence) where cut.marked || cut.isOneWord && isPiece(cut.data) {
                if let r = job(cut.words, on: cut.data, apart: sentence.bodyIsApart, tools: tools) { return r }
            }
        }
        guard let (line, above) = lastLine(of: t), let said = Sentence(line), said.body == nil, !said.words.contains(where: { $0.colon || $0.isData }), !endsWithInstruction(above) else { return nil }
        return job(said.words, on: above, apart: t.dropLast(line.count).hasSuffix("\n\n"), tools: tools)
    }

    /// One word that is data beyond doubt, and not a word of the sentence.
    private static func isPiece(_ s: String) -> Bool {
        let bare = s.trimmingCharacters(in: .punctuationCharacters)
        return bare.count >= 3 && !bare.allSatisfy { $0.isLetter || $0 == "-" || $0 == "'" || $0 == "’" } && Int(bare) == nil
    }

    // MARK: Purposes

    private static let purposes = Lexicon<Bool>([
        ("for my|our|the|a|an|this|that|some|testing|new|work|use", true), ("so that? i|we|it|my|our|the|they|people", true), ("because|since|cos|cause", true), ("as a|an|my|our|the", true), ("in|on|into|at my|our|the|a|an", true),
        ("to use|test|try|put|send|paste|store|share|show|compare|add|give|play|import|upload|commit|feed|drop|fill|seed|check|encrypt|sign|protect|secure|identify|name|go|sit|stick|keep|set", true), ("that|which i|we can|could|will|need|want", true),
        ("i|we can|could|will|need|want|am|have", true), ("before i|we", true), ("when i|we", true),
    ])
    /// Words of a sentence that tells something, or that would change what is asked for.
    private static let tells: Set<String> = Set("""
        is was were are isn't aren't wasn't weren't has had hasn't did didn't does doesn't don't never failed fails stopped broke broken wrong missing expired arrived lost keeps kept each every after until unless except but not \
        without why ago yesterday tomorrow today far instead policy who ask asked says said went got character characters char chars digit digits symbol symbols letter letters hyphen dash word words long length uppercase lowercase \
        version byte bytes bit bits hex
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// Whether the words from `i` on only say what it is all for.
    private static func isPurpose(_ w: [Word], from i: Int) -> Bool {
        guard i < w.count, w.count - i <= 16, !w[i].isData else { return false }
        let gerund = w[i].text == "for" && i + 1 < w.count && w[i + 1].text.hasSuffix("ing") && w[i + 1].text.count > 5
        guard gerund || purposes.match(w, at: i).map({ i + $0.length < w.count || w[i].text == "for" }) == true else { return false }
        return !w[i...].contains { $0.isData || $0.colon || $0.number != nil || tells.contains($0.text) }
    }

    // MARK: Something to make

    /// Names of things to make that mean nothing else. A key, a pin, a code and a token have to be asked for more fully.
    private static let things: Set<String> = ["uuid", "uuid1", "uuid4", "uuid7", "ulid", "nanoid", "objectid", "password", "passphrase", "lorem", "placeholder", "filler", "dummy", "fake", "test", "sample", "mock", "sha256", "hex", "random", "ed25519", "rsa", "ssh", "pkce", "gitignore", "image"]
    private static let surely: Set<String> = ["a", "an", "some", "new", "random", "secure", "strong", "generate", "make", "create", "give", "fake", "dummy", "lorem", "filler"]

    private static let fluff: Set<String> = ["throwaway", "disposable", "nice", "quick", "simple", "decent", "proper", "fresh"]
    private static let whose: Set<String> = ["wifi", "wi-fi", "router", "login", "account", "admin", "root", "database", "db", "temporary", "temp", "server"]

    /// "8 uuids for my seed file", "uuids, ten of them", "two passphrases, six words each".
    private static func making(_ s: Sentence, tools: [String: AnyTool]) -> Command? {
        var words = s.words, polite = s.isPolite
        // "i'm setting up a server and need …": from there on.
        if let first = words.first?.text, ["i", "we", "working", "setting", "building", "writing", "doing", "making"].contains(first), let need = words.prefix(16).lastIndex(where: { ["need", "want"].contains($0.text) }), need > 2, need + 1 < words.count, !words[..<need].contains(where: { $0.isData || $0.colon }) {
            words.removeFirst(need + 1); polite = true
        }
        let asked = polite || words.contains { $0.number != nil } || words.contains { surely.contains($0.text) }
        words = words.filter { !fluff.contains($0.text) && !(asked && whose.contains($0.text)) }
        guard !words.isEmpty, words.count <= 32, !words.contains(where: \.isData), let first = words.first?.text, !["the", "my", "our", "your", "this", "that", "his", "her", "their"].contains(first) else { return nil }
        var changed = words.count < s.words.count
        // "uuids, ten of them"
        if words.count >= 4, words[words.count - 1].text == "them", words[words.count - 2].text == "of", words[words.count - 3].number != nil {
            words = [words[words.count - 3]] + words.dropLast(3); changed = true
        }
        if ["each", "apiece"].contains(words.last?.text) { words.removeLast(); changed = true }
        func read(_ w: [Word]) -> Command? { Sentence(w.map { s.source[$0.core] + ($0.colon ? ":" : "") }.joined(separator: " ")).flatMap { Command.parse($0, tools: tools) }.flatMap { made.contains($0.name) ? $0 : nil } }
        if changed, let c = read(words) { return c }
        for i in (1..<max(1, words.count)).reversed() {
            // The purpose may stand in the middle: "a password for the wifi with 16 characters".
            let ends = [words.count] + words.indices.filter { $0 > i + 1 && ["with", "without", "no", "using"].contains(words[$0].text) }
            for end in ends where isPurpose(Array(words[..<end]), from: i) {
                let left = Array(words[..<i] + words[end...]), said = Set(left.map(\.text))
                guard !said.isDisjoint(with: things) || left.contains(where: { $0.number != nil }) && !said.isDisjoint(with: ["pin", "token", "secret", "code"]),
                      polite || left.contains(where: { $0.number != nil }) || !said.isDisjoint(with: surely), let c = read(left) else { continue }
                return c
            }
        }
        return nil
    }
    private static let made: Set<String> = ["id", "random", "fake", "lorem", "image", "key", "pkce", "gitignore"]

    // MARK: Something to do to a text

    private static let jobs = Lexicon<String>({
        var rows: [(String, String)] = [
            // Filler: who has it, what it is, how it is asked for.
            ("the|a|an|this|that|these|those|it|its|them|here|there|my|our|some|all|every|everything|of|on|is|are|be|and|so|but|just|please|now|then|only|also|really|actually|basically|i|we|you|me|us|he|she|they|someone|somebody|with|from|below|above|following|out|up|down|by|for|been|at|if|in|into|to|as|about|off|1|still", ""),
            ("have|has|got|had|get|getting|give|gives|gave|sent|show|write|written|see|do|does|did|can|could|would|will|should|might|must|like|love|make|makes|made|turn|put|change|take|help|let|using|use|tell|say|kindly", ""), ("sort|kind of", ""),
            ("config|configuration|file|response|payload|export|output|input|api|data|document|doc|query|snippet|blob|thing|things|stuff|text|string|list|lines|items|item|entries|values|value|rows|ones|content|contents|bit|piece|colleague|server|client|app|parser|result|message|body|code|block|one", ""),
            ("instead|rather|version|format|form|way|please|thanks|today|possible|somehow|horrible|ugly|awful|big|long|whole|same", ""), ("look|looks like", ""), ("how|what|which", "asks"),
            ("need|needs|want|wants|wanted|after|prefer|require|required|expects|expect", "wants"), ("need|needs to be", "wants"), ("supposed to be", "wants"),
            // Something wrong with it.
            ("choke|chokes|choked|choking on?", "repair"), ("won't|doesn't|can't|cannot|not|isn't|refuses|don't", "fails"), ("parse|parses|parsing|load|loads|validate|validates|valid|import|parsed|open|work|works", "parses"), ("spot|see|find|tell why|what's|what", "repair?"), ("spot|see|find the|my|a? problem|mistake|error|typo|issue", "repair"),
            ("why", "repair?"), ("what is|might|could wrong|off|broken|amiss|up with?", "repair"), ("broken|malformed|busted|borked|invalid|corrupt|corrupted", "repair"), ("complains|complaining|complain|moans|unhappy|barfs|dies|errors|fails|falls about|on|with|over?", "repair"), ("something|anything is? wrong|off|broken|amiss with|in?", "repair"),
            ("wrong", "repair"), ("parse|parsing error|errors", "repair"), ("syntax error|errors", "repair"), ("missing a? comma|bracket|quote|brace", "repair"),
            // Layout.
            ("easier|easy|nicer|possible|nice to read", "format"), ("readable|legible|human readable?", "format"), ("unreadable|messy", "format"), ("a? mess", "format"), ("neaten|tidy|neat|clean|pretty|prettier|spruce|beautiful|nicely|properly|nice up?", "format"), ("lay|laid|spread out?", "format"), ("indented|indent|indentation", "format"),
            ("squash|squish|squeeze|shrink|crunch|compact|collapse|flatten|small|smaller|tiny down?", "minify"), ("no|without whitespace|spaces|white", "minify"), ("strip|remove the? whitespace", "minify"), ("one|1|a? single line", "one line"), ("one|1|a|single|same line", "one line"),
            // Safe for somewhere.
            ("safe", "safe"), ("escaped|escape|encoded|encode", "safe"), ("put|go|goes|paste|pass|in|inside|into|for|as|to|part of? a|an|the|my? url|link|querystring|uri", "url"), ("url|link|querystring|uri", "url"), ("web address", "url"),
            ("show|display|render|put|print|appear|in|on|inside|for a|an|the|my? page|html|website|browser", "html"), ("web page|site", "html"), ("webpage|website|html|page", "html"), ("shell|terminal|bash|command line", "shell"),
            // Back to text.
            ("back to|into normal|plain|readable|real|regular|ordinary|original|english|proper text|english|words|form", "decode"), ("back to|into text|english|words|normal", "decode"), ("normal|plain|readable|actual text|english|words", "decode"), ("does|do this|that|it|these really|actually? base64|hex|binary? string|text? say|mean", "decode?"), ("base64|hex|binary|encoded|scrambled|gibberish", "coded"), ("decoded|decode|undo|unscramble|decipher", "decode"),
            // Lists.
            ("unique|uniques|distinct", "dedupe"), ("each|everything|every of? these|them|those|1|line|item? only? once", "dedupe"), ("once", "dedupe"), ("repeats|repeated|repeat|duplicate|doubles|copies|repetitions|twice", "dedupe"), ("kill|drop|remove|bin|ditch|lose|zap|delete|skip|filter|without|no|keep|leave", "drop"), ("get rid of", "drop"), ("more|appear|appears|appearing than once", "dedupe"),
            ("abc|alphabetical|alphabetic|alphabet order?", "sort"), ("alphabetically", "sort"), ("a to|through|- z", "sort"), ("a-z", "sort"), ("arrange|arranged|order|ordered|organise|organize|rank", "order"), ("sorted|sort", "sort"), ("z to a", "sort desc"), ("z-a", "sort desc"),
            ("shortest|short to|- long|longest?", "sort length"), ("shortest first?", "sort length"), ("by length", "sort length"), ("upside down", "flip"), ("bottom to|first top?", "flip"), ("last|bottom line|1|item? first", "flip"), ("opposite|reverse|other order|direction|way round|around?", "flip"), ("backwards", "flip"),
            ("comma|commas separated|delimited|between|in", "commas"), ("commas|comma", "commas"), ("each|every|1 of? these|them|those? on|per|to|a its|their|a|1? own? line", "split"), ("1|one|item each|per|a line", "split"), ("own|separate|new|different|individual line|lines", "split"),
            // Letters.
            ("shouty|shout|shouting|capitals|caps", "upper"), ("capital|big|block letters", "upper"), ("no|without|lose|drop|remove any|the? capitals|caps", "lower"), ("no|without any? capital letters", "lower"), ("small letters", "lower"), ("lowercase", "lower"), ("uppercase", "upper"),
            ("underscores|underscore", "snake"), ("underscores|underscore instead of|for spaces", "snake"), ("underscores|underscore between the? words", "snake"), ("hyphen|dash instead of|for spaces", "kebab"), ("hyphen|dash between the? words", "kebab"),
            // Numbers about it, and the rest.
            ("how many words", "words"), ("word count|total|tally|number", "words"), ("number of words", "words"), ("how many characters|character|letters", "chars"), ("character|letter count", "chars"), ("how many lines|line", "count lines"),
            ("different|difference|differences|differ|changed|changes", "diff"), ("typescript|ts type|types|interface|interfaces", "to typescript"), ("checksum|digest|fingerprint|hash", "hash"), ("compare", ""), ("sha256|sha1|sha512|md5|sha384", "algorithm"),
        ]
        for f in formats { rows += [("to|into|as|in \(f)", "to \(f)"), ("\(f) version|form|equivalent|array|document|file|format|table|request|script of?", "to \(f)"), ("not \(f)", "from \(f)"), ("from \(f)", "from \(f)"), ("\(f)", "bare \(f)")] }
        return rows
    }())
    private static let formats = ["json", "yaml", "csv", "toml", "xml", "typescript", "python", "javascript", "swift", "go", "rust", "kotlin", "java", "php", "ruby", "markdown", "html", "sql"]

    private static func job(_ words: [Word], on data: String, apart: Bool, tools: [String: AnyTool]) -> Reading? {
        guard (2...32).contains(words.count), !data.isEmpty else { return nil }
        var tags: Set<String> = [], i = 0, algorithm: String?
        while i < words.count {
            guard let m = jobs.match(words, at: i) else { if i > 0, isPurpose(words, from: i) { break }; return nil }
            if m.meaning == "algorithm" { algorithm = words[i].text }
            tags.insert(m.meaning); i += m.length
        }
        guard let (order, sure) = instruction(tags, algorithm: algorithm, data: data) else { return nil }
        // Under a blank line, or with little said, the data has to be of a kind that shows what was meant.
        if apart, !sure { return nil }
        // Some rules read what is below the request, others what follows its colon.
        for join in ["\n", ":\n"] {
            guard let sentence = Sentence(order + join + data) else { return nil }
            if let i = Intent.parse(sentence, tools: tools) { return (nil, i) }
            if let r = Asked(sentence: sentence, tools: tools).parse() { return r }
        }
        return nil
    }

    /// What the words come to, in words the rules know, and whether the data itself bears it out.
    private static func instruction(_ tags: Set<String>, algorithm: String?, data: String) -> (String, Bool)? {
        let t = data.trimmingCharacters(in: .whitespacesAndNewlines)
        let isBlock = t.first.map { "{[<".contains($0) } ?? false, hasLines = t.contains(where: \.isNewline), isJSON = t.first.map { "{[".contains($0) } ?? false
        let said = tags.subtracting(["", "asks", "wants"])
        let targets = said.filter { $0.hasPrefix("to ") }.map { String($0.dropFirst(3)) }, bare = said.filter { $0.hasPrefix("bare ") }.map { String($0.dropFirst(5)) }, sources = said.filter { $0.hasPrefix("from ") }.map { String($0.dropFirst(5)) }
        var goals = said.filter { !$0.hasPrefix("to ") && !$0.hasPrefix("bare ") && !$0.hasPrefix("from ") }
        func only(_ s: String...) -> Bool { !goals.isEmpty && goals.isSubset(of: s) }

        // A form to turn it into. "json" by itself is what the data is, or what it should be; the data tells which.
        var target = targets.count == 1 ? targets[0] : nil
        if targets.isEmpty, tags.contains("wants") || !sources.isEmpty {
            let open = bare.filter { f in f == "json" ? !isJSON : !(f == "csv" && t.prefix(200).contains(",") && !isBlock) }
            if open.count == 1 { target = open[0] }
        }
        if let target, targets.count <= 1, !(target == "json" && isJSON) {
            if only("html"), target == "html" { goals = [] }
            guard goals.isEmpty || only("format") else { return nil }
            return (target == "typescript" ? "convert this to typescript" : "convert this to \(target)", true)
        }
        guard targets.isEmpty || target == "json" else { return nil }

        // "why won't this parse", but not "why" alone.
        if goals.isSuperset(of: ["fails", "parses"]) { goals.subtract(["fails", "parses"]); goals.insert("repair") }
        if goals.contains("repair"), only("repair", "repair?", "format", "one line"), isJSON {
            return (JSONRepair.repair(t).map { $0.fixes.isEmpty } == true ? "format this" : "fix this json", true)
        }
        if only("format") { return isBlock || !bare.isEmpty || t.lowercased().hasPrefix("select ") || t.contains(";") ? ("format this", true) : nil }
        if only("minify", "one line") {
            if isBlock || !bare.isEmpty { return ("minify this", true) }
            return only("one line") && hasLines ? ("join these lines", false) : nil
        }
        if goals.contains("safe") {
            if only("safe", "url") { return ("url encode this", true) }
            if only("safe", "html") { return ("html escape this", true) }
            return nil
        }
        if goals.contains("decode") || goals.contains("decode?"), only("decode", "decode?", "coded") { return hasLines && !isPiece(String(t.prefix(40).split(whereSeparator: \.isWhitespace).first ?? "")) ? nil : ("decode this", true) }
        if goals.contains("dedupe"), only("dedupe", "drop"), hasLines { return ("remove duplicates from these lines", false) }
        if goals.contains("sort"), only("sort", "order"), hasLines { return ("sort these lines", false) }
        if only("sort desc", "order"), goals.contains("sort desc"), hasLines { return ("sort these lines descending", false) }
        if goals.contains("sort length"), only("sort length", "order", "sort"), hasLines { return ("sort these lines by length", false) }
        if goals.contains("flip"), only("flip", "order"), hasLines { return ("reverse the order of these lines", false) }
        if goals.contains("commas"), only("commas", "one line"), hasLines { return ("join these lines with a comma", false) }
        if only("split"), !hasLines { return ("split this by \(t.contains(",") ? "commas" : t.contains(";") ? "semicolons" : t.contains("|") ? "pipes" : t.contains("\t") ? "tabs" : "spaces")", false) }
        for (goal, style) in ["upper": "uppercase", "lower": "lowercase", "snake": "snake case", "kebab": "kebab case"] where only(goal) { return ("convert this to \(style)", false) }
        if only("words") || only("chars") || only("count lines") { return ("count the \(goals.first == "words" ? "words" : goals.first == "chars" ? "characters" : "lines") in this", false) }
        if only("diff"), hasLines { return ("compare these", false) }
        if only("hash", "algorithm"), let algorithm { return ("\(algorithm) this", false) }
        return nil
    }
}
