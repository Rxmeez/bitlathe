import Foundation
import BitlatheCore

public struct HTMLToJSXTool: DevTool {
    public static let id = "html.to-jsx"
    public static let name = "HTML → JSX"
    public static let summary = "Convert HTML to React JSX (className, htmlFor, style objects, self-closing tags)"
    public static let category = ToolCategory.convert
    public static let symbol = "atom"
    public static let keywords = ["html", "jsx", "react", "tsx", "convert", "component"]
    public static let io = ToolIO.text(.html, .javascript)
    public static let samples = [ToolSample("Form", "<div class=\"card\" style=\"color: red; margin-top: 4px\"><label for=\"name\">Name</label><input type=\"text\" id=\"name\" tabindex=\"0\" disabled><br><!-- note --><p>Hi &amp; bye</p></div>")]
    public static let optionFields: [OptionField] = [
        .toggle("component", "Wrap in component", default: true),
        .text("name", "Component", placeholder: "Component", default: "Component", visibleWhen: ("component", ["true"])),
        .toggle("typescript", "TypeScript", visibleWhen: ("component", ["true"])),
    ]
    public struct Options: ToolOptions {
        public var component = true
        public var name = "Component"
        public var typescript = false
        public init() {}
    }
    public init() {}

    static let voidTags: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"]

    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text
        guard !text.trimmed().isEmpty else { throw ToolError.emptyInput }
        let nodes = JSXNode.html(text)
        var writer = JSXWriter()
        var body = writer.write(nodes, level: options.component ? 2 : 0)
        var warnings = writer.warnings
        if body.isEmpty { throw ToolError("There is no markup here to convert") }
        // One element can stand alone. Words, a comment or several elements need something around them.
        let solid = nodes.filter { if case .text(let t) = $0 { return !t.trimmed().isEmpty }; return true }
        if solid.count != 1 || solid[0].element == nil {
            let pad = options.component ? "    " : ""
            body = writer.write(nodes, level: options.component ? 3 : 1)
            body = pad + "<>\n" + body + "\n" + pad + "</>"
        }
        if options.component {
            var name = options.name.trimmed()
            if name.wholeMatch(of: /[A-Z][\w$]*/) == nil { name = TypeModel.pascal(name); if name.first?.isLetter != true { name = "Component" } }
            body = "export function \(name)()\(options.typescript ? ": JSX.Element" : "") {\n  return (\n\(body)\n  );\n}"
        }
        if text.contains(/<!doctype/.ignoresCase()) { warnings.append("The doctype is left out, as JSX has none") }
        return ToolOutput(text: body, language: options.typescript ? .typescript : .javascript, warnings: warnings)
    }

    /// Tidy wraps fragments in html/body; dig down to the original content.
    static func findContent(_ el: XMLElement?) -> XMLElement? {
        guard let el else { return nil }
        if el.name == "root" { return el }
        for c in el.children ?? [] {
            if let ce = c as? XMLElement, let found = findContent(ce) { return found }
        }
        if el.name == "body" { return el }
        return nil
    }

    public static func detect(_ s: String) -> DetectionScore? {
        guard let h = HTMLFormatTool.detect(s), h.confidence >= 0.8, !s.lowercased().hasPrefix("<!doctype"), !s.lowercased().hasPrefix("<html") else { return nil }
        return DetectionScore(0.6, "HTML snippet → JSX")
    }
}
