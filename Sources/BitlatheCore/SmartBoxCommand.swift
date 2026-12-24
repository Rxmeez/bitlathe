import Foundation

extension SmartBox {

    // MARK: - Typed commands

    /// Short commands for tools that make something rather than read something.
    public struct Command: Sendable {
        public let name: String
        public let actions: [Action]

        public static func parse(_ text: String, tools: [String: AnyTool]) -> Command? {
            let s = text.lowercased().trimmingCharacters(in: .whitespaces)
            guard s.count <= 40, !s.contains("\n") else { return nil }
            // `input` nil = run on the typed text itself (generators ignore it, and a session skips empty input).
            func make(_ id: String, _ options: OptionValues, title: String, detail: String? = nil, input: String? = nil, reason: String,
                      confidence: Double = 0.95) -> Action? {
                guard let tool = tools[id] else { return nil }
                return Action(key: key(id, options), tool: tool, options: options, then: nil, inputOverride: input, opensTool: false,
                              title: title, detail: detail, reason: reason, confidence: confidence, learned: 0)
            }
            func count(_ m: String?) -> Int { m.flatMap(Int.init).map { max(1, min($0, 1000)) } ?? 1 }

            // "uuid", "3 uuids", "uuid v7", "5 ulid", "nanoid"
            if let m = s.wholeMatch(of: /(\d{1,4})?\s*(uuid|guid|ulid|nano ?id|objectid)s?\s*(?:v?([1-7]))?/) {
                let n = count(m.1.map(String.init))
                let word = String(m.2).replacingOccurrences(of: " ", with: "")
                let kind: String
                switch word {
                case "ulid": kind = "ulid"
                case "nanoid": kind = "nanoid"
                case "objectid": kind = "objectid"
                default: kind = ["1", "7"].contains(m.3.map(String.init) ?? "") ? "uuid\(m.3!)" : "uuid4" // swiftlint:disable:this force_unwrapping
                }
                let other = kind == "uuid7" ? "uuid4" : "uuid7"
                let label = kind.hasPrefix("uuid") ? "UUID v\(kind.dropFirst(4))" : (kind == "ulid" ? "ULID" : kind == "nanoid" ? "Nano ID" : "ObjectId")
                let first = make("id.generate", ["mode": .string("generate"), "kind": .string(kind), "count": .int(n)],
                                 title: n == 1 ? label : "\(n) × \(label)", reason: "Generate \(n == 1 ? "an identifier" : "\(n) identifiers")")
                let alt = kind.hasPrefix("uuid") ? make("id.generate", ["mode": .string("generate"), "kind": .string(other), "count": .int(n)],
                                                        title: "UUID v\(other.dropFirst(4)) instead", reason: "Another version", confidence: 0.9) : nil
                return Command(name: "id", actions: [first, alt].compactMap { $0 })
            }
            // "password", "password 32", "3 passwords", "passphrase", "pin", "hex 32"
            if let m = s.wholeMatch(of: /(\d{1,3})?\s*(password|passphrase|pin|hex|token|secret)s?\s*(\d{1,4})?/) {
                let howMany = count(m.1.map(String.init))
                let word = String(m.2), n = m.3.flatMap { Int($0) }
                var opts: OptionValues
                switch word {
                case "passphrase": opts = ["kind": .string("passphrase")]; if let n { opts["words"] = .int(min(max(n, 2), 20)) }
                case "pin": opts = ["kind": .string("pin")]; opts["length"] = .int(n ?? 6)
                case "hex", "token", "secret": opts = ["kind": .string("hex")]; opts["bytes"] = .int(n ?? 32)
                default: opts = ["kind": .string("password")]; if let n { opts["length"] = .int(min(max(n, 4), 1024)) }
                }
                opts["count"] = .int(min(howMany, 100))
                let first = make("random.string", opts, title: howMany == 1 ? word.capitalized : "\(howMany) × \(word.capitalized)",
                                 reason: "Generate a random \(word)")
                let alt = word == "password" ? make("random.string", ["kind": .string("passphrase"), "count": .int(min(howMany, 100))], title: "Passphrase instead",
                                                    reason: "Easier to type", confidence: 0.9) : nil
                return Command(name: "random", actions: [first, alt].compactMap { $0 })
            }
            // "now", "today", "time", "timestamp"
            if ["now", "today", "time", "timestamp", "date", "epoch", "unix", "unix time", "unix now", "current time", "time now", "timestamp now"].contains(s) {
                return make("time.unix", [:], title: "Current time", input: "now", reason: "The time right now in every format")
                    .map { Command(name: "now", actions: [$0]) }
            }
            // A time from now: "in 2 hours", "3 days ago", "90 minutes from now". Worked out here, then shown in every format.
            if let m = s.wholeMatch(of: /(?:(in)\s+)?(\d{1,5})\s*(second|sec|minute|min|hour|hr|day|week|month|year)s?(?:\s+(ago|from now|later))?/),
               (m.1 != nil) != (m.4 != nil), let n = Int(m.2) {
                let unit: Calendar.Component
                switch m.3 {
                case "second", "sec": unit = .second
                case "minute", "min": unit = .minute
                case "hour", "hr": unit = .hour
                case "day": unit = .day
                case "week": unit = .weekOfYear
                case "month": unit = .month
                default: unit = .year
                }
                let past = m.4 == "ago"
                if let date = Calendar.current.date(byAdding: unit, value: past ? -n : n, to: Date()) {
                    return make("time.unix", [:], title: text.prefix(1).uppercased() + text.dropFirst(),
                                input: String(Int(date.timeIntervalSince1970)), reason: "Counted from now, in every format")
                        .map { Command(name: "date", actions: [$0]) }
                }
            }
            // A date in words: "tomorrow 9am", "next friday", "15 March 2024 at 10:30".
            if s.contains(where: \.isLetter), s.contains(" ") || ["tomorrow", "yesterday", "tonight", "noon", "midnight"].contains(s),
               let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) {
                let range = NSRange(text.startIndex..., in: text)
                if let match = detector.firstMatch(in: text, range: range), match.range == range, match.date != nil {
                    return make("time.unix", [:], title: "Date & time", reason: "A date in words, in every format").map { Command(name: "date", actions: [$0]) }
                }
            }
            // "lorem", "lorem 3", "lorem 5 sentences"
            if let m = s.wholeMatch(of: /lorem(?:\s+ipsum)?\s*(\d{1,3})?\s*(paragraphs?|sentences?|words?)?/) {
                let unit = m.2.map { $0.hasPrefix("s") ? "sentences" : $0.hasPrefix("w") ? "words" : "paragraphs" } ?? "paragraphs"
                let n = m.1.flatMap { Int($0) } ?? 1
                return make("lorem.ipsum", ["unit": .string(unit), "count": .int(n)], title: "Lorem ipsum", detail: "\(n) \(unit)",
                            reason: "Placeholder text").map { Command(name: "lorem", actions: [$0]) }
            }
            return nil
        }
    }
}
