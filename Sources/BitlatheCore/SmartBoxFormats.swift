import Foundation

/// "as yaml pls {…}", "{…} make this toml", "xml please" under some JSON: a form to turn the data into, said in any of the
/// ways people say it, before the data or after it. One place for all of them, so that no format is understood in one
/// order of words and passed over in another.
extension SmartBox {

    private static let forms: [String: String] = ["json": "json", "jsn": "json", "yaml": "yaml", "yml": "yaml", "csv": "csv", "toml": "toml", "xml": "xml", "plist": "plist", "typescript": "typescript", "ts": "typescript", "swift": "swift",
                                                  "go": "go", "golang": "go", "python": "python", "rust": "rust", "kotlin": "kotlin", "java": "java", "csharp": "csharp", "c#": "csharp", "php": "php"]
    /// Words around the name of the form that ask for nothing else.
    private static let around: Set<String> = Set("""
        a an the this that it these those them to as in into make turn convert change transform switch give show get put have can could would will you u we i me my us be want need like prefer please pls plz thanks thank thx ty cheers now just \
        output version form format formatted instead here is data file document code type types struct structs class classes interface interfaces kindly quickly again for hey hi ok okay so and see i'd i'll let's
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    /// Nobody who asks "is this yaml" wants it turned into anything.
    private static let asking: Set<String> = ["is", "are", "what", "why", "how", "does", "format", "here", "my", "code", "class", "file"]

    static func intoFormat(_ text: String, tools: [String: AnyTool]) -> Reading? {
        guard text.utf8.count <= 500_000, let (words, data) = beside(text) else { return nil }
        let said = words.lowercased().split { !$0.isLetter && $0 != "'" && $0 != "#" }.map(String.init)
        // One name over some lines may be the first item of a list of them, and "type: swift" is a line of YAML.
        guard ((data.contains(where: \.isNewline) ? 2 : 1)...12).contains(said.count), !words.contains(":"), words.range(of: ",\\S", options: .regularExpression) == nil,
              let first = said.first, !asking.contains(first) else { return nil }
        let named = said.filter { forms[$0] != nil && !($0 == "go" && said.contains("swift")) }
        guard named.count == 1, let form = named.first.flatMap({ forms[$0] }), said.allSatisfy({ around.contains($0) || forms[$0] != nil }) else { return nil }
        // "this json {…}" says what it is.
        let starts = data.first.map { "{[".contains($0) } ?? false
        guard !(form == "json" && starts) else { return nil }
        return forward("convert this to \(form):\n" + data, tools: tools)
    }

    /// Words, and the data they stand beside: a block in brackets on the same line, or the lines under the first or over the last.
    static func beside(_ text: String) -> (words: String, data: String)? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = t.last, let start = t.first else { return nil }
        func isWords(_ s: some StringProtocol) -> Bool { s.count <= 160 && s.contains(where: \.isLetter) && !s.contains(where: { "{}[]<>=;\\\"|".contains($0) || $0.isNewline }) }
        func pair(_ words: some StringProtocol, _ data: some StringProtocol) -> (String, String)? {
            let w = words.trimmingCharacters(in: CharacterSet(charactersIn: " \t,:-")), d = data.trimmingCharacters(in: .whitespacesAndNewlines)
            return isWords(w) && !d.isEmpty ? (w, d) : nil
        }
        if "}]>".contains(last), let open = t.prefix(200).firstIndex(where: { "{[<".contains($0) }), open > t.startIndex { return pair(t[..<open], t[open...]) }
        if "{[<".contains(start), let close = t.suffix(200).lastIndex(where: { "}]>".contains($0) }), t.index(after: close) < t.endIndex { return pair(t[t.index(after: close)...], t[...close]) }
        guard let newline = t.firstIndex(where: \.isNewline) else { return nil }
        // The first line of a CSV or a YAML file is made of words too, so it is only asked about where every word of it asks.
        return pair(t[..<newline], t[newline...]) ?? lastLine(of: t).flatMap { pair($0.line, $0.above) }
    }

    /// `url encode a "b" c`: the quotation marks belong to the text. Nobody quotes the middle of what they mean.
    static func quotedInside(_ text: String, tools: [String: AnyTool]) -> Reading? {
        guard text.utf8.count <= 2000, !text.contains(where: \.isNewline), text.contains("\""), text.last != "\"" || text.filter({ $0 == "\"" }).count > 2,
              let m = text.wholeMatch(of: /(?i)((?:url|html|base64|uri|percent)[ -]?(?:en|es)cod?e?|url encode|html escape|escape for \w+|md5|sha\d+|base64)(?:\s+(?:of|this|the text|this text))?:?\s+([^"\s].*)/) else { return nil }
        let data = String(m.2)
        guard let r = forward("\(m.1): \(data.filter { $0 != "\"" })", tools: tools), let i = r.intent else { return nil }
        // Read without them, which settles what is to be done, and run with them.
        return (nil, Intent(name: i.name, data: data, actions: i.actions.map { a in var a = a; if a.inputOverride != nil { a.inputOverride = data }; return a.renamed(from: i.data, to: data) }))
    }

    /// "md5 hash the word password": what follows "the word" is the text, whatever else that word can mean.
    static func theWord(_ text: String, tools: [String: AnyTool]) -> Reading? {
        guard text.utf8.count <= 200, !text.contains(where: \.isNewline), text.contains("the word ") || text.contains("the string ") || text.contains("the text ") || text.contains("the phrase "),
              let m = text.trimmingCharacters(in: .whitespaces).wholeMatch(of: /(?i)(\S.*?)\s+(?:of |for )?the (?:word|string|text|phrase)\s+["'“]?(\S+?)["'”]?(?:[,\s]+(?:please|pls|plz|thanks|thx|ty|for me))*[.?!]?/) else { return nil }
        let data = String(m.2)
        guard let r = forward("\(m.1): \(data)", tools: tools), r.intent?.data == data else { return nil }
        return r
    }
}

extension SmartBox.Action {
    /// The title quotes what it works on.
    func renamed(from old: String, to new: String) -> SmartBox.Action {
        var a = self
        a.headline = headline?.replacingOccurrences(of: SmartBox.quote(old), with: SmartBox.quote(new))
        return a
    }
}
