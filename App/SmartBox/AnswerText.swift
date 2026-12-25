import Foundation
import BitlatheCore
import BitlatheUI
import BitlatheTools

/// The words over an answer, made from the action when the engine did not supply a headline.
enum AnswerText {

    static func title(_ action: SmartBox.Action, isValid: Bool? = nil) -> String {
        if let headline = action.headline { return headline }
        if let step = action.then {
            return "\(title(tool: action.tool, options: action.options, fallback: action.title, isValid: nil)), "
                + lowerFirst(title(tool: step.tool, options: step.options, fallback: step.tool.name, isValid: nil))
        }
        if action.key.hasSuffix("&lines") { return "JSON Lines, joined into an array" }
        let fallback = [action.title, action.detail].compactMap { $0 }.joined(separator: ", ")
        return title(tool: action.tool, options: action.options, fallback: fallback, isValid: isValid)
    }

    private static func title(tool: AnyTool, options: OptionValues, fallback: String, isValid: Bool?) -> String {
        func option(_ key: String) -> String { options[key]?.stringValue ?? "" }
        let name = noun(tool)
        switch tool.id {
        case "text.lines":
            return ["sort": "Sorted lines", "dedupe": "Without duplicates", "reverse": "Reversed lines", "shuffle": "Shuffled lines",
                    "trim": "Trimmed lines", "number": "Numbered lines"][option("operation")] ?? fallback
        case "id.generate": return option("mode") == "decode" ? "Decoded identifier" : identifiers(option("kind"), options["count"]?.intValue ?? 1) ?? fallback
        case "random.string": return randoms(option("kind"), options["count"]?.intValue ?? 1) ?? fallback
        case "hash.generate":
            let choice = label(of: option("algorithm"), field: "algorithm", in: tool)
            return choice.map { "\($0) hash" } ?? "Every hash"
        case "text.case": return label(of: option("target"), field: "target", in: tool).map { "In \($0)" } ?? "Every case"
        case "url.encode": return option("mode") == "decode" ? "URL-decoded text" : "URL-encoded text"
        case "time.unix": return "Date and time"
        case "color.convert": return "Colour"
        case "url.parse": return "URL, part by part"
        case "jwt.debug": return "Decoded JWT"
        case "cron.parse": return "Cron schedule"
        case "csv.viewer": return "Table"
        case "markdown.preview": return "Markdown as HTML"
        case "gha.visualize": return "GitHub Actions workflow"
        case "k8s.visualize": return "Kubernetes resources"
        case "string.inspect": return "About this text"
        case "number.base": return "Number in other bases"
        case "useragent.parse": return "Browser and device"
        case "cidr.calc": return "Subnet"
        default: break
        }
        switch tool.category {
        case .format:
            if option("inputMode") == "repair" { return "Repaired \(name)" }
            switch option("mode") {
            case "minify": return "Minified \(name)"
            case "validate": return isValid == false ? "Invalid \(name)" : "Valid \(name)"
            default: return "Formatted \(name)"
            }
        case .encode:
            switch option("mode") {
            case "decode": return "Decoded \(name)"
            case "encode": return "Encoded as \(name)"
            default: return fallback
            }
        case .convert:
            return direction(options).map { "\($0.from) as \($0.to)" } ?? fallback
        default: return fallback
        }
    }

    /// "JSON Formatter" → "JSON": what the data is, rather than what the tool is called.
    static func noun(_ tool: AnyTool) -> String {
        if let known = ["time.unix": "a date", "color.convert": "a colour", "markdown.preview": "Markdown", "csv.viewer": "CSV",
                        "gha.visualize": "a workflow", "id.generate": "an identifier", "text.case": "a name", "cron.parse": "a cron schedule", "html.entities": "HTML entities"][tool.id] { return known }
        for suffix in [" Formatter", " Debugger", " Parser", " Converter", " Viewer", " Preview", " Visualizer", " Inspector", " Decoder", " Calculator", " String"]
        where tool.name.hasSuffix(suffix) { return String(tool.name.dropLast(suffix.count)) }
        return tool.name
    }

    /// Short label for the row of alternatives. A formatter's own modes read as verbs next to each other.
    static func chip(_ action: SmartBox.Action) -> String {
        if action.reason == "Works on any text", let plain = plainTitles[action.tool.id] { return plain }
        if action.tool.category == .format, action.tool.id != "text.lines", action.then == nil, action.options["mode"] == nil, action.options["inputMode"]?.stringValue != "repair",
           action.title == action.tool.name { return "Format" }
        if action.then == nil, let short = ["csv.viewer": "Table", "markdown.preview": "Preview", "gha.visualize": "Diagram", "k8s.visualize": "Diagram"][action.tool.id] { return short }
        if action.tool.category == .convert, let target = direction(action.options)?.to { return "As \(target)" }
        if action.then == nil, action.tool.category == .encode, let mode = action.options["mode"]?.stringValue, mode == "decode" || mode == "encode", action.title == action.tool.name {
            return action.tool.id == "url.encode" ? "URL-\(mode)" : "\(mode.capitalized) \(noun(action.tool))"
        }
        if action.opensTool { return action.title }
        if let step = action.then { return "\(noun(action.tool)), then \(noun(step.tool))" }
        return action.detail.map { "\(action.title), \(lowerFirst($0))" } ?? action.title
    }

    /// Directions are named "yaml2json" throughout the converters.
    private static func direction(_ options: OptionValues) -> (from: String, to: String)? {
        let parts = (options["direction"]?.stringValue ?? "").split(separator: "2").map { formatNames[String($0)] ?? String($0).uppercased() }
        return parts.count == 2 ? (parts[0], parts[1]) : nil
    }

    /// The tools for any text, named by what they do.
    static let plainTitles = ["string.inspect": "Count and inspect", "text.case": "Change the case", "text.lines": "Work on the lines",
                              "hash.generate": "Hash it", "url.encode": "Encode for a URL", "base64.text": "Encode as Base64"]

    private static let formatNames = ["json": "JSON", "yaml": "YAML", "csv": "CSV", "toml": "TOML", "xml": "XML", "plist": "a property list",
                                      "php": "a PHP array", "query": "a query string", "html": "HTML", "md": "Markdown"]

    private static func identifiers(_ kind: String, _ count: Int) -> String? {
        let version = kind.hasPrefix("uuid") ? ", version \(kind.dropFirst(4))" : ""
        guard let name = kind.hasPrefix("uuid") ? "UUID" : ["ulid": "ULID", "nanoid": "Nano ID", "objectid": "ObjectId"][kind] else { return nil }
        return (count == 1 ? name : "\(count) \(name)s") + version
    }

    private static func randoms(_ kind: String, _ count: Int) -> String? {
        guard let name = ["password": "Password", "passphrase": "Passphrase", "pin": "PIN", "hex": "Random hex"][kind] else { return nil }
        if count == 1 { return name }
        return kind == "hex" ? "\(count) random hex strings" : "\(count) \(kind == "pin" ? "PIN" : name.lowercased())s"
    }

    private static func label(of value: String, field key: String, in tool: AnyTool) -> String? {
        guard !value.isEmpty, value != "all", let field = tool.optionFields.first(where: { $0.key == key }) else { return nil }
        switch field.kind {
        case .segmented(let choices), .picker(let choices): return choices.first { $0.value == value }?.label
        default: return nil
        }
    }

    private static func lowerFirst(_ s: String) -> String {
        // "Formatted JSON" mid-sentence is "formatted JSON"; an acronym keeps its capitals.
        guard let second = s.dropFirst().first, second.isLowercase else { return s }
        return s.prefix(1).lowercased() + s.dropFirst()
    }
}

/// How an answer is best shown.
@MainActor
enum AnswerShape: Equatable {
    /// One or a few short values (a hash, two UUIDs): large type, one row each.
    case values([String])
    /// A list of facts, under the value that matters most, if there is one (a timestamp, a colour, a URL).
    case facts(headline: String?)
    /// The same, where the tool wrote them as lines of text ("camelCase   helloWorld").
    case pairs([MetaRow])
    /// Text to read or scroll, a picture, a diagram.
    case document

    private static let repeatsInput: Set<String> = ["url.parse", "string.inspect"]
    private static let maxValues = 24
    private static let maxValueLength = 240

    static func of(_ output: ToolOutput, tool: AnyTool, facet: String?, wants fact: String? = nil) -> AnswerShape {
        // A moment in time is answered in words a person reads; the machine formats are in the rows below.
        let fact = fact ?? (tool.id == "time.unix" ? "Local (" : nil)
        if facet == nil, let fact, let row = output.metadata.first(where: { $0.label == fact || (fact.hasSuffix("(") && $0.label.hasPrefix(fact)) }) { return .facts(headline: row.value) }
        guard facet == nil, ResultViewRegistry.builder(for: tool.id) == nil else { return .document }
        switch output.payload {
        case .none: return output.metadata.isEmpty ? .document : .facts(headline: nil)
        case .text(let text):
            // The text these tools return is the input again (or the facts as JSON): the facts are the answer.
            if repeatsInput.contains(tool.id), !output.metadata.isEmpty, tool.id == "url.parse" || !text.contains("\n") { return .facts(headline: nil) }
            if text.isEmpty { return output.metadata.isEmpty ? .document : .facts(headline: output.facets.first?.payload.text) }
            guard text.utf8.count <= maxValues * maxValueLength, output.language == .plain else { return .document }
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            if lines.count == 1, output.metadata.count > 6 { return .facts(headline: text.count <= maxValueLength ? text : nil) }
            // Every line is also a labelled fact (all hashes of a text): the labels make the better list.
            let facts = Set(output.metadata.map(\.value))
            if lines.count > 1, lines.allSatisfy({ line in facts.contains { !$0.isEmpty && line.hasSuffix($0) } }) { return .facts(headline: nil) }
            if let pairs = pairs(in: lines) { return .pairs(pairs) }
            guard lines.count <= maxValues, lines.allSatisfy({ $0.count <= maxValueLength }) else { return .document }
            if lines.count == 1 { return .values(lines) }
            let isList = tool.category == .generate && !lines.contains { $0.isEmpty || $0.contains("  ") }
            return isList ? .values(lines) : .document
        default: return .document
        }
    }

    /// Lines that are all "label, a gap, value", with the values in one column.
    private static func pairs(in lines: [String]) -> [MetaRow]? {
        guard lines.count > 2 else { return nil }
        var column: Int?
        var rows: [MetaRow] = []
        for line in lines {
            guard let gap = line.range(of: "  +", options: .regularExpression), gap.lowerBound > line.startIndex, gap.upperBound < line.endIndex else { return nil }
            let at = line.distance(from: line.startIndex, to: gap.upperBound)
            guard column == nil || column == at else { return nil }
            column = at
            rows.append(MetaRow(String(line[..<gap.lowerBound]), String(line[gap.upperBound...]), style: .mono))
        }
        return rows
    }

    /// What Copy puts on the clipboard: what the screen shows as the answer.
    static func copyText(_ session: ToolSession, wants fact: String? = nil) -> String {
        guard session.error == nil, let output = session.output else { return "" }
        if session.tool.id == "text.diff", let lines = DiffPreview.lineText(session.inputText, session.secondaryText) { return lines }
        let facts = output.metadata.filter { !$0.value.isEmpty }
            .map { "\($0.label.trimmingCharacters(in: .whitespaces)): \($0.value)" }.joined(separator: "\n")
        if case .facts(let headline) = of(output, tool: session.tool, facet: session.selectedFacet, wants: fact) {
            if let headline { return headline }
            if repeatsInput.contains(session.tool.id) { return facts }
        }
        let text = session.outputText
        return text.isEmpty ? facts : text
    }
}
