import Foundation

/// Instructions about a piece of text: what to do, and the data to do it to, in any natural order.
/// `sha256 hello`, `turn this into yaml {"a":1}`, `aGk= from base64`, or the instruction on its own first line.
/// Rules, not a model: the same text always gives the same action, and nothing leaves the Mac.
extension SmartBox {

    public struct Intent: Sendable {
        /// Bucket for learning ("hash", "case", "convert:yaml").
        public let name: String
        /// The data the instruction applies to.
        public let data: String
        public let actions: [Action]
        /// The instruction says exactly what it wants ("sha256 of …"), so habits must not reorder the answer.
        /// "hash hello" leaves the choice open.
        public var isExact = true

        public static func parse(_ text: String, tools: [String: AnyTool]) -> Intent? {
            Sentence(text).flatMap { parse($0, tools: tools) }
        }

        /// The instruction is on the first line. Its data is, in this order of clarity: something quoted or in brackets,
        /// what follows a colon, the lines below, or the words the instruction does not use.
        /// With `whole`, only the lines below can be data, and every word of the first has to be instruction.
        static func parse(_ s: Sentence, tools: [String: AnyTool], whole: Bool = false) -> Intent? {
            var order = Order()
            /// Places where the instruction could end and the data begin.
            var cuts: [(at: Int, order: Order)] = []
            var i = 0
            let words = s.words
            // "The order of things", "in order: …": a noun, not something to do.
            if words.count > 1, words[1].text == "order", ["the", "in"].contains(words[0].text) { return nil }
            while i < words.count, !words[i].isData, let n = order.read(words, at: i) {
                i += n
                // "can you make hello world title case"
                if order.canEnd || i == 1 && words[0].text == "make" && s.isPolite { cuts.append((i, order)) }
                if words[i - 1].colon {
                    guard i < words.count || s.body != nil else { return nil }
                    if i < words.count, words[i].isData { break }
                    // "title: Hello" is a line of YAML or a header. One everyday word and a colon is not an instruction.
                    guard order.canEnd, !(i == 1 && order.isEverydayWord && (i < words.count || looksLikeKeys(s.source[s.body ?? s.source.startIndex..<s.source.endIndex]))) else { return nil }
                    let start = i < words.count ? words[i].range.lowerBound : s.body?.lowerBound ?? s.source.endIndex
                    return make(order, data: s.source[start...], from: .marked, s, tools)
                }
                // "can you decode this? aGk=": the question is whole, so the rest is what it is about.
                if words[i - 1].asks, i < words.count, !words[i].isData, order.canEnd, order.points { return make(order, data: s.source[words[i].range.lowerBound...], from: .marked, s, tools) }
            }
            if whole, i < words.count { return nil }

            // "capitalise every word: the quick brown fox"
            if i < words.count, let c = words[i...].firstIndex(where: \.colon), c + 1 < words.count || s.body != nil, let order = Self.order(before: c, in: s) {
                let start = c + 1 < words.count ? words[c + 1].range.lowerBound : s.body?.lowerBound ?? s.source.endIndex
                return make(order, data: s.source[start...], from: .marked, s, tools)
            }

            // Two things to compare, and patterns in quotes, need more than one stretch of data.
            if let pair = comparison(s, tools: tools) { return pair }

            // Quoted or bracketed data, with nothing but instruction around it.
            if let d = words.firstIndex(where: \.isData) {
                guard i == d else { return nil }
                var after = order
                var k = d + 1
                while k < words.count, !words[k].isData, let n = after.read(words, at: k) { k += n }
                guard k == words.count, !after.isEmpty else { return nil }
                return make(after, data: s.source[words[d].core], from: words[d].core == words[d].range ? .block : .marked, s, tools)
            }

            // The whole first line is the instruction: the data is below it.
            if i == words.count {
                if let body = s.body, !s.truncated {
                    guard order.canEnd else { return nil }
                    // "Escape html", a blank line, a paragraph: a commit message. "Format this", a blank line, JSON: a request.
                    let apart = s.bodyIsApart && !order.points && !s.isPolite
                    if words.count == 1, order.isEverydayWord, looksLikeKeys(s.source[body]) { return nil }
                    // "md5", "sha1", "sha256", one under the other: a list of names.
                    if words.count == 1, body.upperBound == s.source.endIndex, s.source[body].utf8.count <= 200 {
                        let lines = s.source[body].split(whereSeparator: \.isNewline).compactMap { Sentence(String($0)) }
                        if !lines.isEmpty, lines.allSatisfy({ $0.words.count == 1 && isInstruction($0) }) { return nil }
                    }
                    return make(order, data: s.source[body], from: apart ? .inline : .below(points: order.points || s.isPolite), s, tools)
                }
                guard !cuts.isEmpty else { return nil }
            }

            // Data in the words themselves. The longest instruction first, then shorter ones ("uppercase | the quick brown fox").
            for cut in cuts.reversed() + [(0, Order())] where cut.at < words.count {
                if !s.truncated, s.body == nil {
                    for n in stride(from: min(7, words.count - cut.at - 1), through: 1, by: -1) {
                        let from = words.count - n
                        let made = cut.at == 1 && words[0].text == "make"
                        guard Order.trailing.contains(words[from].text) || made else { continue }
                        // "what would hello be in hex" has a "be" in it, "to be or not to be" ends with one.
                        if from == words.count - 1, words[from].text == "be", cut.order.verb == .count { continue }
                        var full = cut.order
                        full.linked = false
                        var k = from
                        while k < words.count, let m = full.read(words, at: k, closing: true) { k += m }
                        guard k == words.count, full.canEnd, words[from].text != "decode" || full.question, !made || full.style != nil && full.isSure else { continue }
                        let data = s.source[words[cut.at].range.lowerBound..<words[from - 1].range.upperBound]
                        // "Gzip, Zlib and Brotli" only names things: with nothing said to do, or to turn it into, there is no request.
                        if cut.at == 0, !standsAlone(data, words[..<from]) || full.onlyNames { continue }
                        // "https://… look at this": told to someone.
                        if cut.at == 0, full.verb == .explain, full.points, !full.question { continue }
                        if let intent = make(full, data: data, from: .inline, s, tools) { return intent }
                    }
                }
                // Courtesies at the end are not data: "sha256 hello please".
                var end = s.body == nil && !s.truncated ? words[words.count - 1].range.upperBound : s.source.endIndex
                // … and neither is the comma before them: "crc32 of hello, thanks".
                if end < s.source.endIndex, s.source[..<end].hasSuffix(",") { end = s.source.index(before: end) }
                if cut.at > 0, cut.order.canEnd, let intent = make(cut.order, data: s.source[words[cut.at].range.lowerBound..<end], from: .inline, s, tools) { return intent }
            }
            return nil
        }

        /// "helloWorld to snake case", "aGk= from base64": with no verb in front, the data has to look like something
        /// typed to be changed, not like the start of a sentence ("rename to camel case", "names in title case").
        private static func standsAlone(_ data: Substring, _ words: ArraySlice<Word>) -> Bool {
            guard let first = words.first, let last = words.last, words.count <= 4, !["this", "that", "it", "these", "them"].contains(last.text) else { return false }
            return !Order.notData.contains(last.text) && !Order.startsSentence.contains(first.text)
        }

        /// Lines such as `key: value` or `- item`: a YAML document whose first key happens to be an instruction word.
        private static func looksLikeKeys(_ body: Substring) -> Bool {
            let lines = body.prefix(2000).split(separator: "\n").prefix(8)
            return lines.contains { line in
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("- ") || line.first == " " { return true }
                guard let colon = t.firstIndex(of: ":") else { return false }
                return !t[..<colon].contains(" ") && (t.index(after: colon) == t.endIndex || t[t.index(after: colon)] == " ")
            }
        }

        // MARK: From an instruction and its data to an action

        /// Where the data came from, which decides how much of a doubt there is that it is data.
        enum Origin: Sendable, Equatable {
            /// In brackets, in quotes, or after a colon: said to be the data.
            case block, marked
            /// On the lines below an instruction, which may point at it ("format this").
            case below(points: Bool)
            /// The rest of the same line.
            case inline
        }

        private struct Answer { var name: String; var actions: [Action?]; var exact = true }

        private static func make(_ order: Order, data raw: Substring, from origin: Origin, _ s: Sentence, _ tools: [String: AnyTool]) -> Intent? {
            guard !order.isTorn(on: raw) else { return nil }
            // A long line of words is a text, not an instruction with its data. One long word may be Base64.
            if origin == .inline, s.truncated, s.words.count > 12 { return nil }
            if origin == .inline {
                // "what does it look like in hex": "it" is not the data, only a word for it.
                if ["it", "this", "that", "them", "these", "those"].contains(raw.trimmingCharacters(in: .whitespaces).lowercased()) || order.question && raw.lowercased().hasPrefix("it ") { return nil }
                // "Gzip, Deflate and Brotli" is a list; "let b64 = …", "Base64 → JSON", "SHA-1 (legacy)" are code and labels.
                let lead = s.source[..<raw.startIndex].suffix(8).trimmingCharacters(in: .whitespaces).lowercased()
                if lead.hasSuffix(",") || lead.hasSuffix(" and") || lead.hasSuffix(" or") { return nil }
                let first = raw.prefix { !$0.isWhitespace }
                if first.count < raw.count || first.hasPrefix("("), !first.contains(where: { $0.isLetter || $0.isNumber }) || first.hasPrefix("("), !order.linked { return nil }
            }
            var data = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            // "what's the md5 of hello?"
            if origin == .inline, order.question, data.hasSuffix("?") { data = String(data.dropLast()) }
            guard !data.isEmpty else { return nil }
            let r = Resolver(order: order, data: data, origin: origin, sentence: s, tools: tools)
            guard let answer = r.answer() else { return nil }
            let actions = answer.actions.compactMap { $0 }
            guard let lead = answer.actions.first, lead != nil, !actions.isEmpty else { return nil }
            return Intent(name: answer.name, data: actions[0].inputOverride ?? data, actions: actions, isExact: answer.exact)
        }

        private struct Resolver {
            let order: Order, data: String, origin: Origin, sentence: Sentence, tools: [String: AnyTool]

            /// Certain that this is the data, whatever it looks like.
            var clear: Bool { origin == .marked || origin == .block || origin == .below(points: true) }

            /// Plain words on the same line can be the data of an unmistakable instruction ("sha256 hello world"), unless
            /// they read as the rest of a sentence about it ("sha256 is slow", "hash passwords with bcrypt").
            var words: Bool {
                if clear { return true }
                if origin == .below(points: false) { return true }
                guard !data.contains("\n"), !readsOn else { return false }
                let parts = data.split(whereSeparator: \.isWhitespace)
                guard let first = parts.first?.lowercased(), let last = parts.last?.lowercased() else { return false }
                // "Argon2 memory above 1 GiB is not supported here": a statement, not something to hash. "md5 of …" says what is meant.
                let counted = order.verb == .count && order.isSure && (sentence.source.contains(" in \(data)") || sentence.source.contains(" of \(data)"))
                if !(order.linked && order.isSure), !counted, parts.count > 2 {
                    if parts.contains(where: { ["is", "are", "was", "were", "not", "isn't", "aren't", "need", "needs"].contains($0.lowercased()) }) || parts.count > 3 && data.hasSuffix(".") { return false }
                }
                func object(_ w: String) -> Bool { Order.notData.contains(w) || w.hasSuffix("s") && Order.notData.contains(String(w.dropLast())) }
                // "base64 encoding is not encryption"
                if parts.count > 2, ["is", "are", "was", "were", "isn't", "aren't", "should", "must", "has", "have"].contains(parts[1].lowercased()) { return false }
                // "count the words in to be or not to be"
                if counted { return !object(last) }
                return !Order.goesOn.contains(first) && !object(last) && (parts.count <= 12 || order.linked)
            }

            /// "Can you send me the hash of *the build when you get a minute? Thanks!*": the rest of a message to someone,
            /// and not a piece of text. Polite words make that likely; so does a job that is also everyday English.
            private var readsOn: Bool {
                if data.range(of: "[?!] +\\S|[.] +[A-Z]", options: .regularExpression) != nil { return true }
                guard sentence.isPolite || !order.isSure else { return false }
                let parts = data.lowercased().split(whereSeparator: { $0.isWhitespace || $0 == "," }).map { $0.trimmingCharacters(in: .punctuationCharacters).replacingOccurrences(of: "’", with: "'") }
                let turns: Set<String> = ["when", "if", "before", "after", "because", "until", "once", "while", "so", "since", "unless", "as", "that", "which", "by", "can", "could"]
                let people: Set<String> = ["you", "you're", "you've", "we", "we're", "i", "i'm", "they", "he", "she", "it", "it's", "our", "my", "your", "the"]
                if parts.count >= 3, zip(parts, parts.dropFirst()).contains(where: { turns.contains($0) && people.contains($1) }) { return true }
                guard let first = parts.first, ["the", "our", "my", "your", "that", "those", "these", "a", "an"].contains(first) else { return false }
                return parts.dropFirst().prefix(4).contains { Self.things.contains($0) || $0.hasSuffix("s") && Self.things.contains(String($0.dropLast())) }
            }
            /// What people send each other and ask each other about.
            private static let things: Set<String> = ["build", "release", "installer", "archive", "file", "folder", "image", "video", "photo", "picture", "logo", "icon", "invoice", "report", "page", "template", "tag", "heading", "quote", "ticket", "box", "server", "repo", "branch", "commit", "app", "website", "site",
                                                      "database", "document", "doc", "spreadsheet", "backup", "binary", "package", "artifact", "download", "attachment", "email", "message", "wiki", "deck", "slide", "log", "result", "response", "payload", "zip", "dmg", "pdf", "iso"]

            func detected(_ id: String, atLeast: Double = 0.3) -> DetectionScore? {
                guard let tool = tools[id] else { return nil }
                return DetectionEngine.detect(data, tools: [tool], minimumConfidence: atLeast).best?.score
            }
            func act(_ id: String, _ options: OptionValues = [:], input: String? = nil, _ title: String, _ headline: String, confidence: Double = 0.97) -> Action? {
                SmartBox.requested(tools[id], options, input: input ?? data, title: title, headline: headline, reason: "You asked for it: runs on \(quoted)", confidence: confidence)
            }
            var quoted: String { SmartBox.quote(data) }
            private var bracketed: Bool { "{[<".contains(data.first ?? " ") }

            func answer() -> Answer? {
                if order.verb == .qr || order.verb == .barcode { return code() }
                if order.algorithm != nil || order.hmac { return hash() }
                // "a url slug", "title": a style. "slug" beside "uppercase" would be two; the last one said counts.
                if order.style != nil { return style() }
                if order.line != nil, !order.sortKeys { return lines() }
                switch order.verb {
                case .hash: return hash()
                case .count: return count()
                case .escape, .unescape: return escape()
                case .extract(let id):
                    guard words, tools[id] != nil else { return nil }
                    let said = ["script.extract-emails": "Email addresses found", "script.strip-ansi": "Without ANSI codes"][id] ?? "Wrapped at 80 columns"
                    return Answer(name: "extract", actions: [act(id, [:], tools[id]?.name ?? "", said)])
                case .preview: return preview()
                case .optimize: return detected("svg.optimize").flatMap { _ in Answer(name: "svg", actions: [act("svg.optimize", [:], "Optimise SVG", "Optimised SVG")]) }
                case .decompress: return compress()
                case .compress: return detected("json.format") != nil && order.target == nil && order.mentioned != ["gzip"] ? tidy("minify") : compress()
                case .decode: return decode()
                case .encode: return encode()
                case .minify where order.target == nil: return tidy("minify")
                case .format where order.target == nil: return tidy("format")
                case .validate: return tidy("validate")
                case .repair: return repair()
                default: break
                }
                if order.sortKeys { return tidy("format") }
                if let target = order.target { return convert(to: target) }
                if order.source.map(Resolver.codecs.keys.contains) == true { return decode() }
                if order.question || order.verb == .explain { return explain() }
                // "base64 hello": the codec alone means encode, unless the data already is that.
                if let type = order.mentioned.first, order.mentioned.count == 1 {
                    // "typescript interface for {…}", "token eyJ…": the noun alone says what to do with data that fits it.
                    if order.verb == nil, Self.types[type] != nil, bracketed { return convert(to: type) }
                    if let reader = Self.readers[type], detected(reader.tool, atLeast: 0.7) != nil { return explain() }
                }
                if ["gzip", "brotli"].contains(order.mentioned.first), order.mentioned.count == 1 { return compress() }
                if order.mentioned == ["base64"] { return detected("base64.text", atLeast: 0.7).map { _ in decode() } ?? encode() }
                return nil
            }

            // MARK: Codes

            private func code() -> Answer? {
                let one = !data.contains(where: \.isWhitespace)
                // "barcode scanner", "qr code for the event": words, not something to put in a code.
                let first = data.split(separator: " ").first?.lowercased() ?? ""
                guard words, clear || (one ? data.contains { !$0.isLetter } || order.linked : order.linked && !["the", "a", "an", "my", "our", "this", "your"].contains(first)) else { return nil }
                guard order.verb == .barcode else {
                    return Answer(name: "tool", actions: [act("qr.code", order.target == "svg" ? ["format": .string("svg")] : [:], "QR code", "QR code for \(quoted)")])
                }
                let said = sentence.words.map(\.text)
                let digits = data.compactMap(\.wholeNumberValue)
                var kind = ["code39", "pdf417", "aztec", "ean13", "ean8", "upca"].first(where: said.contains) ?? "code128"
                if !said.contains("code128"), kind == "code128", digits.count == data.count {
                    // The last digit is a checksum; with a wrong one the EAN symbologies refuse the number.
                    let sum = digits.dropLast().reversed().enumerated().reduce(0) { $0 + $1.element * ($1.offset % 2 == 0 ? 3 : 1) }
                    if [8, 12, 13].contains(digits.count), (10 - sum % 10) % 10 == digits.last { kind = [8: "ean8", 12: "upca"][digits.count] ?? "ean13" }
                }
                return Answer(name: "tool", actions: [act("barcode", kind == "code128" ? [:] : ["symbology": .string(kind)], "Barcode", "Barcode for \(quoted)")])
            }

            // MARK: Hashes

            private func hash() -> Answer? {
                // "ECDSA with SHA-256" names two things; "hash hello with sha256" says to.
                guard words, !order.algorithmApart || order.verb == .hash, order.verb != .validate else { return nil }
                // "bcrypt and md5": two tools, and only one of them would answer.
                guard order.algorithms.count < 2 || order.algorithms.allSatisfy({ SmartBox.Intent.algorithms[$0] != nil }) else { return nil }
                if let slow = ["bcrypt": "bcrypt", "scrypt": "scrypt", "argon2id": "Argon2id"][order.algorithm ?? ""], let algorithm = order.algorithm {
                    var options: OptionValues = ["algorithm": .string(algorithm)]
                    if algorithm == "bcrypt", let cost = order.cost { guard (4...16).contains(cost) else { return nil }; options["cost"] = .int(cost) }
                    let other = algorithm == "bcrypt" ? "argon2id" : "bcrypt"
                    return Answer(name: "password", actions: [act("password.hash", options, slow, "\(slow) hash of \(quoted)"),
                                                              act("password.hash", ["algorithm": .string(other)], other == "bcrypt" ? "bcrypt instead" : "Argon2id instead", "\(other == "bcrypt" ? "bcrypt" : "Argon2id") hash of \(quoted)", confidence: 0.9)])
                }
                var options: OptionValues = [:]
                // "sha256 and base64 of hello" are two answers from two tools; "base64 sha256 of hello" is one, in Base64.
                let other = order.mentioned.filter { $0 != "hex" && $0 != "text" }
                if !other.isEmpty, order.target == nil {
                    guard other == ["base64"], !sentence.words.contains(where: { $0.text == "and" }) else { return nil }
                    options["encoding"] = .string("base64")
                }
                if order.target == "base64" || order.target == "base64url" { options["encoding"] = .string(order.target ?? "") }
                if order.style == "upper" { options["uppercase"] = .bool(true) }
                if order.hmac || order.secret != nil {
                    // An HMAC needs its key; without one it would be a hash of the empty key.
                    guard let mark = order.secret, let at = Int(mark.dropFirst()), sentence.words.indices.contains(at) else { return nil }
                    options["hmac"] = .bool(true); options["key"] = .string(sentence.typed(at))
                }
                guard let algorithm = order.algorithm ?? (order.hmac ? "sha256" : nil), let name = SmartBox.Intent.algorithms[algorithm] else {
                    // "hash browns for breakfast": the bare word needs one token, or data that is marked.
                    guard clear || origin == .below(points: false) || order.linked || !data.contains(" ") else { return nil }
                    return Answer(name: "hash", actions: [act("hash.generate", options, "All hashes", "Hashes of \(quoted)"), act("hash.generate", options.merging(["algorithm": .string("sha256")]) { $1 }, "SHA-256 only", "SHA-256 of \(quoted)", confidence: 0.9)], exact: false)
                }
                let isKeyed = options["hmac"] != nil
                if let both = SmartBox.hashes(order.algorithms, isKeyed: isKeyed, tools: tools) {
                    var made = act("hash.generate", options, "Hashes", "\(isKeyed ? "HMAC " : "")\(both.names) of \(quoted)")
                    made?.answerFact = both.fact
                    return Answer(name: "hash", actions: [made])
                }
                options["algorithm"] = .string(algorithm)
                let kind = options["hmac"] == nil ? name : "HMAC-\(name)"
                var all = options; all["algorithm"] = nil
                return Answer(name: "hash", actions: [act("hash.generate", options, kind, "\(kind) of \(quoted)"), options["hmac"] == nil ? act("hash.generate", all, "All hashes", "Hashes of \(quoted)", confidence: 0.9) : nil])
            }

            // MARK: Text

            private static let styles: [String: String] = ["upper": "UPPERCASE", "lower": "lowercase", "camel": "camelCase", "pascal": "PascalCase", "snake": "snake_case", "kebab": "kebab-case", "constant": "CONSTANT_CASE", "title": "Title Case",
                                                           "sentence": "Sentence case", "dot": "dot.case", "path": "path/case", "header": "Header-Case", "swap": "sWAP cASE", "slug": "url-slug"]
            private static let styled: [String: String] = ["upper": "Uppercase", "lower": "Lowercase", "slug": "URL slug", "title": "Title Case", "sentence": "Sentence case"]
            private func style() -> Answer? {
                guard let style = order.style, words, order.isSure || clear || origin == .below(points: false) || style == "slug" && order.linked else { return nil }
                let name = Self.styles[style] ?? style
                return Answer(name: "case", actions: [act("text.case", ["target": .string(style)], name, Self.styled[style] ?? name)])
            }

            private func count() -> Answer? {
                guard words, order.isSure || clear || origin == .below(points: false) else { return nil }
                // The first thing named is the one to count: "how many words in …".
                let units: [String: (row: String, name: String)] = ["word": ("Words", "Words"), "words": ("Words", "Words"), "wordcount": ("Words", "Words"), "character": ("Characters (", "Characters"), "char": ("Characters (", "Characters"),
                                                                    "long": ("Characters (", "Characters"), "length": ("Characters (", "Characters"), "letter": ("Letters", "Letters"), "letters": ("Letters", "Letters"),
                                                                    "line": ("Lines", "Lines"), "lines": ("Lines", "Lines"), "byte": ("UTF-8 bytes", "Bytes"), "bytes": ("UTF-8 bytes", "Bytes")]
                let unit = sentence.words.lazy.filter { !$0.isData }.compactMap { units[$0.text] }.first
                var found = act("string.inspect", [:], "Count", unit.map { "\($0.name) in \(quoted)" } ?? "Counts for \(quoted)")
                found?.answerFact = unit?.row
                return Answer(name: "count", actions: [found])
            }

            private func lines() -> Answer? {
                // "Merge the window code", a blank line, a paragraph: a commit message. The lines are below, not beside.
                guard let line = order.line, origin != .inline || !data.contains("\n") || order.points else { return nil }
                var options = order.options
                options["indent"] = nil
                options["operation"] = .string(line)
                var text = data
                let separators: [String: String] = [",": ", ", ";": "; ", "|": " | "]
                if line == "split" {
                    guard let d = order.delimiter, data.contains(d), clear || origin == .below(points: false) || words && order.linked else { return nil }
                    options["delimiter"] = .string(d)
                    return Answer(name: "lines", actions: [act("text.lines", options, "Split", "Split into lines")])
                }
                if line == "join" {
                    guard data.contains("\n") else { return nil }
                    let d = order.delimiter ?? ","
                    options["delimiter"] = .string(separators[d] ?? d)
                } else {
                    // The tool works on lines. A list on one line ("sort: pear, apple") becomes one first.
                    if !data.contains("\n") {
                        let items = data.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                        guard clear || order.isSure || order.points, items.count > 1 else { return line == "trim" && clear ? Answer(name: "lines", actions: [act("text.lines", options, "Trim lines", "Trimmed")]) : nil }
                        text = items.joined(separator: "\n")
                    }
                    guard clear || origin == .below(points: false) || order.isSure || order.points else { return nil }
                    if line != "sort" { options["sortMode"] = nil } else if options["sortMode"] == .string("alpha") { options["sortMode"] = nil }
                }
                let said: [String: (String, String)] = ["sort": ("Sort lines", "Sorted lines"), "dedupe": ("Remove duplicate lines", "Without duplicate lines"), "reverse": ("Reverse lines", "Lines in reverse"), "shuffle": ("Shuffle lines", "Shuffled lines"), "trim": ("Trim lines", "Trimmed lines"),
                                                        "removeEmpty": ("Remove empty lines", "Without empty lines"), "number": ("Number lines", "Numbered lines"), "join": ("Join lines", "Joined lines")]
                let (title, headline) = said[line] ?? ("Lines", "Lines")
                let how = [OptionValue.string("alphaDesc"): ", Z to A", .string("numeric"): ", by number", .string("length"): ", by length", .string("numericDesc"): ", largest first", .string("lengthDesc"): ", longest first"][options["sortMode"] ?? .bool(false)] ?? ""
                let other = line == "sort" ? act("text.lines", ["operation": .string("dedupe")], input: text, "Remove duplicate lines", "Without duplicate lines", confidence: 0.9) : nil
                return Answer(name: "lines", actions: [act("text.lines", options, input: text, title, headline + how), other])
            }

            private static let languages: [String: String] = ["json": "JSON", "swift": "Swift", "javascript": "JavaScript", "typescript": "JavaScript", "python": "Python", "go": "Go", "java": "Java", "kotlin": "Java", "csharp": "C#", "sql": "SQL", "shell": "the shell", "powershell": "PowerShell", "regex": "regex", "csv": "CSV", "html": "HTML", "xml": "XML", "yaml": "YAML", "php": "PHP"]
            private func escape() -> Answer? {
                let undo = order.verb == .unescape
                let mode: OptionValues = ["mode": .string(undo ? "unescape" : "escape")]
                guard let l = order.target ?? order.mentioned.first ?? order.source else {
                    // No language named, so the text says which: &lt; is HTML, %20 a URL, and a tag is to be shown as text.
                    if undo, words, data.range(of: "&(#\\d+|#[xX][0-9a-fA-F]+|[A-Za-z]\\w*);", options: .regularExpression) != nil { return codec("entities", "decode") }
                    if undo, words, data.range(of: "%[0-9A-Fa-f]{2}", options: .regularExpression) != nil, !data.contains("\\") { return codec("url", "decode") }
                    if !undo, clear || origin == .below(points: false), data.range(of: "^<[/!A-Za-z][^>]*>", options: .regularExpression) != nil { return codec("entities", "encode") }
                    if undo, !clear, origin == .inline, !data.contains("\\") { return nil }
                    guard clear || origin == .below(points: false) || undo && words else { return nil }
                    return Answer(name: "encode", actions: [act("text.backslash", mode, undo ? "Unescape" : "Escape", undo ? "Unescaped" : "Escaped")])
                }
                guard words else { return nil }
                if l == "entities" || l == "html", order.target == nil { return codec("entities", undo ? "decode" : "encode") }
                if l == "url" || l == "unicode" { return codec(l, undo ? "decode" : "encode") }
                guard let name = Self.languages[l] else { return nil }
                let id = ["typescript": "javascript", "kotlin": "java", "csharp": "java"][l] ?? l
                // Escaped text, as it was asked for. A literal, with the quotation marks around it, has to be said.
                var how = mode
                how["language"] = .string(id)
                if !undo, tools["string.escape"]?.optionFields.contains(where: { $0.key == "quotes" }) == true, l != "html", sentence.source.prefix(120).firstMatch(of: /(?i)\b(?:literal|quoted|in (?:double |single )?quotes|with quotes)\b/) == nil { how["quotes"] = .bool(false) }
                return Answer(name: "encode", actions: [act("string.escape", how, "\(undo ? "Unescape" : "Escape") \(name)", "\(undo ? "Unescaped from" : "Escaped for") \(name)")])
            }

            // MARK: Encoders

            static let codecs: [String: (tool: String, name: String, options: OptionValues)] = [
                "base64": ("base64.text", "Base64", [:]), "base64url": ("base64.text", "URL-safe Base64", ["variant": .string("url")]), "url": ("url.encode", "URL", [:]), "hex": ("hex.text", "Hex", [:]), "binary": ("hex.text", "Binary", ["format": .string("binary")]),
                "base32": ("base32.text", "Base32", [:]), "base58": ("base58.text", "Base58", [:]), "base85": ("base85.text", "Base85", [:]), "entities": ("html.entities", "HTML entities", [:]), "unicode": ("unicode.escape", "Unicode escapes", [:]),
                "punycode": ("punycode.idn", "Punycode", [:]), "qp": ("quoted.printable", "Quoted-Printable", [:]), "msgpack": ("binary.decode", "MessagePack", ["format": .string("msgpack")]), "cbor": ("binary.decode", "CBOR", ["format": .string("cbor")]),
                "protobuf": ("binary.decode", "Protobuf", ["format": .string("protobuf")]),
            ]
            private func codec(_ name: String, _ mode: String) -> Answer? {
                guard let c = Self.codecs[name] else { return nil }
                if mode == "decode", !clear {
                    // Encoded text is one word (percent-encoding and entities may not be): "decode base64 messages in python" is a sentence.
                    let spaced = ["url", "entities", "qp", "hex", "binary", "unicode"].contains(name)
                    guard detected(c.tool) != nil || (spaced ? words && data.contains { "%&=\\\\0123456789".contains($0) } : !data.contains(" ") && words) else { return nil }
                }
                guard mode == "decode" || words else { return nil }
                // "hex of 101 in binary" is about a number and its bases. Where the rule for those cannot tell what is meant, the
                // letters "hex of 101" are not it either.
                if name == "hex" || name == "binary", mode == "encode", !clear, data.contains(where: \.isNumber), data.range(of: "\\b(hex|binary|octal|decimal|base)\\b", options: [.regularExpression, .caseInsensitive]) != nil { return nil }
                // "25 and 30 in hex", "red and blue in hex": the numbers and the colours are meant, not their letters.
                if name == "hex" || name == "binary", mode == "encode", !clear, case let parts = data.split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init).filter({ $0.lowercased() != "and" && $0 != "&" }), parts.count > 1,
                   parts.allSatisfy({ UInt64($0) != nil }) || parts.allSatisfy({ SmartBox.Kit.isColour($0, tools: tools) }) { return nil }
                if name == "msgpack" || name == "cbor" || name == "protobuf", mode == "encode", !bracketed { return nil }
                let title = "\(c.name) \(mode)"
                let headline = mode == "decode" ? "Decoded \(c.name)" : name == "url" ? "URL encoded" : name == "entities" ? "Escaped as HTML entities" : name == "unicode" ? "Unicode escapes" : "\(quoted) in \(name == "hex" || name == "binary" ? c.name.lowercased() : c.name)"
                return Answer(name: "encode", actions: [act(c.tool, c.options.merging(["mode": .string(mode)]) { $1 }, title, headline)])
            }

            private func encode() -> Answer? {
                if let name = order.target ?? order.mentioned.first(where: { Self.codecs[$0] != nil || $0 == "html" || $0 == "gzip" || $0 == "brotli" }) {
                    if ["gzip", "brotli", "deflate", "zlib"].contains(name) { return compress() }
                    return codec(name == "html" ? "entities" : name, "encode")
                }
                guard order.mentioned.isEmpty, clear || origin == .below(points: false) else { return nil }
                return Answer(name: "encode", actions: [act("base64.text", ["mode": .string("encode")], "Base64 encode", "\(quoted) in Base64"), act("url.encode", ["mode": .string("encode")], "URL encode", "URL encoded", confidence: 0.9)], exact: false)
            }

            private func decode() -> Answer? {
                let name = order.source ?? order.mentioned.first ?? (order.target == "text" ? nil : order.target)
                if let name {
                    if ["gzip", "brotli", "deflate", "zlib"].contains(name) { return compress() }
                    if Self.codecs[name] != nil || name == "html" { return codec(name == "html" ? "entities" : name, "decode") }
                    return explain()
                }
                // "decode <something>": what it is says how. Nothing recognisable, no instruction.
                let decoders = tools.values.filter { $0.io.input == .text && !$0.sideEffects && choices(of: $0, "mode").contains("decode") }
                if let best = DetectionEngine.detect(data, tools: decoders).best {
                    var options = best.score.options
                    options["mode"] = .string("decode")
                    let known = Self.codecs.values.first { $0.tool == best.tool.id && $0.options.isEmpty }?.name
                    return Answer(name: "encode", actions: [act(best.tool.id, options, "\(best.tool.name) · Decode", best.tool.id == "jwt.debug" ? "Decoded token" : "Decoded \(known ?? best.tool.name)")])
                }
                // Too short to be recognised by its look, but it ends as only Base64 does.
                if !data.contains(where: \.isWhitespace), data.hasSuffix("="), data.count % 4 == 0, Data(base64Encoded: data) != nil { return codec("base64", "decode") }
                return nil
            }

            private func compress() -> Answer? {
                let undo = order.verb == .decompress || order.verb == .decode || order.source != nil
                let named = (order.target ?? order.source ?? order.mentioned.first { ["gzip", "brotli", "deflate", "zlib"].contains($0) }) ?? "gzip"
                guard ["gzip", "brotli", "deflate", "zlib"].contains(named), Set(order.mentioned).subtracting([named]).isEmpty || undo else { return nil }
                if undo {
                    guard clear || detected("compress.text") != nil || !data.contains(where: \.isWhitespace) && data.contains(where: { !$0.isLetter }) else { return nil }
                    var options: OptionValues = ["mode": .string("decompress"), "algorithm": .string(named == "gzip" ? "auto" : named)]
                    if data.allSatisfy(\.isHexDigit) { options["wrap"] = .string("hex") }
                    return Answer(name: "compress", actions: [act("compress.text", options, "Decompress", "Decompressed")])
                }
                guard words, clear || origin == .below(points: false) || order.mentioned.contains(named) || order.target == named else { return nil }
                let name = ["gzip": "gzip", "brotli": "Brotli"][named] ?? named
                return Answer(name: "compress", actions: [act("compress.text", ["mode": .string("compress"), "algorithm": .string(named)], "Compress", "Compressed with \(name)")])
            }

            // MARK: Documents

            private static let formatters: [String: (tool: String, name: String)] = [
                "json": ("json.format", "JSON"), "json5": ("json.format", "JSON"), "yaml": ("yaml.format", "YAML"), "toml": ("toml.format", "TOML"), "xml": ("xml.format", "XML"), "html": ("html.format", "HTML"), "css": ("css.format", "CSS"), "scss": ("scss.format", "SCSS"), "less": ("less.format", "LESS"),
                "sql": ("sql.format", "SQL"), "javascript": ("js.format", "JavaScript"), "typescript": ("ts.format", "TypeScript"), "graphql": ("graphql.format", "GraphQL"), "erb": ("erb.format", "ERB"), "svg": ("svg.optimize", "SVG"),
            ]
            private func tidy(_ mode: String) -> Answer? {
                var id: String, name: String
                if let f = (order.mentioned.first ?? order.source).flatMap({ Self.formatters[$0] }) {
                    (id, name) = f
                    // "format json: the plan" has no JSON in it. A mistake in the JSON is another matter: its formatter shows where.
                    guard detected(id) != nil || (["json.format", "xml.format", "html.format", "svg.optimize"].contains(id) ? bracketed : false) || clear && origin != .block && (data.contains("\n") || data.contains { ":={}<>;(".contains($0) } || mode == "validate")
                        // Asked whether it is valid YAML, "no, and here is why" is an answer: it need not look like YAML.
                        || mode == "validate" && origin == .below(points: false) else { return nil }
                } else {
                    guard order.mentioned.isEmpty, order.source == nil else { return nil }
                    var best: (tool: String, name: String, confidence: Double)?
                    for f in Self.formatters.values where f.tool != "svg.optimize" {
                        guard let found = detected(f.tool)?.confidence else { continue }
                        if best == nil || found > best!.confidence || found == best!.confidence && f.tool < best!.tool { best = (f.tool, f.name, found) } // swiftlint:disable:this force_unwrapping
                    }
                    guard let tool = best.map({ (tool: $0.tool, name: $0.name) }) ?? (looksLikeBrokenJSON(data) ? (tool: "json.format", name: "JSON") : nil) else { return nil }
                    // Two keys and colons look like YAML; so does prose with a colon in it. Without "this" it takes a real document.
                    guard clear || (detected(tool.tool)?.confidence ?? 1) >= 0.5 else { return nil }
                    (id, name) = tool
                }
                guard let tool = tools[id] else { return nil }
                var options: OptionValues = [:]
                let modes = choices(of: tool, "mode")
                if modes.contains(mode) { options["mode"] = .string(mode) }
                else if mode == "minify" { guard id == "sql.format" else { return nil }; options["minify"] = .bool(true) }
                else if mode == "validate" { options = [:] }
                if order.mentioned.contains("json5") { options["inputMode"] = .string("json5") }
                var order = order
                // "with tabs" cuts lines in a list, and indents a document.
                if order.delimiter == "\t", order.options["indent"] == nil { order.options["indent"] = .string("tab") }
                if let indent = order.options["indent"], choices(of: tool, "indent").contains(indent.stringValue) { options["indent"] = indent }
                if order.sortKeys { guard tool.optionFields.contains(where: { $0.key == "sortKeys" }) else { return nil }; options["sortKeys"] = .bool(true) }
                let headline = order.sortKeys ? "\(name) with sorted keys" : mode == "minify" ? "Minified \(name)" : mode == "validate" ? "\(name) check" : "Formatted \(name)"
                let title = order.sortKeys ? "Sort keys" : "\(mode.capitalized) \(name)"
                // JSON that needs mending: show the mistake, and offer the repair beside it.
                func said(_ a: Action?) -> Action? {
                    // "with 3 spaces", where the tool knows 2 and 4.
                    guard var a, mode == "format", let indent = order.options["indent"]?.stringValue, options["indent"] == nil else { return a }
                    a.unmet = indent == "tab" ? "tabs" : "\(indent) spaces"
                    return a
                }
                let fix = id == "json.format" && detected(id, atLeast: 0.8) == nil && looksLikeBrokenJSON(data) ? mended(confidence: mode == "validate" ? 0.9 : 0.98) : nil
                return Answer(name: "mode:\(mode)", actions: mode == "validate" || fix == nil ? [said(act(id, options, title, headline)), fix] : [fix, said(act(id, options, title, headline))])
            }

            /// "What's wrong with this?" is answered by what was mended, and where.
            private func mended(confidence: Double = 0.97) -> Action? {
                var found = act("json.format", ["inputMode": .string("repair")], "Repair JSON", "Repaired JSON", confidence: confidence)
                if data.utf8.count <= 1_000_000, let summary = JSONRepair.repair(data)?.summary { found?.reason = summary }
                return found
            }

            private func repair() -> Answer? {
                guard order.mentioned.isEmpty || order.mentioned.contains("json"), looksLikeBrokenJSON(data) else { return nil }
                return Answer(name: "mode:repair", actions: [mended()])
            }

            private func preview() -> Answer? {
                let ids: [(String, String, String)] = [("markdown", "markdown.preview", "Markdown preview"), ("html", "html.preview", "HTML preview"), ("workflow", "gha.visualize", "Workflow diagram"), ("k8s", "k8s.visualize", "Kubernetes diagram")]
                if let named = order.mentioned.first, let p = ids.first(where: { $0.0 == named }) {
                    guard clear || detected(p.1) != nil || named == "html" && bracketed else { return nil }
                    return Answer(name: "preview", actions: [act(p.1, [:], p.2, p.2)])
                }
                guard order.mentioned.isEmpty, let best = ids.compactMap({ p in detected(p.1, atLeast: 0.4).map { (p, $0.confidence) } }).max(by: { $0.1 < $1.1 })?.0 else { return bracketed && detected("html.format") != nil ? Answer(name: "preview", actions: [act("html.preview", [:], "HTML preview", "HTML preview")]) : nil }
                return Answer(name: "preview", actions: [act(best.1, [:], best.2, best.2)])
            }

            // MARK: Conversions

            private static let targets: [String: (suffix: String, name: String)] = ["json": ("json", "JSON"), "yaml": ("yaml", "YAML"), "csv": ("csv", "CSV"), "toml": ("toml", "TOML"), "xml": ("xml", "XML"), "plist": ("plist", "Property List"), "php": ("php", "PHP array"),
                                                                                  "query": ("query", "a query string"), "html": ("html", "HTML"), "markdown": ("md", "Markdown")]
            private static let types: [String: String] = ["typescript": "TypeScript", "swift": "Swift", "go": "Go", "kotlin": "Kotlin", "rust": "Rust", "python": "Python", "pydantic": "Pydantic", "csharp": "C#", "java": "Java", "jsonschema": "JSON Schema"]

            private func convert(to target: String) -> Answer? {
                let source = order.source ?? order.mentioned.first
                func done(_ id: String, _ options: OptionValues, _ name: String) -> Answer? {
                    Answer(name: "convert:\(target)", actions: [act(id, options, "To \(name)", "Converted to \(name)")])
                }
                if target == "text" { return source != nil || order.verb != nil ? decode() : nil }
                if data.hasPrefix("curl "), let t = ["swift": "Swift", "python": "Python", "fetch": "fetch", "javascript": "fetch", "typescript": "fetch", "axios": "axios", "go": "Go", "rust": "Rust", "php": "PHP", "ruby": "Ruby"][target] {
                    return done("curl.to-code", ["target": .string(["javascript", "typescript"].contains(target) ? "fetch" : target)], t)
                }
                if target == "curl" { return detected("code.to-curl") != nil || clear ? done("code.to-curl", [:], "curl") : nil }
                if data.contains("<svg") {
                    if target == "swiftui" || target == "jsx" { return done("svg.to-code", ["target": .string(target == "jsx" ? "react" : "swiftui")], target == "jsx" ? "React" : "SwiftUI") }
                    if target == "css" { return done("svg.to-css", [:], "CSS") }
                }
                if target == "jsx" { return bracketed ? done("html.to-jsx", [:], "JSX") : nil }
                if source == "env" || detected("env.inspect") != nil, let out = ["json": "json", "docker": "docker", "compose": "compose", "shell": "shell", "k8s": "k8s"][target] {
                    guard detected("env.inspect") != nil || clear && data.contains("=") else { return nil }
                    return done("env.inspect", ["output": .string(out)], ["json": "JSON", "docker": "Docker flags", "compose": "Compose", "shell": "shell exports", "k8s": "a Kubernetes secret"][out] ?? out)
                }
                if target == "mdtable" || target == "markdown" && !bracketed, detected("convert.json-csv") != nil { return done("convert.json-csv", ["direction": .string("csv2json"), "rows": .string("markdown")], "a Markdown table") }
                if target == "mdtable" { return bracketed ? done("script.json-to-markdown-table", [:], "a Markdown table") : nil }
                if let name = Self.types[target] {
                    guard bracketed, detected("json.format") != nil || clear else { return nil }
                    return done("json.to-code", ["language": .string(target)], name)
                }
                if let t = Self.targets[target] {
                    // "url encoded" text as JSON is a query string; YAML that is already YAML needs formatting, not converting.
                    let from = source.flatMap { Self.targets[$0]?.suffix ?? ($0 == "url" ? "query" : nil) }
                    let suffix = "2" + t.suffix
                    if let a = byWayOfJSON(to: t.suffix, name: t.name, from: from) { return Answer(name: "convert:\(target)", actions: [a]) }
                    var pick: (AnyTool, String)?
                    if let from {
                        if from == t.suffix { return target == "json" || target == "yaml" ? tidy("format") : nil }
                        pick = tools.values.sorted { $0.id < $1.id }.lazy.compactMap { tool in choices(of: tool, "direction").first { $0 == from + suffix }.map { (tool, $0) } }.first
                        // Said to be CSV, looks like CSV or is marked as data.
                        guard clear || recognised(as: from) else { return nil }
                    } else {
                        guard source == nil, let found = converter(for: data, to: t.suffix, tools: tools) else { return nil }
                        let read = String(found.1.dropLast(suffix.count))
                        guard recognised(as: read) || clear && !["json", "csv"].contains(read) || clear && data.contains("\n") && read == "csv" else { return nil }
                        // A lone word "is" YAML and Markdown. It takes more than that, unless it was marked as data.
                        pick = found
                    }
                    guard let pick else { return nil }
                    return done(pick.0.id, ["direction": .string(pick.1)], t.name)
                }
                if let c = Self.codecs[target] {
                    // "convert 1010 from binary to hex" is a number and never gets here.
                    if let source, Self.codecs[source] != nil { return nil }
                    // "what does aGk= say in base64" asks what is inside.
                    if order.question, detected(c.tool, atLeast: 0.7)?.options["mode"] == .string("decode") { return codec(target, "decode") }
                    return codec(target, "encode")
                }
                if ["gzip", "brotli", "deflate", "zlib"].contains(target) { return compress() }
                return nil
            }

            /// "this toml as yaml": no tool goes there directly, and two do by way of JSON.
            private func byWayOfJSON(to suffix: String, name: String, from: String?) -> Action? {
                guard suffix != "json", from != suffix, detected("json.format", atLeast: 0.7) == nil, let (first, direction) = Intent.converter(for: data, to: "json", tools: tools), direction.hasSuffix("2json") else { return nil }
                let read = String(direction.dropLast(5))
                guard ["yaml", "toml", "xml", "csv", "plist"].contains(read), read != suffix, from == nil || from == read, recognised(as: read),
                      !tools.values.contains(where: { Intent.choices(of: $0, "direction").contains(read + "2" + suffix) }),
                      let second = tools.values.filter({ Intent.choices(of: $0, "direction").contains("json2" + suffix) }).min(by: { $0.id < $1.id }) else { return nil }
                let options: OptionValues = ["direction": .string(direction)], then: OptionValues = ["direction": .string("json2" + suffix)]
                return Action(key: SmartBox.key(first.id, options) + ">" + second.id, tool: first, options: options, then: Step(tool: second, options: then), inputOverride: data, opensTool: false,
                              title: "To \(name)", detail: nil, reason: "By way of JSON", confidence: 0.97, learned: 0, headline: "Converted to \(name)")
            }

            /// Whether the data looks like the format a converter reads.
            private func recognised(as format: String) -> Bool {
                switch format {
                case "json": return detected("json.format") != nil && bracketed
                case "yaml": return detected("yaml.format") != nil || data.contains(": ") && data.contains("\n")
                case "csv": return data.contains("\n") && data.contains(where: { ",;\t|".contains($0) })
                case "toml": return detected("toml.format") != nil || data.contains(" = ") || data.contains("\n") && data.contains("=")
                case "xml", "plist", "html": return data.hasPrefix("<")
                case "md": return detected("markdown.preview") != nil || data.hasPrefix("#") || data.hasPrefix("- ") || data.contains("**") || data.contains("](")
                case "query": return data.contains("=") && !data.contains(" ")
                case "php": return data.hasPrefix("[") || data.lowercased().hasPrefix("array(")
                default: return false
                }
            }

            // MARK: Questions

            /// Type of data → the tool that takes it apart, and what its answer is called.
            private static let readers: [String: (tool: String, options: OptionValues, headline: String)] = [
                "jwt": ("jwt.debug", [:], "Decoded token"), "cert": ("cert.x509", [:], "Certificate details"), "url": ("url.parse", [:], "Parts of the URL"), "useragent": ("useragent.parse", [:], "Browser and system"), "uuid": ("id.generate", ["mode": .string("decode")], "What the ID says"),
                "sshkey": ("ssh.fingerprint", [:], "SSH key fingerprint"), "env": ("env.inspect", ["output": .string("values")], "Variables"), "csv": ("csv.viewer", [:], "Table"), "cron": ("cron.parse", [:], "Cron schedule"), "timestamp": ("time.unix", [:], "Date & time"), "colour": ("color.convert", [:], "Colour"), "query": ("convert.json-query", ["direction": .string("query2json")], "Query parameters"),
                "k8s": ("k8s.visualize", [:], "Kubernetes diagram"), "workflow": ("gha.visualize", [:], "Workflow diagram"),
            ]
            private func explain() -> Answer? {
                if let type = order.mentioned.first ?? order.source {
                    if let r = Self.readers[type] {
                        // Named and marked is enough; otherwise it has to look like one.
                        guard detected(r.tool) != nil || clear || type == "uuid" && data.count >= 20 && !data.contains(" ") else { return nil }
                        return Answer(name: "tool", actions: [act(r.tool, r.options, tools[r.tool]?.name ?? "", r.headline)])
                    }
                    if Self.formatters[type] != nil { return tidy("format") }
                    if Self.codecs[type] != nil { return order.verb == .explain ? codec(type, "decode") : nil }
                    return nil
                }
                // "what is this: …", "explain …": whatever the data is recognised as, when that is beyond doubt.
                let usable = tools.values.filter { $0.io.input == .text && !$0.sideEffects && $0.kind == .native }.sorted { $0.id < $1.id }
                guard data.utf8.count <= 64_000, let best = DetectionEngine.detect(data, tools: usable, minimumConfidence: 0.6).best else { return nil }
                return Answer(name: "tool", actions: [act(best.tool.id, best.score.options, best.tool.name, Self.readers.values.first { $0.tool == best.tool.id }?.headline ?? best.score.reason)], exact: false)
            }
        }

        // MARK: Two texts

        /// "compare these two", then two documents; `diff "a" and "b"`; `does "abc" match /a.c/`.
        private static func comparison(_ s: Sentence, tools: [String: AnyTool]) -> Intent? {
            var i = 0, said = false
            let list = comparing
            while i < s.words.count, let m = list.match(s.words, at: i) { said = said || m.meaning; i += m.length }
            guard said else { return nil }
            if i == s.words.count, s.body == nil { return emptyComparison(s, tools: tools) }
            var pair: (String, String)?
            if i == s.words.count, let body = s.body, !s.truncated {
                pair = halves(String(s.source[body]))
            } else if i < s.words.count, s.words[i].isData || s.words[max(0, i - 1)].colon {
                // `diff "a" and "b"`: two quoted pieces with only joining words around them.
                let quoted = s.words[i...].filter(\.isData)
                let rest = s.words[i...].filter { !$0.isData }
                if quoted.count == 2, rest.allSatisfy({ ["and", "with", "to", "vs", "against", "or", "versus"].contains($0.text) }) {
                    func text(_ w: Word) -> String { String(s.source[w.core]) }
                    pair = (text(quoted[quoted.startIndex]), text(quoted[quoted.index(before: quoted.endIndex)]))
                } else { pair = halves(String(s.source[s.words[i].range.lowerBound...])) }
            }
            guard let pair, !pair.0.isEmpty, !pair.1.isEmpty else { return nil }
            let json = [pair.0, pair.1].allSatisfy { t in ["{", "["].contains(t.first) && (try? JSONSerialization.jsonObject(with: Data(t.utf8))) != nil }
            // "Text diff: folds and navigation", a blank line, a paragraph: a commit message.
            if i < s.words.count, s.bodyIsApart, !json { return nil }
            let short = !pair.0.contains("\n") && !pair.1.contains("\n")
            let options: OptionValues = json ? ["granularity": .string("json")] : short ? ["granularity": .string("word")] : [:]
            let headline = json ? "Two JSON documents compared" : short && pair.0.count + pair.1.count < 24 ? "\(quote(pair.0)) and \(quote(pair.1)) compared" : "Two texts compared"
            guard let a = requested(tools["text.diff"], options, input: pair.0, title: "Compare", headline: headline, reason: "Side by side, with the differences marked", confidence: 0.97, opens: true, second: pair.1) else { return nil }
            return Intent(name: "compare", data: pair.0, actions: [a])
        }
        /// "compare two json files", and nothing to compare yet: the tool, waiting for both. Only where it is said what kind of
        /// thing is compared. "difference" alone may be on its way to anything.
        private static func emptyComparison(_ s: Sentence, tools: [String: AnyTool]) -> Intent? {
            let things = ["text", "texts", "string", "strings", "file", "files", "document", "documents", "list", "lists", "snippet", "snippets", "object", "objects", "sentence", "sentences", "json", "yaml", "xml", "sql", "blocks", "words", "lines"]
            let said = Set(s.words.map(\.text))
            guard !said.isDisjoint(with: things) else { return nil }
            let format = ["json", "yaml", "xml", "sql"].first(where: said.contains)?.uppercased()
            guard let a = requested(tools["text.diff"], [:], input: nil, title: "Compare", headline: format.map { "Compare two \($0) documents" } ?? "Compare two texts",
                                    reason: "Paste one after the other", confidence: 0.97, opens: true) else { return nil }
            return Intent(name: "compare", data: "", actions: [a])
        }
        static let comparing = Lexicon<Bool>([
            ("compare|diff", true), ("difference|differences|diff between", true), ("difference|differences", true), ("word|words|lines|sentences|names|values|phrases", false), ("what changed here?", true), ("what changed between|in", true), ("what is different between|in|here?", true), ("find|show|see|spot|give|get|me|what|are|is|the|a|these|this|two|2|text|texts|files|file|documents|versions|version|strings|json|yaml|xml|sql|lists|snippets|objects|blocks|of|between|following|both|and|see|how|differ", false),
        ])

        /// Splits a text into the two things it holds: at a line that only divides, or where the first of two JSON documents
        /// ends, or simply its two lines.
        static func halves(_ text: String) -> (String, String)? {
            guard text.utf8.count <= 2_000_000 else { return nil }
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let lines = t.split(separator: "\n", omittingEmptySubsequences: false)
            let dividers = lines.indices.filter { i in
                let l = lines[i].trimmingCharacters(in: .whitespaces).lowercased()
                return i > 0 && i < lines.count - 1 && (["vs", "vs.", "and", "with", "to", "versus"].contains(l) || l.count >= 3 && Set(l).count == 1 && "-=*_~#".contains(l.first ?? " "))
            }
            func trimmed(_ part: ArraySlice<Substring>) -> String { part.joined(separator: "\n").trimmingCharacters(in: .newlines) }
            if dividers.count == 1 { return (trimmed(lines[..<dividers[0]]), trimmed(lines[(dividers[0] + 1)...])) }
            if let first = t.first, "{[".contains(first), let end = endOfJSON(t) {
                var rest = t[end...].trimmingCharacters(in: .whitespacesAndNewlines)
                for w in ["and ", "vs ", "with ", "to ", ","] where rest.lowercased().hasPrefix(w) { rest = String(rest.dropFirst(w.count)).trimmingCharacters(in: .whitespacesAndNewlines) }
                if let next = rest.first, "{[".contains(next) { return (String(t[..<end]), rest) }
            }
            let filled = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            if filled.count == 2 { return (String(filled[0]), String(filled[1])) }
            // Two paragraphs, and nothing else apart.
            let blocks = t.components(separatedBy: "\n\n").filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            return blocks.count == 2 ? (blocks[0], blocks[1].trimmingCharacters(in: .newlines)) : nil
        }

        private static func endOfJSON(_ s: String) -> String.Index? {
            var depth = 0, inString = false, escaped = false
            for i in s.utf8.indices {
                let c = s.utf8[i]
                if escaped { escaped = false; continue }
                if inString { if c == UInt8(ascii: "\\") { escaped = true } else if c == UInt8(ascii: "\"") { inString = false }; continue }
                switch c {
                case UInt8(ascii: "\""): inString = true
                case UInt8(ascii: "{"), UInt8(ascii: "["): depth += 1
                case UInt8(ascii: "}"), UInt8(ascii: "]"): depth -= 1; if depth == 0 { return s.utf8.index(after: i) }
                default: break
                }
            }
            return nil
        }


        /// The converter with a "…2<target>" direction that best recognises `data`, and that direction.
        static func converter(for data: String, to target: String, tools: [String: AnyTool]) -> (AnyTool, String)? {
            let suffix = "2" + target
            let candidates = tools.values.compactMap { tool -> (AnyTool, String)? in
                guard tool.io.input == .text, let direction = choices(of: tool, "direction").first(where: { $0.hasSuffix(suffix) }) else { return nil }
                return (tool, direction)
            }.sorted { $0.0.id < $1.0.id }
            guard candidates.count > 1 else { return candidates.first }
            // a=1&b=2 is a query string; as YAML it would be one long word.
            if data.range(of: #"^\??[^\s=&]+=[^\s&]*(&[^\s=&]+=[^\s&]*)*$"#, options: .regularExpression) != nil,
               let query = candidates.first(where: { $0.1 == "query" + suffix }) { return query }
            // Several sources convert to this target (YAML, CSV, TOML, XML → JSON): the data says which.
            let sources = ["yaml": "yaml.format", "toml": "toml.format", "xml": "xml.format", "csv": "csv.viewer", "json": "json.format",
                           "md": "markdown.preview", "html": "html.format"]
            let probes = candidates.compactMap { c -> AnyTool? in
                let source = String(c.1.dropLast(suffix.count))
                return sources[source].flatMap { tools[$0] }
            }
            if let best = DetectionEngine.detect(data, tools: probes).best,
               let source = sources.first(where: { $0.value == best.tool.id })?.key,
               let match = candidates.first(where: { $0.1 == source + suffix }) {
                return match
            }
            return candidates.first { $0.1 == "yaml" + suffix } ?? candidates.first
        }

        static func choices(of tool: AnyTool, _ key: String) -> [String] {
            guard let field = tool.optionFields.first(where: { $0.key == key }) else { return [] }
            switch field.kind {
            case .segmented(let c), .picker(let c): return c.map(\.value)
            default: return []
            }
        }
    }

    /// "jwt eyJ…", "qr https://example.com", "cron */5 * * * *": a tool's name, then the data for it. Counted only when
    /// what follows is data (recognised as such, or one token that is not a plain word), so "time flies" stays prose.
    static func namedTool(_ trimmed: String, tools: [AnyTool], rest plainRest: (String) -> Analysis?) -> (action: Action, data: String, otherwise: [Action])? {
        guard let space = trimmed.firstIndex(where: { $0 == " " || $0 == "\n" || $0 == ":" }) else { return nil }
        let word = trimmed[..<space].lowercased()
        var data = trimmed[trimmed.index(after: space)...].trimmingCharacters(in: .whitespacesAndNewlines)
        if data.hasPrefix(":") { data = String(data.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines) }
        guard word.count >= 2, word.count <= 14, word.allSatisfy({ $0.isLetter || $0.isNumber }), !data.isEmpty, !fillerWords.contains(word), word != "code" else { return nil }
        let usable = tools.filter { $0.io.input == .text && !$0.sideEffects && $0.kind == .native }
        guard let tool = ToolRegistry.search(word, in: usable, limit: 1).first,
              tool.id.lowercased().hasPrefix(word + ".")
                || tool.name.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains(Substring(word)) else { return nil }
        let reading = plainRest(data)
        let oneToken = !data.contains(where: \.isWhitespace) && data.contains(where: { !$0.isLetter })
        guard reading?.kind == .data || oneToken else { return nil }
        let same = reading?.actions.first { $0.tool.id == tool.id && $0.then == nil }
        let options = same?.options ?? [:]
        let preview = data.count > 28 ? data.prefix(28).replacingOccurrences(of: "\n", with: " ") + "…" : data.replacingOccurrences(of: "\n", with: " ")
        let action = Action(key: key(tool.id, options), tool: tool, options: options, then: nil, inputOverride: data, opensTool: false,
                            title: tool.name, detail: modeLabel(tool, options), reason: "You named the tool: runs on “\(preview)”", confidence: 0.96, learned: 0,
                            headline: headlines[tool.id] ?? "\(tool.name): \(quote(data))")
        return (action, data, reading?.kind == .data ? reading?.actions ?? [] : [])
    }

    /// What the answer is called when a tool is named in front of its data ("jwt eyJ…").
    private static let headlines: [String: String] = [
        "jwt.debug": "Decoded token", "cron.parse": "Cron schedule", "url.parse": "Parts of the URL", "cert.x509": "Certificate details", "useragent.parse": "Browser and system",
        "json.format": "Formatted JSON", "yaml.format": "Formatted YAML", "xml.format": "Formatted XML", "html.format": "Formatted HTML", "sql.format": "Formatted SQL", "css.format": "Formatted CSS", "color.convert": "Colour", "time.unix": "Date and time",
    ]

    /// Filler in a request ("convert this to yaml please"): dropped before searching tools by name.
    static let fillerWords: Set<String> = ["convert", "this", "that", "it", "to", "into", "as", "a", "an", "the", "please", "me", "my", "make",
                                           "turn", "from", "of", "in", "for", "with", "and", "how", "do", "i", "can", "you", "give", "get", "show",
                                           "want", "need", "some", "text", "string", "data", "file"]

    /// Tools matching a phrase. The whole phrase first; if that finds nothing, its meaningful words, with tools that
    /// match more of them first ("convert this to yaml" → YAML ⇄ JSON, YAML Formatter).
    static func searchTools(_ phrase: String, in tools: [AnyTool], limit: Int) -> [AnyTool] {
        let whole = ToolRegistry.search(phrase, in: tools, limit: limit)
        if !whole.isEmpty { return whole }
        // What a tool is for says more than one word of its name. Two words have to say it, so that prose does not turn into a
        // tool search.
        let meant = ToolFinder.plainly(phrase, in: tools).filter { $0.known >= 2 }.prefix(limit).map(\.tool)
        if !meant.isEmpty { return meant }
        let all = phrase.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        // "convert … to yaml", "json to csv": a converter is wanted more than a formatter.
        let wantsConversion = !Set(all).isDisjoint(with: ["convert", "to", "into", "as", "from", "turn"])
        let words = Set(phrase.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 2 && !fillerWords.contains($0) })
        guard !words.isEmpty else { return [] }
        // Whole words of the tool's name only (no fuzzy matching), so ordinary prose does not turn into a tool search.
        var hits: [String: (tool: AnyTool, count: Int, order: Int)] = [:]
        for (order, tool) in tools.enumerated() {
            let nameWords = Set(tool.name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
            let count = words.intersection(nameWords).count
            if count > 0 { hits[tool.id] = (tool, count * 2 + (wantsConversion && tool.category == .convert ? 1 : 0), order) }
        }
        return hits.values.sorted { $0.count != $1.count ? $0.count > $1.count : $0.order < $1.order }.prefix(limit).map(\.tool)
    }
}

// MARK: - The words of an instruction

extension SmartBox {

    /// What an instruction says, gathered word by word: a verb, formats and the roles they play, and details.
    struct Order: Sendable {
        enum Verb: Sendable, Equatable { case convert, format, minify, validate, repair, hash, encode, decode, escape, unescape, compress, decompress, count, preview, explain, qr, barcode, optimize, extract(String) }
        enum Role: Sendable { case to, from, with, `in`, `for`, of }
        enum Part: Sendable {
            case verb(Verb), format(String), style(String, sure: Bool), algorithm(String), line(String, sure: Bool)
            case role(Role), article, this, noun, filler, question, ending
            case set(String, OptionValue), key, cost, hmac, sortKeys, delimiter(String), everyday(Verb)
        }

        var verb: Verb?
        var source: String?, target: String?, mentioned: [String] = []
        var style: String?, algorithm: String?, line: String?
        /// "md5 and sha256": every one that was named.
        var algorithms: [String] = []
        var options: OptionValues = [:]
        var sortKeys = false, hmac = false, secret: String?, cost: Int?, delimiter: String?
        /// "this", "these", "the following": there is data somewhere, and this is about it.
        var points = false
        var question = false
        /// The last word read leads into the data ("words *in* …", "md5 *of* …").
        var linked = false
        /// Said in a way that is not also everyday English ("snake case", "sha256"), so plain words can be its data.
        var isSure = false
        /// The algorithm came after "with" and no one said to hash.
        var algorithmApart = false
        private var verbs: [String] = []
        private var role: Role?
        private var last: Last = .start
        private enum Last: Sendable { case start, article, this, format, noun, other }
        private var meanings = 0

        /// The different things it says to do.
        var jobs: Set<String> {
            var out = Set(verbs)
            if let line { out.insert("line:" + line) }
            if let style { out.insert("style:" + style) }
            if algorithm != nil { out.insert("hash:" + (algorithm ?? "")); out.remove("hash") }
            if let target { out.insert("to:" + target) }
            if sortKeys { out.insert("keys") }
            return out
        }
        /// More than one tool run can do. Doing only one of them, without a word about the other, is the worst answer.
        func isTorn(on data: some StringProtocol) -> Bool { !Self.goTogether(jobs, isBlock: data.first { !$0.isWhitespace }.map { "{[".contains($0) } ?? false) }

        static func goTogether(_ jobs: Set<String>, isBlock: Bool) -> Bool {
            guard jobs.count > 1 else { return true }
            var kinds = Set(jobs.map { $0.hasPrefix("to:") ? "to" : $0 })
            // Layout, a check and a repair are one run of a formatter.
            if !kinds.isDisjoint(with: ["format", "minify", "keys", "repair"]) { kinds.remove("validate") }
            if kinds.contains("repair") || kinds.contains("keys") || kinds.contains("minify") { kinds.remove("format") }
            if kinds.count <= 1 { return true }
            if kinds == ["keys", "minify"] { return true }
            // "decode this and give me yaml": what is inside is one step, YAML another.
            if kinds.contains("decode"), !jobs.isDisjoint(with: ["to:yaml", "to:xml", "to:csv", "to:toml", "to:plist"]) { return false }
            // "decode to text", "escape for json", "format as json"
            if kinds.count == 2, kinds.contains("to"), !kinds.contains(where: { $0.hasPrefix("line:") || $0 == "keys" || $0 == "minify" || $0 == "count" }) { return true }
            return kinds == ["to", "minify"] && jobs.contains("to:json") && isBlock
        }

        var onlyNames: Bool { verb == nil && target == nil && source == nil && style == nil && algorithm == nil && line == nil && !question }
        var isEmpty: Bool { meanings == 0 }
        var canEnd: Bool {
            guard meanings > 0, last != .article else { return false }
            switch role {
            case .to?, .from?, .with?: return false
            default: return true
            }
        }
        /// Only one word, and one that starts ordinary lines too ("sort", "title", "format").
        var isEverydayWord: Bool { meanings == 1 && !isSure && !points }

        /// Reads the phrase at `i`. Nil when it is not part of an instruction, here.
        mutating func read(_ w: [Word], at i: Int, closing: Bool = false) -> Int? {
            guard let m = Self.parts.match(w, at: i) else {
                // "with 4 spaces"
                if let n = w[i].number, i + 1 < w.count {
                    if ["space", "spaces"].contains(w[i + 1].text), [2, 4].contains(n) {
                        options["indent"] = .string(String(n)); role = nil; last = .other
                        return i + 2 < w.count && ["indent", "indentation", "indents"].contains(w[i + 2].text) ? 3 : 2
                    }
                    if ["round", "rounds"].contains(w[i + 1].text) { cost = n; role = nil; last = .other; return 2 }
                }
                return nil
            }
            let before = role
            var length = m.length
            linked = false
            switch m.meaning {
            case .verb(let v): if v == .decode && verb == .encode || v == .encode && verb == .decode { return nil }; setVerb(v); isSure = isSure || v != .convert && v != .explain && v != .preview; role = nil; last = .other
            case .everyday(let v):
                // "undo the url encoding on …": what is undone, not a second job.
                if v == .encode && verb == .decode {
                    guard w[i].text == "encoding", last == .format else { return nil }
                    last = .noun; role = nil
                    return i + 1 < w.count && w[i + 1].text == "on" ? 2 : 1
                }; setVerb(v); role = nil; last = .other
            case .format(let f):
                meanings += 1
                switch before {
                // "for url in items": code.
                case .for? where verb == nil && !question: return nil
                case .to?, .in?, .for?: if target == nil { target = f } else { return nil }
                case .from?: source = f
                // "make this yaml", and not "make this yaml prettier".
                case nil where last == .this && target == nil && i > 1 && ["make", "turn"].contains(w[i - 2].text) && i + length == w.count: target = f
                default: mentioned.append(f)
                }
                role = nil; last = .format
            case .style(let s, let sure): guard style == nil || style == s else { return nil }; meanings += 1; style = s; isSure = isSure || sure || before == .to; role = nil; last = .other
            case .algorithm(let a):
                let goesOn = i > 0 && (["and", "&", "plus"].contains(w[i - 1].text) || Self.parts.match(w, at: i - 1).map { if case .algorithm = $0.meaning { $0.length == 1 } else { false } } == true)
                guard algorithm == nil || algorithms.contains(a) || goesOn, verb != .validate else { return nil }
                if !algorithms.contains(a) { algorithms.append(a) }
                algorithmApart = before == .with || algorithmApart; meanings += 1; algorithm = algorithm ?? a; isSure = true; role = nil; last = .other
            case .line(let l, let sure):
                // "sort" then "unique": two jobs, one tool run. Leave it.
                guard line == nil || line == l else { return nil }
                meanings += 1; line = l; isSure = isSure || sure; role = nil; last = .other
            case .role(let r):
                guard last != .article else { return nil }
                role = r; linked = r == .in || r == .for || r == .of; last = .other
            case .article: last = .article
            case .this: points = true; last = .this; if before == .in || before == .for || before == .of || before == .from || before == .with { role = nil }
            case .noun:
                // "uppercase data science": a bare noun is the data itself, unless something points at it or it ends the instruction.
                let plain = (before == .to || before == .in) && ["text", "string", "ascii", "utf8", "utf-8", "plain"].contains(w[i].text)
                guard plain || [.article, .this, .format, .noun].contains(last) || w[i].colon || i + length == w.count else { return nil }
                last = .noun
                // "hex to text", "base64 as plain text": the plain side of a codec.
                if plain { target = "text"; role = nil } else if before != .to { role = nil }
            // "md5 is broken" goes on as a sentence; "make it look nice" is still an instruction.
            case .filler: if meanings > 0, !closing, !["me", "and", "then", "be", "look", "please"].contains(w[i].text) { return nil }
            case .question: guard meanings == 0 || closing else { return nil }; question = true; meanings += 1; last = .other
            case .ending: guard question || verb == .explain else { return nil }; last = .other; role = nil
            // "by length descending", "largest number first"
            case .set("sortMode", .string("alphaDesc")) where options["sortMode"] == .string("length") || options["sortMode"] == .string("numeric"): options["sortMode"] = options["sortMode"] == .string("length") ? .string("lengthDesc") : .string("numericDesc"); role = nil; last = .other
            case .set(let k, let v): options[k] = v; role = nil; last = .other
            case .sortKeys: sortKeys = true; meanings += 1; isSure = true; role = nil; last = .other
            case .hmac: hmac = true; meanings += 1; isSure = true; role = nil; last = .other
            case .delimiter(let d): delimiter = d; role = nil; last = .other
            case .cost:
                guard i + length < w.count, let n = w[i + length].number else { return nil }
                cost = n; length += 1; role = nil; last = .other
            case .key:
                guard i + length < w.count else { return nil }
                secret = "\u{1}\(i + length)"; length += 1; role = nil; last = .other
            }
            return length
        }
        private mutating func setVerb(_ v: Verb) {
            meanings += 1
            if v != .convert, v != .explain, v != .preview { verbs.append(String(describing: v)) }
            // "base64 encode", "convert … minified": the more exact word wins over "convert" and "what is".
            if verb == nil || verb == .convert || verb == .explain || verb == .preview || v != .convert && v != .explain && v != .preview { verb = v }
        }

        /// Words a trailing part can start with: "… to yaml", "… with sha256", "… alphabetically".
        static let trailing: Set<String> = ["to", "into", "as", "in", "from", "with", "using", "via", "for", "by", "on", "alphabetically", "numerically", "ascending", "descending", "ignoring", "be", "mean", "means", "look", "contain", "contains",
                                            "say", "expire", "decode", "backwards", "and", "minified", "formatted", "encoded", "decoded", "look"]
        /// Last words that show the "data" is really the object of a sentence: "hash passwords with bcrypt", "switch names to title case".
        static let notData: Set<String> = ["password", "token", "tokens", "files", "file", "urls", "url", "names", "values", "value", "key", "keys", "id", "ids", "user", "input", "inputs", "string", "strings", "headers", "header", "fields", "field", "columns", "column",
                                           "everything", "output", "outputs", "data", "payload", "payloads", "code", "codes", "config", "configs", "params", "parameters", "arguments", "messages", "responses", "requests", "response", "request", "titles", "labels", "variables", "functions", "email", "slug", "html", "css",
                                           "tests", "docs", "imports", "characters", "character", "images", "content", "method", "methods", "function", "class", "classes", "errors", "error", "support", "library", "digest", "secret", "address", "timestamp", "date", "identifier",
                                           "hash", "hashes", "salt", "image", "bytes", "stream", "text", "alphabet", "words", "json", "yaml", "xml", "parameter"]
        static let startsSentence: Set<String> = ["rename", "move", "migrate", "switch", "update", "change", "went", "we", "i", "it", "they", "he", "she", "you", "welcome", "go", "going", "back", "use", "used", "uses", "moved", "switched", "renamed", "changed", "converted", "return", "returns", "write", "writes",
                                                  "wrote", "set", "add", "added", "adds", "fix", "fixed", "fixes", "remove", "removed", "written", "saved", "save", "stored", "store", "is", "are", "was", "the", "this", "that", "there", "port", "ported", "due", "according", "compared", "up", "down", "need", "needs", "how", "why", "exported", "export", "import", "imported",
                                                  "print", "printed", "translate", "translated", "send", "sent", "found", "see", "seen", "look", "based", "support", "supports", "allow", "allows", "error", "warning", "info", "debug", "failed", "copy", "paste", "invalid"]
        /// Words no one starts data with, but a sentence about the subject goes on with: "md5 *is* broken".
        static let goesOn: Set<String> = ["look", "like", "is", "are", "was", "were", "be", "been", "has", "have", "had", "should", "must", "will", "would", "can", "cannot", "can't", "could", "may", "might", "does", "doesn't", "did", "do", "don't", "not", "isn't", "won't", "and", "or", "but", "vs", "when", "if", "because", "that", "which", "who", "than", "then",
                                          "mismatch", "mismatched", "failed", "fails", "failing", "failure", "error", "errors", "support", "collision", "collisions", "library", "function", "functions", "algorithm", "looks", "seems", "matters", "works", "worked", "only", "before", "after", "instead", "with", "to", "from", "at", "by", "on", "in", "into", "over", "also", "changed", "changes",
                                          "tool", "tools", "reader", "scanner", "generator", "strings", "files", "values", "names", "letters", "digests", "sums", "tables", "table", "headers", "urls"]

        static let parts = Lexicon<Part>([actionWords, roleWords, styleWords, lineWords, hashWords, formatWords, typeWords].flatMap { $0 })

        // What to do
        private static let actionWords: [(String, Part)] = [
            ("convert|change|turn|transform|translate|switch|rewrite|transcode|put|express|export", .verb(.convert)), ("i want", .filler),
            ("prettify|beautify|pretty-print|prettyprint|reformat|reindent|unminify", .verb(.format)), ("pretty print|printed", .verb(.format)), ("format|pretty|indent|formatted|readable|indented|tidy|nicer|prettier|neat|neater", .everyday(.format)), ("tidy|clean up", .everyday(.format)), ("more readable|legible", .everyday(.format)), ("human? readable|human-readable", .everyday(.format)), ("nicely formatted", .everyday(.format)), ("nice and? pretty|readable?", .everyday(.format)),
            ("minify|minified", .verb(.minify)), ("compact|shrink|squash|condense|smaller|shorter|compacted", .everyday(.minify)), ("remove|strip all? the? whitespace from?", .verb(.minify)), ("on|in|into|onto? a|1? single? line", .everyday(.minify)), ("as small as possible", .everyday(.minify)),
            ("lint", .verb(.validate)), ("check|see if|whether", .everyday(.validate)), ("is|are valid|correct|ok|invalid|broken", .everyday(.validate)), ("validate|check|verify|valid|correct|invalid", .everyday(.validate)), ("syntax check", .everyday(.validate)), ("well formed|well-formed", .everyday(.validate)),
            ("fix|repair|mend", .everyday(.repair)), ("what is wrong with|in", .everyday(.repair)),
            ("hash|hashed|checksum|digest", .everyday(.hash)), ("hash|checksum|digest value|sum|checksum|hash", .everyday(.hash)), ("fingerprint", .format("sshkey")),
            ("encode|encoded|encoding", .everyday(.encode)), ("decode|decoded|undo|unencode|decoding", .verb(.decode)), ("escape|escaped", .everyday(.escape)), ("unescape|unescaped", .verb(.unescape)),
            ("compress|zip", .everyday(.compress)), ("decompress|uncompress|unzip|inflate", .verb(.decompress)), ("gunzip|ungzip", .verb(.decompress)), ("optimize|clean", .everyday(.optimize)),
            ("explain|parse|inspect|describe|analyze|examine|identify|debug|read|dissect|unpack|view|summarize", .verb(.explain)), ("break down", .verb(.explain)), ("look at", .verb(.explain)), ("tell me about", .verb(.explain)), ("tell me what", .question),
            ("preview|render|visualize|draw|display|diagram", .verb(.preview)),
            ("count the? word|words|character|char|letter|letters|lines|byte in|of?", .verb(.count)), ("word|character|char|letter|line|byte count of|in|for?", .verb(.count)), ("wordcount", .verb(.count)), ("how many words|character|char|letters|lines|byte are|is? there? in", .verb(.count)), ("number of words|character|letters|lines in", .verb(.count)),
            ("how many words|character|char|letters|lines|byte", .verb(.count)), ("length of", .verb(.count)), ("how many words|character|char|letters|lines|byte is|are", .verb(.count)), ("how long is", .everyday(.count)), ("count", .everyday(.count)),
            ("qr code|codes?", .everyday(.qr)), ("barcode", .everyday(.barcode)), ("code128|code39|ean13|ean8|upca|pdf417 barcode|code?", .everyday(.barcode)), ("aztec code", .everyday(.barcode)),
            ("extract|find|get|pull|list out? the? all? the? email address? from|in", .verb(.extract("script.extract-emails"))), ("strip|remove the? ansi codes|colour|escapes|sequences? from?", .verb(.extract("script.strip-ansi"))), ("wrap at 80 columns|characters|character?", .verb(.extract("script.wrap-80"))),
        ]
        // Roles
        private static let roleWords: [(String, Part)] = [
            ("to|into|as", .role(.to)), ("from", .role(.from)), ("out of", .role(.from)), ("with|using|via|by", .role(.with)), ("in", .role(.in)), ("for", .role(.for)), ("of|inside", .role(.of)),
            ("the|a|an|my|our|some", .article), ("this|these|that|those|it|below|them", .this), ("the? following", .this), ("this|these here", .this), ("the? above|below", .this), ("this|the one", .this), ("these|the two", .this),
            ("text|string|strings|word|words|value|content|contents|data|document|doc|file|snippet|code|block|list|line|lines|item|items|message|object|array|input|sentence|phrase|title|output|table|request|command|statement|statements|query|body|response|payload|blob|column|columns|row|entries|entry|values|expression|bit|thing|stuff|things|markup|source|template|title|heading", .noun),
            ("let me|us", .filler), ("make|get|give|show|see|return|output|print|write|create|generate|produce|send|calculate|compute|run|do|have me|us?", .filler), ("me|us|be|look|so|and|then|like|is|are|all|become|please|would", .filler), ("look like", .filler), ("with|containing|saying the? text|word|words|content|message", .role(.of)),
            ("what|is|are|does|do", .question), ("what is|are|would|does|do", .question), ("when does|did|will", .question), ("whats", .question),
            ("mean|means|say|says|contain|contains|expire|expires|expired|inside|do|have|look|tell", .ending), ("decode to", .ending),
        ]
        // Case
        private static let styleWords: [(String, Part)] = [
            ("capitalize", .style("title", sure: true)), ("uppercase", .style("upper", sure: true)), ("lowercase", .style("lower", sure: true)), ("camelcase", .style("camel", sure: true)), ("pascalcase", .style("pascal", sure: true)), ("snakecase", .style("snake", sure: true)), ("kebabcase", .style("kebab", sure: true)),
            ("constantcase", .style("constant", sure: true)), ("titlecase", .style("title", sure: true)), ("sentencecase", .style("sentence", sure: true)), ("dotcase", .style("dot", sure: true)), ("pathcase", .style("path", sure: true)), ("headercase", .style("header", sure: true)), ("swapcase", .style("swap", sure: true)),
            ("slugify", .style("slug", sure: true)), ("a? url? slug", .style("slug", sure: false)), ("url-slug|slugified", .style("slug", sure: true)), ("upper|capitals|caps", .style("upper", sure: false)), ("capital letters", .style("upper", sure: true)), ("lower", .style("lower", sure: false)), ("camel", .style("camel", sure: false)), ("pascal", .style("pascal", sure: false)),
            ("snake", .style("snake", sure: false)), ("kebab", .style("kebab", sure: false)), ("title", .style("title", sure: false)), ("capitalize", .style("title", sure: false)), ("constant|screaming", .style("constant", sure: false)),
        ]
        // Lines
        private static let lineWords: [(String, Part)] = [
            ("sort|order", .line("sort", sure: false)), ("sort|order the? lines", .line("sort", sure: true)), ("alphabetize", .line("sort", sure: true)), ("sorted", .line("sort", sure: false)),
            ("dedupe|dedup|uniq|deduplicate|de-duplicate", .line("dedupe", sure: true)), ("unique", .line("dedupe", sure: false)), ("unique lines|items|entries", .line("dedupe", sure: true)), ("remove|delete|drop|strip|filter|eliminate out? the? any? all? duplicate line|lines|row|entries|items|values|words? from|in?", .line("dedupe", sure: true)), ("get rid of the? any? all? duplicate lines|row|entries|items? from|in?", .line("dedupe", sure: true)),
            ("reverse", .line("reverse", sure: false)), ("reverse the? lines|order", .line("reverse", sure: true)), ("reverse the order of", .line("reverse", sure: true)), ("flip|invert the? order|lines of?", .line("reverse", sure: true)), ("flip|invert these|this lines|list", .line("reverse", sure: true)), ("shuffle|randomize", .line("shuffle", sure: false)), ("shuffle|randomize the? lines|order", .line("shuffle", sure: true)), ("trim", .line("trim", sure: false)), ("trim the? lines|whitespace|spaces from|in?", .line("trim", sure: true)),
            ("strip|remove the? trailing|leading|extra whitespace|spaces from|in?", .line("trim", sure: true)), ("remove|delete|strip|drop the? any? all? empty|blank lines from|in?", .line("removeEmpty", sure: true)), ("number the|these|each|every|all? lines|line", .line("number", sure: true)), ("add line number|numbers to?", .line("number", sure: true)),
            ("join|combine|merge", .line("join", sure: false)), ("join|combine|merge the|these? lines", .line("join", sure: true)), ("comma separated|separated-list", .line("join", sure: true)), ("comma-separated", .line("join", sure: true)), ("split", .line("split", sure: false)),
            ("with|by|on|at|using? a|the? comma|commas", .delimiter(",")), ("with|by|on|at|using a? space|spaces", .delimiter(" ")), ("with|by|on|at|using? a|the? semicolon|semicolons", .delimiter(";")), ("with|by|on|at|using? a|the? pipe|pipes", .delimiter("|")), ("with|by|on|at|using? a|the? tab|tabs", .delimiter("\t")),
            ("alphabetically|ascending", .set("sortMode", .string("alpha"))), ("a to z", .set("sortMode", .string("alpha"))), ("in|into alphabetical|alphabetic order", .line("sort", sure: true)), ("in ascending order", .set("sortMode", .string("alpha"))), ("descending", .set("sortMode", .string("alphaDesc"))), ("in? reverse|descending alphabetical? order", .set("sortMode", .string("alphaDesc"))), ("z to a", .set("sortMode", .string("alphaDesc"))),
            ("numerically", .set("sortMode", .string("numeric"))), ("by number|value|size", .set("sortMode", .string("numeric"))), ("in numerical|numeric order", .set("sortMode", .string("numeric"))), ("by length", .set("sortMode", .string("length"))), ("naturally", .set("sortMode", .string("natural"))), ("ignoring|ignore case", .set("caseInsensitive", .bool(true))), ("case sensitive", .set("caseInsensitive", .bool(false))),
            ("sort|order|alphabetize the? keys of|in|for?", .sortKeys), ("sort by key|keys", .sortKeys), ("with? sorted keys", .sortKeys), ("with? the? keys|key sorted|alphabetical|alphabetically|ordered", .sortKeys), ("with? the? keys sorted alphabetically", .sortKeys), ("with? the? keys in alphabetical? order", .sortKeys), ("keys|key a-z", .sortKeys),
            ("indented? with|using|by tab|tabs", .set("indent", .string("tab"))), ("with|using tab|tabs indentation|indent", .set("indent", .string("tab"))), ("tab|tabs indentation|indented", .set("indent", .string("tab"))),
        ]
        // Hashes
        private static let hashWords: [(String, Part)] = [
            ("md5", .algorithm("md5")), ("sha1", .algorithm("sha1")), ("sha256", .algorithm("sha256")), ("sha384", .algorithm("sha384")), ("sha512", .algorithm("sha512")), ("sha3-256|sha3", .algorithm("sha3_256")), ("sha3-512", .algorithm("sha3_512")), ("keccak256|keccak", .algorithm("keccak256")), ("blake3", .algorithm("blake3")), ("blake2b|blake2", .algorithm("blake2b")), ("blake2s", .algorithm("blake2s")),
            ("crc32|crc", .algorithm("crc32")), ("adler32", .algorithm("adler32")), ("bcrypt", .algorithm("bcrypt")), ("scrypt", .algorithm("scrypt")), ("argon2|argon2id", .algorithm("argon2id")), ("hmac", .hmac), ("with|and|using the? a? hmac? key|secret", .key), ("with? a? cost of?", .cost), ("work factor", .cost),
        ]
        // Formats
        private static let formatWords: [(String, Part)] = [
            ("json", .format("json")), ("yaml", .format("yaml")), ("csv", .format("csv")), ("toml", .format("toml")), ("xml", .format("xml")), ("plist", .format("plist")), ("php array?", .format("php")), ("querystring", .format("query")), ("html", .format("html")), ("markdown", .format("markdown")),
            ("a? markdown table", .format("mdtable")), ("json5|jsonc", .format("json5")), ("jsonl|ndjson", .format("json")), ("css", .format("css")), ("scss|sass", .format("scss")), ("less", .format("less")), ("sql", .format("sql")), ("javascript", .format("javascript")), ("graphql", .format("graphql")), ("erb", .format("erb")), ("svg", .format("svg")),
            ("base64", .format("base64")), ("url|uri|percent", .format("url")), ("urlsafe base64", .format("base64url")), ("base64url", .format("base64url")), ("hex", .format("hex")), ("binary", .format("binary")), ("base32", .format("base32")), ("base58", .format("base58")), ("base85|ascii85", .format("base85")),
            ("html? entities", .format("entities")), ("unicode escapes?", .format("unicode")), ("punycode|idn", .format("punycode")), ("quoted printable", .format("qp")), ("quoted-printable", .format("qp")), ("gzip|gzipped", .format("gzip")), ("brotli", .format("brotli")), ("deflate", .format("deflate")), ("zlib", .format("zlib")), ("msgpack|messagepack", .format("msgpack")), ("cbor", .format("cbor")), ("protobuf", .format("protobuf")),
        ]
        // Code to turn data into, and kinds of data that have a tool of their own
        private static let typeWords: [(String, Part)] = [
            ("plain? text|string|ascii|utf8|utf-8", .noun), ("typescript interface|interfaces|type|types?", .format("typescript")), ("swift struct|structs|type|types|code|class?", .format("swift")), ("go struct|structs|type|types|code?", .format("go")), ("kotlin class|classes|code?", .format("kotlin")), ("kotlin data class|classes", .format("kotlin")), ("rust struct|structs|type|types|code?", .format("rust")), ("python code|dataclass|dataclasses|class|classes|requests?", .format("python")), ("pydantic model|models?", .format("pydantic")),
            ("csharp class|classes|code?", .format("csharp")), ("java class|classes|record|records|pojo|code?", .format("java")), ("jsonschema", .format("jsonschema")), ("schema", .format("jsonschema")), ("jsx|react", .format("jsx")), ("react component", .format("jsx")), ("swiftui shape|code?", .format("swiftui")), ("css background", .format("css")), ("curl command?", .format("curl")), ("fetch", .format("fetch")), ("axios", .format("axios")),
            ("ruby", .format("ruby")), ("shell|bash|sh", .format("shell")), ("powershell", .format("powershell")), ("regex", .format("regex")), ("env file?", .format("env")), ("docker flags|args?", .format("docker")), ("docker-compose", .format("compose")), ("docker compose", .format("compose")), ("kubernetes|k8s secret|secrets?", .format("k8s")), ("github actions? workflow", .format("workflow")), ("github action|actions", .format("workflow")), ("workflow", .format("workflow")),
            ("kubernetes|k8s manifest|manifests|yaml", .format("k8s")), ("jwt token?", .format("jwt")), ("webtoken", .format("jwt")), ("token", .format("jwt")), ("certificate|cert|csr|pem", .format("cert")), ("x509|ssl|tls certificate|cert", .format("cert")), ("ssh key", .format("sshkey")), ("public key", .format("sshkey")), ("useragent string?", .format("useragent")), ("browser is|sent?", .format("useragent")), ("uuid", .format("uuid")), ("ulid", .format("uuid")), ("cron", .format("cron")), ("colour", .format("colour")), ("timestamp", .format("timestamp")),
        ]
    }
}
