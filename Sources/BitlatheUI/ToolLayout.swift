import Foundation
import BitlatheCore

/// How a tool's screen is arranged. Decided from what the tool takes and gives, in one place that tests can read.
public enum ToolLayout: Equatable, Sendable {
    /// Formatters: one document, formatted where it stands, with its original a click away.
    case document
    /// The source on top, in a field, and what was made of it below.
    case convert
    /// Nothing goes in but options.
    case generator

    public static func of(_ tool: AnyTool, options: OptionValues = [:]) -> ToolLayout {
        if tool.io.input == .none || (tool.id == "id.generate" && mode(tool, options) == "generate") { return .generator }
        if tool.category == .format || tool.isViewer { return .document }
        return .convert
    }

    /// Whether an empty source asks for a line of text, rather than for a document.
    public static func takesALine(_ tool: AnyTool) -> Bool { short.contains(tool.id) || ToolSession.prefersCompactInput(tool) }

    /// Tools whose samples run over several lines or a long one, but whose input is still a line of text.
    private static let short: Set<String> = ["useragent.parse", "qr.code", "image.placeholder", "punycode.idn", "id.generate"]

    /// Tools that take text but have something to say without any: a new PKCE pair, the default placeholder image,
    /// the list of .gitignore templates, a handful of new IDs.
    public static func runsWithoutInput(_ tool: AnyTool, options: OptionValues = [:]) -> Bool {
        switch tool.id {
        case "id.generate": mode(tool, options) == "generate"
        // A pattern is explained before there is a text to try it on.
        case "regex.test": options["pattern"]?.stringValue.isEmpty == false
        case "oauth.pkce", "image.placeholder", "gitignore.build": true
        default: tool.io.input == .none
        }
    }

    /// Whether running again with the same input gives something new, which is when "Again" is worth offering.
    public static func isRandom(_ tool: AnyTool, options: OptionValues = [:], input: String = "") -> Bool {
        switch tool.id {
        case "id.generate": mode(tool, options) == "generate" && !["uuid5", "uuid3", "nil"].contains(options["kind"]?.stringValue ?? "")
        case "oauth.pkce": input.isEmpty
        default: tool.io.input == .none
        }
    }

    private static func mode(_ tool: AnyTool, _ options: OptionValues) -> String {
        (options["mode"] ?? tool.optionFields.first { $0.key == "mode" }?.defaultValue)?.stringValue ?? ""
    }
}
