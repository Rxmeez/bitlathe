import Foundation
import BitlatheCore

public struct TOMLFormatTool: DevTool {
    public static let id = "toml.format"
    public static let name = "TOML Formatter"
    public static let summary = "Tidy and check TOML; comments, quotes and order stay as they are"
    public static let category = ToolCategory.format
    public static let symbol = "doc.plaintext"
    public static let keywords = ["toml", "cargo", "pyproject", "config", "format", "validate"]
    public static let io = ToolIO.text(.toml, .toml)
    public static let samples = [ToolSample("Cargo.toml", "[package]\nname=\"bitlathe\"\nversion = \"0.1.0\"\n[dependencies]\nserde = { version = \"1\", features = [\"derive\"] }")]
    public static let optionFields: [OptionField] = [
        .mode([.init("format", "Format"), .init("validate", "Validate")], default: "format"),
    ]
    public struct Options: ToolOptions {
        public var mode = "format"
        public init() {}
    }
    public init() {}
    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text
        guard !text.trimmed().isEmpty else { throw ToolError.emptyInput }
        let v = try TOMLBridge.parse(text)
        let tables = v.tableCount
        let meta = tables > 0 ? [MetaRow("Tables", "\(tables)")] : []
        if options.mode == "validate" { return ToolOutput(text: text, language: .toml, metadata: meta, isValid: true) }
        // Only the layout moves. The result has to hold the same characters and read as the same data, or the text stays.
        let out = TextLayout.checked(TOMLLayout.format(text), against: text) { (try? TOMLBridge.parse($0)) == v }
        return ToolOutput(text: out ?? text, language: .toml, metadata: meta, warnings: out == nil ? [TextLayout.untouched] : [], isValid: true)
    }
    public static func detect(_ s: String) -> DetectionScore? {
        let hasTable = s.range(of: "(?m)^[ \\t]*\\[{1,2}[A-Za-z0-9_.\"' -]+\\]{1,2}[ \\t]*(#.*)?$", options: .regularExpression) != nil
        guard s.range(of: "(?m)^[ \\t]*[A-Za-z0-9_.\"'-]+[ \\t]*=[ \\t]*\\S", options: .regularExpression) != nil else { return nil }
        if hasTable {
            if (try? TOMLBridge.parse(s)) != nil { return DetectionScore(0.92, "TOML tables") }
            // Values without quotes: an INI file, which TOML tools can only reject.
            let quoted = s.range(of: "(?m)^[ \\t]*[A-Za-z0-9_.-]+[ \\t]*=[ \\t]*(\"|\\[|\\{)", options: .regularExpression) != nil
            return quoted ? DetectionScore(0.5, "TOML with a mistake") : nil
        }
        // No table: `title = "x"` lines, spaced as TOML writes them, with at least one quoted string, and it parses.
        let lines = s.split(whereSeparator: \.isLineBreak).filter { !$0.allSatisfy(\.isWhitespace) && !$0.hasPrefix("#") }
        guard lines.count >= 2, s.contains("\""), lines.first?.contains(" = ") == true, !s.contains(";"), (try? TOMLBridge.parse(s)) != nil else { return nil }
        return DetectionScore(0.85, "TOML tables")
    }
}
