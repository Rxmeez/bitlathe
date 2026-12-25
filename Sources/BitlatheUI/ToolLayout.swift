import Foundation
import BitlatheCore

/// How a tool's screen is arranged. Decided from what the tool takes and gives, in one place that tests can read.
public enum ToolLayout: Equatable, Sendable {
    /// Formatters: one document, formatted where it stands, with its original a click away.
    case document
    /// Source beside result (or above it, when the person chose that).
    case convert
    /// A short source on top that grows with its text, and the result with the rest of the window.
    case field
    /// Nothing goes in but options.
    case generator

    public static func of(_ tool: AnyTool, options: OptionValues = [:]) -> ToolLayout {
        if tool.io.input == .none || (tool.id == "id.generate" && mode(tool, options) == "generate") { return .generator }
        if tool.category == .format || tool.isViewer { return .document }
        if tool.io.input == .text, !tool.io.dualInput {
            if short.contains(tool.id) || ToolSession.prefersCompactInput(tool) { return .field }
        }
        return .convert
    }

    /// Tools whose samples run over several lines or a long one, but whose input is still a line of text.
    private static let short: Set<String> = ["useragent.parse", "qr.code", "image.placeholder", "punycode.idn", "id.generate"]

    /// Tools that take text but have something to say without any: a new PKCE pair, the default placeholder image,
    /// the list of .gitignore templates, a handful of new IDs.
    public static func runsWithoutInput(_ tool: AnyTool, options: OptionValues = [:]) -> Bool {
        switch tool.id {
        case "id.generate": mode(tool, options) == "generate"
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
