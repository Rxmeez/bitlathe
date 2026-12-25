import Foundation
import BitlatheCore

/// A log as it was written, with its levels coloured, and the lines that matter one choice away.
public struct LogViewerTool: DevTool {
    public static let id = "log.view"
    public static let name = "Log Viewer"
    public static let summary = "Read a log with its levels coloured, and show only the errors or warnings"
    public static let category = ToolCategory.inspect
    public static let symbol = "text.line.first.and.arrowtriangle.forward"
    public static let keywords = ["log", "logs", "error", "warning", "level", "stack trace", "syslog", "filter", "console"]
    public static let io = ToolIO.text(.log, .log)
    public static let samples = [ToolSample("Server log", """
    2026-01-05T07:11:01.004Z INFO  [api] listening on :8080
    2026-01-05T07:11:02.123Z ERROR [api] req=9f1 timeout after 3000ms url=/v1/items
        at fetchItems (/app/items.js:42:11)
        at async handler (/app/server.js:18:5)
    2026-01-05T07:11:03.410Z WARN  [db] slow query 812ms
    2026-01-05T07:11:04.001Z INFO  [api] req=9f2 200 12ms
    """)]
    public static let optionFields: [OptionField] = [
        .segmented("level", "Show", [.init("all", "All lines"), .init("errors", "Errors"), .init("warnings", "Warnings")], default: "all"),
        .text("query", "Filter", placeholder: "Text to look for", help: "Only entries that contain this", advanced: true),
    ]
    public struct Options: ToolOptions {
        public var level = "all"
        public var query = ""
        public init() {}
    }
    public init() {}

    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text
        guard !text.trimmed().isEmpty else { throw ToolError.emptyInput }
        let entries = LogText.entries(text)
        try Task.checkpoint()
        let counts = LogText.counts(entries)
        var meta: [MetaRow] = []
        if counts.errors > 0, options.level != "warnings" { meta.append(MetaRow("Errors", "\(counts.errors)", style: .danger)) }
        if counts.warnings > 0, options.level != "errors" { meta.append(MetaRow("Warnings", "\(counts.warnings)", style: .warning)) }
        let query = options.query.trimmed()
        guard options.level != "all" || !query.isEmpty else { return ToolOutput(text: text, language: .log, metadata: meta) }
        let wanted = entries.filter { entry in
            (options.level == "all" || entry.level == (options.level == "errors" ? .error : .warning))
                && (query.isEmpty || entry.lines.contains { $0.range(of: query, options: .caseInsensitive) != nil })
        }
        if !query.isEmpty { meta.append(MetaRow("Matches", "\(wanted.count)")) }
        return ToolOutput(text: wanted.flatMap(\.lines).joined(separator: "\n"), language: .log, metadata: meta)
    }

    public static func detect(_ s: String) -> DetectionScore? {
        // "2024-06-01T14:00:00Z for someone in new york" is a question about a time.
        if !s.contains("\n"), s.range(of: "(?i)^\\s*\\d{4}-\\d\\d-\\d\\d[T ][\\d:.,]+(?:Z|[+-]\\d\\d:?\\d\\d)?\\s+(?:for|in|to|as|is|what|when|plus|minus|from)\\b", options: .regularExpression) != nil { return nil }
        let isTrace = Detect.looksLikeStackTrace(s)
        // One line is a message, and what it carries (JSON, a query) is worth more than the line.
        if Detect.looksLikeLog(s) || isTrace && Detect.startsLikeLog(s) { return DetectionScore(s.contains("\n") ? 0.85 : 0.72, "Log") }
        return isTrace ? DetectionScore(0.85, "Stack trace") : nil
    }
}
