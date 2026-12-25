import Foundation

/// "only rows where age > 30 as json", "lines containing error", "just the keys", "replace foo with bar": a part of the
/// data is wanted, or the data with something changed in it.
///
/// The words are read against the data itself: a column is one that is there, and "from Leeds" means the only column
/// that has a Leeds in it. Nothing is guessed, and as everywhere no word may be left over. What is picked can be
/// sorted, counted, joined or converted in the same breath, and the title says what was done.
extension SmartBox {

    static func picked(_ text: String, tools: [String: AnyTool]) -> Reading? {
        guard text.utf8.count <= 1_000_000 else { return nil }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = listBefore(t, tools: tools) { return r }
        for (request, data) in splits(t) {
            let tokens = Token.all(in: request)
            guard (1...30).contains(tokens.count) else { continue }
            if let i = replacement(tokens, data: data, tools: tools) { return (nil, i) }
            let isAboutLines = tokens.contains { ["line", "lines"].contains($0.text) }
            if !isAboutLines, let source = DataPick.Source.read(data) {
                var reader = TableReader(tokens: tokens, source: source)
                if let found = reader.read() { return action(found, source: source, data: data, tools: tools).map { (nil, Intent(name: "pick", data: data, actions: [$0])) } }
                reader.invents = true
                if let found = reader.read(), let ghost = found.ghost { return missing(ghost, found, data: data, tools: tools).map { (nil, Intent(name: "pick", data: data, actions: [$0])) } }
                continue
            }
            guard tokens.count > 1 || !data.contains(where: \.isNewline) else { continue }
            let list = data.contains(where: \.isNewline) ? nil : InlineList.read(data)
            guard list != nil || data.contains(where: \.isNewline) else { continue }
            let lines = list?.items ?? data.components(separatedBy: .newlines)
            if let found = LineReader(tokens: tokens, lines: lines, isList: list != nil).read(), let a = action(found, lines: lines, isList: list != nil, data: data, tools: tools) { return (nil, Intent(name: "pick", data: data, actions: [a])) }
        }
        return nil
    }

    /// Where the request could end and the data begin: a line of its own above or below, before or after the brackets, a colon.
    private static func splits(_ t: String) -> [(String, String)] {
        if let end = t.firstIndex(where: \.isNewline), let last = t.lastIndex(where: \.isNewline) {
            let first = t[..<end], rest = t[end...].trimmingCharacters(in: .newlines), line = t[last...].trimmingCharacters(in: .whitespacesAndNewlines), above = t[..<last].trimmingCharacters(in: .whitespacesAndNewlines)
            var out: [(String, String)] = []
            if first.count <= 240 { out.append((String(first), rest)) }
            if line.count <= 240 { out.append((line, above)) }
            // "only the active ones: [", with the array on the lines below.
            if let b = first.firstIndex(where: { "[{".contains($0) }), b > t.startIndex, first[..<b].count <= 240 { out.append((String(first[..<b]), String(t[b...]))) }
            return out
        }
        var out: [(String, String)] = []
        if let b = t.firstIndex(where: { "[{".contains($0) }) {
            if b > t.startIndex { out.append((String(t[..<b]), String(t[b...]))) }
            else if let e = t.lastIndex(where: { "]}".contains($0) }) { out.append((String(t[t.index(after: e)...]), String(t[...e]))) }
            return out
        }
        if t.count <= 2000, t.range(of: "^(can you |could you |please )?(find and )?(replace|swap|change|substitute|switch) ", options: [.regularExpression, .caseInsensitive]) != nil {
            for m in t.matches(of: #/\s(?:in|on)\s/#).prefix(6) { out.append((String(t[..<m.range.lowerBound]), String(t[m.range.upperBound...]))) }
        }
        // "red, green, blue as a json array"
        if t.count <= 4000, let m = t.matches(of: #/\s(?:as|to|into|in)\s/#).last, InlineList.read(String(t[..<m.range.lowerBound]))?.isOfNames == true { out.append((String(t[m.range.lowerBound...]), String(t[..<m.range.lowerBound]))) }
        if let colon = t.range(of: ": ") { out.append((String(t[..<colon.lowerBound]), String(t[colon.upperBound...]))) }
        return out
    }

    /// "first name, last name to camel case": the list stands before what to do with it.
    private static func listBefore(_ t: String, tools: [String: AnyTool]) -> Reading? {
        guard t.utf8.count <= 4000, !t.contains(where: \.isNewline), let m = t.wholeMatch(of: /(?i)(.+?)\s+(?:to|in|as|into)\s+((?:lower |upper )?[a-z_-]+)[ -]?case\s*(?:please|pls)?/), let list = InlineList.read(String(m.1)), list.isOfNames,
              let r = forward("convert to \(m.2) case:\n" + m.1, tools: tools), r.intent?.data == String(m.1) else { return nil }
        return r
    }

    // MARK: Words

    struct Token {
        /// Small letters, without the punctuation around it.
        let text: String
        let raw: String
        var isQuoted = false
        var comma = false

        static func all(in s: String) -> [Token] {
            var out: [Token] = []
            let plain = s.replacingOccurrences(of: "’", with: "'")
            for m in plain.prefix(300).matches(of: /"([^"]*)"|“([^”]*)”|`([^`]*)`|'([^' ][^']*)'(?=[\s,.:?!]|$)|(>=|<=|!=|<>|==|=|>|<)|([^\s<>=!"“`]+)|(!)/) {
                let quoted = m.1 ?? m.2 ?? m.3 ?? m.4
                if let quoted { out.append(Token(text: quoted.lowercased(), raw: String(quoted), isQuoted: true)); continue }
                if let sign = m.5 { out.append(Token(text: String(sign), raw: String(sign))); continue }
                guard let word = m.6 else { continue }
                if word.allSatisfy({ ",;:.?".contains($0) }) { if word.contains(","), !out.isEmpty { out[out.count - 1].comma = true }; continue }
                // "name,email" is two; "1,250" is one.
                let pieces = word.contains(",") && word.wholeMatch(of: /[$£€]?\d{1,3}(,\d{3})+[.,]?/) == nil ? word.split(separator: ",").map(String.init) : [String(word)]
                for (n, p) in pieces.enumerated() {
                    let bare = p.trimmingCharacters(in: CharacterSet(charactersIn: ",.;:?()"))
                    guard !bare.isEmpty else { continue }
                    out.append(Token(text: bare.lowercased(), raw: bare, comma: n < pieces.count - 1 || word.hasSuffix(",")))
                }
            }
            return out
        }

        static let small = ["a": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "twenty": 20]
        /// A whole number, in digits or as a word.
        var count: Int? { isQuoted ? nil : Int(text) ?? (text == "a" ? nil : Self.small[text]) }
    }

    /// The words of a request, and phrases found in them. In a phrase `a|b` is a choice and a trailing `?` leaves it out.
    struct Phrases {
        let tokens: [Token]
        private static let cache = Cache()
        private final class Cache: @unchecked Sendable {
            private var known: [String: [([Set<String>], [Bool])]] = [:]; private let lock = NSLock()
            func parts(_ p: String) -> [([Set<String>], [Bool])] {
                lock.lock(); defer { lock.unlock() }
                if let k = known[p] { return k }
                let made = p.components(separatedBy: " / ").map { row in
                    let parts = row.split(separator: " ")
                    return (parts.map { Set(($0.hasSuffix("?") ? $0.dropLast() : $0).split(separator: "|").map(String.init)) }, parts.map { $0.hasSuffix("?") })
                }
                known[p] = made
                return made
            }
        }
        /// How many words from `i` on the longest of the phrases takes; rows are separated by " / ".
        func match(_ phrases: String, at i: Int) -> Int? {
            var best: Int?
            for (sets, optional) in Self.cache.parts(phrases) {
                func go(_ p: Int, _ at: Int) -> Int? {
                    if p == sets.count { return at }
                    var found: Int?
                    if at < tokens.count, !tokens[at].isQuoted, sets[p].contains(tokens[at].text) { found = go(p + 1, at + 1) }
                    return found ?? (optional[p] ? go(p + 1, at) : nil)
                }
                if let end = go(0, i), end > i { best = max(best ?? 0, end - i) }
            }
            return best
        }
    }

    // MARK: Rows and columns

    struct TablePick {
        var pick = DataPick()
        var format: String?
        var counts = false
        /// Reads as "without …" for the next condition.
        var negates = false
        var expects = false
        /// Names or values, which are lines, sorted or put on one line.
        var listSorted = false, listBack = false, listJoin: String?
        /// A column that was named and is not there.
        var ghost: String?
        var isPicking: Bool { !pick.conditions.isEmpty || !pick.columns.isEmpty || !pick.leftOut.isEmpty || pick.take != nil || pick.show != .data || !pick.header }
    }

    struct TableReader {
        let tokens: [Token]
        let source: DataPick.Source
        let words: Phrases
        let columns: [String]
        /// Lets a word stand for a column that is not there, to be able to say so.
        var invents = false
        private var budget = Budget()
        private final class Budget { var left = 20_000 }

        init(tokens: [Token], source: DataPick.Source) {
            self.tokens = tokens; self.source = source; words = Phrases(tokens: tokens); columns = source.columns
        }

        func read() -> TablePick? { budget.left = 20_000; return go(0, TablePick()) }

        private static func plain(_ s: some StringProtocol) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }
        private static func singular(_ s: String) -> String { s.hasSuffix("ies") ? s.dropLast(3) + "y" : s.hasSuffix("s") && !s.hasSuffix("ss") ? String(s.dropLast()) : s }

        /// The column named at `i`, in however many words it takes.
        private func column(at i: Int, invent: Bool = false) -> (name: String, length: Int)? {
            for n in (1...4).reversed() where i + n <= tokens.count {
                // A comma ends a name.
                if tokens[i..<(i + n - 1)].contains(where: \.comma) { continue }
                let said = Self.plain(tokens[i..<(i + n)].map(\.text).joined())
                guard !said.isEmpty, tokens[i..<(i + n)].allSatisfy({ !Self.plain($0.text).isEmpty }) else { continue }
                if let c = columns.first(where: { Self.plain($0) == said }) ?? (said.count >= 4 ? columns.first(where: { Self.singular(Self.plain($0)) == Self.singular(said) }) : nil) ?? columns.first(where: { $0.count >= 3 && Self.singular(Self.plain($0)) == said }) { return (c, n) }
            }
            if invent, invents, i < tokens.count, tokens[i].text.wholeMatch(of: /[a-z][a-z_]{2,}/) != nil, !Self.common.contains(tokens[i].text) { return (tokens[i].raw, 1) }
            return nil
        }
        private static let common: Set<String> = Set("the that this with where which whose rows row ones one items records entries only just and not are has have contains containing any all value values column columns field fields name number first last date data".split(separator: " ").map(String.init))

        private func columnList(at i: Int) -> (names: [String], length: Int)? {
            guard let first = column(at: i) else { return nil }
            var names = [first.name], at = i + first.length
            while true {
                let glue = words.match("and|& the? / the", at: at) ?? 0
                guard glue > 0 || at < tokens.count && tokens[at - 1].comma, let next = column(at: at + glue), !names.contains(next.name) else { return (names, at - i) }
                // "name and age over 30" is a column and a condition.
                if test(at: at + glue + next.length) != nil { return (names, at - i) }
                names.append(next.name); at += glue + next.length
            }
        }

        private static let tests: [(String, DataPick.Test)] = [
            (">= / is|are|was? at least / is|are? no less than / since", .atLeast), ("<= / is|are|was? at most / is|are? no more than / is|are? up to / until", .atMost),
            ("> / is|are|was? over|above|past / is|are|was? more|greater|bigger|higher|larger|older|longer|later|newer than / exceeds|exceeding / is|are|was? after", .over),
            ("< / is|are|was? under|below / is|are|was? less|fewer|lower|smaller|younger|cheaper|shorter|earlier than / is|are|was? before", .under),
            ("!= / <> / is|are|was|does|do not equal? to? / isn't|aren't|wasn't / doesn't|don't equal / not|isn't equal to / is|are? other than / not", .not),
            ("does|do not contain|include|mention|have / doesn't|don't contain|include|mention|have / not containing|including|mentioning / without", .lacks),
            ("contains|containing|contain|includes|including|include|mentions|mentioning|mention|has|have|like / that contain|contains", .contains),
            ("starts|starting|start|begins|beginning|begin with", .starts), ("ends|ending|end with|in", .ends),
            ("is|are? not empty|blank|missing|null / isn't|aren't empty|blank|missing|null / is|are? filled|set|present", .isFilled), ("is|are? empty|blank|missing|null / is|are not set|filled / isn't|aren't set", .isEmpty),
            ("= / == / is|are|was|equals|equal equal? to? / set to / of|being", .equals),
        ]
        private func test(at i: Int) -> (test: DataPick.Test, length: Int)? {
            var best: (DataPick.Test, Int)?
            for (phrases, t) in Self.tests { if let n = words.match(phrases, at: i), n > (best?.1 ?? 0) { best = (t, n) } }
            return best.map { (test: $0.0, length: $0.1) }
        }

        /// The value at `i`, best guess first: one that is in the column, then a single word.
        private func values(at i: Int, of column: String?, _ test: DataPick.Test) -> [(value: String, length: Int)] {
            guard i < tokens.count else { return [] }
            // "starts with a": at the end it is the letter, not an article.
            let isLetter = i == tokens.count - 1 && tokens[i].text == "a" && [.starts, .ends, .contains].contains(test)
            if isLetter { return [("a", 1)] }
            let skip = words.match("the? word|text|value|string / a|an|the", at: i) ?? 0, at = i + skip
            guard at < tokens.count else { return [] }
            let t = tokens[at]
            if !t.isQuoted, ["a", "an", "the", "any"].contains(t.text) { return [] }
            if t.isQuoted { return [(t.raw, skip + 1)] }
            switch test {
            case .over, .under, .atLeast, .atMost:
                guard DataPick.number(t.raw) != nil || t.raw.wholeMatch(of: /\d{4}-\d{2}(-\d{2}\S*)?/) != nil || t.count != nil else { return [] }
                let unit = words.match("years|year|pounds|dollars|euros|percent|points|days old?", at: at + 1) ?? 0
                return [(DataPick.number(t.raw) == nil && t.count != nil ? String(t.count!) : t.raw, skip + 1 + unit)]
            case .contains, .lacks, .starts, .ends:
                return (1...min(6, tokens.count - at)).map { n in (tokens[at..<(at + n)].map(\.raw).joined(separator: " "), skip + n) }
            default:
                let cells = Set((column.map { source.values(of: $0) } ?? []).map { $0.lowercased() })
                var out: [(String, Int)] = []
                for n in (1...min(6, tokens.count - at)).reversed() where cells.contains(tokens[at..<(at + n)].map(\.text).joined(separator: " ")) { out.append((tokens[at..<(at + n)].map(\.raw).joined(separator: " "), skip + n)) }
                // Not in the data is an answer too ("0 of 3 rows"), but only for a word that says nothing else here.
                if out.isEmpty, !Self.glue.contains(t.text), !Self.common.contains(t.text), self.column(at: at) == nil { out.append((t.raw, skip + 1)) }
                return out
            }
        }

        private static let truths: Set<String> = ["true", "yes", "y", "1"], lies: Set<String> = ["false", "no", "n", "0", ""]
        /// The value that means yes, in a column of yes and no.
        private func yes(_ column: String) -> String? {
            let cells = Set(source.values(of: column).map { $0.lowercased() })
            guard cells.isSubset(of: Self.truths.union(Self.lies)), let yes = cells.first(where: Self.truths.contains) ?? (cells.contains("false") ? "true" : cells.contains("no") ? "yes" : nil) else { return nil }
            return yes
        }

        /// The one column that has this cell. Nil when none has, or several.
        private func place(at i: Int) -> (column: String, value: String, length: Int)? {
            for n in (1...min(5, max(tokens.count - i, 1))).reversed() where i + n <= tokens.count {
                let said = tokens[i..<(i + n)].map(\.text).joined(separator: " ")
                guard said.count >= 2, DataPick.number(said) == nil, n > 1 || tokens[i].isQuoted || !Self.glue.contains(said) else { continue }
                let homes = columns.filter { c in source.values(of: c).contains { $0.lowercased() == said } }
                if homes.count == 1 { return (homes[0], tokens[i..<(i + n)].map(\.raw).joined(separator: " "), n) }
                if homes.count > 1 { return nil }
            }
            return nil
        }

        private static let glue: Set<String> = Set("""
            and then also plus please pls thanks just only me the all of these those this that them my can could you i want need we give show get keep find list select filter pick take return which what are is there here in \
            from for data csv tsv json table file array object rows row ones one records record entries entry items item objects people everyone everything with where whose who have having has to out now where's i'd like would see tell be who's
            """.split(whereSeparator: \.isWhitespace).map(String.init))
        private static let formats: [(String, String)] = [("json array|objects?", "json"), ("csv", "csv"), ("yaml|yml", "yaml"), ("toml", "toml"), ("xml", "xml"), ("markdown|md table? / table in markdown", "markdown")]

        private func go(_ i: Int, _ s: TablePick) -> TablePick? {
            budget.left -= 1
            guard budget.left > 0 else { return nil }
            if i >= tokens.count { return (s.isPicking || s.ghost != nil) && !s.negates && !s.expects ? s : nil }
            for (n, next) in clauses(i, s) { if let done = go(i + n, next) { return done } }
            // Words that only hold the sentence together.
            if !tokens[i].isQuoted, Self.glue.contains(tokens[i].text) { return go(i + 1, s) }
            return nil
        }

        private func clauses(_ i: Int, _ s: TablePick) -> [(Int, TablePick)] {
            var out: [(Int, TablePick)] = [], late: [(Int, TablePick)] = []
            // "without the header" is not about a cell that says "header": what fits any word comes last.
            func add(_ n: Int, _ change: (inout TablePick) -> Void) { var x = s; change(&x); out.append((n, x)) }
            let rowsOnly = source.rowCount, isObject = { if case .object = source { true } else { false } }()

            // "drop the rows where …"
            if s.pick.conditions.isEmpty, !s.negates, let n = words.match("drop|remove|delete|exclude|excluding|hide|skip|ignore|without|except|discard the|any|all? rows|row|ones|records|entries|items|those|everything|anyone|people / filter|leave|take|get out|rid of? the|any|all? rows|ones|records|entries|items|those|everything", at: i) { add(n) { $0.negates = true } }

            // Conditions.
            func condition(_ c: DataPick.Condition, or isOr: Bool, _ x: inout TablePick) {
                var c = c
                c.isAlternative = isOr && !x.pick.conditions.isEmpty
                if x.negates { c.isNegated = true; x.negates = false }
                x.pick.conditions.append(c); x.expects = false
            }
            let or = words.match("or", at: i) ?? 0, join = or > 0 ? or : words.match("and|but also?", at: i) ?? 0
            let isMore = s.pick.conditions.isEmpty || join > 0 || i > 0 && tokens[i - 1].comma
            // One condition under "drop", or it would be unclear what the second one does.
            let isOpen = isMore && !(s.pick.conditions.contains(where: \.isNegated) && s.pick.conditions.count > 0) && !isObject
            if isOpen, or == 0 || !s.pick.conditions.isEmpty {
                let lead = join + (words.match("where|whose|with|that|which|who|when|if|have|has|having|the|a|an|their|is|are the|a|an|have|has|is|are?", at: i + join) ?? 0)
                for start in Set([i + join, i + lead]).sorted(by: >) {
                    // "any column contains x"
                    let any = words.match("any column|field|cell|value", at: start)
                    let named = any.map { (name: "", length: $0) } ?? column(at: start, invent: start > i && s.pick.conditions.isEmpty)
                    if let c = named {
                        let name = any == nil ? c.name : nil, at = start + c.length
                        let isGhost = name.map { !columns.contains($0) } ?? false
                        func note(_ x: inout TablePick) { if isGhost { x.ghost = name } }
                        if let n = words.match("is|are|was? between / from", at: at), let a = values(at: at + n, of: name, .over).first, let and = words.match("and|to|until", at: at + n + a.length), let b = values(at: at + n + a.length + and, of: name, .over).first, !s.negates {
                            add(at - i + n + a.length + and + b.length) { condition(.init(column: name, test: .atLeast, value: a.value), or: or > 0, &$0); $0.pick.conditions.append(.init(column: name, test: .atMost, value: b.value)); note(&$0) }
                        }
                        if let (t, n) = test(at: at) {
                            if !t.takesValue { add(at - i + n) { condition(.init(column: name, test: t), or: or > 0, &$0); note(&$0) } }
                            else {
                                for v in values(at: at + n, of: name, t) {
                                    let end = at + n + v.length
                                    // "age is 30 or more"
                                    if t == .equals, DataPick.number(v.value) != nil, let (wide, m) = range(at: end) { add(end + m - i) { condition(.init(column: name, test: wide, value: v.value), or: or > 0, &$0); note(&$0) } }
                                    add(end - i) { condition(.init(column: name, test: t, value: v.value), or: or > 0, &$0); note(&$0) }
                                }
                            }
                        }
                        if let name, !isGhost {
                            // "age 30 and over", "status done"
                            if test(at: at) == nil {
                                for v in values(at: at, of: name, .equals) where source.values(of: name).contains(where: { $0.caseInsensitiveCompare(v.value) == .orderedSame }) || DataPick.number(v.value) != nil {
                                    if DataPick.number(v.value) != nil, let (wide, m) = range(at: at + v.length) { add(at + v.length + m - i) { condition(.init(column: name, test: wide, value: v.value), or: or > 0, &$0) } }
                                    if source.values(of: name).contains(where: { $0.caseInsensitiveCompare(v.value) == .orderedSame }) { add(at + v.length - i) { condition(.init(column: name, test: .equals, value: v.value), or: or > 0, &$0) } }
                                }
                            }
                            // "active ones", "that are active"
                            if let yes = yes(name) { add(at - i) { condition(.init(column: name, test: .equals, value: yes), or: or > 0, &$0) } }
                        }
                    }
                    // "without an email", "with a phone number"
                    if let n = words.match("without|lacking|missing a|an|any|the?", at: start), let c = column(at: start + n), !isObject { add(start + n + c.length - i) { condition(.init(column: c.name, test: .isEmpty), or: or > 0, &$0) } }
                    if let n = words.match("with|having|have|has a|an|any", at: start), let c = column(at: start + n), test(at: start + n + c.length) == nil { add(start + n + c.length - i) { condition(.init(column: c.name, test: .isFilled), or: or > 0, &$0) } }
                    // "on the red team": the value, and then its column.
                    let onThe = words.match("on|at|in the? / the", at: start) ?? 0
                    if start + onThe < tokens.count { for k in 1...min(3, tokens.count - start - onThe) {
                        let said = tokens[(start + onThe)..<(start + onThe + k)]
                        guard let c = column(at: start + onThe + k), source.values(of: c.name).contains(where: { $0.lowercased() == said.map(\.text).joined(separator: " ") }), test(at: start + onThe + k + c.length) == nil else { continue }
                        add(start + onThe + k + c.length - i) { condition(.init(column: c.name, test: .equals, value: said.map(\.raw).joined(separator: " ")), or: or > 0, &$0) }
                    } }
                    // "not active", "inactive", "isn't paid"
                    let not = words.match("not|isn't|aren't / that|which? are|is not", at: start) ?? 0
                    if not > 0, let c = column(at: start + not), let yes = yes(c.name) { add(start + not + c.length - i) { condition(.init(column: c.name, test: .not, value: yes), or: or > 0, &$0) } }
                    if start < tokens.count, let c = columns.first(where: { n in ["in", "un", "non", "non-"].contains { $0 + n.lowercased() == tokens[start].text } }), let yes = yes(c) { add(start + 1 - i) { condition(.init(column: c, test: .not, value: yes), or: or > 0, &$0) } }
                    // "from Leeds", "that are done", "not done"
                    let of = words.match("not? from|in|by|for|called|named|marked|are|is|tagged", at: start) ?? 0, negative = words.match("not|except|other / isn't|aren't", at: start + of) ?? 0
                    let isNot = negative > 0 || of > 1
                    if let p = place(at: start + of + negative) { add(start + of + negative + p.length - i) { condition(.init(column: p.column, test: isNot ? .not : .equals, value: p.value), or: or > 0, &$0) } }
                    // "and under 40", "or York": still about the column before.
                    if join > 0, let before = s.pick.conditions.last, let name = before.column {
                        if let (t, n) = test(at: start), t.takesValue { for v in values(at: start + n, of: name, t) { add(start + n + v.length - i) { condition(.init(column: name, test: t, value: v.value), or: or > 0, &$0) } } }
                        else { for v in values(at: start, of: name, .equals) where before.test == .equals || before.test == .not { add(start + v.length - i) { condition(.init(column: name, test: before.test, value: v.value), or: before.test == .not ? false : or > 0, &$0) } } }
                    }
                    // "older than 30" can only be about an age.
                    if s.pick.conditions.isEmpty, let (names, n) = [("older|younger than", ["age"]), ("cheaper than / more expensive than / less expensive than", ["price", "cost", "amount"])].lazy.compactMap({ p in words.match(p.0, at: start).map { (p.1, $0) } }).first, let c = columns.first(where: { names.contains(Self.plain($0)) }),
                       let v = values(at: start + n, of: c, .over).first { add(start + n + v.length - i) { condition(.init(column: c, test: ["younger", "cheaper", "less"].contains(tokens[start].text) ? .under : .over, value: v.value), or: false, &$0) } }
                    // "rows containing Leeds", in whichever column.
                    if any == nil, s.pick.conditions.isEmpty, let (t, n) = test(at: start), t == .contains || t == .lacks, tokens[start].text != "has", tokens[start].text != "have" { for v in values(at: start + n, of: nil, t) where column(at: start + n) == nil && (tokens[start + n].isQuoted || !Self.glue.contains(v.value.lowercased()) && !Self.common.contains(v.value.lowercased())) { var x = s; condition(.init(column: nil, test: t, value: v.value), or: false, &x); late.append((start + n + v.length - i, x)) } }
                    // "everything between 2024-01-01 and 2024-02-01": there is one column of dates.
                    if s.pick.conditions.isEmpty, let days = onlyDates {
                        func isDay(_ v: (value: String, length: Int)?) -> Bool { v?.value.contains("-") ?? false }
                        if let n = words.match("between|from", at: start), let a = values(at: start + n, of: days, .over).first, isDay(a), let and = words.match("and|to|until", at: start + n + a.length), let b = values(at: start + n + a.length + and, of: days, .over).first, isDay(b), !s.negates {
                            add(start + n + a.length + and + b.length - i) { condition(.init(column: days, test: .atLeast, value: a.value), or: false, &$0); $0.pick.conditions.append(.init(column: days, test: .atMost, value: b.value)) }
                        } else if let (t, n) = test(at: start), [.over, .under, .atLeast, .atMost].contains(t), let v = values(at: start + n, of: days, t).first, isDay(v) { add(start + n + v.length - i) { condition(.init(column: days, test: t, value: v.value), or: false, &$0) } }
                    }
                }
            }
            if s.negates { return out + late }

            // How many.
            if !s.counts, let n = words.match("how many / count of? the? / the? number|count of", at: i) { add(n) { $0.counts = true } }

            // Formats.
            if s.format == nil, let lead = words.match("as|to|into|in|convert|converted|turned|output|export|exported|return to|as|into|in? a|an? / give|make me|it? a|an?", at: i), let (name, n) = Self.formats.lazy.compactMap({ f in words.match(f.0, at: i + lead).map { (f.1, $0) } }).first {
                add(lead + n) { $0.format = name }
            }

            // Order.
            let down = "descending|desc / in? descending order / from? high|highest|largest|biggest to low|lowest|smallest / highest|largest|biggest|newest|latest|most first / z to a / in? reverse order?", up = "ascending|asc / in? ascending order / from? low|lowest|smallest to high|highest|largest / lowest|smallest|oldest|earliest|least|cheapest first / a to z"
            if s.pick.sortBy == nil {
                if let n = words.match("sort|sorted|order|ordered|arrange|arranged|rank|ranked them|it|these|those|rows? by|on the? / by", at: i), let c = column(at: i + n, invent: true) {
                    let d = words.match(down, at: i + n + c.length), a = words.match(up, at: i + n + c.length)
                    let isTop = tokens[..<i].contains { $0.text == "top" }
                    // "first 3 rows sorted by price" may mean the first three as they stand.
                    if s.pick.take == nil || isTop { add(n + c.length + (d ?? a ?? 0)) { $0.pick.sortBy = c.name; $0.pick.descending = d != nil || isTop && a == nil; if !columns.contains(c.name) { $0.ghost = c.name } } }
                }
                // One column, or names alone, are sorted by themselves.
                if s.pick.show != .data || s.pick.columns.count == 1, !s.listSorted, let n = words.match("sort|sorted|order|ordered them|it? alphabetically? / in? alphabetical order? / alphabetically / a to z", at: i), column(at: i + n) == nil {
                    let back = words.match("descending|desc / in? reverse order? / z to a", at: i + n) ?? 0
                    if s.pick.show == .data { add(n + back) { $0.pick.sortBy = s.pick.columns[0]; $0.pick.descending = back > 0 } } else { add(n + back) { $0.listSorted = true; $0.listBack = back > 0 } }
                }
                for (phrases, isDown) in [("highest|largest|biggest|most|newest|latest|greatest", true), ("lowest|smallest|least|oldest|earliest", false)] {
                    if let n = words.match(phrases, at: i), let c = column(at: i + n) {
                        if let f = words.match("first", at: i + n + c.length) { add(n + c.length + f) { $0.pick.sortBy = c.name; $0.pick.descending = isDown } }
                        else if s.pick.take == nil, !isObject {
                            // "the 3 highest prices", "the row with the highest price"
                            let k = i > 0 ? tokens[i - 1].count : nil
                            add(n + c.length) { $0.pick.sortBy = c.name; $0.pick.descending = isDown; $0.pick.take = .first(k ?? 1) }
                        }
                    }
                }
            }
            // The number in "the 3 highest prices" is read with what follows.
            if tokens[i].count != nil, words.match("highest|largest|biggest|most|newest|latest|greatest|lowest|smallest|least|oldest|earliest", at: i + 1) != nil { add(1) { _ in } }

            // A part of the rows.
            let rowWords = "of? the? rows|row|records|record|entries|entry|items|item|ones|one|results"
            if s.pick.take == nil, !isObject, rowsOnly > 0 {
                if let n = words.match("first|top", at: i) {
                    if let k = i + n < tokens.count ? tokens[i + n].count : nil { let m = words.match(rowWords, at: i + n + 1) ?? 0; add(n + 1 + m) { $0.pick.take = .first(k) } }
                    else if let m = words.match("row|record|entry|item|one", at: i + n) { add(n + m) { $0.pick.take = .first(1) } }
                }
                if let n = words.match("last|bottom|final", at: i) {
                    if let k = i + n < tokens.count ? tokens[i + n].count : nil { let m = words.match(rowWords, at: i + n + 1) ?? 0; add(n + 1 + m) { $0.pick.take = .last(k) } }
                    else if let m = words.match("row|record|entry|item|one", at: i + n) { add(n + m) { $0.pick.take = .last(1) } }
                }
                if let n = words.match("skip|without|except|drop|remove|ignore|delete|exclude|minus the? / all|everything but|except the? / leave|take out the?", at: i), let m = words.match("first|last", at: i + n) {
                    let k = i + n + m < tokens.count ? tokens[i + n + m].count : nil, rest = words.match(rowWords, at: i + n + m + (k == nil ? 0 : 1)) ?? 0
                    if k != nil || rest > 0 { add(n + m + (k == nil ? 0 : 1) + rest) { $0.pick.take = tokens[i + n].text == "first" ? .skip(k ?? 1) : .skipLast(k ?? 1) } }
                }
                if let n = words.match("rows|row|records|items|entries", at: i), i + n < tokens.count, let a = tokens[i + n].count, a > 0 {
                    if let m = words.match("to|through|until|-", at: i + n + 1), i + n + 1 + m < tokens.count, let b = tokens[i + n + 1 + m].count, b >= a { add(n + m + 2) { $0.pick.take = .range(a, b) } }
                    else if tokens[i].text == "row" { add(n + 1) { $0.pick.take = .range(a, a) } }
                } else if let n = words.match("rows|row|records|items|entries", at: i), i + n < tokens.count, let m = tokens[i + n].text.wholeMatch(of: /(\d+)[-–](\d+)/), let a = Int(m.1), let b = Int(m.2), a > 0, b >= a { add(n + 1) { $0.pick.take = .range(a, b) } }
            }
            if case .table = source, s.pick.header, let n = words.match("without|remove|drop|no|skip|ignore|delete|minus|strip|except the|a? header|headers|heading|headings row|line? / all|everything but|except the header|headers|heading row|line? / leave|take out the header|headers row|line?", at: i) { add(n) { $0.pick.header = false } }

            // Names and values.
            if s.pick.show == .data {
                if let n = words.match("keys|headers|headings / column|field|property|key names / names of the? columns|fields|keys / properties", at: i) { add(n) { $0.pick.show = .keys } }
                if words.match("what|which columns|fields|keys are|does|is there|it|this? have? / what|which are the columns|fields|keys / list the columns|fields", at: 0) == tokens.count, i == 0 { add(tokens.count) { $0.pick.show = .keys } }
                if case .table = source, tokens.count <= 4, let n = words.match("header|headers row|line?", at: i) { add(n) { $0.pick.show = .keys } }
                if let n = words.match("values", at: i), s.pick.columns.isEmpty || !tokens[..<i].isEmpty { add(n) { $0.pick.show = .values } }
                if !s.pick.columns.isEmpty, let n = words.match("as|in a|an? plain? list / one per|a line", at: i) { add(n) { $0.pick.show = .values } }
            }

            if s.pick.show != .data, s.listJoin == nil, s.format == nil {
                if let n = words.match("join|joined|separated them? with|by|on a|an?", at: i), let (d, m) = SmartBox.separator(words, tokens, at: i + n) { add(n + m) { $0.listJoin = d } }
                if let (d, m) = SmartBox.separator(words, tokens, at: i), let n = words.match("separated|delimited", at: i + m) { add(m + n) { $0.listJoin = d } }
            }

            // Columns.
            func nth(_ i: Int) -> (String, Int)? {
                if let n = words.match("the? first|1st column|field", at: i) { return (columns[0], n) }
                if let n = words.match("the? last column|field", at: i) { return (columns[columns.count - 1], n) }
                for (k, w) in ["second|2nd", "third|3rd", "fourth|4th", "fifth|5th"].enumerated() where k + 1 < columns.count { if let n = words.match("the? \(w) column|field", at: i) { return (columns[k + 1], n) } }
                return nil
            }
            if s.pick.leftOut.isEmpty, let n = words.match("remove|drop|delete|without|hide|exclude|excluding|minus|no|except|strip|omit|lose|ignore the|any|its? / all|everything but|except the? / get rid of the? / leave|take|strip|cut out the? / take|leave|strip|cut the", at: i) {
                let isTake = ["take", "leave", "cut"].contains(tokens[i].text) && !tokens[i..<(i + n)].contains { $0.text == "out" }
                if let list = columnList(at: i + n) ?? nth(i + n).map({ ([$0.0], $0.1) }) {
                    let kind = words.match("column|columns|field|fields|key|keys", at: i + n + list.length) ?? 0, out = words.match("out|off|away", at: i + n + list.length + kind) ?? 0
                    if !isTake || out > 0 { add(n + list.length + kind + out) { $0.pick.leftOut = list.names } }
                } else if let w = words.match("column|columns|field|fields|key|keys", at: i + n), let list = columnList(at: i + n + w) { add(n + w + list.length) { $0.pick.leftOut = list.names } }
            }
            if s.pick.columns.isEmpty {
                if let (name, n) = nth(i) { add(n) { $0.pick.columns = [name] } }
                let w = words.match("columns|column|fields|field", at: i) ?? 0
                if let list = columnList(at: i + w) {
                    let tail = words.match("columns|column|fields|field only? / only / values?", at: i + w + list.length) ?? 0
                    add(w + list.length + tail) { $0.pick.columns = list.names }
                }
            }
            return out + late
        }

        /// "or more", "and over", "or older" after a number.
        private func range(at i: Int) -> (DataPick.Test, Int)? {
            if let n = words.match("or|and more|over|above|older|higher|greater|up|later|bigger|larger|upwards", at: i) { return (.atLeast, n) }
            if let n = words.match("or|and less|under|fewer|below|younger|lower|earlier|smaller", at: i) { return (.atMost, n) }
            return nil
        }

        private var onlyDates: String? {
            let dated = columns.filter { c in let v = source.values(of: c).prefix(20).filter { !$0.isEmpty }; return !v.isEmpty && v.allSatisfy { $0.firstMatch(of: /^\d{4}-\d{2}-\d{2}/) != nil } }
            return dated.count == 1 ? dated[0] : nil
        }
    }

    // MARK: Lines

    struct LinePick {
        var steps: [String] = []
        var options: OptionValues = [:]
        /// For the title, in the order they were said.
        var said: [String] = []
        var picks = false
        var negates = false
        var counts = false
        var isJSON = false
        var header = false
    }

    struct LineReader {
        let tokens: [Token]
        let lines: [String]
        let words: Phrases
        private let budget = Budget()
        private final class Budget { var left = 20_000 }
        /// A line that is a list: "sort: pear, apple" is about its items, and nothing else could be meant.
        let isList: Bool
        init(tokens: [Token], lines: [String], isList: Bool) { self.tokens = tokens; self.lines = lines; self.isList = isList; words = Phrases(tokens: tokens) }

        func read() -> LinePick? { go(0, LinePick()) }

        private static let nouns = "lines|line|ones|entries|items|rows|numbers|values|names|words|strings|elements|things|paths|files|urls|links|addresses"
        private static let glue: Set<String> = Set("""
            and then also plus please pls thanks just only me the all of these those this that them it my can could you i want need we give show get keep find list select filter pick take return which what are is there here in from for \
            every each any lines line ones entries items rows numbers values names words strings elements things do text file log output where who paths files urls links addresses now have did out make turn convert
            """.split(whereSeparator: \.isWhitespace).map(String.init))

        private func go(_ i: Int, _ s: LinePick) -> LinePick? {
            budget.left -= 1
            guard budget.left > 0 else { return nil }
            if i >= tokens.count { return !s.negates && (s.picks || isList && s.steps.contains { !["upper", "lower"].contains($0) }) ? s : nil }
            for (n, next) in clauses(i, s) { if let done = go(i + n, next) { return done } }
            if !tokens[i].isQuoted, Self.glue.contains(tokens[i].text) { return go(i + 1, s) }
            return nil
        }

        private func clauses(_ i: Int, _ s: LinePick) -> [(Int, LinePick)] {
            var out: [(Int, LinePick)] = []
            func add(_ n: Int, _ change: (inout LinePick) -> Void) { var x = s; change(&x); out.append((n, x)) }
            func step(_ n: Int, _ name: String, _ said: String, picks: Bool = false, _ options: OptionValues = [:]) {
                guard !s.steps.contains(where: { $0.split(separator: " ")[0] == name.split(separator: " ")[0] }), options.keys.allSatisfy({ s.options[$0] == nil }), !s.isJSON, !s.steps.contains("join") else { return }
                add(n) { $0.steps.append(name); $0.said.append(said); $0.options.merge(options) { a, _ in a }; if picks { $0.picks = true } }
            }
            if !s.negates, s.steps.isEmpty, let n = words.match("drop|remove|delete|exclude|hide|skip|ignore|discard|strip the|any|all|every|each? \(Self.nouns)|everything / filter|leave|take|get|throw out|rid|away of? the|any|all|every|each? \(Self.nouns)|everything", at: i) { add(n) { $0.negates = true } }

            // Lines with something in them.
            let kinds: [(String, String, Bool)] = [
                ("that? contains|containing|contain|mentions|mentioning|mention|includes|including|include|matching|match|having|has|have|say|says|saying / with|w / that? are|is about / grep for?", "contains", false),
                ("that? don't|doesn't contain|mention|include|have|say|match / that? do|does not contain|mention|include|have|say|match / not containing|mentioning|including|matching|with / without / that? lack|lacking", "contains", true),
                ("that? starts|starting|start|begins|beginning|begin with|in", "starts", false), ("that? don't|doesn't start|begin with", "starts", true), ("not starting|beginning with", "starts", true),
                ("that? ends|ending|end with|in", "ends", false), ("that? don't|doesn't end with|in", "ends", true), ("not ending with|in", "ends", true),
            ]
            let aboutLines = i > 0 && tokens[..<i].contains { Self.nouns.split(separator: "|").contains(Substring($0.text)) || ["everything", "only", "just", "anything"].contains($0.text) } || tokens[i].text == "grep" || s.negates
            if s.options["match"] == nil, aboutLines {
                for (phrases, how, not) in kinds {
                    guard let n = words.match(phrases, at: i) else { continue }
                    let skip = words.match("the? word|words|text|string|letter|letters|phrase / a|an|the", at: i + n) ?? 0, at = i + n + skip
                    guard at < tokens.count else { continue }
                    let drops = not != s.negates
                    for k in 1...(tokens[at].isQuoted ? 1 : min(6, tokens.count - at)) {
                        var value = tokens[at..<(at + k)].map(\.raw).joined(separator: " ")
                        let tail = words.match("in it|them / somewhere|anywhere", at: at + k) ?? 0
                        // "lines with errors" are those that say "error".
                        if how == "contains", !tokens[at].isQuoted, k == 1, value.hasSuffix("s"), value.count > 3, !lines.contains(where: { $0.range(of: value, options: .caseInsensitive) != nil }), lines.contains(where: { $0.range(of: value.dropLast(), options: .caseInsensitive) != nil }) { value = String(value.dropLast()) }
                        // Nobody asks for lines with "the".
                        if k == 1, !tokens[at].isQuoted, how == "contains", ["more", "less", "at", "no", "duplicates", "numbers", "errors?"].contains(tokens[at].text) { continue }
                        var x = s
                        x.negates = false; x.picks = true
                        x.steps.append(drops ? "drop" : "keep")
                        x.options.merge(["match": .string(value), "how": .string(how)]) { a, _ in a }
                        x.said.append((drops ? (how == "contains" ? "without " : "not ") : how == "contains" ? "with " : "") + (how == "starts" ? "starting with " : how == "ends" ? "ending in " : "") + "“\(value)”")
                        out.append((n + skip + k + tail, x))
                    }
                }
                for (phrases, how) in [("longer than / over|above", "longer"), ("shorter than / under|below", "shorter")] {
                    if let n = words.match(phrases, at: i), i + n < tokens.count, let k = tokens[i + n].count, let c = words.match("characters|chars|letters long?", at: i + n + 1) ?? (["longer", "shorter"].contains(tokens[i].text) ? 0 : nil) {
                        var x = s; x.picks = true; x.steps.append(s.negates ? "drop" : "keep"); x.negates = false
                        x.options["match"] = .string(String(k)); x.options["how"] = .string(how); x.said.append((how == "longer" ? "over " : "under ") + "\(k) characters" + (s.negates ? " left out" : ""))
                        out.append((n + 1 + c, x))
                    }
                }
                if lines.filter({ DataPick.number($0) != nil }).count * 2 > lines.count {
                    for (phrases, how) in [("that? are|is? over|above / that? are|is? more|greater|bigger|larger|higher than / >", "over"), ("that? are|is? under|below / that? are|is? less|smaller|lower than / <", "under")] {
                        if let n = words.match(phrases, at: i), i + n < tokens.count, DataPick.number(tokens[i + n].raw) != nil {
                            var x = s; x.picks = true; x.steps.append(s.negates ? "drop" : "keep"); x.negates = false
                            x.options["match"] = .string(tokens[i + n].raw); x.options["how"] = .string(how); x.said.append((s.negates ? "not " : "") + how + " " + tokens[i + n].raw)
                            out.append((n + 1, x))
                        }
                    }
                }
            }
            if s.negates { return out }

            // A part of them.
            let noun = "of? the? " + Self.nouns
            func some(_ n: Int, _ k: Int, _ name: String, _ said: String) { guard k > 0, k < lines.count else { return }; step(n, "\(name) \(k)", said, picks: true) }
            for (word, name) in [("first|top", "first"), ("last|bottom|final", "last")] {
                guard let n = words.match(word, at: i) else { continue }
                if i + n < tokens.count, let k = tokens[i + n].count { some(n + 1 + (words.match(noun, at: i + n + 1) ?? 0), k, name, "\(name) \(k)") }
                else if let m = words.match("line|entry|item|row", at: i + n) { some(n + m, 1, name, name) }
            }
            if let n = words.match("skip|without|except|drop|remove|ignore|delete|exclude|minus the? / all|everything but|except the? / leave|take out the?", at: i) {
                if let m = words.match("first|last", at: i + n) {
                    let k = i + n + m < tokens.count ? tokens[i + n + m].count : nil, rest = words.match(Self.nouns, at: i + n + m + (k == nil ? 0 : 1)) ?? 0
                    let isFirst = tokens[i + n].text == "first"
                    if k != nil || rest > 0 { some(n + m + (k == nil ? 0 : 1) + rest, k ?? 1, isFirst ? "skip" : "skipLast", "without the \(isFirst ? "first" : "last")\(k.map { $0 == 1 ? "" : " \($0)" } ?? "")") }
                }
                if let m = words.match("header|headers|heading|title row|line?", at: i + n) { some(n + m, 1, "skip", "without the header") }
            }
            if let n = words.match("lines|line|rows|items", at: i), i + n < tokens.count {
                var from: Int?, to: Int?, used = 0
                if let m = tokens[i + n].text.wholeMatch(of: /(\d+)[-–](\d+)/) { from = Int(m.1); to = Int(m.2); used = 1 }
                else if let a = tokens[i + n].count, let m = words.match("to|through|until|-", at: i + n + 1), i + n + 1 + m < tokens.count, let b = tokens[i + n + 1 + m].count { from = a; to = b; used = m + 2 }
                else if ["line", "row", "item"].contains(tokens[i].text), let a = tokens[i + n].count { from = a; to = a; used = 1 }
                if let a = from, let b = to, a > 0, b >= a, b <= lines.count, s.steps.isEmpty { add(n + used) { $0.steps = a == 1 ? ["first \(b)"] : ["skip \(a - 1)", "first \(b - a + 1)"]; $0.said.append(a == b ? "line \(a)" : "lines \(a) to \(b)"); $0.picks = true } }
            }
            // "the 3 largest numbers", "the longest line"
            for (phrases, mode, said) in [("largest|biggest|highest|greatest", "numericDesc", "largest"), ("smallest|lowest|least", "numeric", "smallest"), ("longest", "lengthDesc", "longest"), ("shortest", "length", "shortest")] {
                let k = tokens[i].count, at = i + (k == nil ? 0 : 1)
                guard at < tokens.count, let n = words.match(phrases, at: at), s.steps.allSatisfy({ $0 != "sort" }), !mode.hasPrefix("numeric") || lines.allSatisfy({ $0.isEmpty || DataPick.number($0) != nil }) else { continue }
                let f = words.match("first", at: at + n) ?? 0, m = words.match(Self.nouns, at: at + n + f) ?? 0
                if f == 0, k != nil || m > 0, (k ?? 1) < lines.count { add((k == nil ? 0 : 1) + n + m) { $0.steps += ["sort", "first \(k ?? 1)"]; $0.options["sortMode"] = .string(mode); $0.said.append("\(k.map { "\($0) " } ?? "")\(said)"); $0.picks = true } }
                else if f > 0, k == nil { step(n + f, "sort", "\(said) first", ["sortMode": .string(mode)]) }
            }
            // "sort these but not the header"
            if !s.header, let n = words.match("but|and? not|except|keep|leave|without|ignoring|ignore|excluding sorting? the? header|headers|heading|first|title row|line? at|on|in|alone? the? top|place?", at: i), tokens[i..<(i + n)].last.map({ $0.text != "first" }) ?? false,
               s.steps.contains("sort") || s.steps.contains("dedupe") || s.steps.contains("reverse") { add(n) { $0.header = true; $0.picks = true; $0.said.append("header kept on top") } }

            // What else is wanted with it.
            if let n = words.match("sort|sorted|order|ordered|alphabetise|alphabetize them|it|these|those|this|the? lines|list|rest|rows|numbers? alphabetically? / in? alphabetical order / a to z", at: i), tokens[i].text != "order" || i == 0 || tokens[i - 1].text != "in" {
                let back = words.match("descending|desc / in? reverse|descending order? / z to a / high to low / largest|biggest|highest first", at: i + n), up = words.match("ascending|asc / in? ascending order? / low to high / smallest|lowest first / a to z / numerically / alphabetically / by number|name|value", at: i + n)
                let numeric = lines.allSatisfy { $0.isEmpty || DataPick.number($0) != nil } && lines.contains { !$0.isEmpty }
                let mode = numeric ? (back != nil ? "numericDesc" : "numeric") : (back != nil ? "alphaDesc" : nil)
                step(n + (back ?? up ?? 0), "sort", "sorted", mode.map { ["sortMode": .string($0)] } ?? [:])
            }
            if let n = words.match("dedupe|deduped|deduplicate|deduplicated|uniq them|it? / unique / distinct / no|without|remove|drop duplicate|duplicates|dupes|repeats lines? / remove|drop|and the duplicates|dupes|repeats", at: i) { step(n, "dedupe", "without duplicates", picks: tokens[i].text == "unique" || tokens[i].text == "distinct") }
            if let n = words.match("reverse|reversed them|it|the? order? / in? reverse order?", at: i) { step(n, "reverse", "in reverse") }
            if let n = words.match("number|numbered them|the|each|these|this? lines|line|ones?", at: i), tokens[i].text == "numbered" || n > 1 { step(n, "number", "numbered") }
            if let n = words.match("uppercase|uppercased|capitals / in|to|make upper|capital case|letters / in|to|make them? uppercase|capitals", at: i) { step(n, "upper", "in uppercase") }
            if let n = words.match("lowercase|lowercased / in|to|make lower|small case|letters / in|to|make them? lowercase", at: i) { step(n, "lower", "in lowercase") }
            if let n = words.match("trim|trimmed them|it|the? whitespace|spaces?", at: i) { step(n, "trim", "trimmed") }
            // Lines of a table or of settings have a JSON of their own.
            if !s.isJSON, let n = words.match("as|to|into|in|make|give a|an|me? a|an? json array|list? / convert|turn|put them|these|those|this|it|the? lines|list? to|into a|an? json array|list? / json array|list", at: i), isList || !lines.contains(where: { $0.contains(": ") || $0.contains(",") || $0.contains("\t") || $0.contains("=") }), tokens[i..<(i + n)].contains(where: { $0.text == "array" || $0.text == "list" }) || !s.steps.isEmpty {
                step(n, "array", "as a JSON array", picks: true); if !out.isEmpty { out[out.count - 1].1.isJSON = true } }
            if let n = words.match("join|joined|separated|combined|combine|delimited them|it? with|by|on|using? a|an? / with", at: i), let (d, m) = SmartBox.separator(words, tokens, at: i + n) { step(n + m + (words.match("between|separated|delimited them|each?", at: i + n + m) ?? 0), "join", "joined", ["delimiter": .string(d)]) }
            if let (d, m) = SmartBox.separator(words, tokens, at: i), let n = words.match("separated|delimited|joined", at: i + m) { step(m + n, "join", "joined", ["delimiter": .string(d)]) }
            if let n = words.match("on|in|as|into one|1|a single? line / single line", at: i) { step(n, "join", "on one line", ["delimiter": .string(", ")]) }
            if !s.counts, let n = words.match("how many / count of? them|the|those|these? / the? number|count of", at: i) { add(n) { $0.counts = true } }
            return out
        }
    }

    /// A mark said by its name: "comma", "a pipe", "new line".
    static func separator(_ words: Phrases, _ tokens: [Token], at i: Int) -> (String, Int)? {
        for (phrases, mark) in [("a? comma|commas and? a? space?", ", "), ("a? semicolon|semicolons / semi colon|colons", "; "), ("a? pipe|pipes|bar", " | "), ("a? space|spaces", " "), ("a? tab|tabs", "\\t"), ("a? dash|dashes|hyphen|hyphens", "-"), ("a? slash|slashes", "/"), ("a? plus|pluses", "+"), ("a? colon|colons", ":"), ("and|&", " and ")] {
            if let n = words.match(phrases, at: i) { return (mark, n) }
        }
        guard i < tokens.count, tokens[i].isQuoted || tokens[i].text.wholeMatch(of: /[|;\/+:&-]+/) != nil else { return nil }
        return (tokens[i].raw, 1)
    }

    // MARK: Answers

    private static func list(_ names: [String]) -> String { names.count < 2 ? names.joined() : names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "") }
    private static func sentence(_ parts: [String]) -> String { let s = parts.filter { !$0.isEmpty }.joined(separator: ", "); return s.prefix(1).uppercased() + s.dropFirst() }

    static func said(_ c: DataPick.Condition, in source: DataPick.Source) -> String {
        let name = c.column ?? "any column", not = c.isNegated ? "not " : ""
        switch c.test {
        case .equals, .not:
            let cells = Set(c.column.map { source.values(of: $0).map { $0.lowercased() } } ?? [])
            if ["true", "yes"].contains(c.value.lowercased()), cells.isSubset(of: ["true", "false", "yes", "no", ""]) { return (c.test == .not) != c.isNegated ? "not \(name)" : name }
            return "\(name) \((c.test == .not) != c.isNegated ? "not " : "")\(c.value)"
        case .over: return "\(name) \(not)over \(c.value)"
        case .under: return "\(name) \(not)under \(c.value)"
        case .atLeast: return "\(name) \(not)at least \(c.value)"
        case .atMost: return "\(name) \(not)at most \(c.value)"
        case .contains: return c.column == nil && !c.isNegated ? "with “\(c.value)”" : c.column == nil ? "without “\(c.value)”" : "\(name) \(not)containing “\(c.value)”"
        case .lacks: return c.column == nil ? "without “\(c.value)”" : "\(name) without “\(c.value)”"
        case .starts: return "\(name) \(not)starting with “\(c.value)”"
        case .ends: return "\(name) \(not)ending in “\(c.value)”"
        case .isEmpty: return "\(name) \(not)empty"
        case .isFilled: return c.isNegated ? "\(name) empty" : "\(name) not empty"
        }
    }

    private static func options(_ p: DataPick) -> OptionValues {
        var o: OptionValues = [:]
        if !p.conditions.isEmpty { o["rows"] = .string(DataPick.written(p.conditions)) }
        if !p.columns.isEmpty { o["columns"] = .string(p.columns.joined(separator: ", ")) }
        if !p.leftOut.isEmpty { o["leaveOut"] = .string(p.leftOut.joined(separator: ", ")) }
        if let s = p.sortBy { o["sort"] = .string((p.descending ? "-" : "") + s) }
        if let t = p.take { o["take"] = .string(t.written) }
        if p.show != .data { o["show"] = .string(p.show.rawValue) }
        if !p.header { o["header"] = .bool(false) }
        return o
    }

    private static func action(_ found: TablePick, source: DataPick.Source, data: String, tools: [String: AnyTool]) -> Action? {
        let p = found.pick
        // A name with a comma in it cannot be written in a field that has commas between names.
        guard !(p.columns + p.leftOut).contains(where: { $0.contains(",") }), let kept = try? p.rows(of: source).count, let names = try? p.keptColumns(of: source), !names.isEmpty else { return nil }
        let total = source.rowCount, isTable = { if case .table = source { true } else { false } }(), isObject = { if case .object = source { true } else { false } }()
        let noun = isTable ? "row" : "item"
        var parts: [String] = [], then: Step?
        if p.show == .keys, found.counts { parts.append("number of " + (isTable ? "columns" : "keys")) } else if p.show == .keys { parts.append(names.count == 1 ? "1 name" : isTable ? "\(names.count) column names" : "\(names.count) keys") }
        else if found.counts { parts.append(noun + "s") }
        else if !isObject, !p.conditions.isEmpty || p.take != nil { parts.append("\(kept) of \(total) \(noun)\(total == 1 ? "" : "s")") }
        if !p.conditions.isEmpty {
            var words = ""
            for (n, c) in p.conditions.enumerated() {
                // "from … to …" is said once.
                if n > 0, c.test == .atMost, p.conditions[n - 1].test == .atLeast, p.conditions[n - 1].column == c.column, !c.isAlternative { words = String(words.replacing("at least \(p.conditions[n - 1].value)", with: "from \(p.conditions[n - 1].value)")) + " to \(c.value)"; continue }
                words += (n == 0 ? "" : c.isAlternative ? " or " : " and ") + said(c, in: source)
            }
            parts.append(words)
        }
        if p.show != .keys, !p.columns.isEmpty { parts.append(isObject || !isTable ? (parts.isEmpty ? "only " : "") + list(p.columns) : (p.columns.count == 1 ? "column " : "columns ") + list(p.columns)) }
        if !p.leftOut.isEmpty { parts.append("without " + list(p.leftOut)) }
        if !p.header { parts.append("without the header") }
        if p.show == .values { parts.append("values only") }
        if let s = p.sortBy { parts.append("by \(s)" + (p.descending ? ", highest first" : "")) }
        if let t = p.take, p.sortBy == nil || p.conditions.isEmpty == false { if case .first(let n) = t, p.sortBy == nil { parts.append("the first \(n == 1 ? "one" : "\(n)")") } else if case .last(let n) = t { parts.append("the last \(n == 1 ? "one" : "\(n)")") } }

        if found.listSorted || found.listJoin != nil {
            guard found.format == nil, !found.counts, let lines = tools["text.lines"] else { return nil }
            var o: OptionValues = ["operation": .string(found.listSorted ? "sort" : "join")]
            if found.listBack { o["sortMode"] = .string("alphaDesc") }
            if let d = found.listJoin { o["delimiter"] = .string(d); if found.listSorted { o["also"] = .string("join") } }
            parts.append([found.listSorted ? "sorted" : nil, found.listJoin == nil ? nil : "joined"].compactMap { $0 }.joined(separator: ", "))
            then = Step(tool: lines, options: o)
            return make()
        }
        // Keys and values are lines, and lines can be sorted or joined, but not turned into YAML.
        if let format = found.format, !found.counts {
            let same = format == (isTable ? "csv" : "json")
            guard p.show == .data else {
                guard format == "json", let lines = tools["text.lines"] else { return nil }
                then = Step(tool: lines, options: ["operation": .string("array")]); parts.append("as a JSON array")
                return make()
            }
            guard p.header || format == "csv" else { return nil }
            if !same {
                let converters: [String: (String, OptionValues)] = isTable
                    ? ["json": ("convert.json-csv", ["direction": .string("csv2json")]), "markdown": ("convert.json-csv", ["direction": .string("csv2json"), "rows": .string("markdown")])]
                    : ["csv": ("convert.json-csv", ["direction": .string("json2csv")]), "yaml": ("convert.yaml-json", ["direction": .string("json2yaml")]), "toml": ("convert.json-toml", ["direction": .string("json2toml")]), "xml": ("convert.json-xml", ["direction": .string("json2xml")])]
                guard let (id, options) = converters[format], let tool = tools[id] else { return nil }
                then = Step(tool: tool, options: options)
                parts.append("as " + (["markdown": "a Markdown table"][format] ?? format.uppercased()))
            }
        }
        return make()

        func make() -> Action? {
            guard var a = requested(tools["data.pick"], options(p), input: data, title: "Pick from data", headline: sentence(parts), reason: "The part you asked for", confidence: 0.98) else { return nil }
            if found.counts { a.answerFact = p.show == .keys || isObject ? "Names" : "Rows" }
            guard let then else { return a }
            a = Action(key: a.key + ">" + key(then.tool.id, then.options), tool: a.tool, options: a.options, then: then, inputOverride: data, opensTool: false, title: a.title, detail: nil, reason: a.reason, confidence: a.confidence, learned: 0, headline: a.headline)
            return a
        }
    }

    /// Asked for a column that is not there: said plainly, with the ones that are.
    private static func missing(_ name: String, _ found: TablePick, data: String, tools: [String: AnyTool]) -> Action? {
        requested(tools["data.pick"], options(found.pick), input: data, title: "Pick from data", headline: "No column called “\(name)”", reason: "Every column you name has to be in the data", confidence: 0.97)
    }

    private static func action(_ found: LinePick, lines: [String], isList: Bool, data: String, tools: [String: AnyTool]) -> Action? {
        guard let tool = tools["text.lines"] else { return nil }
        var options = found.options, steps = found.steps, said = found.said
        if found.header { options["header"] = .bool(true) }
        if found.counts { guard !steps.contains("join"), !found.isJSON else { return nil }; steps.append("stats") }
        guard let first = steps.first else { return nil }
        // Numbered or joined, the items need lines of their own first.
        let data = isList && steps.contains(where: { ["number", "join", "stats", "array", "replace"].contains($0) }) ? lines.joined(separator: "\n") : data
        // The first step's own number is a field of the tool.
        let parts = first.split(separator: " ")
        options["operation"] = .string(String(parts[0]))
        if parts.count == 2, let n = Int(parts[1]) { options["n"] = .int(n) }
        if steps.count > 1 { options["also"] = .string(steps.dropFirst().joined(separator: ", ")) }
        let noun = isList ? "item" : "line", total = lines.count
        if let match = options["match"]?.stringValue, let kind = options["how"]?.stringValue, !found.header, !found.counts, !steps.contains("dedupe"), !steps.contains(where: { $0.contains(" ") }) {
            let hits = lines.filter { l in
                let t = l.trimmingCharacters(in: .whitespaces)
                switch kind {
                case "starts": return t.lowercased().hasPrefix(match.lowercased())
                case "ends": return t.lowercased().hasSuffix(match.lowercased())
                case "longer": return Double(l.count) > Double(match) ?? 0
                case "shorter": return Double(l.count) < Double(match) ?? 0
                case "over", "under": return DataPick.number(t).map { kind == "over" ? $0 > DataPick.number(match) ?? 0 : $0 < DataPick.number(match) ?? 0 } ?? false
                default: return l.range(of: match, options: .caseInsensitive) != nil
                }
            }.count, kept = steps.contains("drop") ? total - hits : hits
            said[0] = "\(kept) of \(total) \(noun)s, " + said[0]
        } else if found.counts { said[0] = noun + "s " + said[0] }
        else if let n = said.first, n.hasPrefix("first") || n.hasPrefix("last"), steps.count == 1 { said[0] = n + " of \(total) \(noun)s" }
        else if said.first?.hasPrefix("without") == true, steps[0].hasPrefix("skip") { said[0] = "\(noun)s " + said[0] }
        guard var a = requested(tool, options, input: data, title: "Lines", headline: sentence(said), reason: "The part you asked for", confidence: 0.97) else { return nil }
        if found.counts { a.answerFact = "Lines" }
        return a
    }

    // MARK: Find and replace

    private static let marks: [String: String] = [
        "tab": "\\t", "tabs": "\\t", "comma": ",", "commas": ",", "space": " ", "spaces": " ", "semicolon": ";", "semicolons": ";", "pipe": "|", "pipes": "|", "dash": "-", "dashes": "-", "hyphen": "-", "hyphens": "-", "underscore": "_", "underscores": "_",
        "dot": ".", "dots": ".", "period": ".", "periods": ".", "colon": ":", "colons": ":", "slash": "/", "slashes": "/", "backslash": "\\", "backslashes": "\\", "newline": "\\n", "newlines": "\\n", "nothing": "", "quotes": "\"", "apostrophe": "'", "apostrophes": "'",
    ]

    /// "replace foo with bar", "swap every tab for a comma".
    private static func replacement(_ tokens: [Token], data: String, tools: [String: AnyTool]) -> Intent? {
        let words = Phrases(tokens: tokens)
        let start = words.match("can|could you please? / please|pls", at: 0) ?? 0
        guard let verb = words.match("find and replace / replace|swap|change|substitute|switch|rename|turn / search and replace", at: start) else { return nil }
        let from = start + verb + (words.match("all|every|each|any of? the? / the? word|text|string / the|a|an", at: start + verb) ?? 0)
        for k in stride(from: from + 1, to: min(from + 6, tokens.count), by: 1) {
            guard let w = words.match("with|for|to|by|into a|an|the? word|text?", at: k) else { continue }
            for end in stride(from: k + w, through: min(k + w + 5, tokens.count), by: 1) {
                let close = words.match("in|on|within|throughout this|it|these|that|the|below|here|them text|string|list|file|lines|following|everywhere? / everywhere / please|pls|thanks", at: end) ?? 0
                guard end + close == tokens.count || end + close + 1 == tokens.count && ["please", "thanks"].contains(tokens[end + close].text) else { continue }
                func value(_ r: Range<Int>) -> String? {
                    if r.isEmpty { return nil }
                    if r.count == 1 { let t = tokens[r.lowerBound]; return t.isQuoted ? t.raw : marks[t.text] ?? t.raw }
                    let said = tokens[r].map(\.text).joined(separator: " ")
                    if let m = ["new line": "\\n", "new lines": "\\n", "line break": "\\n", "line breaks": "\\n", "full stop": ".", "full stops": ".", "an empty string": "", "double quotes": "\"", "single quotes": "'", "empty string": ""][said] { return m }
                    return tokens[r].map(\.raw).joined(separator: " ")
                }
                guard let a = value(from..<k), let b = end == k + w ? nil : value((k + w)..<end), !a.isEmpty, a != b else { continue }
                let quoted = tokens[from].isQuoted
                // "change this to uppercase" is not about the word "this".
                if !quoted, ["this", "these", "it", "that", "them", "text", "everything", "all", "case", "order"].contains(a.lowercased()) || a.lowercased().hasPrefix("this ") || a.lowercased().hasPrefix("these ") { return nil }
                let find = a.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\t", with: "\t")
                // Exactly as typed if it is there, in any case if not. Not there at all: this was about something else.
                let isExact = data.contains(find)
                guard isExact || data.range(of: find, options: .caseInsensitive) != nil else { return nil }
                let places = max(data.lowercased().components(separatedBy: find.lowercased()).count - 1, 1), exact = data.components(separatedBy: find).count - 1
                let n = isExact ? exact : places
                func name(_ s: String, _ r: Range<Int>) -> String { r.count == 1 && !tokens[r.lowerBound].isQuoted && marks[tokens[r.lowerBound].text] != nil || s.contains("\\") || s.isEmpty ? tokens[r].map(\.raw).joined(separator: " ") : "“\(s)”" }
                var o: OptionValues = ["operation": .string("replace"), "match": .string(a), "with": .string(b)]
                if isExact { o["caseInsensitive"] = .bool(false) }
                guard let action = requested(tools["text.lines"], o, input: data, title: "Replace", headline: "\(name(a, from..<k).capitalizedStart) replaced with \(name(b, (k + w)..<end)), \(n) \(n == 1 ? "place" : "places")", reason: "As you asked", confidence: 0.97) else { return nil }
                return Intent(name: "replace", data: data, actions: [action])
            }
        }
        return nil
    }
}

private extension String {
    var capitalizedStart: String { prefix(1).uppercased() + dropFirst() }
}
