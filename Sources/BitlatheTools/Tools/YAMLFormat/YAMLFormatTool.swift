import Foundation
import BitlatheCore

public struct YAMLFormatTool: DevTool {
    public static let id = "yaml.format"
    public static let name = "YAML Formatter"
    public static let summary = "Tidy and check YAML; comments, quotes and order stay as they are"
    public static let category = ToolCategory.format
    public static let symbol = "list.bullet.indent"
    public static let keywords = ["yaml", "yml", "format", "validate", "lint"]
    public static let io = ToolIO.text(.yaml, .yaml)
    public static let samples = [ToolSample("Compose file", "version: '3'\nservices:\n    web:\n        image:   nginx\n        ports: [\"80:80\", \"443:443\"]\n        environment: {DEBUG: 'false', LEVEL: 3}")]
    public static let optionFields: [OptionField] = [
        .mode([.init("format", "Format"), .init("validate", "Validate")], default: "format"),
        .picker("indent", "Indent", [.init("2", "2 spaces"), .init("4", "4 spaces")], default: "2", visibleWhen: ("mode", ["format"])),
        .toggle("sortKeys", "Sort keys", help: "Sorting rewrites the text, so comments are not kept", visibleWhen: ("mode", ["format"])),
        .stepper("width", "Line width", min: 0, max: 200, step: 10, default: 80, help: "Where sorted YAML folds long text; 0 never does", visibleWhen: ("sortKeys", ["true"]), advanced: true),
    ]
    public struct Options: ToolOptions {
        public var mode = "format"
        public var indent = "2"
        public var sortKeys = false
        public var width = 80
        public init() {}
    }
    public init() {}

    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text
        guard !text.trimmed().isEmpty else { throw ToolError.emptyInput }
        let docs = try YAMLBridge.parse(text)
        var meta = [MetaRow("Documents", "\(docs.count)")]
        switch docs.first {
        case .object(let o): meta.append(MetaRow("Top-level keys", "\(o.count)"))
        case .array(let a): meta.append(MetaRow("Items", "\(a.count)"))
        default: break
        }
        if options.mode == "validate" { return ToolOutput(text: text, language: .yaml, metadata: meta, isValid: true) }
        let indent = Int(options.indent) ?? 2
        if options.sortKeys {
            let out = try docs.map { try YAMLBridge.serialize($0, indent: indent, width: options.width, sortKeys: true) }.joined(separator: "\n---\n")
            var lost: [String] = []
            if YAMLLayout.hasComments(text) { lost.append("comments") }
            if text.range(of: "(?m)(^|[ \\t])&[A-Za-z0-9_-]+([ \\t]|$)", options: .regularExpression) != nil { lost.append("anchors") }
            return ToolOutput(text: docs.count > 1 ? "---\n" + out : out, language: .yaml, metadata: meta,
                              warnings: lost.isEmpty ? [] : ["Sorting rewrote this file, and its \(lost.joined(separator: " and ")) did not survive"], isValid: true)
        }
        try Task.checkpoint()
        // Only the layout moves. The result has to hold the same characters and read as the same data, or the text stays.
        let out = TextLayout.checked(YAMLLayout.format(text, indent: indent), against: text) { (try? YAMLBridge.parse($0)) == docs }
        return ToolOutput(text: out ?? text, language: .yaml, metadata: meta, warnings: out == nil ? [TextLayout.untouched] : [], isValid: true)
    }

    public static func detect(_ s: String) -> DetectionScore? {
        guard s.hasNewline || s.hasPrefix("---"), !s.hasPrefix("{"), !s.hasPrefix("["), !s.hasPrefix("<"), !s.hasPrefix("\""), !s.hasPrefix("--- ") else { return nil }
        // Headers, stack traces, logs and Python all have lines ending in or split by a colon.
        guard !Detect.looksLikeHeaders(s), !Detect.looksLikeStackTrace(s), !Detect.looksLikeLog(s), Detect.otherLanguage(s) == nil else { return nil }
        let lines = s.split(whereSeparator: \.isLineBreak).prefix(60).filter { line in
            let t = line.drop { $0 == " " }
            return !t.isEmpty && !t.hasPrefix("#") && !t.hasPrefix("---") && !t.hasPrefix("...")
        }
        guard !lines.isEmpty else { return nil }
        func count(_ p: String) -> Int { lines.filter { $0.range(of: p, options: .regularExpression) != nil }.count }
        // A key as a program writes it, against one as a person does ("Ingredients: flour and eggs").
        let keys = count("^\\s*(- )*[\"']?[\\w.$/@*{-][\\w.$/@*{}~-]*[\"']?:(\\s|$)"), loose = count("^\\s*(- )?[\\w.\"'\\-/ ]+:(\\s|$)")
        let written = count("^[A-Z][a-z]*( \\w+)*: \\S+ \\S+")
        let items = count("^\\s*- \\S")
        guard keys + loose >= 2 || (s.hasPrefix("---\n") && keys + items >= 1), max(keys, loose) * 2 >= lines.count || (keys >= 1 && (keys + items) * 10 >= lines.count * 9) else { return nil }
        if s.contains("=") && !s.contains(": ") && !s.contains(":\n") { return nil }
        let isProse = written * 2 >= lines.count || keys * 2 < loose
        guard (try? YAMLBridge.parse(s)) != nil else {
            return isProse || keys * 10 < lines.count * 6 ? nil : DetectionScore(0.6, "YAML with a mistake")
        }
        return DetectionScore(isProse ? 0.45 : (keys + items) * 10 >= lines.count * 8 ? 0.92 : 0.8, "YAML mapping")
    }
}
