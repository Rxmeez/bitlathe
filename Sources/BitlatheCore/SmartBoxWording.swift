import Foundation

/// The words around an answer: what recognised data is called, what a result is called, and what can be done with text
/// that was not recognised.
extension SmartBox {

    // MARK: Nouns

    /// Detection gives reasons ("Valid JSON", "YAML → JSON"). A title wants the plain noun.
    static func formatName(for result: DetectionResult) -> String {
        if let name = names[result.score.reason] { return name }
        if result.score.reason.hasPrefix("Unix timestamp") { return "Unix timestamp" }
        if result.score.reason.hasPrefix("HTTP response") { return "HTTP response" }
        return result.score.reason
    }

    private static let names: [String: String] = [
        "Valid JSON": "JSON", "Valid JSON5": "JSON5", "Large JSON document": "JSON", "Looks like JSON with errors": "JSON with a mistake",
        "YAML mapping": "YAML", "YAML → JSON": "YAML", "TOML tables": "TOML", "TOML → JSON": "TOML", "SQL statement": "SQL", "CSS rules": "CSS",
        "SCSS syntax": "SCSS", "LESS syntax": "LESS", "JavaScript syntax": "JavaScript", "TypeScript syntax": "TypeScript", "GraphQL syntax": "GraphQL",
        "XML declaration": "XML", "XML markup": "XML", "HTML markup": "HTML", "HTML snippet → JSX": "HTML", "SVG markup": "SVG", "SVG with paths": "SVG",
        "SVG with editor metadata": "SVG", "Markdown document": "Markdown", "Tabular data": "Table", "Delimited rows": "Table", "CSV rows → JSON": "CSV",
        "Identifier → other cases": "Identifier", "CSS colour": "Colour", "Hex colour": "Colour", "Colour literal": "Colour", "CSS colour name": "Colour name",
        "Base64 text": "Base64", "Possibly Base64": "Base64", "Percent-encoded text": "URL-encoded text", "EventBridge cron": "Cron expression",
        "Cron macro": "Cron expression", ".env variables": "Environment variables", "Query string parameters": "Query string", "Raw HTTP request": "HTTP request",
        "HTTP client code": "HTTP request in code", "Base64 gzip stream": "Compressed data", "Hex gzip stream": "Compressed data", "Base64 zlib stream": "Compressed data",
        "Hex zlib stream": "Compressed data", "Octal file mode": "File permissions", "Unix permission string": "File permissions", "chmod command": "File permissions",
        "PHP array literal": "PHP array", "Integer": "Number", "Regex literal": "Regular expression", "ISO 8601 date": "Date and time", "RFC 2822 date": "Date and time",
        "Unified diff": "Diff", "OpenSSH public key": "SSH public key", "Image data URI": "Image as Base64", "Base64 image": "Image as Base64",
    ]

    // MARK: Headlines

    /// What the answer is, in plain words: "Formatted JSON", "Decoded token".
    public static func headline(_ a: Action) -> String? {
        if a.opensTool { return nil }
        if a.key.hasSuffix("&lines") { return "Joined into one array" }
        if a.reason == "ISO 8601 duration" { return "Duration" }
        if a.reason.hasPrefix("HTTP header") && a.reason.count <= 12 || a.reason == "HTTP request" { return a.reason }
        // "HTTP response: 200 OK". Without a body the status itself is what is shown large.
        if a.reason.hasPrefix("HTTP response") { return a.reason.split(separator: ": ", maxSplits: 1).last.map { $0.first?.isNumber == true ? "HTTP \($0)" : String($0) } }
        if a.reason.hasSuffix(", cut off") { return a.tool.id == "jwt.debug" ? "Decoded part of a token" : "Decoded part of a Base64 text" }
        if a.tool.id == "regex.test", a.inputOverride == "" { return "What this pattern matches" }
        return headline(a.tool, options: a.options)
    }

    public static func headline(_ tool: AnyTool, options: OptionValues) -> String? {
        let mode = (options["mode"] ?? options["direction"] ?? options["operation"])?.stringValue
        if options["inputMode"]?.stringValue == "repair" { return "Repaired JSON" }
        switch mode {
        case "json2csv": return converted(to: "CSV")
        case "json2yaml": return converted(to: "YAML")
        case "json2toml": return converted(to: "TOML")
        case "json2xml": return converted(to: "XML")
        case "json2plist": return converted(to: "Property list")
        case "json2query": return converted(to: "Query string")
        case let m? where m.hasSuffix("2json"): return converted(to: "JSON")
        case "sort" where tool.id == "semver.compare": return "Sorted versions"
        case "sort": return "Sorted lines"
        case "encrypt": return "Encrypted text"
        case "dedupe": return "Without duplicates"
        case "join": return "On one line"
        case "split": return "One per line"
        case "verify": return "Password hash"
        case "range": return "Version range"
        default: break
        }
        if tool.id == "env.inspect", options["output"]?.stringValue == "json" { return "Environment variables as JSON" }
        switch options["level"]?.stringValue {
        case "errors" where tool.id == "log.view": return "Errors"
        case "warnings" where tool.id == "log.view": return "Warnings"
        default: break
        }
        if tool.category == .format, tool.id != "text.lines" {
            let name = tool.name.replacingOccurrences(of: " Formatter", with: "")
            switch mode {
            case "minify": return "Minified \(name)"
            case "validate": return "\(name) check"
            default: return "Formatted \(name)"
            }
        }
        if mode == "decode" || mode == "decompress" || mode == "unescape", let name = decoded[tool.id] { return name }
        if mode == nil || mode == "encode" || mode == "escape" || mode == "compress", let name = encoded[tool.id] { return name }
        return headlines[tool.id] ?? (tool.io.input == .none ? tool.name : nil)
    }

    /// "Converted to YAML". `format` is a name on its own, as beside a field: "Property list".
    public static func converted(to format: String) -> String {
        let inSentence = ["Property list": "a property list", "Query string": "a query string", "PHP array": "a PHP array", "Serialised PHP": "serialised PHP"]
        return "Converted to \(inSentence[format] ?? format)"
    }

    /// The outcome of a check, which is the answer: "Valid JSON", "Not valid YAML". Nil unless a check was asked for.
    public static func verdict(_ tool: AnyTool, options: OptionValues, output: ToolOutput?, failed: Bool) -> (title: String, isGood: Bool)? {
        guard options["mode"]?.stringValue == "validate", failed || output?.isValid != nil else { return nil }
        let read = options["inputMode"]?.stringValue ?? "json"
        let name = tool.id == "json.format" ? (["json5": "JSON5", "jsonc": "JSONC"][read] ?? "JSON") : tool.name.replacingOccurrences(of: " Formatter", with: "")
        if failed { return ("Not valid \(name)", false) }
        let hasSchema = output?.metadata.contains { $0.label == "Schema" } == true
        if output?.isValid == false { return (hasSchema ? "Does not match the schema" : "Not valid \(name)", false) }
        return (hasSchema ? "Valid, and matches the schema" : "Valid \(name)", true)
    }

    private static let decoded = [
        "base64.text": "Decoded Base64", "base32.text": "Decoded Base32", "base58.text": "Decoded Base58", "base85.text": "Decoded Ascii85",
        "url.encode": "Decoded URL text", "html.entities": "Decoded HTML entities", "hex.text": "Decoded bytes", "unicode.escape": "Decoded Unicode",
        "text.backslash": "Without escapes", "quoted.printable": "Decoded email text", "punycode.idn": "Decoded domain", "compress.text": "Decompressed text",
        "jwt.debug": "Decoded token", "id.generate": "Identifier details",
    ]
    private static let encoded = [
        "base64.text": "Encoded as Base64", "url.encode": "Encoded for a URL", "html.entities": "Encoded for HTML", "hex.text": "As hex bytes",
        "text.backslash": "With escapes", "base32.text": "Encoded as Base32", "base58.text": "Encoded as Base58", "base85.text": "Encoded as Ascii85", "compress.text": "Compressed text",
        "quoted.printable": "Encoded for email", "punycode.idn": "Domain as Punycode", "unicode.escape": "As Unicode escapes",
    ]
    private static let headlines = [
        "jwt.debug": "Decoded token", "time.unix": "Date and time", "cron.parse": "Schedule", "color.convert": "Colour", "url.parse": "Parts of the URL",
        "useragent.parse": "Browser and device", "http.reference": "HTTP reference", "mime.lookup": "File type", "chmod.calc": "Permissions",
        "cidr.calc": "Network details", "semver.compare": "Version details", "env.inspect": "Environment variables", "cert.x509": "Certificate",
        "ssh.fingerprint": "Key fingerprint", "regex.test": "Regular expression", "text.diff": "Changes", "string.inspect": "Text details", "id.generate": "Identifier details",
        "hash.generate": "Hashes", "password.hash": "Password hash", "qr.code": "QR code", "barcode": "Barcode", "image.placeholder": "Placeholder image",
        "svg.optimize": "Optimised SVG", "svg.to-css": "SVG as CSS", "svg.to-code": "SVG as code", "html.to-jsx": "HTML as JSX", "html.preview": "Page preview",
        "markdown.preview": "Rendered Markdown", "convert.markdown-html": "Markdown as HTML", "csv.viewer": "Table", "data.pick": "Picked rows", "convert.json-csv": "Rows as JSON",
        "convert.yaml-json": "Converted between YAML and JSON", "convert.json-plist": "Property list as JSON", "convert.json-query": "Query as JSON", "convert.json-toml": "TOML as JSON",
        "convert.json-xml": "XML as JSON", "json.to-code": "Types from JSON", "php.array-json": "PHP array as JSON", "php.serialize": "Unserialised PHP",
        "curl.to-code": "Request as code", "code.to-curl": "As a curl command", "text.case": "Every case", "number.base": "Number in every base",
        "convert.bytesize": "Size in every unit", "convert.units": "Converted units", "math.calc": "Calculator", "random.number": "Random number", "binary.decode": "Decoded bytes", "base64.image": "Decoded image",
        "gha.visualize": "Workflow", "log.view": "Log", "code.view": "Code", "k8s.visualize": "Kubernetes resources", "aes.gcm": "Decrypted text",
    ]

    // MARK: Text that is read rather than worked on

    /// What else can be done with a log or with code: the lines that matter first, then the general text tools.
    static func viewerActions(for s: String, best: DetectionResult, tools byID: [String: AnyTool]) -> [Action] {
        var out: [Action] = []
        let isTrace = best.score.reason == "Stack trace"
        if best.tool.id == "log.view", !isTrace, s.utf8.count <= 4_000_000 {
            let counts = LogText.counts(LogText.entries(s))
            for (level, title, count) in [("errors", "Errors", counts.errors), ("warnings", "Warnings", counts.warnings)] where count > 0 {
                let options: OptionValues = ["level": .string(level)]
                out.append(Action(key: key(best.tool.id, options), tool: best.tool, options: options, then: nil, inputOverride: nil, opensTool: false,
                                  title: title, detail: nil, reason: "Only the \(level)", confidence: 0.6 - Double(out.count) * 0.01, learned: 0))
            }
        }
        return out + textActions(for: s, shape: isTrace ? .stackTrace : best.tool.id == "log.view" ? .log : .code(best.score.reason), isList: false, tools: byID)
    }

    // MARK: Text nobody recognised

    /// What the screen says over its choices. What can be named is named; "not sure" is kept for what really is unknown.
    public static func introduction(to text: String, _ analysis: Analysis) -> (title: String, detail: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines), choices = "Here is what you can do with it."
        func n(_ c: Int, _ one: String) -> String { "\(c.formatted(.number.locale(Locale(identifier: "en_GB")))) \(one)\(c == 1 ? "" : "s")" }
        let sample = trimmed.prefix(1_000_000)
        let words = sample.split(whereSeparator: \.isWhitespace).count, lines = sample.split(whereSeparator: \.isLineBreak).filter { $0.contains { !$0.isWhitespace } }.count
        if let refusal = analysis.refusal { return (refusal.title, refusal.detail) }
        if analysis.facts.first == "Secret key" { return (secretName(trimmed), "A credential. It stays on this Mac.") }
        if let name = analysis.facts.first, !["Plain text", "A list"].contains(name) { return (lines > 1 ? "\(name), \(n(lines, "line"))" : name, (name.hasSuffix("rror") || name == "Error message" ? Detect.meaning(ofError: trimmed) : nil) ?? choices) }
        if case let emoji = Emoji.all(in: trimmed), let first = emoji.first {
            return (emoji.count == 1 ? "Text with an emoji" : "Text with \(emoji.count) emoji", emoji.count == 1 ? "\(first.character) \(first.name), \(first.codePoints)" : emoji.prefix(3).map { "\($0.character) \($0.name)" }.joined(separator: ", "))
        }
        if analysis.formatKey == "lines" { return ("List, \(n(lines, "line"))", choices) }
        if analysis.actions.first?.opensTool == true { return ("Looking for a tool?", "These come closest.") }
        if Advisor.reading(of: trimmed, tools: analysis.actions.map(\.tool)) != nil { return ("Not sure what you mean", "Say it another way, or pick one of these.") }
        if words >= 5 || lines > 1 { return ("Text, \(n(words, "word"))", choices) }
        return ("Not sure what this is", "It matches no format Bitlathe knows. These work on any text.")
    }

    /// Whose key it is, by the letters its maker puts in front of every one.
    static func secretName(_ s: String) -> String {
        let known: [(prefix: String, name: String)] = [
            ("AKIA", "AWS access key ID"), ("ASIA", "AWS temporary access key ID"), ("ghp_", "GitHub personal access token"), ("gho_", "GitHub OAuth token"), ("ghu_", "GitHub user token"), ("ghs_", "GitHub server token"),
            ("ghr_", "GitHub refresh token"), ("sk_live_", "Stripe live secret key"), ("sk_test_", "Stripe test secret key"), ("xoxb-", "Slack bot token"), ("xoxp-", "Slack user token"), ("xoxa-", "Slack app token"),
        ]
        return known.first { s.hasPrefix($0.prefix) }?.name ?? "Secret key"
    }

    /// Short true statements about the text for the "not sure" screen: what it looks like, then its size.
    static func facts(_ s: String, shape: Detect.Shape?, isList: Bool) -> [String] {
        let sample = s.prefix(1_000_000)
        let words = sample.split { $0.isWhitespace }.count
        let lines = sample.split(omittingEmptySubsequences: false, whereSeparator: \.isLineBreak).count
        func n(_ c: Int, _ one: String) -> String { "\(c.formatted(.number.locale(Locale(identifier: "en_GB")))) \(one)\(c == 1 ? "" : "s")" }
        var out = [shape?.name ?? (isList ? "A list" : "Plain text")]
        if lines > 1 { out.append(n(lines, "line")) }
        if words > 1, shape == nil || lines > 1 { out.append(n(words, "word")) } else if lines == 1 { out.append(n(s.count, "character")) }
        if shape == nil, !isList, words >= 3 {
            let sentences = sample.split { ".!?。！？".contains($0) }.filter { $0.contains(where: \.isLetter) }.count
            let ends = s.last.map { ".!?…。！？\"”)".contains($0) } ?? false
            if sentences > 1, words > 12 { out.append("Looks like a paragraph") } else if s.hasSuffix("?") { out.append("Looks like a question") } else if ends || words >= 5 { out.append("Looks like a sentence") }
        }
        if s.unicodeScalars.prefix(20_000).contains(where: { [0x200B, 0x200C, 0x2060, 0xFEFF, 0x00AD, 0x202E].contains($0.value) }) { out.append("Has invisible characters") }
        return out
    }

    /// What a person might want to do with text that is not data: the useful ones for this kind of text first. Titles
    /// are verbs; learning keys stay what they were (the tool, plus options only where the default does not do it).
    static func textActions(for s: String, shape: Detect.Shape?, isList: Bool, tools byID: [String: AnyTool]) -> [Action] {
        func make(_ id: String, _ title: String, _ options: OptionValues = [:], _ reason: String = "Works on any text") -> Action? {
            guard let tool = byID[id] else { return nil }
            var action = Action(key: key(id, options), tool: tool, options: options, then: nil, inputOverride: nil, opensTool: false,
                                title: title, detail: nil, reason: reason, confidence: 0, learned: 0)
            action.answerFact = ["Count words": "Words", "Count characters": "Characters (", "Count lines": "Lines"][title]
            return action
        }
        let count = make("string.inspect", "Count words"), characters = make("string.inspect", "Count characters"), countLines = make("string.inspect", s.hasNewline ? "Count lines" : "Count characters")
        let look = make("string.inspect", "Show each character", ["view": .string("chars")], "Names every character and its code point")
        let cases = make("text.case", "Change case"), hash = make("hash.generate", "Make a hash"), url = make("url.encode", "Encode for a URL")
        let base64 = make("base64.text", "Encode as Base64"), qr = make("qr.code", "Make a QR code"), escape = make("text.backslash", "Escape quotes and new lines")
        let sort = make("text.lines", "Sort lines", ["operation": .string("sort")]), join = make("text.lines", "Join into one line", ["operation": .string("join"), "delimiter": .string(", ")])
        let split = make("text.lines", "Put one on each line", ["operation": .string("split"), "delimiter": .string(s.contains(";") && !s.contains(",") ? ";" : ",")])
        let dedupe = make("text.lines", "Remove duplicates", ["operation": .string("dedupe")])

        // Needs a second text, so it only opens the tool, and never leads.
        let compare = byID["text.diff"].map {
            Action(key: "open:text.diff", tool: $0, options: [:], then: nil, inputOverride: s, opensTool: true, title: "Compare with another", detail: nil,
                   reason: "Shows what changed between two versions", confidence: 0, learned: 0)
        }

        let wanted: [Action?]
        switch shape {
        case .number where s.contains(where: { ",. ".contains($0) }): wanted = [characters, base64, hash]
        case .number: wanted = [make("number.base", "Show in hex and binary", [:], "The same number in every base"), make("time.unix", "Read as a date", [:], "As seconds since 1970"), base64, hash, characters]
        case .phone: wanted = [qr, url, characters, base64]
        case .money, .percentage, .macAddress: wanted = [characters, base64, hash, url, qr]
        case .email, .domain: wanted = [qr, hash, url, base64, characters]
        case .emailList, .urlList: wanted = s.hasNewline ? [sort, dedupe, countLines, join, base64] : [split, count, base64, url, hash]
        case .path: wanted = [url, s.contains("\\") ? escape : nil, cases, base64, hash, characters]
        case .digest, .keyFingerprint: wanted = [compare, characters, cases]
        case .gitRemote: wanted = [characters, url, base64, qr, cases]
        // What people do with a key they may not show: tell it apart from another, or put it where a key goes.
        case .secret, .credential: wanted = [make("hash.generate", "Make a fingerprint", [:], "To tell keys apart without showing them"),
                                compare.map { Action(key: $0.key, tool: $0.tool, options: [:], then: nil, inputOverride: s, opensTool: true, title: "Compare with another key", detail: nil, reason: "Shows whether the two are the same", confidence: 0, learned: 0) },
                                make("base64.text", "Encode as Base64", [:], "As a Kubernetes secret holds it")]
        case .emoji: wanted = [look, make("unicode.escape", "Show code points", ["mode": .string("encode"), "format": .string("codepoint"), "scope": .string("all")]), url, make("html.entities", "Encode for HTML"), base64]
        case .command: wanted = [escape, countLines, base64, url]
        case .code: wanted = [compare, escape, countLines, base64]
        case .ini, .headers, .emailMessage: wanted = [countLines, compare, escape, base64, hash]
        case .stackTrace: wanted = [compare, escape, countLines, base64]
        case .commandError: wanted = s.hasNewline ? [escape, compare, countLines, base64] : [escape, characters, base64, hash]
        case .errorMessage: wanted = [characters, escape, base64, hash]
        case .log: wanted = s.hasNewline ? [compare, dedupe, countLines] : [escape, base64, countLines]
        case nil:
            if isList { wanted = [countLines, sort, join, cases, dedupe, base64, hash] }
            else if !s.contains(where: \.isLetter) { wanted = [characters, base64, url, hash, qr] }
            else if !s.contains(where: \.isWhitespace) { wanted = [cases, base64, hash, url, characters, qr] }
            else { wanted = s.count > 300 || s.hasNewline ? [count, compare, cases, escape, hash, base64] : [count, cases, hash, url, base64, qr] }
        }
        return wanted.compactMap { $0 }.enumerated().map { i, a in
            Action(key: a.key, tool: a.tool, options: a.options, then: nil, inputOverride: a.inputOverride, opensTool: a.opensTool, title: a.title, detail: nil,
                   reason: a.reason, confidence: 0.4 - Double(i) * 0.01, learned: 0)
        }
    }

    /// Faint matches, as things to try rather than answers.
    static func tryTitle(_ r: DetectionResult) -> String {
        let mode = r.score.options["mode"]?.stringValue
        switch r.tool.id {
        case "number.base": return "Show in hex and binary"
        case "text.case": return "Change case"
        case "hash.generate": return "Make a hash"
        case "time.unix": return "Read as a date"
        case "color.convert": return "Read as a colour"
        default:
            if mode == "decode" || mode == "decompress" || mode == "unescape" { return "Decode as \(formatName(for: r).replacingOccurrences(of: "Possible ", with: ""))" }
            return "Read as \(formatName(for: r))"
        }
    }
}
