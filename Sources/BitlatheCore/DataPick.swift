import Foundation

/// Some of the rows, some of the columns: what is left of a table or a JSON document when only a part of it is wanted.
/// The tool runs this, and the Smart Box counts with it before it answers.
public struct DataPick: Sendable, Equatable {

    // MARK: The data

    public enum Source: Sendable {
        case table(CSV.Table)
        /// An array of objects.
        case records([JSONValue])
        case object([(key: String, value: JSONValue)])

        /// CSV with a header line, or JSON with objects in it. Nil for anything else: no columns, nothing to pick by.
        public static func read(_ text: String, delimiter: Character? = nil) -> Source? {
            let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let first = s.first else { return nil }
            if first == "[" || first == "{" {
                guard let v = try? JSONParser.parse(s, options: .json5) else { return nil }
                switch v {
                case .array(let all) where !all.isEmpty && all.allSatisfy({ $0.objectValue != nil }): return .records(all)
                case .object(let members) where !members.isEmpty: return .object(members)
                default: return nil
                }
            }
            guard s.contains(where: \.isNewline), let head = s.split(whereSeparator: \.isNewline).first, head.contains(where: { ",\t;|".contains($0) }) || delimiter != nil,
                  let t = try? CSV.parse(s, delimiter: delimiter), t.header.count > 1, !t.rows.isEmpty else { return nil }
            // A header names things, each once; "Hello, world" over more text does not have as many cells in every line.
            let names = t.header.map { $0.trimmingCharacters(in: .whitespaces) }
            guard Set(names.map { $0.lowercased() }).count == names.count, names.allSatisfy({ !$0.isEmpty && $0.count <= 40 && Double($0) == nil }), names.allSatisfy({ $0.split(separator: " ").count <= 4 }) else { return nil }
            let cells = head.filter { $0 == t.delimiter }.count
            let lines = s.split(whereSeparator: \.isNewline).prefix(50)
            guard s.contains("\"") || lines.allSatisfy({ $0.filter { $0 == t.delimiter }.count == cells }) else { return nil }
            return .table(CSV.Table(header: names, rows: t.rows.map { $0.map { $0.trimmingCharacters(in: .whitespaces) } }, delimiter: t.delimiter))
        }

        public var columns: [String] {
            switch self {
            case .table(let t): return t.header
            case .records(let all):
                var seen: Set<String> = [], out: [String] = []
                for r in all { for (k, _) in r.objectValue ?? [] where seen.insert(k).inserted { out.append(k) } }
                return out
            case .object(let members): return members.map(\.key)
            }
        }
        public var rowCount: Int {
            switch self { case .table(let t): t.rows.count; case .records(let all): all.count; case .object: 1 }
        }
        /// The different values of a column, as text.
        public func values(of column: String) -> [String] {
            switch self {
            case .table(let t): return t.header.firstIndex(of: column).map { i in t.rows.map { $0[i] } } ?? []
            case .records(let all): return all.map { Source.text($0[column]) }
            case .object(let members): return members.filter { $0.key == column }.map { Source.text($0.value) }
            }
        }
        static func text(_ v: JSONValue?) -> String {
            switch v {
            case nil, .null: ""
            case .string(let s): s
            case .number(let n): n
            case .bool(let b): b ? "true" : "false"
            case let other?: JSONSerializer.string(other, options: .minified)
            }
        }
    }

    // MARK: Conditions

    public enum Test: String, Sendable, CaseIterable {
        case atLeast = ">=", atMost = "<=", not = "!=", over = ">", under = "<", equals = "="
        case lacks = "does not contain", contains, starts = "starts with", ends = "ends with", isFilled = "is not empty", isEmpty = "is empty"
        var takesValue: Bool { self != .isEmpty && self != .isFilled }
    }
    public struct Condition: Sendable, Equatable {
        /// Nil: any column will do.
        public var column: String?
        public var test: Test
        public var value: String
        /// Joined to the one before by "or". "and" binds tighter, as everywhere.
        public var isAlternative = false
        /// "drop the rows where price is over 10" keeps a row without a price, which "price at most 10" would not.
        public var isNegated = false
        public init(column: String?, test: Test, value: String = "") { self.column = column; self.test = test; self.value = value }

        /// `age > 30`, `"first name" = "Ann Lee"`: how a condition is written in the tool.
        public var written: String { (isNegated ? "not " : "") + (column.map(Self.quoted) ?? "*") + " " + test.rawValue + (test.takesValue ? " " + Self.quoted(value) : "") }
        static func quoted(_ s: String) -> String { s.wholeMatch(of: /[\p{L}\p{N}_.@\/:+-]+/) != nil && !["and", "or", "not"].contains(s.lowercased()) ? s : "\"" + s.replacingOccurrences(of: "\"", with: "\\\"") + "\"" }

        func holds(_ cell: String) -> Bool {
            switch test {
            case .isEmpty: return cell.isEmpty
            case .isFilled: return !cell.isEmpty
            case .contains: return cell.range(of: value, options: .caseInsensitive) != nil
            case .lacks: return cell.range(of: value, options: .caseInsensitive) == nil
            case .starts: return cell.lowercased().hasPrefix(value.lowercased())
            case .ends: return cell.lowercased().hasSuffix(value.lowercased())
            case .equals, .not:
                let same = cell.caseInsensitiveCompare(value) == .orderedSame || DataPick.number(cell).flatMap { a in DataPick.number(value).map { $0 == a } } ?? false
                return same == (test == .equals)
            case .over, .under, .atLeast, .atMost:
                guard let order = DataPick.compare(cell, value) else { return false }
                return switch test { case .over: order > 0; case .under: order < 0; case .atLeast: order >= 0; default: order <= 0 }
            }
        }
    }

    /// "£1,250.00", "12%", "-3.5". Text with a number in it is text.
    public static func number(_ s: String) -> ExactNumber? {
        var t = s.trimmingCharacters(in: .whitespaces)
        if let c = t.first, "$£€".contains(c) { t.removeFirst() }
        if t.hasSuffix("%") { t.removeLast() }
        guard t.wholeMatch(of: /-?(\d+|\d{1,3}(,\d{3})+)(\.\d+)?([eE][+-]?\d+)?/) != nil else { return nil }
        return ExactNumber(t.replacingOccurrences(of: ",", with: ""))
    }
    /// Nil when the two have no order: a name is neither over nor under 30.
    static func compare(_ a: String, _ b: String) -> Int? {
        if let x = number(a), let y = number(b) { return x < y ? -1 : x > y ? 1 : 0 }
        let date = /\d{4}-\d{2}(-\d{2}.*)?/
        guard a.wholeMatch(of: date) != nil, b.wholeMatch(of: date) != nil else { return nil }
        // A day against a time on that day: only what both of them say counts.
        let n = min(a.count, b.count), x = a.prefix(n), y = b.prefix(n)
        return x < y ? -1 : x > y ? 1 : 0
    }

    // MARK: What to keep

    public enum Show: String, Sendable { case data, keys, values }
    public enum Take: Sendable, Equatable {
        case first(Int), last(Int), skip(Int), skipLast(Int), range(Int, Int)
        public var written: String {
            switch self { case .first(let n): "first \(n)"; case .last(let n): "last \(n)"; case .skip(let n): "skip \(n)"; case .skipLast(let n): "skip last \(n)"; case .range(let a, let b): "\(a)-\(b)" }
        }
        public init?(_ s: String) {
            guard let m = s.trimmingCharacters(in: .whitespaces).lowercased().wholeMatch(of: /(first|last|skip last|skip)\s+(\d{1,9})|(\d{1,9})\s*-\s*(\d{1,9})/) else { return nil }
            if let a = m.3.flatMap({ Int($0) }), let b = m.4.flatMap({ Int($0) }) { guard a >= 1, a <= b else { return nil }; self = .range(a, b); return }
            guard let n = m.2.flatMap({ Int($0) }) else { return nil }
            switch m.1 { case "first": self = .first(n); case "last": self = .last(n); case "skip": self = .skip(n); default: self = .skipLast(n) }
        }
        public func of<T>(_ all: [T]) -> [T] {
            switch self {
            case .first(let n): Array(all.prefix(n)); case .last(let n): Array(all.suffix(n)); case .skip(let n): Array(all.dropFirst(n)); case .skipLast(let n): Array(all.dropLast(n))
            case .range(let a, let b): Array(all.dropFirst(a - 1).prefix(b - a + 1))
            }
        }
    }

    public var conditions: [Condition] = []
    /// Kept, in this order. Empty: all of them.
    public var columns: [String] = []
    public var leftOut: [String] = []
    public var sortBy: String?
    public var descending = false
    public var take: Take?
    public var show = Show.data
    /// Off: the rows of a table without the line of names above them.
    public var header = true
    public init() {}

    public struct Problem: Error, Equatable { public let message: String; public let hint: String }

    private func check(_ source: Source) throws {
        let known = source.columns
        for name in conditions.compactMap(\.column) + columns + leftOut + [sortBy].compactMap({ $0 }) where !known.contains(name) {
            throw Problem(message: "There is no column “\(name)”", hint: "Columns: " + known.prefix(12).joined(separator: ", "))
        }
    }

    /// The names as they stand in the data: "Email" finds "email".
    public func settled(in source: Source) -> DataPick {
        let known = source.columns
        func find(_ s: String) -> String { known.contains(s) ? s : known.first { $0.caseInsensitiveCompare(s) == .orderedSame } ?? s }
        var p = self
        p.conditions = conditions.map { var c = $0; c.column = c.column.map(find); return c }
        p.columns = columns.map(find); p.leftOut = leftOut.map(find); p.sortBy = sortBy.map(find)
        return p
    }

    /// The numbers of the rows that stay, in the order they come out.
    public func rows(of source: Source) throws -> [Int] {
        try check(source)
        guard source.rowCount > 0 else { return [] }
        let cells = Dictionary(uniqueKeysWithValues: Set(conditions.contains { $0.column == nil } ? source.columns : conditions.compactMap(\.column)).map { ($0, source.values(of: $0)) })
        func holds(_ c: Condition, _ i: Int) -> Bool {
            if let name = c.column { return c.holds(cells[name]?[i] ?? "") != c.isNegated }
            let all = cells.values.map { $0[i] }
            return c.isNegated != (c.test == .lacks || c.test == .not ? all.allSatisfy(c.holds) : all.contains(where: c.holds))
        }
        var groups: [[Condition]] = []
        for c in conditions { if c.isAlternative || groups.isEmpty { groups.append([c]) } else { groups[groups.count - 1].append(c) } }
        var kept = Array(0..<source.rowCount)
        if !groups.isEmpty { kept = kept.filter { i in groups.contains { $0.allSatisfy { holds($0, i) } } } }
        if let sortBy {
            let keys = source.values(of: sortBy)
            // Numbers by value; whatever has none goes last, whichever way it is sorted.
            let numbers = keys.map(DataPick.number)
            let isNumeric = kept.contains { numbers[$0] != nil } && kept.allSatisfy { keys[$0].isEmpty || numbers[$0] != nil }
            kept = kept.enumerated().sorted { a, b in
                let x = keys[a.element], y = keys[b.element]
                if x.isEmpty != y.isEmpty { return y.isEmpty }
                let order: Int
                if isNumeric, let m = numbers[a.element], let n = numbers[b.element] { order = m < n ? -1 : m > n ? 1 : 0 }
                else { order = x.localizedStandardCompare(y).rawValue }
                return order == 0 ? a.offset < b.offset : (order < 0) != descending
            }.map(\.element)
        }
        return take?.of(kept) ?? kept
    }

    public func keptColumns(of source: Source) throws -> [String] {
        try check(source)
        let base = columns.isEmpty ? source.columns : columns
        return base.filter { !leftOut.contains($0) }
    }

    /// The part that was asked for, in the format it came in; keys and values one per line.
    public func run(on source: Source, newline: String = "\n") throws -> (text: String, isJSON: Bool) {
        let names = try keptColumns(of: source)
        if show == .keys { return (names.joined(separator: newline), false) }
        guard !names.isEmpty else { throw Problem(message: "That leaves no columns", hint: "Columns: " + source.columns.prefix(12).joined(separator: ", ")) }
        let all = columns.isEmpty && leftOut.isEmpty
        switch source {
        case .table(let t):
            let kept = try rows(of: source), places = names.compactMap { t.header.firstIndex(of: $0) }
            let rows = kept.map { r in places.map { t.rows[r][$0] } }
            if show == .values { return (rows.map { names.count == 1 ? $0[0] : $0.joined(separator: String(t.delimiter)) }.joined(separator: newline), false) }
            let text = CSV.write(header: names, rows: rows, delimiter: t.delimiter, newline: newline)
            return (header ? text : String(text.drop { !$0.isNewline }.dropFirst()), false)
        case .records(let records):
            func part(_ r: JSONValue) -> JSONValue { all ? r : .object(names.compactMap { n in r[n].map { (key: n, value: $0) } }) }
            let kept = try rows(of: source).map { records[$0] }
            if show == .values { return (kept.map { r in names.map { Source.text(r[$0]) }.joined(separator: "\t") }.joined(separator: "\n"), false) }
            return (JSONSerializer.string(.array(kept.map(part))), true)
        case .object(let members):
            let kept = names.compactMap { n in members.first { $0.key == n } }
            if show == .values { return (kept.map { Source.text($0.value) }.joined(separator: "\n"), false) }
            return (JSONSerializer.string(.object(kept)), true)
        }
    }

    // MARK: Written in the tool

    /// `age > 30 and city = "Leeds"`.
    public static func conditions(_ text: String) throws -> [Condition] {
        var out: [Condition] = [], rest = text.trimmingCharacters(in: .whitespacesAndNewlines)[...], joinedByOr = false
        func word() -> String? {
            rest = rest.drop(while: \.isWhitespace)
            if rest.first == "\"" {
                var s = "", escaped = false
                for i in rest.indices.dropFirst() {
                    if escaped { s.append(rest[i]); escaped = false } else if rest[i] == "\\" { escaped = true } else if rest[i] == "\"" { rest = rest[rest.index(after: i)...]; return s } else { s.append(rest[i]) }
                }
                return nil
            }
            let w = rest.prefix { !$0.isWhitespace && !"<>=!".contains($0) }
            rest = rest.dropFirst(w.count)
            return w.isEmpty ? nil : String(w)
        }
        while !rest.isEmpty {
            let hint = "For example: age > 30 and city = Leeds"
            guard var column = word() else { throw Problem(message: "A condition starts with a column", hint: hint) }
            let isNegated = column.lowercased() == "not"
            if isNegated { guard let next = word() else { throw Problem(message: "Not what?", hint: hint) }; column = next }
            rest = rest.drop(while: \.isWhitespace)
            guard let test = ([.lacks, .contains, .starts, .ends, .isFilled, .isEmpty] + Test.allCases).first(where: { rest.lowercased().hasPrefix($0.rawValue) }) else { throw Problem(message: "What about “\(column)”?", hint: hint) }
            rest = rest.dropFirst(test.rawValue.count)
            // "==" says the same as "=".
            if test == .equals { rest = rest.drop { $0 == "=" } }
            var value = ""
            if test.takesValue {
                guard var v = word() else { throw Problem(message: "“\(column) \(test.rawValue)” what?", hint: hint) }
                // Without quotes, a value goes on until the next "and" or "or".
                while let next = rest.drop(while: \.isWhitespace).first, next != "\"" {
                    let keep = rest
                    guard let w = word(), !["and", "or"].contains(w.lowercased()) else { rest = keep; break }
                    v += " " + w
                }
                value = v
            }
            var condition = Condition(column: column == "*" ? nil : column, test: test, value: value)
            condition.isAlternative = joinedByOr && !out.isEmpty
            condition.isNegated = isNegated
            out.append(condition)
            rest = rest.drop(while: \.isWhitespace)
            if rest.isEmpty { break }
            guard let join = word()?.lowercased(), join == "and" || join == "or" else { throw Problem(message: "Join conditions with “and” or “or”", hint: hint) }
            joinedByOr = join == "or"
        }
        return out
    }

    public static func written(_ conditions: [Condition]) -> String {
        conditions.enumerated().map { ($0.offset == 0 ? "" : $0.element.isAlternative ? " or " : " and ") + $0.element.written }.joined()
    }

    /// Names with commas between them, as the tool's fields hold them.
    public static func names(_ text: String) -> [String] { text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
}
