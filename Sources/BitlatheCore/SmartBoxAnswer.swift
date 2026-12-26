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
        /// The headline's own fact first, then those below it: the few that matter.
        public fileprivate(set) var rows: [MetaRow]
        /// The others, for whoever asks for them.
        public private(set) var more: [MetaRow] = []

        init(headline: String?, copyText: String, rows: [MetaRow], more: [MetaRow] = []) {
            self.headline = headline; self.copyText = copyText; self.rows = rows; self.more = more
        }

        /// Keeps the named rows, in that order. Folding away one or two would hide more than it helps.
        func keeping(_ names: [String]) -> Answer {
            let rest = headline == nil ? rows : Array(rows.dropFirst())
            var kept: [Int] = []
            for name in names {
                guard let i = rest.indices.first(where: { rest[$0].label == name || SmartBox.isStart(name) && rest[$0].label.hasPrefix(name) }), !kept.contains(i), !rest[i].value.isEmpty else { continue }
                kept.append(i)
            }
            guard !kept.isEmpty, rest.count - kept.count > 2 else { return self }
            var out = self
            out.rows = rows.prefix(rows.count - rest.count) + kept.map { rest[$0] }
            out.more = rest.indices.filter { !kept.contains($0) }.map { rest[$0] }
            return out
        }
    }

    /// "next 5 runs of …": the tool's text lists them, and the list is the answer.
    static let allRuns = "Runs"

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
        // Several dice come to a total; one number is the tool's text.
        "random.number": .row("Total"),
        "number.base": .by { _, out in fact("Read as", in: out)?.value == "Decimal" ? ["Hex"] : ["Decimal"] },
        // The same hex again would answer nothing.
        "color.convert": .by { input, out in input.trimmingCharacters(in: .whitespaces).hasPrefix("#") && !input.hasNewline ? ["RGB"] : ["HEX"] },
        "chmod.calc": .by { input, _ in input.contains(where: \.isNumber) ? ["Symbolic"] : ["Octal"] },
        "cidr.calc": .by { input, _ in input.contains("/") || input.contains(" ") ? ["Result", "Address range"] : ["Type"] },
        "mime.lookup": .by { input, _ in input.contains("/") ? ["Extensions", "Description"] : ["MIME type"] },
        "cron.parse": .row("Description"),
        "semver.compare": .row("Answer", "Means", "Highest"),
        "useragent.parse": .row("In short"),
        "cert.x509": .row("Valid until", "Key", "Subject"),
        "id.generate": .row("Timestamp", "Kind"),
        "password.hash": .row("Result"),
        // A status is the answer to a response. Headers alone are a list, and what a lone code means is the tool's text.
        "http.reference": .row("Status"),
        "url.parse": .all,
        "string.inspect": .all,
    ]

    /// The facts worth showing at once, where a tool has many. The rest wait behind "More".
    static func keyRows(_ tool: AnyTool, _ output: ToolOutput, wants: String?) -> [String] {
        switch tool.id {
        case "time.unix":
            // "just now" says nothing about now.
            let isNow = fact("Interpreted as", in: output)?.value == "now"
            return (isNow ? [] : ["Relative"]) + ["Local (", "Day", "UTC offset", "ISO 8601 (local)", "Unix seconds"]
        case "convert.units": return output.metadata.prefix(6).map(\.label)
        case "convert.bytesize": return ["Exactly", "Size", "Size (binary)", "Bytes", "MB", "GB", "MiB", "GiB"]
        case "number.base": return ["Decimal", "Hex", "Binary", "Octal", "Roman numeral"]
        case "color.convert":
            return wants == "Contrast vs " ? ["Normal text (AA 4.5, AAA 7)", "Large text (AA 3, AAA 4.5)", "UI components (3)", "Best text colour"] : ["HEX", "RGB", "HSL", "OKLCH", "SwiftUI", "Tailwind (nearest)"]
        case "cidr.calc": return ["Address range", "Netmask", "Host range", "Usable hosts", "Total addresses", "Type"]
        case "cron.parse": return ["Description", "Expression", "Next run", "After that", "Interval"]
        case "string.inspect" where wants.map { $0.count == 1 && Emoji.isEmoji(Character($0)) } == true: return ["Code points", "UTF-8 bytes", "UTF-16 units"]
        case "string.inspect": return ["Characters (", "Letters", "Words", "Lines", "UTF-8 bytes", "Issues"]
        case "cert.x509": return ["Subject", "Issuer", "Signed by", "Valid from", "Valid until", "Subject Alt Names", "Public key"]
        case "id.generate": return ["Kind", "Timestamp", "Unix milliseconds", "Hex"]
        case "mime.lookup": return ["MIME type", "Extensions", "Description", "UTI"]
        default: return []
        }
    }

    static func isStart(_ name: String) -> Bool { name.hasSuffix(" ") || name.hasSuffix("(") }

    /// The fact with this name. One that ends in a space or a bracket is the start of a name.
    static func fact(_ name: String, in output: ToolOutput) -> MetaRow? {
        output.metadata.first { $0.label == name && !$0.value.isEmpty } ?? (isStart(name) ? output.metadata.first { $0.label.hasPrefix(name) && !$0.value.isEmpty } : nil)
    }

    /// Nil when the tool's text is the answer. `wants` is the fact the request named.
    public static func answer(_ output: ToolOutput, tool: AnyTool, input: String, wants: String? = nil) -> Answer? {
        // "255 in binary and hex": those two, and the others behind "More".
        if let wants, let answer = several(wants, in: output) { return answer }
        let answer = whole(output, tool: tool, input: input, wants: wants)
        // The colours of a palette were all asked for.
        guard wants != "Palette", var answer = answer?.keeping(keyRows(tool, output, wants: wants)) else { return answer }
        // The parts of a URL are what was asked for, whatever they have in common.
        if case .all? = picks[tool.id] { return answer }
        // So are headers, two of which may well say the same.
        if tool.id == "http.reference" { return answer }
        answer.rows = withoutRepeats(answer.rows, keepsFirst: answer.headline != nil)
        return answer
    }

    /// Without the facts another one says too: "Day: Tuesday" next to a date that begins with it, or the same value under a
    /// longer name. Only words: numbers are often alike by chance. The first is kept where it is the answer.
    static func withoutRepeats(_ rows: [MetaRow], keepsFirst: Bool) -> [MetaRow] {
        rows.enumerated().filter { i, row in
            if i == 0, keepsFirst { return true }
            let isWord = row.style == .plain && row.value.count > 2 && row.value.allSatisfy(\.isLetter)
            return !rows.enumerated().contains { j, other in
                guard i != j else { return false }
                if other.value == row.value { return row.label.hasPrefix(other.label + " (") }
                return isWord && other.style == .plain && other.value.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains { $0 == row.value }
            }
        }.map(\.element)
    }

    private static func whole(_ output: ToolOutput, tool: AnyTool, input: String, wants: String?) -> Answer? {
        guard !output.metadata.isEmpty else { return nil }
        if wants == allRuns { return nil }
        if let wants {
            // "tints of #3D7BFF": a whole section is asked for, and a tab has it ready to paste.
            if let section = section(wants, in: output) { return section }
            if let row = fact(wants, in: output) { return found(row, in: output, tool: tool) }
        }
        guard let pick = picks[tool.id] else { return nil }
        // With a body, that is the text, and the status and headers stand beside it.
        if tool.id == "http.reference", !output.text.isEmpty { return nil }
        // Asked to clean a text up, the inspector answers with the text.
        if tool.id == "string.inspect", output.text.trimmingCharacters(in: .whitespacesAndNewlines) != input.trimmingCharacters(in: .whitespacesAndNewlines) { return nil }
        // Several at once (a list of IDs, of colours, of keys): each line is an answer.
        if input.trimmingCharacters(in: .whitespacesAndNewlines).hasNewline, !["string.inspect", "cert.x509", "semver.compare", "http.reference"].contains(tool.id) { return nil }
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
            let runs = output.text.split(whereSeparator: \.isLineBreak).dropFirst().prefix(5).map { $0.drop(while: \.isNumber).split(separator: " ").joined(separator: " ") }
            if !runs.isEmpty { rows.append(MetaRow("After that", runs.joined(separator: "\n"))) }
        }
        // By name, not by value: "4" words must not hide the 4 letters.
        if let i = rows.firstIndex(where: { $0.label == row.label }) { rows.insert(rows.remove(at: i), at: 0) }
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
