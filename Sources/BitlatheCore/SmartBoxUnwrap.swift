import Foundation

/// Data rarely arrives bare: it comes in a code block, in quotes, after a label, or at the end of a log line. These
/// rules find the part that matters, so the answer is about the JSON and not about the line around it.
extension SmartBox {

    struct Wrapped {
        /// The data without what was around it.
        let inner: String
        /// Where it was, to follow the noun: "inside a log line".
        let place: String
        /// Nothing but wrapping surrounds it (quotes, a code block): the inside wins whatever the whole looks like.
        /// Otherwise the inside is only used when the whole text is not recognised.
        var firm = false
        /// How sure the inside must be. Higher where the wrapping is weak evidence ("label: value").
        var minimum = 0.6
        /// Tools the inside may lead to. Nil: any.
        var only: Set<String>?
        /// What was left out, in words. Nil: whatever the text has besides `inner`.
        var rest: String?
    }

    /// What stands around the data, to show with the answer: "Rest of the line: 12:00:01 INFO [api] order saved". Nil when
    /// nothing did but brackets, quotes and code fences.
    static func rest(of s: String, without inner: String) -> String? {
        guard let r = s.range(of: inner) else { return nil }
        return leftOut([s[..<r.lowerBound], s[r.upperBound...]], isLogLine: !s.contains("\n") && Detect.looksLikeLog(s))
    }

    private static func leftOut(_ pieces: [Substring], isLogLine: Bool) -> String? {
        let edges = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'`“”‘’=:,;("))
        var seen: Set<String> = []
        let lines = pieces.flatMap { $0.split(whereSeparator: \.isNewline) }.filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
            .map { $0.trimmingCharacters(in: edges) }.filter { $0.contains { $0.isLetter || $0.isNumber } && seen.insert($0).inserted }
        guard let first = lines.first else { return nil }
        let name = isLogLine ? "Rest of the line: " : "Left out: "
        let all = lines.joined(separator: " … ")
        if all.count <= 160 { return name + all }
        let start = first.count <= 120 ? first : first.prefix(120).trimmingCharacters(in: .whitespaces) + "…"
        return name + start + (lines.count > 1 ? " and \(lines.count - 1) more line\(lines.count == 2 ? "" : "s")" : "")
    }

    /// Kinds of data worth lifting out of `label: value`. Things that are also ordinary words or numbers ("size: 16px",
    /// "version: 1.2.3") are left alone.
    private static let labelled: Set<String> = ["json.format", "jwt.debug", "time.unix", "id.generate", "color.convert", "base64.text", "base64.image", "cron.parse",
                                                "url.parse", "useragent.parse", "cert.x509", "ssh.fingerprint", "password.hash", "cidr.calc", "php.serialize",
                                                "compress.text", "quoted.printable", "curl.to-code"]

    static func unwrappings(of s: String, tools: [AnyTool]) -> [Wrapped] {
        var out: [Wrapped] = []
        guard s.utf8.count <= 1_000_000 else { return out }
        let singleLine = !s.contains("\n")

        // ```json … ```, alone or in the middle of a message.
        if let block = codeBlock(in: s) { out.append(block) }

        // "…", '…', `…`, with the comma or semicolon it had in the code.
        if let quoted = quoted(s) { out.append(quoted) }
        // {\"a\":1}: copied out of a string literal without its quotes.
        if s.range(of: #"^[\[{][\s\[{]*\\""#, options: .regularExpression) != nil, let plain = unescaped(s) {
            out.append(Wrapped(inner: plain, place: "with escaped quotes", firm: true))
        }
        if singleLine, s.count < 4096 {
            if s.hasPrefix("<"), s.hasSuffix(">"), s.dropFirst().hasPrefix("http") {
                out.append(Wrapped(inner: String(s.dropFirst().dropLast()), place: "in angle brackets", firm: true, only: ["url.parse"]))
            }
            if let last = s.last, ",;".contains(last), s.count > 6 {
                out.append(Wrapped(inner: String(s.dropLast()).trimmingCharacters(in: .whitespaces), place: "without the \(last == "," ? "comma" : "semicolon") after it", minimum: 0.8, only: labelled))
            }
            if let m = s.wholeMatch(of: /(?i)(?:(?:proxy-)?authorization\s*[:=]\s*)?(bearer|basic|token)\s+["']?([\w.+\/=~-]{8,})["']?/) {
                let basic = m.1.lowercased() == "basic"
                out.append(Wrapped(inner: String(m.2), place: basic ? "from a Basic login header" : "after “\(m.1)”", firm: s.first?.lowercased() == "a" || basic,
                                   only: basic ? ["base64.text"] : ["jwt.debug", "base64.text"]))
            }
            if let m = s.wholeMatch(of: /(?i)(?:http(?:\/[\d.]+)?|status(?: code)?)\s*[:=]?\s*([1-5]\d\d)\b.*/) {
                out.append(Wrapped(inner: String(m.1), place: "in a status line", only: ["http.reference"]))
            }
            if let m = s.wholeMatch(of: /([a-z]+\/[a-z0-9.+-]+)\s*;\s*[\w-]+=.*/) {
                out.append(Wrapped(inner: String(m.1), place: "with parameters", only: ["mime.lookup"]))
            }
            if let m = s.wholeMatch(of: /(GET|POST|PUT|PATCH|DELETE|HEAD|OPTIONS)\s+(https?:\/\/\S+)(?:\s+HTTP\/[\d.]+)?/) {
                out.append(Wrapped(inner: String(m.2), place: "after \(m.1)", firm: true, only: ["url.parse"]))
            }
            if let m = s.wholeMatch(of: /(?:new\s+)?(ObjectId|UUID|ISODate|Date|Guid|uuid\.UUID)\(\s*["'](.+)["']\s*\);?/) {
                out.append(Wrapped(inner: String(m.2), place: "in \(m.1)(…)", only: ["id.generate", "time.unix"]))
            }
            // A crontab line: the schedule, then what it runs.
            if let m = s.wholeMatch(of: /((?:(?:[\d*\/,?-]+|[A-Za-z]{3}(?:[-,][A-Za-z]{3})*)\s+){4}(?:[\d*\/,?-]+|[A-Za-z]{3}(?:[-,][A-Za-z]{3})*)|@[a-z]+)\s+(\S*[\/a-zA-Z].*)/) {
                out.append(Wrapped(inner: String(m.1), place: "from a crontab line", minimum: 0.8, only: ["cron.parse"]))
            }
            if let m = s.wholeMatch(of: /((?:\d{1,3}\.){3}\d{1,3}):\d{2,5}/) { out.append(Wrapped(inner: String(m.1), place: "without its port", only: ["cidr.calc"])) }
            // ls -l
            if let m = s.prefixMatch(of: /([-dlbcps][rwxsStT-]{9})[@+.]?\s+\d+\s+\S+/) {
                out.append(Wrapped(inner: String(m.1), place: "from a file listing", only: ["chmod.calc"]))
            }
        }
        if let m = s.prefixMatch(of: /[$%>#]\s+(?=curl\s)/) {
            out.append(Wrapped(inner: String(s[m.range.upperBound...]), place: "after a shell prompt", firm: true, only: ["curl.to-code"]))
        }
        if s.lowercased().hasPrefix("data:"), !s.hasPrefix("data:image/"), let comma = s.firstIndex(of: ","), s[..<comma].count < 100, s[..<comma].hasSuffix(";base64") {
            out.append(Wrapped(inner: String(s[s.index(after: comma)...]), place: "in a data URI", firm: true, minimum: 0.4, only: ["base64.text", "compress.text"]))
        }
        // git show, git format-patch, svn diff: the patch starts further down.
        if !singleLine, let start = s.range(of: "(?m)^(?:diff --git |--- \\S[^\\n]*\\n\\+\\+\\+ )", options: .regularExpression)?.lowerBound, start > s.startIndex {
            out.append(Wrapped(inner: String(s[start...]), place: s.hasPrefix("commit ") || s.hasPrefix("From ") ? "after the commit message" : "after its header",
                               firm: true, minimum: 0.8, only: ["text.diff"]))
        }
        // const user = {"id": 1}: a line of code around a document. The document is what is worth seeing.
        if let m = s.prefixMatch(of: /(?:export\s+)?(const|let|var)\s+(\w+)\s*=\s*(?=[\[{])/) {
            let value = String(s[m.range.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "; \n"))
            if let data = value.data(using: .utf8), (try? JSONSerialization.jsonObject(with: data)) != nil {
                out.append(Wrapped(inner: value, place: "after “\(m.1) \(m.2)”", firm: true, minimum: 0.9, only: ["json.format"]))
            }
        }
        if var json = jsonInside(s, tools: tools) {
            // Server-sent events: "event: message", "data: {…}". YAML by the look of it, but not in anyone's mind.
            if s.contains("data:"), s.split(separator: "\n").allSatisfy({ $0.range(of: "^(event|data|id|retry): ?", options: .regularExpression) != nil }) { json.firm = true }
            out.append(json)
        }
        if singleLine, !Detect.looksLikeLog(s), let label = label(of: s) {
            out.append(Wrapped(inner: label.value, place: label.name.count <= 24 ? "after “\(label.name)”" : "after a label", minimum: 0.8, only: labelled))
        }
        // Data with a request under it that nothing understood: the words are not part of the data.
        if let (line, above) = lastLine(of: s), line.split(separator: " ").count >= 3, line.allSatisfy({ $0.isLetter || $0 == " " || "'’,.?!-".contains($0) }) {
            out.append(Wrapped(inner: above.trimmingCharacters(in: .whitespacesAndNewlines), place: "above a sentence", minimum: 0.85))
        }
        // A query in a log line.
        if singleLine, s.count < 20_000, s.range(of: "^" + Detect.logPrefix, options: .regularExpression) != nil,
           let r = s.range(of: "\\b(SELECT|INSERT INTO|UPDATE|DELETE FROM|WITH|CREATE TABLE|select|insert into|update|delete from) .*$", options: .regularExpression) {
            out.append(Wrapped(inner: String(s[r]), place: "inside a log line", minimum: 0.85, only: ["sql.format"]))
        }
        return out
    }

    // MARK: Pieces

    private static func codeBlock(in s: String) -> Wrapped? {
        guard let open = s.range(of: "(?m)^[ \\t]*```[\\w+#.-]*[ \\t]*\\n", options: .regularExpression),
              let close = s.range(of: "\n[ \\t]*```", options: .regularExpression, range: s.index(before: open.upperBound)..<s.endIndex) else { return nil }
        let after = s[close.upperBound...], before = s[..<open.lowerBound]
        guard !after.contains("```"), !before.contains("```") else { return nil }            // several blocks: a document
        let inner = String(s[open.upperBound..<max(close.lowerBound, open.upperBound)]).trimmingCharacters(in: .newlines)
        guard !inner.isEmpty else { return nil }
        let alone = before.allSatisfy(\.isWhitespace) && after.allSatisfy(\.isWhitespace)
        // Headings make it a Markdown document that happens to show some code.
        let isDocument = !alone && s.range(of: "(?m)^#{1,6} \\S", options: .regularExpression) != nil
        return Wrapped(inner: inner, place: "in a code block", firm: !isDocument, minimum: alone ? 0.5 : 0.7)
    }

    private static func quoted(_ raw: String) -> Wrapped? {
        var s = raw[...]
        while let last = s.last, ",;".contains(last) { s = s.dropLast() }
        // Python: b'…', r"…"
        if let first = s.first, "bruf".contains(first), let second = s.dropFirst().first, second == "'" || second == "\"" { s = s.dropFirst() }
        let pairs: [Character: Character] = ["\"": "\"", "'": "'", "`": "`", "“": "”", "‘": "’"]
        guard s.count >= 3, let open = s.first, let close = pairs[open], s.last == close else { return nil }
        let inner = s.dropFirst().dropLast()
        // A second quote inside means a list or a sentence ("a", "b"), not one quoted thing.
        var escaped = false, hasEscapes = false
        for c in inner {
            if escaped { escaped = false; continue }
            if c == "\\" { escaped = true; hasEscapes = true; continue }
            if c == open || c == close { return nil }
        }
        let text = hasEscapes && open != "`" ? unescaped(String(inner)) ?? String(inner) : String(inner)
        return Wrapped(inner: text.trimmingCharacters(in: .whitespacesAndNewlines), place: hasEscapes && inner.contains("\\\"") ? "inside a string" : "in quotes", firm: true)
    }

    /// Reads the text as the inside of a JSON string.
    private static func unescaped(_ s: String) -> String? {
        let literal = "[\"" + s.replacingOccurrences(of: "\n", with: "\\n") + "\"]"
        return (try? JSONSerialization.jsonObject(with: Data(literal.utf8)) as? [String])?.first
    }

    /// `payload: …`, `"exp": …,`, `const x = …`: up to four words, a separator, a value.
    static func label(of s: String) -> (name: String, value: String)? {
        guard s.count < 20_000, let m = s.wholeMatch(of: /["'`]?([\w$@.\[\]() -]{1,48}?)["'`]?\s*(?:=>|:=|[:=])\s*(\S.*)/) else { return nil }
        let name = m.1.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name.split(separator: " ").count <= 4 else { return nil }
        var value = m.2[...]
        while let last = value.last, ",; ".contains(last) { value = value.dropLast() }
        if let first = value.first, "\"'`".contains(first), value.last == first, value.count > 2, !value.dropFirst().dropLast().contains(first) { value = value.dropFirst().dropLast() }
        return (name, String(value))
    }

    // MARK: JSON in the middle of something

    /// The JSON documents inside other text: `INFO payload={"a":1}`, a chat message, a line of code. Several of them (a
    /// log with one per line) are joined into an array, because showing only the first would hide the rest.
    private static func jsonInside(_ s: String, tools: [AnyTool]) -> Wrapped? {
        // "[ERROR] 12:01 body={…}" starts with a bracket too, and is a log line.
        guard let first = s.first, first != "{", first != "[" || Detect.looksLikeLog(s), first != "<", !s.contains("=>"), Detect.otherLanguage(s) == nil else { return nil }
        // "name": "x", "address": {…}: the object is part of something larger, which the repair puts back together.
        // Lifting it out would quietly drop the rest.
        guard !(first == "\"" && looksLikeBrokenJSON(s)) else { return nil }
        let bytes = Array(s.utf8)
        var documents: [Range<Int>] = []
        var i = 0, failures = 0
        while i < bytes.count, documents.count < 10_000, failures < 40 {
            guard startsJSON(bytes, at: i) else { i += 1; continue }
            if let end = balancedEnd(bytes, from: i), isJSON(bytes[i..<end]) { documents.append(i..<end); i = end } else { failures += 1; i += 1 }
        }
        let isLog = Detect.looksLikeLog(s)
        // data["user"]["id"] in a trace, and roles = ["admin"] in a program, are not documents somebody wants to see.
        if !isLog, Detect.looksLikeStackTrace(s) { return nil }
        documents = documents.filter { isPayload($0, in: bytes, isLog: isLog) }
        guard let firstDocument = documents.first, let lastDocument = documents.last else { return nil }
        var pieces: [Substring] = [], from = 0
        for d in documents { pieces.append(String(decoding: bytes[from..<d.lowerBound], as: UTF8.self)[...]); from = d.upperBound }
        pieces.append(String(decoding: bytes[lastDocument.upperBound...], as: UTF8.self)[...])
        if !isLog, Detect.looksLikeCode(pieces.joined()) { return nil }
        let before = String(decoding: bytes[..<firstDocument.lowerBound], as: UTF8.self)
        let prefix = before.trimmingCharacters(in: .whitespacesAndNewlines)
        // "json {…}": the first word names a tool, which `namedTool` answers.
        if documents.count == 1, !prefix.isEmpty, prefix.allSatisfy({ $0.isLetter || $0.isNumber }), !fillerWords.contains(prefix.lowercased()), names(prefix.lowercased(), aToolIn: tools) { return nil }
        // Here and there in a log: the log is what was pasted, and lifting the JSON out would drop the other lines.
        if isLog, s.contains("\n"), documents.count * 2 < s.split(separator: "\n").count { return nil }
        let covered = documents.reduce(0) { $0 + $1.count }
        // A page of text that quotes a scrap of JSON is still a page of text.
        guard isLog || covered * 4 >= bytes.count || bytes.count - covered <= 160 else { return nil }
        let texts = documents.map { String(decoding: bytes[$0], as: UTF8.self) }
        let lines = isLog && s.contains("\n") ? "log lines" : isLog ? "a log line" : ""
        if texts.count > 1 {
            return Wrapped(inner: "[" + texts.joined(separator: ",\n") + "]", place: isLog ? "from \(texts.count) \(lines)" : "from \(texts.count) places in the text", minimum: 0.7,
                           rest: leftOut(pieces, isLogLine: isLog && !s.contains("\n")))
        }
        var place = isLog ? "inside \(lines)" : "inside other text"
        if !isLog, !prefix.contains("\n"), prefix.count <= 24, let last = prefix.last, last == ":" || last == "=" {
            place = "after “\(prefix.dropLast().trimmingCharacters(in: CharacterSet(charactersIn: " :=\"'")))”"
        }
        return Wrapped(inner: texts[0], place: place, minimum: 0.7, rest: leftOut(pieces, isLogLine: isLog && !s.contains("\n")))
    }

    /// Whether a piece of JSON is what the text carries, and not a scrap that belongs to a sentence or an expression.
    private static func isPayload(_ r: Range<Int>, in b: [UInt8], isLog: Bool) -> Bool {
        let before = String(decoding: b[..<r.lowerBound], as: UTF8.self), after = String(decoding: b[r.upperBound...], as: UTF8.self)
        let label = before.trimmingCharacters(in: .whitespaces)
        if b[r.lowerBound] == UInt8(ascii: "["), !b[r].contains(UInt8(ascii: "{")) {
            // items["a"] is a place in a list. A list of plain values counts only as the value of something.
            guard label.last == ":" || label.last == "=" else { return false }
            return isLog || label.split(separator: " ").count <= 4 && !label.contains("\n") && !after.contains(where: { $0.isLetter || $0.isNumber })
        }
        // "send {"id": 1} to the server and wait": the sentence is what was pasted. A document worth lifting out is most of
        // the text, or stands on its own line, or ends it.
        let rest = after.prefix { !$0.isNewline }.split(separator: " ").filter { $0.contains(where: \.isLetter) }
        return isLog || rest.count < 3 || label.isEmpty || label.hasSuffix("\n") || r.count * 2 >= b.count
    }

    static func names(_ word: String, aToolIn tools: [AnyTool]) -> Bool {
        tools.contains { $0.kind == .native && ($0.id.hasPrefix(word + ".") || $0.name.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains(Substring(word))) }
    }

    /// `{"` or `[{` or `["`: a bracket on its own is as likely to be a log level or a set.
    private static func startsJSON(_ b: [UInt8], at i: Int) -> Bool {
        let c = b[i]
        guard c == UInt8(ascii: "{") || c == UInt8(ascii: "[") else { return false }
        var j = i + 1
        while j < b.count, b[j] == 0x20 || b[j] == 0x0A || b[j] == 0x0D || b[j] == 0x09 { j += 1 }
        guard j < b.count else { return false }
        if b[j] == UInt8(ascii: "\"") || b[j] == UInt8(ascii: "'") { return true }
        return c == UInt8(ascii: "[") && b[j] == UInt8(ascii: "{")
    }

    /// The index after the bracket that closes the one at `start`, skipping strings.
    static func balancedEnd(_ b: [UInt8], from start: Int) -> Int? {
        var depth = 0, i = start
        var quote: UInt8?
        while i < b.count {
            let c = b[i]
            if let q = quote {
                if c == UInt8(ascii: "\\") { i += 1 } else if c == q { quote = nil }
            } else {
                switch c {
                case UInt8(ascii: "\""), UInt8(ascii: "'"): quote = c
                case UInt8(ascii: "{"), UInt8(ascii: "["): depth += 1
                case UInt8(ascii: "}"), UInt8(ascii: "]"):
                    depth -= 1
                    if depth == 0 { return i + 1 }
                default: break
                }
            }
            i += 1
        }
        return nil
    }

    private static func isJSON(_ b: ArraySlice<UInt8>) -> Bool {
        let data = Data(b)
        if (try? JSONSerialization.jsonObject(with: data)) != nil { return true }
        // {'a': 1}: Python prints dictionaries like this, and the repair reads them.
        guard b.count < 64 * 1024, b.contains(UInt8(ascii: "'")), b.contains(UInt8(ascii: ":")) else { return false }
        return JSONRepair.repair(String(decoding: b, as: UTF8.self)) != nil
    }

    // MARK: Two documents in one paste

    /// Exactly two JSON documents with a blank line or `---` between them: two versions of something, most likely.
    static func twoDocuments(_ s: String) -> (String, String)? {
        guard let f = s.first, f == "{" || f == "[", s.utf8.count <= 2_000_000 else { return nil }
        let b = Array(s.utf8)
        guard let end = balancedEnd(b, from: 0), end < b.count else { return nil }
        guard let start = b[end...].firstIndex(where: { $0 == UInt8(ascii: "{") || $0 == UInt8(ascii: "[") }), let last = balancedEnd(b, from: start),
              b[last...].allSatisfy({ $0 == 0x20 || (0x09...0x0D).contains($0) }) else { return nil }
        let gap = String(decoding: b[end..<start], as: UTF8.self)
        guard gap.range(of: "^[ \\t]*\\r?\\n(?:[ \\t]*\\r?\\n|-{3,}[ \\t]*\\r?\\n)\\s*$", options: .regularExpression) != nil else { return nil }
        let first = b[0..<end], second = b[start..<last]
        guard isJSON(first), isJSON(second) else { return nil }
        return (String(decoding: first, as: UTF8.self), String(decoding: second, as: UTF8.self))
    }
}
