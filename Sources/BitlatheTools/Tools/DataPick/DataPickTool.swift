import Foundation
import BitlatheCore

/// The screen for `DataPick`: rows by a condition, chosen columns, the first few, keys only.
public struct DataPickTool: DevTool {
    public static let id = "data.pick"
    public static let seesLineEndings = true
    public static let name = "Pick from Data"
    public static let summary = "Rows of CSV or JSON by a condition, chosen columns, the first or last few, keys only"
    public static let category = ToolCategory.convert
    public static let symbol = "line.3.horizontal.decrease"
    public static let keywords = ["filter", "select", "rows", "columns", "where", "pick", "csv", "json", "keys", "top", "query", "condition"]
    public static let samples = [ToolSample("Rows over 30", "id,name,age\n1,Ann,34\n2,Bo,19\n3,Cy,41", options: ["rows": .string("age > 30")])]
    public static let optionFields: [OptionField] = [
        .text("rows", "Rows where", placeholder: "age > 30 and city = Leeds", help: "= != > >= < <= contains, starts with, ends with, is empty. Join with and, or"),
        .text("columns", "Columns", placeholder: "All, or name, email", help: "Their names, with commas between them"),
        .text("leaveOut", "Leave out", placeholder: "id", help: "Columns to drop"),
        .text("sort", "Sort by", placeholder: "Column, or -column", help: "With a minus in front, from high to low"),
        .text("take", "Take", placeholder: "first 10", help: "first 10, last 5, skip 2, skip last 1, or 3-8"),
        .toggle("header", "Names in the first line", default: true, visibleWhen: ("show", ["data"])),
        .segmented("show", "Show", [.init("data", "Data"), .init("keys", "Names"), .init("values", "Values")], default: "data"),
    ]
    public struct Options: ToolOptions {
        public var rows = ""
        public var columns = ""
        public var leaveOut = ""
        public var sort = ""
        public var take = ""
        public var show = "data"
        public var header = true
        public init() {}
    }
    public init() {}

    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        guard !input.text.trimmed().isEmpty else { throw ToolError.emptyInput }
        guard let source = DataPick.Source.read(input.text) else { throw ToolError("This is not a table", hint: "CSV with a header line, or JSON objects") }
        do {
            var pick = DataPick()
            pick.conditions = try DataPick.conditions(options.rows)
            pick.columns = DataPick.names(options.columns)
            pick.leftOut = DataPick.names(options.leaveOut)
            let sort = options.sort.trimmed()
            if !sort.isEmpty { pick.descending = sort.hasPrefix("-"); pick.sortBy = pick.descending ? String(sort.dropFirst()).trimmed() : sort }
            if !options.take.trimmed().isEmpty {
                guard let take = DataPick.Take(options.take) else { throw ToolError("“\(options.take.trimmed())” is not a part of the rows", hint: "first 10, last 5, skip 2 or 3-8") }
                pick.take = take
            }
            pick.show = DataPick.Show(rawValue: options.show) ?? .data
            pick.header = options.header
            pick = pick.settled(in: source)
            let out = try pick.run(on: source, newline: CSV.newline(of: input.text)), kept = try pick.rows(of: source).count
            var meta = [MetaRow("Rows", "\(kept)"), MetaRow("Of", "\(source.rowCount)"), MetaRow("Columns", try pick.keptColumns(of: source).joined(separator: ", "))]
            if case .object = source { meta.removeFirst(2) }
            if pick.show == .keys { meta = [MetaRow("Names", "\(try pick.keptColumns(of: source).count)")] }
            return ToolOutput(text: out.text, language: out.isJSON ? .json : pick.show == .data ? .csv : .plain, metadata: meta)
        } catch let p as DataPick.Problem { throw ToolError(p.message, hint: p.hint) }
    }
}
