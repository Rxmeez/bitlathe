import Foundation

/// The one answer. Many tools return a list of facts; the person asked for one of them, or pasted something and wants
/// the fact that matters most about it. That fact is shown large and is what ⌘↩ copies, so both are settled here, in
/// one table, and nowhere else.
extension SmartBox {

    public struct Answer: Sendable, Equatable {
        /// Shown large. Nil: no single fact stands out, and the list itself is the answer.
        public let headline: String?
        /// What Copy puts on the clipboard: the headline, with numbers as plain digits.
        public let copyText: String
        /// The facts below it.
        public let rows: [MetaRow]
    }

    /// How a tool's answer is found among its facts, when the request did not name one (`Action.answerFact`).
    enum Pick: Sendable {
        /// The tool puts it first.
        case first
        /// The first of these rows that is there. "Local (" is the start of a name: "Local (Europe/London)".
        case row([String])
        /// It depends on what was pasted: a hex colour is wanted in another form, anything else as hex.
        case by(@Sendable (_ input: String, _ output: ToolOutput) -> [String])
        /// All of them together (the parts of a URL).
        case all
        static func row(_ names: String...) -> Pick { .row(names) }
    }

    /// Every tool that answers with facts. Tools that return a text (a hash, formatted JSON) are not here: the text is the answer.
    static let picks: [String: Pick] = [
        "time.unix": .row("Local ("),
        "convert.bytesize": .first,
        "convert.units": .first,
        "math.calc": .first,
        "number.base": .by { _, out in fact("Read as", in: out)?.value == "Decimal" ? ["Hex"] : ["Decimal"] },
        // The same hex again would answer nothing.
        "color.convert": .by { input, out in input.trimmingCharacters(in: .whitespaces).hasPrefix("#") && !input.contains("\n") ? ["RGB"] : ["HEX"] },
        "chmod.calc": .by { input, _ in input.contains(where: \.isNumber) ? ["Symbolic"] : ["Octal"] },
        "cidr.calc": .by { input, _ in input.contains("/") || input.contains(" ") ? ["Result", "Address range"] : ["Type"] },
        "ssh.fingerprint": .row("SHA-256"),
        "http.reference": .row("Meaning"),
        "mime.lookup": .by { input, _ in input.contains("/") ? ["Extensions", "Description"] : ["MIME type"] },
        "cron.parse": .row("Description"),
        "semver.compare": .row("Answer", "Means", "Highest"),
        "useragent.parse": .row("In short"),
        "cert.x509": .row("Valid until", "Key", "Subject"),
        "id.generate": .row("  Timestamp", "Kind"),
        "password.hash": .row("Result"),
        "url.parse": .all,
        "string.inspect": .all,
    ]

    /// The fact with this name. One that ends in a space or a bracket is the start of a name.
    static func fact(_ name: String, in output: ToolOutput) -> MetaRow? {
        output.metadata.first { $0.label == name && !$0.value.isEmpty } ?? (name.hasSuffix(" ") || name.hasSuffix("(") ? output.metadata.first { $0.label.hasPrefix(name) && !$0.value.isEmpty } : nil)
    }

    /// Nil when the tool's text is the answer. `wants` is the fact the request named.
    public static func answer(_ output: ToolOutput, tool: AnyTool, input: String, wants: String? = nil) -> Answer? {
        guard !output.metadata.isEmpty else { return nil }
        if let wants {
            // "tints of #3D7BFF": a whole section is asked for, and a tab has it ready to paste.
            if let section = section(wants, in: output) { return section }
            if let row = fact(wants, in: output) { return found(row, in: output, tool: tool) }
        }
        guard let pick = picks[tool.id] else { return nil }
        // Asked to clean a text up, the inspector answers with the text.
        if tool.id == "string.inspect", output.text.trimmingCharacters(in: .whitespacesAndNewlines) != input.trimmingCharacters(in: .whitespacesAndNewlines) { return nil }
        // Several at once (a list of IDs, of colours, of keys): each line is an answer.
        if input.trimmingCharacters(in: .whitespacesAndNewlines).contains("\n"), !["string.inspect", "cert.x509", "semver.compare"].contains(tool.id) { return nil }
        let names: [String]
        switch pick {
        case .first: return output.metadata.first.map { found($0, in: output, tool: tool) }
        case .row(let list): names = list
        case .by(let choose): names = choose(input, output)
        case .all: return all(output.metadata)
        }
        for name in names { if let row = fact(name, in: output) { return found(row, in: output, tool: tool) } }
        // A tool that made something (an ID, a password hash) has rows about it, and its text is the answer.
        return output.text.isEmpty ? all(output.metadata) : nil
    }

    private static func found(_ row: MetaRow, in output: ToolOutput, tool: AnyTool) -> Answer {
        var rows = output.metadata
        // A schedule's next runs are its text. Under the sentence that explains it they are facts like the others.
        if tool.id == "cron.parse" {
            let runs = output.text.split(separator: "\n").dropFirst().prefix(5).map { $0.drop(while: \.isNumber).split(separator: " ").joined(separator: " ") }
            if !runs.isEmpty { rows.append(MetaRow("After that", runs.joined(separator: "\n"))) }
        }
        return Answer(headline: row.value, copyText: row.copyText, rows: rows)
    }

    private static func all(_ rows: [MetaRow]) -> Answer {
        let lines = rows.filter { !$0.value.isEmpty }.map { "\($0.label.trimmingCharacters(in: .whitespaces)): \($0.copyText)" }
        return Answer(headline: nil, copyText: lines.joined(separator: "\n"), rows: rows)
    }

    /// The rows under a heading ("── Palette"), with the tab of the same name as what is copied.
    private static func section(_ name: String, in output: ToolOutput) -> Answer? {
        guard let start = output.metadata.firstIndex(where: { $0.label == "── \(name)" }) else { return nil }
        let rows = Array(output.metadata[(start + 1)...].prefix { !$0.label.hasPrefix("──") })
        let ready = output.facets.first { $0.title.hasPrefix(name) }?.payload.text
        return Answer(headline: nil, copyText: ready ?? rows.map(\.copyText).joined(separator: "\n"), rows: rows)
    }
}
