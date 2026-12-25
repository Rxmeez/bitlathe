import Foundation

/// Ways to finish a request while it is being typed. Every one is checked against the rules before it is offered, so
/// nothing in the list can fail to be understood.
extension SmartBox {

    public struct Completion: Sendable, Equatable, Identifiable {
        public var id: String { text }
        /// The whole request. What was typed is kept as it was typed.
        public let text: String
        /// How many characters at its start are already in the box. 0 when the typed words sit elsewhere in it.
        public let typed: Int
        /// What it gives, in the words of the answer's title ("2 UUIDs, version 4").
        public let gives: String
        /// Symbol of the tool that answers.
        public let symbol: String
        /// Set when this is not a request but a tool of that name, to open.
        public var opens: String?
    }

    /// Requests that go on from `text`, best first. Empty for data, for text of several lines, and for a request that
    /// is understood as it stands.
    public static func completions(for text: String, tools: [AnyTool], limit: Int = 6) -> [Completion] {
        let typed = String(text.drop(while: \.isWhitespace))
        // "hello" and "7" can start a request; "{", "[", "<" and "\"" start data.
        guard limit > 0, let first = typed.first, !"{[<\"'".contains(first), typed.utf8.count <= 60, !typed.contains(where: \.isNewline) else { return [] }
        let named = toolsNamed(typed, tools: tools)
        let room = max(limit - named.count, 1)
        let byID = Dictionary(tools.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let low = typed.lowercased()

        // Told apart without their number and spelling of the case, so "2 UUIDs" is not offered beside "2 uuids".
        var seen: Set<String> = [low.trimmingCharacters(in: .whitespaces)]
        var perTool: [String: Int] = [:]
        var found: [Completion] = []
        let going = suggestions(for: typed, limit: 24)
        for candidate in counted(typed) + ("give me ".hasPrefix(low) ? polite(typed) + going : going + polite(typed)) {
            guard found.count < room else { break }
            // "hello" is a word of its own, not the start of "helloWorld to snake case".
            if candidate.lowercased().hasPrefix(low), typed.last?.isLetter == true, candidate.dropFirst(typed.count).first?.isUppercase == true { continue }
            guard seen.insert(candidate.lowercased()).inserted else { continue }
            let request = request(in: candidate, tools: byID)
            guard let action = (request.command?.actions ?? request.intent?.actions)?.first, let gives = action.headline else { continue }
            // Six ways to say the same thing are one choice: at most two for a tool.
            guard perTool[action.tool.id, default: 0] < 2 else { continue }
            perTool[action.tool.id, default: 0] += 1
            found.append(Completion(text: candidate, typed: candidate.lowercased().hasPrefix(low) ? typed.count : 0, gives: gives, symbol: action.tool.symbol))
        }
        // "json" is the whole name of something, "js" only the start of one.
        let isName = named.first.map { words(of: $0).contains(low.trimmingCharacters(in: .whitespaces)) } ?? false
        let openers = named.map { Completion(text: $0.name, typed: 0, gives: "Opens the tool", symbol: $0.symbol, opens: $0.id) }
        return isName ? openers + found : found + openers
    }

    private static func words(of tool: AnyTool) -> [String] { tool.name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }

    /// Up to two tools whose name has a word that starts like this.
    private static func toolsNamed(_ typed: String, tools: [AnyTool]) -> [AnyTool] {
        let low = typed.lowercased().trimmingCharacters(in: .whitespaces)
        guard low.count >= 2, !low.contains(" "), !fillerWords.contains(low) else { return [] }
        return tools.filter { $0.kind != .pipeline }
            .compactMap { tool in words(of: tool).firstIndex { $0.hasPrefix(low) }.map { (tool, $0) } }
            .enumerated().sorted { ($0.element.1, $0.offset) < ($1.element.1, $1.offset) }.prefix(2).map(\.element.0)
    }

    /// Things that are asked for by number, one and several, most wanted first.
    private static let countable: [(one: String, many: String)] = [
        ("uuid", "uuids"), ("password", "passwords"), ("ulid", "ulids"), ("fake user as json", "fake users as json"), ("nanoid", "nanoids"),
        ("paragraph of lorem ipsum", "paragraphs of lorem ipsum"), ("passphrase", "passphrases"), ("fake email", "fake emails"),
    ]

    /// "give me 2" → "give me 2 uuids", "give me 2 passwords": the number is there, what it counts is not, or only begun.
    private static func counted(_ typed: String) -> [String] {
        let parts = typed.split(separator: " ", omittingEmptySubsequences: false)
        guard let at = parts.lastIndex(where: { Int($0).map { (1...100).contains($0) } ?? false }), let n = Int(parts[at]) else { return [] }
        let lead = parts[..<at].joined(separator: " ").lowercased()
        guard lead.isEmpty || leads.contains(lead + " ") else { return [] }
        let head = parts[...at].joined(separator: " ")
        let begun = parts[(at + 1)...].joined(separator: " ").lowercased()
        return countable.map { n == 1 ? $0.one : $0.many }.filter { $0.hasPrefix(begun) && $0 != begun }.map { thing in
            begun.isEmpty ? head + " " + thing : typed + thing.dropFirst(begun.count)
        }
    }

    /// "g" and "giv" are on their way to "give me": say what could be given.
    private static func polite(_ typed: String) -> [String] {
        let low = typed.lowercased()
        // The bare number comes first, so "give me" and "give me 2" lead with the same things.
        guard let lead = ["give me ", "make me ", "i need ", "generate ", "create "].first(where: { $0.hasPrefix(low) }) else { return [] }
        return ["2 uuids", "a password", "3 paragraphs of lorem ipsum", "10 fake users as csv", "an ssh key"].map { typed + lead.dropFirst(low.count) + $0 }
    }
}
