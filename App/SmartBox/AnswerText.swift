import Foundation
import BitlatheCore
import BitlatheUI
import BitlatheTools

/// The words around an answer on the home page. The engine names the answer itself (`SmartBox.headline`); a tool screen
/// names its two sides (`PaneLabels`).
enum AnswerText {

    static func title(_ action: SmartBox.Action) -> String {
        if let headline = action.headline { return headline }
        if let step = action.then {
            return "\(SmartBox.headline(action) ?? action.title), "
                + lowerFirst(SmartBox.headline(step.tool, options: step.options) ?? step.tool.name)
        }
        return [action.title, action.detail].compactMap { $0 }.joined(separator: ", ")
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
        if action.tool.category == .format, action.tool.id != "text.lines", action.then == nil, action.options["mode"] == nil, action.options["inputMode"]?.stringValue != "repair",
           action.title == action.tool.name { return "Format" }
        if action.options["rows"]?.stringValue == "markdown" { return "As a Markdown table" }
        // Asked for as two steps, or by way of JSON: the engine has named it. A step the app added is named below.
        if action.then != nil, action.headline != nil, !action.title.contains("→") { return action.title }
        if action.then == nil, action.title == action.tool.name, let short = ["env.inspect": "Names and values", "log.view": "All lines", "code.view": "Code", "csv.viewer": "Table", "http.reference": "Status and headers", "code.to-curl": "As cURL", "markdown.preview": "Preview", "gha.visualize": "Diagram", "k8s.visualize": "Diagram"][action.tool.id] { return short }
        // The tool goes both ways, and works out which from the text.
        if action.then == nil, action.tool.id == "convert.markdown-html", action.options["direction"] == nil { return action.reason.contains("HTML") ? "As Markdown" : "As HTML" }
        if action.tool.category == .convert, let target = direction(action.options)?.to { return "As \(target)" }
        if action.then == nil, action.tool.category == .encode, let mode = action.options["mode"]?.stringValue, mode == "decode" || mode == "encode", action.title == action.tool.name {
            return action.tool.id == "url.encode" ? "URL-\(mode)" : "\(mode.capitalized) \(noun(action.tool))"
        }
        if action.opensTool { return action.title }
        if let step = action.then { return "\(noun(action.tool)), then \(noun(step.tool))" }
        return action.detail.map { "\(action.title), \(lowerFirst($0))" } ?? action.title
    }

    /// Labels for a row of them. Where two tools could both "Format" it, each after the first says as what.
    static func chips(_ actions: [SmartBox.Action]) -> [String] {
        var seen: Set<String> = []
        return actions.map { action in
            let title = chip(action)
            return seen.insert(title).inserted ? title : "\(title) as \(noun(action.tool))"
        }
    }

    /// Directions are named "yaml2json" throughout the converters.
    private static func direction(_ options: OptionValues) -> (from: String, to: String)? {
        let parts = (options["direction"]?.stringValue ?? "").split(separator: "2").map { formatNames[String($0)] ?? String($0).uppercased() }
        return parts.count == 2 ? (parts[0], parts[1]) : nil
    }

    private static let formatNames = ["json": "JSON", "yaml": "YAML", "csv": "CSV", "toml": "TOML", "xml": "XML", "plist": "a property list",
                                      "php": "a PHP array", "query": "a query string", "html": "HTML", "md": "Markdown"]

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
    case facts(headline: String?, rows: [MetaRow], more: [MetaRow] = [])
    /// The same, where the tool wrote them as lines of text ("camelCase   helloWorld").
    case pairs([MetaRow])
    /// Text to read or scroll, a picture, a diagram.
    case document

    private static let maxValues = 24
    private static let maxValueLength = 240

    static func of(_ output: ToolOutput, tool: AnyTool, input: String, facet: String?, wants fact: String? = nil) -> AnswerShape {
        // Which fact is the answer is settled in the engine, for the screen and for Copy alike.
        if facet == nil, let answer = SmartBox.answer(output, tool: tool, input: input, wants: fact) { return .facts(headline: answer.headline, rows: answer.rows, more: answer.more) }
        guard facet == nil, ResultViewRegistry.builder(for: tool.id) == nil else { return .document }
        switch output.payload {
        case .none: return output.metadata.isEmpty ? .document : .facts(headline: nil, rows: output.metadata)
        case .text(let text):
            if text.isEmpty { return output.metadata.isEmpty ? .document : .facts(headline: output.facets.first?.payload.text, rows: output.metadata) }
            guard text.utf8.count <= maxValues * maxValueLength, output.language == .plain else { return .document }
            let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isLineBreak).map(String.init)
            if lines.count == 1, output.metadata.count > 6 { return .facts(headline: text.count <= maxValueLength ? text : nil, rows: output.metadata) }
            // Every line is also a labelled fact (all hashes of a text): the labels make the better list.
            let facts = Set(output.metadata.map(\.value))
            if lines.count > 1, lines.allSatisfy({ line in facts.contains { !$0.isEmpty && line.hasSuffix($0) } }) { return .facts(headline: nil, rows: output.metadata) }
            if let pairs = pairs(in: lines) { return .pairs(pairs) }
            guard lines.count <= maxValues, lines.allSatisfy({ $0.count <= maxValueLength }) else { return .document }
            if lines.count == 1 { return .values(lines) }
            let isList = tool.category == .generate && !lines.contains { $0.isEmpty || $0.contains("  ") }
            return isList ? .values(lines) : .document
        default: return .document
        }
    }

    /// A value or a few facts, rather than a document, a table or a picture.
    static func isShort(_ shown: SmartBoxModel.Shown) -> Bool {
        guard let session = shown.result, let output = session.output, !shown.action.isComparison else { return false }
        return of(output, tool: session.tool, input: session.inputText, facet: session.selectedFacet, wants: shown.action.answerFact) != .document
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
        guard SmartBoxModel.mistake(in: session) == nil, let output = session.output, !output.isNotice else { return "" }
        if session.tool.id == "text.diff", let lines = DiffPreview.lineText(session.inputText, session.secondaryText) { return lines }
        if session.selectedFacet == nil, let answer = SmartBox.answer(output, tool: session.tool, input: session.inputText, wants: fact) { return answer.copyText }
        let facts = output.metadata.filter { !$0.value.isEmpty }
            .map { "\($0.label.trimmingCharacters(in: .whitespaces)): \($0.copyText)" }.joined(separator: "\n")
        if case .facts(let headline?, _, _) = of(output, tool: session.tool, input: session.inputText, facet: session.selectedFacet, wants: fact) { return headline }
        if session.selectedFacet == nil, let whole = output.whole?.text { return whole }
        let text = session.outputText
        return text.isEmpty ? facts : text
    }
}
