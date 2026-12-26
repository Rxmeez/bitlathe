import Foundation
import BitlatheCore

public struct XMLFormatTool: DevTool {
    public static let id = "xml.format"
    public static let name = "XML Formatter"
    public static let summary = "Format, minify and check XML"
    public static let category = ToolCategory.format
    public static let symbol = "chevron.left.slash.chevron.right"
    public static let keywords = ["xml", "beautify", "minify", "validate", "pretty"]
    public static let io = ToolIO.text(.xml, .xml)
    public static let samples = [ToolSample("Feed", "<?xml version=\"1.0\"?><rss version=\"2.0\"><channel><title>Bitlathe</title><item><title>Hello</title><link>https://example.com</link></item></channel></rss>")]
    public static let optionFields: [OptionField] = [
        .mode([.init("format", "Format"), .init("minify", "Minify"), .init("validate", "Validate")], default: "format"),
        .picker("indent", "Indent", [.init("2", "2 spaces"), .init("4", "4 spaces"), .init("tab", "Tab")], default: "2", visibleWhen: ("mode", ["format"])),
        .toggle("declaration", "XML declaration", default: true, visibleWhen: ("mode", ["format"])),
    ]
    public struct Options: ToolOptions {
        public var mode = "format"
        public var indent = "2"
        public var declaration = true
        public init() {}
    }
    public init() {}

    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text
        guard !text.trimmed().isEmpty else { throw ToolError.emptyInput }
        let doc: XMLDocument
        do {
            doc = try XMLDocument(xmlString: XMLJSON.asUTF8(text), options: [.nodePreserveCDATA])
        } catch {
            throw Self.translate(error, text: text)
        }
        let rootName = doc.rootElement()?.name ?? "?"
        let meta = [MetaRow("Root", rootName), MetaRow("Elements", "\(Self.count(doc.rootElement()))")]
        switch options.mode {
        case "validate":
            return ToolOutput(text: text, language: .xml, metadata: meta, isValid: true)
        case "minify":
            return ToolOutput(text: XMLLayout.write(text, indent: nil, declaration: options.declaration), language: .xml, metadata: meta, isValid: true)
        default:
            let unit = options.indent == "tab" ? "\t" : options.indent == "4" ? "    " : "  "
            return ToolOutput(text: XMLLayout.write(text, indent: unit, declaration: options.declaration), language: .xml, metadata: meta, isValid: true)
        }
    }

    static func count(_ node: XMLNode?) -> Int {
        guard let el = node as? XMLElement else { return 0 }
        return 1 + (el.children ?? []).reduce(0) { $0 + count($1) }
    }

    static func translate(_ error: any Error, text: String) -> ToolError {
        PlainErrors.xml((error as NSError).localizedDescription, text: text)
    }

    public static func detect(_ s: String) -> DetectionScore? {
        guard s.hasPrefix("<") else { return nil }
        // An SVG is XML, but nobody pastes a drawing to indent it.
        if s.contains("<svg") { return DetectionScore(0.7, "XML declaration") }
        if s.hasPrefix("<?xml") { return DetectionScore(Detect.parsesAsXML(s) ? 0.95 : 0.8, "XML declaration") }
        // What the document is, its first element says: a <note> may well have a <body>.
        guard s.hasSuffix(">"), s.lowercased().range(of: "^(<!--[\\s\\S]*?-->\\s*)*<(html|body|div|span|p|a)\\b", options: .regularExpression) == nil else { return nil }
        if Detect.parsesAsXML(s) { return DetectionScore(HTMLFormatTool.detect(s) == nil ? 0.92 : 0.6, "XML markup") }
        if s.range(of: "</[A-Za-z][\\w:.-]*>\\s*$", options: .regularExpression) != nil, !Detect.looksLikeJSX(s) { return DetectionScore(0.65, "XML markup") }
        return nil
    }
}
