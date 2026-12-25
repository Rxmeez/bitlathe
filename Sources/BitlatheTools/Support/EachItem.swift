import Foundation
import BitlatheCore

/// "255, 16, 10" in hex: a tool that reads one value, given several. Each is read on its own, the one row that was asked
/// for is kept, and the line comes back with its own separators.
enum EachItem {
    static let field = OptionField.text("each", "For a list", placeholder: "Hex", default: "", help: "Name of the row to give for every item of a list", advanced: true)

    /// Nil when there is one value, or no row was asked for.
    static func output(_ text: String, row wanted: String, read: (String) async throws -> ToolOutput) async throws -> ToolOutput? {
        guard !wanted.isEmpty else { return nil }
        let lines = text.trimmed().split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let list = lines.count == 1 ? InlineList.read(text, ofValues: true) : nil
        let items = list?.items ?? lines
        guard items.count > 1 else { return nil }
        var results: [String] = []
        for item in items {
            try Task.checkpoint()
            guard let row = try await read(item).metadata.first(where: { wanted == "first" || $0.label.hasPrefix(wanted) }) else { throw ToolError("There is no “\(wanted)” for \(item.prefix(40))") }
            results.append(row.value)
        }
        // "7,200 seconds" or a date in words would run into its neighbours; "rgb(255, 0, 0)" does not.
        let runsOn = list?.separator.hasPrefix(",") == true && results.contains { $0.replacing(/\(.*?\)/, with: "").contains(",") }
        return ToolOutput(text: runsOn ? results.joined(separator: "\n") : list?.joined(results) ?? results.joined(separator: "\n"), metadata: [MetaRow("Items", "\(items.count)")])
    }
}
