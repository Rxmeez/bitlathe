import Foundation
import BitlatheCore

/// Engine: parses CSV and reports column statistics. The custom view renders a sortable, filterable table.
public struct CSVViewerTool: DevTool {
    public static let id = "csv.viewer"
    public static let seesLineEndings = true
    public static let name = "CSV Viewer"
    public static let summary = "View CSV/TSV as a sortable, filterable table with column statistics"
    public static let category = ToolCategory.convert
    public static let symbol = "tablecells.badge.ellipsis"
    public static let keywords = ["csv", "tsv", "table", "spreadsheet", "columns", "stats", "viewer"]
    public static let io = ToolIO.text(.csv, .plain)
    public static let samples = [ToolSample("Sales", "region,product,units,price,date\nNorth,Widget,12,9.99,2026-01-03\nSouth,Gadget,7,24.5,2026-01-04\nNorth,Gadget,3,24.5,2026-01-05\nEast,Widget,20,9.99,2026-01-06\nWest,Doohickey,1,99,2026-01-07")]
    public static let optionFields: [OptionField] = [
        .picker("delimiter", "Delimiter", [.init("auto", "Auto"), .init(",", "Comma"), .init("\t", "Tab"), .init(";", "Semicolon"), .init("|", "Pipe")], default: "auto"),
        .toggle("header", "First row is header", default: true),
        .text("sort", "Sort by", placeholder: "Column, or -column", help: "The name of a column. With a minus in front, from high to low", advanced: true),
    ]
    public struct Options: ToolOptions {
        public var delimiter = "auto"
        public var header = true
        public var sort = ""
        public init() {}
    }
    public init() {}

    public struct ColumnStats: Sendable, Equatable {
        public var name: String
        public var kind: String
        public var nonEmpty: Int
        public var unique: Int
        public var min: String?
        public var max: String?
        public var mean: String?
        public var sum: String?
    }

    public static func parse(_ text: String, options: Options) throws -> CSV.Table {
        try CSV.parse(text, delimiter: options.delimiter == "auto" ? nil : Character(options.delimiter), hasHeader: options.header)
    }

    public static func stats(_ table: CSV.Table) -> [ColumnStats] {
        table.header.indices.map { c in
            let values = table.rows.map { c < $0.count ? $0[c] : "" }
            let nonEmpty = values.filter { !$0.isEmpty }
            let numbers = nonEmpty.compactMap(JSONNumber.plain)
            let isNumeric = !nonEmpty.isEmpty && numbers.count == nonEmpty.count
            let isDate = !nonEmpty.isEmpty && nonEmpty.allSatisfy { $0.range(of: "^\\d{4}-\\d{2}-\\d{2}", options: .regularExpression) != nil }
            let isBool = !nonEmpty.isEmpty && nonEmpty.allSatisfy { ["true", "false", "yes", "no", "0", "1"].contains($0.lowercased()) }
            let kind = isNumeric ? (numbers.allSatisfy { JSONNumber.isWhole($0) } ? "integer" : "number") : (isDate ? "date" : (isBool ? "boolean" : "text"))
            var s = ColumnStats(name: table.header[c], kind: kind, nonEmpty: nonEmpty.count, unique: Set(nonEmpty).count)
            if isNumeric {
                s.min = numbers.min { JSONNumber.order($0, $1) == .orderedAscending }
                s.max = numbers.max { JSONNumber.order($0, $1) == .orderedAscending }
                // Added in tens: money adds up to the penny.
                if let sum = numbers.reduce(Optional(Decimal()), { a, b in a.flatMap { a in Decimal(string: b).map { a + $0 } } }), !sum.isNaN {
                    s.sum = "\(sum)"
                    var mean = sum / Decimal(numbers.count), short = Decimal()
                    NSDecimalRound(&short, &mean, abs(mean) < 1 ? 6 : 4, .plain)
                    s.mean = "\(short)"
                } else {
                    let sum = numbers.compactMap(Double.init).reduce(0, +)
                    if sum.isFinite { s.sum = "\(sum)"; s.mean = "\(sum / Double(numbers.count))" }
                }
            } else {
                s.min = nonEmpty.min()
                s.max = nonEmpty.max()
            }
            return s
        }
    }

    /// "integer · 5 filled · 4 unique · 1 … 20 · mean 8.6 · sum 43"
    static func describe(_ s: ColumnStats) -> String {
        var out = "\(s.kind) · \(s.nonEmpty) filled · \(s.unique) unique"
        if let low = s.min, let high = s.max { out += " · \(low) … \(high)" }
        if let mean = s.mean { out += " · mean \(mean)" }
        if let sum = s.sum { out += " · sum \(sum)" }
        return out
    }

    /// "-age" as a column and a direction. Nil when there is no such column.
    static func sort(_ text: String, header: [String]) -> CSVSort? {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return nil }
        if let i = header.firstIndex(of: t) { return CSVSort(column: i, ascending: true) }
        let name = t.hasPrefix("-") ? String(t.dropFirst()) : t
        guard let i = header.firstIndex(of: name) ?? header.firstIndex(where: { $0.lowercased() == name.lowercased() }) else { return nil }
        return CSVSort(column: i, ascending: name == t)
    }

    static func sortText(_ sort: CSVSort?, header: [String]) -> String {
        guard let sort, header.indices.contains(sort.column) else { return "" }
        return (sort.ascending ? "" : "-") + header[sort.column]
    }

    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text
        guard !text.trimmed().isEmpty else { throw ToolError.emptyInput }
        var table = try Self.parse(text, options: options)
        let stats = Self.stats(table)
        if let sort = Self.sort(options.sort, header: table.header) {
            let order = CSVTableModel.computeOrder(table: table, kinds: stats.map(\.kind), filter: "", sort: sort)
            table.rows = order.map { table.rows[$0] }
        } else if !options.sort.trimmed().isEmpty {
            throw ToolError("There is no column called “\(options.sort.trimmed())”", hint: "The columns are \(table.header.prefix(8).joined(separator: ", "))")
        }
        var rows: [MetaRow] = [MetaRow("Rows", "\(table.rows.count)"), MetaRow("Columns", "\(table.header.count)"), MetaRow("Delimiter", table.delimiter == "\t" ? "tab" : String(table.delimiter))]
        for s in stats { rows.append(MetaRow(s.name, Self.describe(s))) }
        // The text is the table drawn with characters, for the command line. What is copied is the data.
        let widths = table.header.indices.map { c in max(table.header[c].count, table.rows.prefix(500).map { c < $0.count ? $0[c].count : 0 }.max() ?? 0) }
        func line(_ cells: [String]) -> String { cells.enumerated().map { $0.element.padding(toLength: min(widths[$0.offset], 40), withPad: " ", startingAt: 0) }.joined(separator: " │ ") }
        var out = line(table.header) + "\n" + widths.map { String(repeating: "─", count: min($0, 40)) }.joined(separator: "─┼─")
        for r in table.rows.prefix(500) { out += "\n" + line(r) }
        if table.rows.count > 500 { out += "\n… \(table.rows.count - 500) more rows" }
        var result = ToolOutput(text: out, metadata: rows)
        result.whole = .text(options.sort.trimmed().isEmpty ? text : CSV.write(header: table.header, rows: table.rows, delimiter: table.delimiter, newline: CSV.newline(of: text)))
        result.suggestedFileName = "table.\(table.delimiter == "\t" ? "tsv" : "csv")"
        return result
    }

    public static func detect(_ s: String) -> DetectionScore? {
        guard let csv = JSONCSVTool.detect(s) else { return nil }
        return DetectionScore(min(csv.confidence + 0.1, 0.95), "Tabular data")
    }
}
