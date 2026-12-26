import Foundation

/// "userId, createdAt, isActive": several things on one line. One place decides when a line is a list, so that every
/// tool that works item by item agrees, and what comes back keeps the separators it came with.
public struct InlineList: Sendable, Equatable {
    public var items: [String]
    /// What stood between the items, one fewer than there were.
    public let separators: [String]
    public var separator: String { separators.first ?? ", " }

    /// Nil for one thing, and for a sentence with a comma in it.
    /// With `ofValues` the caller knows that what is in it can be read one by one, so nothing is taken for a sentence.
    public static func read(_ text: String, ofValues: Bool = false) -> InlineList? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.utf8.count <= 20_000, !s.contains(where: \.isNewline), !s.contains(where: { "{}<>\"“”()[]".contains($0) }) else { return nil }
        for mark in [";", "|", "\t", ","] as [Character] where s.contains(mark) {
            var items: [String] = [], separators: [String] = []
            for piece in s.split(separator: mark, omittingEmptySubsequences: false) {
                let item = piece.trimmingCharacters(in: .whitespaces)
                if !items.isEmpty { separators.append(String(mark) + (piece.first == " " ? " " : "")) }
                items.append(item)
            }
            // "a | b" has a space on both sides.
            if mark == "|", s.contains(" | ") { separators = separators.map { _ in " | " } }
            // "1,250,000" is one number.
            if mark == ",", s.wholeMatch(of: /-?\d{1,3}(,\d{3})+(\.\d+)?/) != nil { return nil }
            // "red, green and blue"
            if mark == ",", let last = items.last {
                if let m = last.wholeMatch(of: /(?i)(and|or)\s+(\S.*)/) { items[items.count - 1] = String(m.2); separators[separators.count - 1] += m.1 + " " }
                else if let m = last.wholeMatch(of: /(?i)(\S+)( and | or )(\S+)/) { items[items.count - 1] = String(m.1); items.append(String(m.3)); separators.append(String(m.2)) }
            }
            guard items.allSatisfy({ !$0.isEmpty }) else { return nil }
            if ofValues { return items.count >= 2 ? InlineList(items: items, separators: separators) : nil }
            let words = items.map { $0.split(separator: " ").count }
            // A sentence has long parts, or ends like one.
            guard items.count >= 2, words.allSatisfy({ $0 <= 3 }), items.count >= 3 || words.allSatisfy({ $0 == 1 }), let end = items.last?.last, !".!?".contains(end),
                  !items.contains(where: { $0.firstMatch(of: #/[.!?:]\s/#) != nil }), !["hi", "hello", "hey", "dear", "well", "yes", "no", "ok", "thanks"].contains(items[0].lowercased()) else { return nil }
            return InlineList(items: items, separators: separators)
        }
        return nil
    }

    /// The items on one line again: as they stood if none came or went.
    public func joined(_ new: [String]) -> String {
        guard new.count == items.count else { return new.joined(separator: separator) }
        return new.enumerated().map { $0.offset == 0 ? $0.element : separators[$0.offset - 1] + $0.element }.joined()
    }

    public func map(_ change: (String) -> String) -> String { joined(items.map(change)) }

    /// Names in code, or a list beyond doubt. "Hello, World" is a title to whoever wants it in snake case.
    public var isOfNames: Bool { items.count >= 3 || items.contains { $0.contains("_") || $0.contains("-") || $0.firstMatch(of: /[a-z][A-Z]/) != nil } }
}
