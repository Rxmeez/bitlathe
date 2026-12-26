import Foundation
import BitlatheCore

public struct CalculatorTool: DevTool {
    public static let id = "math.calc"
    public static let name = "Calculator"
    public static let summary = "Sums, percentages, tips, VAT, averages and totals, powers and roots, hex and binary operands, primes and factors, days in a month, leap years and ages"
    public static let category = ToolCategory.convert
    public static let symbol = "plus.forwardslash.minus"
    public static let keywords = ["calculator", "calculate", "sum", "math", "maths", "percent", "percentage", "add", "subtract", "multiply", "divide", "square root", "power", "modulo", "leap year", "age", "tip", "vat", "tax", "split", "bill", "average", "mean", "median", "total", "prime", "factors", "divisors", "working days"]
    public static let samples = [ToolSample("Percentage", "17% of 240"), ToolSample("Brackets", "(12 + 8) * 3 / 4"), ToolSample("Power", "2^16"), ToolSample("Square root", "sqrt 144"), ToolSample("Add a percentage", "240 + 20%"),
                                 ToolSample("Tip", "15% tip on 48"), ToolSample("Split", "split 128.50 between 3 people"), ToolSample("VAT", "add vat to 100"), ToolSample("Average", "average of 3, 4 and 8"), ToolSample("Hex", "0xFF & 0b1010"), ToolSample("Prime", "is 7919 a prime number"), ToolSample("Factors", "factors of 360"), ToolSample("Leap year", "is 2028 a leap year"), ToolSample("Age", "age from 1990-05-17")]
    public static let optionFields: [OptionField] = [.text("column", "Column", placeholder: "qty", default: "", help: "For a table: the column to total", advanced: true)]
    public struct Options: ToolOptions {
        /// With CSV or TSV: the column whose numbers are wanted.
        public var column = ""
        public init() {}
    }
    public init() {}

    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text.trimmed()
        guard !text.isEmpty else { throw ToolError.emptyInput }
        if !options.column.trimmed().isEmpty { return try table(input.text, options.column) }
        let lines = text.components(separatedBy: .newlines).map { $0.trimmed() }.filter { !$0.isEmpty }
        if lines.count > 1 { return try column(lines) }
        if let rows = Almanac.rows(for: text) { return ToolOutput(text: "", metadata: rows) }

        // A number by itself: nothing to work out, so what there is to say about it.
        if let n = NumberFacts.plain(text) { return ToolOutput(text: "", metadata: NumberFacts.facts(about: n)) }

        if let r = Reckoning.result(for: text) { return ToolOutput(text: "", metadata: r.rows) }

        let r = try Self.evaluate(text)
        var rows = [MetaRow("Answer", r.text, style: .mono, copy: r.plain)]
        // How it was read, unless that is what was typed: "square root of 2" is √2.
        if r.sum.filter({ $0 != " " }) != text.filter({ $0 != " " }) { rows.append(MetaRow("Sum", r.sum)) }
        if let n = r.wholeNumber {
            if r.isBitwise, n >= 0 {
                rows.append(MetaRow("Hex", "0x" + String(n, radix: 16).uppercased(), style: .mono))
                rows.append(MetaRow("Binary", "0b" + String(n, radix: 2), style: .mono))
            }
        } else if r.exact == nil || r.text.filter(\.isNumber).count > 6, abs(r.value) >= 0.01, abs(r.value) < 1e12 {
            rows.append(MetaRow("To 2 decimals", (r.value < 0 ? "-" : "") + r.currency + String(format: "%.2f", abs(r.value)), style: .mono))
        }
        if r.usesAngles { rows.append(MetaRow("Angles", "In radians")) }
        return ToolOutput(text: "", metadata: rows)
    }

    private static func evaluate(_ text: String) throws -> Calculator.Result {
        try Calculator.evaluate(Calculator.withoutQuestion(text).sum)
    }

    private func table(_ text: String, _ column: String) throws -> ToolOutput {
        guard let c = TableColumn(named: column, in: text) else { throw ToolError("There is no column called \"\(column.prefix(40))\"", hint: "The first line has to name the columns") }
        guard !c.values.isEmpty else { throw ToolError("There are no numbers under \(c.name)") }
        var rows = Reckoning.rows(for: c.values, leading: .total, sign: c.sign)
        if c.others > 0 { rows.append(MetaRow("Left out", Readable.count(c.others, "cell") + " without a number", style: .warning)) }
        if c.empty > 0 { rows.append(MetaRow("Empty", Readable.count(c.empty, "cell"))) }
        return ToolOutput(text: "", metadata: rows)
    }

    /// A sum on each line, and what they come to together.
    private func column(_ lines: [String]) throws -> ToolOutput {
        guard lines.count <= 1000 else { throw ToolError("Up to 1,000 lines at once") }
        var out: [String] = [], total: Decimal? = 0, sum = 0.0
        for line in lines {
            do {
                let r = try Self.evaluate(line)
                out.append("\(line) = \(r.text)")
                sum += r.value
                total = r.exact.flatMap { e in total.map { $0 + e } }
            } catch let e as ToolError { throw ToolError("\(line.prefix(40)): \(e.message)") }
        }
        let shown = Calculator.Result(value: sum, exact: total, sum: "", isBitwise: false, usesAngles: false)
        return ToolOutput(text: out.joined(separator: "\n"), metadata: [MetaRow("Total", shown.text, style: .mono, copy: shown.plain), MetaRow("Lines", Readable.whole(lines.count))])
    }

    public static func detect(_ s: String) -> DetectionScore? {
        guard s.utf8.count <= 200, !s.contains("\n") else { return nil }
        switch Calculator.looksLikeSum(s) {
        case .surely: return DetectionScore(0.9, "Sum")
        case .probably: return DetectionScore(0.6, "Sum")
        case .no: return nil
        }
    }
}
