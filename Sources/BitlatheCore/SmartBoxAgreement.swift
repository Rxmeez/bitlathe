import Foundation

// MARK: - The answer is about what was asked

extension SmartBox {
    /// The title says what the answer is about, so the two have to agree: the number in the title is the number the tool
    /// worked with, and every fact that was asked for by name is there. A result that fails this is not shown as an answer.
    public static func contradicts(_ action: Action, _ output: ToolOutput) -> Bool {
        guard action.then == nil, !action.opensTool else { return false }
        if let wants = action.answerFact, wants != allRuns, !output.metadata.contains(where: { $0.label == "── \(wants)" }) {
            // A text on its own (a chart, a list) has no facts to look for.
            let named = wants.split(whereSeparator: \.isLineBreak).map(String.init)
            if !output.metadata.isEmpty, output.text.isEmpty || named.count > 1, named.contains(where: { fact($0, in: output) == nil }) { return true }
        }
        guard let title = action.headline?.lowercased(), let input = action.inputOverride, input.utf8.count <= 100 else { return false }
        func plain(_ s: some StringProtocol) -> String { String(s).filter { !", _".contains($0) }.lowercased() }
        switch action.tool.id {
        case "number.base":
            guard let read = fact("Read as", in: output)?.value, let decimal = fact("Decimal", in: output)?.copyText else { return false }
            guard let n = UInt64(plain(input)) else { return false }
            // Plain digits are a decimal number, unless the title says what else they are.
            return read == "Decimal" ? decimal != String(n) : !title.contains(read.lowercased())
        case "convert.units", "convert.bytesize":
            // "5 ft 10 in" has no row of its own to compare with.
            guard input.split(whereSeparator: { !$0.isNumber && $0 != "." && $0 != "," }).count == 1 else { return false }
            guard let m = title.prefixMatch(of: /(-?\d[\d,]*(?:\.\d+)?) ?([^\s\d]\S*)/), let said = Double(plain(m.1)) else { return false }
            let name = String(m.2)
            let row = output.metadata.first { r in
                let label = r.label.lowercased()
                return label == name || label == name + "s" || r.value.lowercased().hasSuffix(" " + name) && !r.label.hasPrefix("Size") && r.label != "In words" && r.label != "Exactly"
            }
            guard let row, let found = Double(plain(row.copyText)), abs(found) > 0.01, abs(said) > 0.01 else { return false }
            return abs(found - said) > 0.005 * max(abs(said), 1)
        case "time.unix":
            // "1700000000 in London": the stamp in the title is among the answer's own.
            guard let digits = title.split(separator: " ").first, digits.count >= 9, digits.allSatisfy(\.isNumber), input == digits else { return false }
            return !["seconds", "milliseconds", "microseconds", "nanoseconds"].contains { fact("Unix " + $0, in: output)?.copyText == String(digits) }
        default: return false
        }
    }
}
