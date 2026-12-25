import Foundation
import BitlatheCore
import BitlatheUI

/// Something recognised on the clipboard, in words for a one-key offer: "JSON on your clipboard", "Format it".
struct ClipboardOffer: Equatable, Sendable {
    let text: String
    let toolID: String
    let toolName: String
    let symbol: String
    let options: OptionValues
    /// "JSON on your clipboard"
    let title: String
    /// "Format it"
    let verb: String
    /// One line of it. Nil for a secret, which is never shown.
    let preview: String?

    /// Nil unless it is clearly data or a request: guesses and prose are not worth interrupting anyone for.
    static func make(_ text: String, tools: [AnyTool], ignoring: Set<String>) -> ClipboardOffer? {
        guard let analysis = SmartBox.analyse(text, tools: tools, ignoring: ignoring), let action = analysis.actions.first,
              analysis.kind != .words, analysis.confidence >= 0.7 else { return nil }
        let words = DataWords.of(action.tool)
        let isRequest = analysis.kind == .command
        let noun = isRequest ? "A request" : analysis.formatName == "JSON with a mistake" ? analysis.formatName : words.noun
        let hidden = analysis.isSensitive || TextPreview.isSecret(text, tool: action.tool)
        return ClipboardOffer(text: text, toolID: action.tool.id, toolName: action.tool.name, symbol: action.tool.symbol, options: action.options,
                              title: noun + " on your clipboard", verb: isRequest ? "Run it" : words.verb,
                              preview: hidden ? nil : TextPreview.line(text))
    }
}

/// What a tool's data is called by people, and what the tool does to it. "JSON", not "JSON Formatter".
struct DataWords {
    let noun: String
    let verb: String

    static func of(_ tool: AnyTool) -> DataWords {
        if let known = table[tool.id] { return known }
        var noun = tool.name
        for suffix in [" Formatter", " Visualizer", " Debugger", " Generator", " Parser", " Converter", " Calculator", " Viewer", " Inspector",
                       " Tester", " Decoder", " Preview", " Comparator", " Lookup"] where noun.hasSuffix(suffix) {
            noun = String(noun.dropLast(suffix.count))
        }
        return DataWords(noun: noun, verb: tool.category == .format ? "Format it" : "Show it")
    }

    private static let table: [String: DataWords] = [
        "jwt.debug": .init(noun: "JSON Web Token", verb: "Read it"),
        "time.unix": .init(noun: "Date and time", verb: "Convert it"),
        "url.parse": .init(noun: "Link", verb: "Take it apart"),
        "url.encode": .init(noun: "URL text", verb: "Decode it"),
        "base64.text": .init(noun: "Base64", verb: "Decode it"),
        "hex.text": .init(noun: "Hex", verb: "Decode it"),
        "html.entities": .init(noun: "HTML entities", verb: "Decode it"),
        "color.convert": .init(noun: "Colour", verb: "Convert it"),
        "cron.parse": .init(noun: "Cron schedule", verb: "Explain it"),
        "id.generate": .init(noun: "ID", verb: "Read it"),
        "random.string": .init(noun: "Random text", verb: "Make more"),
        "curl.to-code": .init(noun: "curl command", verb: "Turn it into code"),
        "text.diff": .init(noun: "Comparison", verb: "Compare it"),
        "k8s.visualize": .init(noun: "Kubernetes", verb: "Draw it"),
        "gha.visualize": .init(noun: "GitHub workflow", verb: "Draw it"),
        "cert.x509": .init(noun: "Certificate", verb: "Read it"),
        "hash.generate": .init(noun: "Hash", verb: "Show it"),
        "regex.test": .init(noun: "Pattern", verb: "Test it"),
        "csv.viewer": .init(noun: "CSV", verb: "Show the table"),
        "log.view": .init(noun: "Log", verb: "Read it"),
        "code.view": .init(noun: "Code", verb: "Read it"),
        "convert.json-csv": .init(noun: "CSV", verb: "Convert it"),
        "convert.yaml-json": .init(noun: "YAML", verb: "Convert it"),
        "cidr.calc": .init(noun: "Network range", verb: "Work it out"),
        "semver.compare": .init(noun: "Version", verb: "Read it"),
        "env.inspect": .init(noun: "Environment file", verb: "Check it"),
        "text.case": .init(noun: "Name", verb: "Change its case"),
        "text.lines": .init(noun: "List", verb: "Tidy it"),
        "string.inspect": .init(noun: "Text", verb: "Count it"),
        "lorem.ipsum": .init(noun: "Placeholder text", verb: "Make it"),
        "markdown.preview": .init(noun: "Markdown", verb: "Preview it"),
        "chmod.calc": .init(noun: "Permissions", verb: "Explain it"),
        "json.to-code": .init(noun: "Code types", verb: "Turn it into code"),
    ]
}

/// One line of somebody's text for a list. Secrets are recognised here so no list has to remember to hide them.
enum TextPreview {
    static let hidden = "Hidden, looks like a secret"

    static func isSecret(_ text: String, tool: AnyTool?) -> Bool {
        if tool?.historyEnabledByDefault == false || SmartBox.looksSecret(text) { return true }
        let sample = String(text.prefix(16_384))
        // A token inside something else (a header, a curl command), and a link with a password in it.
        return ["\\beyJ[\\w-]{8,}\\.eyJ[\\w-]{8,}", "(?i)\\bbearer\\s+[\\w.~+/-]{12,}", "://[^/\\s:@]+:[^/\\s:@]+@"]
            .contains { sample.range(of: $0, options: .regularExpression) != nil }
    }

    /// Line breaks and runs of spaces become one space, so indented text does not turn into gaps.
    static func line(_ text: String, limit: Int = 160) -> String {
        text.prefix(limit * 4).split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(limit).description
    }
}

extension ToolSession {
    /// Whether the screen still holds something the person put there: text on either side, a file, or a written option
    /// such as a pattern. (The filter under a result is not content, only a way of looking at it.)
    var holdsWork: Bool {
        if tool.io.input == .none || !inputText.isEmpty || !secondaryText.isEmpty || inputPayloadOverride != nil { return true }
        return tool.optionFields.contains { field in
            switch field.kind {
            case .text, .secret, .multiline: field.key != "query" && !option(field.key).stringValue.isEmpty && option(field.key) != field.defaultValue
            default: false
            }
        }
    }
}
