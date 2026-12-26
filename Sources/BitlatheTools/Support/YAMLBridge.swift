import Foundation
import Yams
import BitlatheCore

/// Conversions between Yams nodes and our ordered JSONValue.
enum YAMLBridge {
    static func parse(_ text: String) throws -> [JSONValue] { try read(text).docs }

    /// The documents, and what had to be decided to read them.
    static func read(_ text: String) throws -> (docs: [JSONValue], notes: [String]) {
        do {
            // YamlSequence swallows parse errors during iteration and exposes them via `.error`.
            var nodes = try Yams.compose_all(yaml: text)
            var out: [JSONValue] = [], reader = Reader()
            while let n = nodes.next() { out.append(try reader.convert(n)) }
            if let err = nodes.error { throw err }
            return (out, reader.notes)
        } catch let e as YamlError {
            throw translate(e)
        }
    }

    static func parseOne(_ text: String) throws -> JSONValue {
        let docs = try parse(text)
        guard let first = docs.first else { throw ToolError("YAML document is empty") }
        return docs.count == 1 ? first : .array(docs)
    }

    private struct Reader {
        var notes: [String] = []
        /// Aliases of aliases can stand for more values than there is memory for ("a billion laughs").
        private var count = 0

        mutating func convert(_ node: Yams.Node) throws -> JSONValue {
            count += 1
            if count > 5_000_000 { throw ToolError("This YAML repeats itself through aliases more than five million times") }
            switch node {
            case .scalar(let s):
                let tag = s.tag.description, isQuoted = s.style == .doubleQuoted || s.style == .singleQuoted || s.style == .literal || s.style == .folded
                // `!!int "5"` is a number and `!!str 5` a text, whatever they look like.
                let isTyped = [Tag.Name.int, .float, .bool, .null].contains { $0.rawValue == tag }
                if tag == Tag.Name.str.rawValue || isQuoted && !isTyped { return .string(s.string) }
                if s.string.range(of: "^[-+]?0[0-7_]+$", options: .regularExpression) != nil, case .number(let n) = YAMLBridge.plain(s.string), notes.isEmpty {
                    notes.append("\(s.string) is read as an octal number, \(n), as YAML 1.1 has it. Newer readers may take it for a decimal one; quotes keep it as text.")
                }
                return YAMLBridge.plain(s.string)
            case .sequence(let seq):
                var out: [JSONValue] = []
                for n in seq { out.append(try convert(n)) }
                return .array(out)
            case .mapping(let map):
                var merged: [(key: String, value: JSONValue)] = [], own: [(key: String, value: JSONValue)] = []
                for (k, v) in map {
                    // `<<: *base` puts the keys of another mapping here; the first of several has the say, and this one's own over all.
                    if case .scalar(let s) = k, s.string == "<<", s.style == .any || s.style == .plain {
                        let value = try convert(v)
                        let sources = value.objectValue.map { [$0] } ?? value.arrayValue?.compactMap(\.objectValue) ?? []
                        if !sources.isEmpty || value.arrayValue?.isEmpty == true {
                            for pair in sources.joined() where !merged.contains(where: { $0.key == pair.key }) { merged.append(pair) }
                            continue
                        }
                    }
                    own.append((key: try key(k), value: try convert(v)))
                }
                guard !merged.isEmpty else { return .object(own) }
                for pair in own { if let i = merged.firstIndex(where: { $0.key == pair.key }) { merged[i].value = pair.value } else { merged.append(pair) } }
                return .object(merged)
            case .alias:
                return .null
            }
        }

        /// JSON has only text for a key, so a list or a mapping that is one is written out.
        private mutating func key(_ node: Yams.Node) throws -> String {
            if case .scalar(let s) = node { return s.string }
            return JSONSerializer.string(try convert(node), options: .minified)
        }
    }

    /// What a text without quotes means: the words and numbers of YAML 1.2, and the numbers of 1.1, which is what most
    /// readers still take (0755 for file modes, 1_000).
    static func plain(_ v: String) -> JSONValue {
        switch v {
        case "null", "Null", "NULL", "~", "": return .null
        case "true", "True", "TRUE": return .bool(true)
        case "false", "False", "FALSE": return .bool(false)
        case ".inf", ".Inf", ".INF", "+.inf", "+.Inf", "+.INF": return .number("Infinity")
        case "-.inf", "-.Inf", "-.INF": return .number("-Infinity")
        case ".nan", ".NaN", ".NAN": return .number("NaN")
        default: break
        }
        guard let first = v.utf8.first, first < 0x3A, v.utf8.count <= 4096 else { return .string(v) }
        func matches(_ p: String) -> Bool { v.range(of: "^\(p)$", options: .regularExpression) != nil }
        let sign = v.hasPrefix("-") ? "-" : "", digits = v.drop { $0 == "-" || $0 == "+" }.replacingOccurrences(of: "_", with: "")
        if matches("[-+]?(0|[1-9][0-9_]*)") { return .number(sign + digits) }
        for (pattern, dropped, radix) in [("[-+]?0x[0-9a-fA-F_]+", 2, 16), ("[-+]?0b[01_]+", 2, 2), ("0o[0-7]+", 2, 8), ("[-+]?0[0-7_]+", 1, 8)] where matches(pattern) {
            return UInt64(digits.dropFirst(dropped), radix: radix).map { .number(sign + String($0)) } ?? .string(v)
        }
        // JSON wants digits on both sides of the point, and no zeros before them.
        guard let m = v.wholeMatch(of: /[-+]?([0-9][0-9_]*)?(?:\.([0-9_]*))?(?:([eE])([-+]?[0-9]+))?/), m.1 != nil || m.2?.contains(where: \.isNumber) == true else { return .string(v) }
        let hasLeadingZero = (m.1?.count ?? 0) > 1 && m.1?.first == "0"
        if hasLeadingZero, m.2 == nil { return .string(v) }      // 089 is no octal number, and no decimal one either
        let whole = (m.1 ?? "").replacingOccurrences(of: "_", with: "").drop { $0 == "0" }, fraction = m.2.map { $0.replacingOccurrences(of: "_", with: "") }
        return .number(sign + (whole.isEmpty ? "0" : String(whole)) + (fraction.map { "." + ($0.isEmpty ? "0" : $0) } ?? "") + (m.4.map { "e" + $0 } ?? ""))
    }

    /// Text that some YAML reader, an old one included, takes for something other than text: yes and no, times and ports
    /// such as 80:80 (a number in base 60), dates, a number in any of its forms.
    private static func readsAsSomethingElse(_ s: String) -> Bool {
        if case .string = plain(s) {} else { return true }
        return ["yes", "no", "on", "off", "y", "n", "=", "<<"].contains(s.lowercased())
            || s.range(of: "^[-+]?[0-9][0-9_]*(:[0-9]{1,2})+(\\.[0-9_]*)?$|^\\d{4}-\\d{1,2}-\\d{1,2}([Tt \\t].*)?$|^[-+.]?[0-9][0-9_,.]*([eE][-+]?[0-9]*)?$|^[-+]?0[xob][0-9a-fA-F_]+$|^[-+]?\\.(inf|nan)$", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// A number as every reader takes it for one: YAML 1.1 wants a point and a sign in 1.0e+5.
    private static func number(_ s: String) -> String {
        switch s {
        case "Infinity": return ".inf"
        case "-Infinity": return "-.inf"
        case "NaN": return ".nan"
        default: break
        }
        guard let e = s.firstIndex(where: { $0 == "e" || $0 == "E" }) else { return s }
        let power = s[s.index(after: e)...]
        return s[..<e] + (s[..<e].contains(".") ? "" : ".0") + "e" + (power.first == "-" || power.first == "+" ? "" : "+") + power
    }

    static func node(from v: JSONValue) -> Yams.Node {
        switch v {
        case .null: return Yams.Node.scalar(.init("null", Tag(.null)))
        case .bool(let b): return Yams.Node.scalar(.init(b ? "true" : "false", Tag(.bool)))
        case .number(let n):
            let s = number(n)
            return Yams.Node.scalar(.init(s, s.contains(".") ? Tag(.float) : Tag(.int)))
        case .string(let s):
            let needsQuotes = s.isEmpty || readsAsSomethingElse(s)
                || s.first == " " || s.last == " " || s.contains(": ") || s.hasPrefix("#") || s.hasPrefix("- ")
                || s.hasPrefix("*") || s.hasPrefix("&") || s.hasPrefix("!") || s.hasPrefix("@") || s.hasPrefix("`") || s.hasPrefix("[") || s.hasPrefix("{")
                || s.hasPrefix("\"") || s.hasPrefix("'") || s.contains(" #") || s.hasSuffix(":") || s.hasPrefix("%") || s.hasPrefix("|") || s.hasPrefix(">") || s.hasPrefix("?")
            // A byte order mark is skipped by readers unless it is written as \uFEFF.
            if s.unicodeScalars.contains("\u{FEFF}") { return Yams.Node.scalar(.init(s, Tag(.str), .doubleQuoted)) }
            // Readers turn a return into a line feed, except in quotes, where it is written \r.
            if s.hasNewline { return Yams.Node.scalar(.init(s, Tag(.str), s.utf8.contains(0x0D) ? .doubleQuoted : .literal)) }
            return Yams.Node.scalar(.init(s, Tag(.str), needsQuotes ? .doubleQuoted : .plain))
        case .array(let a): return Yams.Node.sequence(.init(a.map(node)))
        case .object(let o): return Yams.Node.mapping(.init(o.map { (Yams.Node.scalar(.init($0.key, Tag(.str), $0.key.isEmpty || readsAsSomethingElse($0.key) || $0.key.unicodeScalars.contains("\u{FEFF}") ? .doubleQuoted : .plain)), node(from: $0.value)) }))
        }
    }

    static func serialize(_ v: JSONValue, indent: Int = 2, width: Int = 80, sortKeys: Bool = false) throws -> String {
        let n = node(from: sortKeys ? v.sortedKeys() : v)
        let out = try Yams.serialize(node: n, indent: indent, width: width == 0 ? -1 : width, allowUnicode: true, sortKeys: false)
        if out.hasSuffix("\n") {
            // A literal block scalar at the very end of the document needs its final newline ("|" keeps one line break),
            // so only strip when the stripped text still parses to the same value.
            let stripped = String(out.dropLast())
            if !out.contains("|") { return stripped }
            if let docs = try? parse(stripped), docs.count == 1, docs[0] == v { return stripped }
        }
        return out
    }

    static func translate(_ e: YamlError) -> ToolError {
        switch e {
        case .parser(let context, let problem, let mark, _), .scanner(let context, let problem, let mark, _), .composer(let context, let problem, let mark, _):
            return PlainErrors.yaml(problem, context: context?.text, line: mark.line, column: mark.column)
        case .reader(let problem, _, let offset, _):
            return ToolError(problem.capitalizedFirst(), hint: "At byte \(offset)")
        case .emitter(let problem):
            return ToolError(problem.capitalizedFirst())
        case .duplicatedKeysInMapping(let duplicates, _):
            // The second of them is the one to look at.
            let second = duplicates.values.compactMap { $0.count > 1 ? $0[1] : $0.first }.min { ($0.mark?.line ?? 0) < ($1.mark?.line ?? 0) }
            return ToolError("“\(second?.string ?? "A key")” is set twice", line: second?.mark?.line, column: second?.mark?.column, hint: "YAML keeps only one of them")
        default:
            return ToolError("This is not valid YAML", hint: String(describing: e).split(whereSeparator: \.isLineBreak).first.map(String.init))
        }
    }
}
