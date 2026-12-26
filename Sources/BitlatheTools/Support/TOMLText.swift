import Foundation
import BitlatheCore

/// Reads TOML that the parser of TOMLKit has already accepted, and writes it. TOMLKit checks the grammar well, but its values come
/// in alphabetical order, end at a NUL, and have times without fractions and numbers as doubles; here all stays as written.
struct TOMLReader {
    private let u: [UInt8]
    private var i = 0

    private init(_ text: String) { u = Array(text.utf8) }

    /// A table while it is being filled: keys in the order they first came.
    private final class Table {
        var keys: [String] = []
        var values: [String: Value] = [:]
        subscript(_ k: String) -> Value? {
            get { values[k] }
            set { if values[k] == nil { keys.append(k) }; values[k] = newValue }
        }
        var json: JSONValue { .object(keys.map { (key: $0, value: values[$0]?.json ?? .null) }) }
    }
    private enum Value {
        case plain(JSONValue), table(Table), tables([Table])
        var json: JSONValue {
            switch self {
            case .plain(let v): v
            case .table(let t): t.json
            case .tables(let a): .array(a.map(\.json))
            }
        }
    }

    static func read(_ text: String) throws -> JSONValue {
        var r = TOMLReader(text)
        let root = Table()
        var current = root
        while true {
            r.skip(lines: true)
            guard let c = r.peek else { return root.json }
            if c == UInt8(ascii: "[") {
                r.i += 1
                let isList = r.peek == UInt8(ascii: "[")
                if isList { r.i += 1 }
                let path = try r.path()
                try r.expect("]")
                if isList { try r.expect("]") }
                let parent = try Self.table(path.dropLast(), in: root), last = path[path.count - 1]
                if isList {
                    current = Table()
                    if case .tables(let a)? = parent[last] { parent[last] = .tables(a + [current]) } else { parent[last] = .tables([current]) }
                } else { current = try Self.table([last], in: parent) }
            } else { try r.pair(into: current) }
        }
    }

    private static func table(_ path: some Sequence<String>, in start: Table) throws -> Table {
        var t = start
        for k in path {
            switch t[k] {
            case .table(let next)?: t = next
            case .tables(let a)?: t = a[a.count - 1]
            case .plain?: throw ToolError("“\(k)” is set twice")
            case nil: let next = Table(); t[k] = .table(next); t = next
            }
        }
        return t
    }

    private var peek: UInt8? { i < u.count ? u[i] : nil }

    private mutating func skip(lines: Bool) {
        while let c = peek {
            if c == 0x20 || c == 0x09 || lines && (c == 0x0A || c == 0x0D) { i += 1 }
            else if c == UInt8(ascii: "#"), lines { while let d = peek, d != 0x0A { _ = d; i += 1 } }
            else { return }
        }
    }

    private mutating func expect(_ c: Unicode.Scalar) throws {
        skip(lines: false)
        guard peek == UInt8(ascii: c) else { throw ToolError("Expected \(c)") }
        i += 1
    }

    private mutating func path() throws -> [String] {
        var out: [String] = []
        while true {
            skip(lines: false)
            guard let c = peek else { throw ToolError("This key is not finished") }
            if c == UInt8(ascii: "\"") || c == UInt8(ascii: "'") { out.append(try string()) }
            else {
                let from = i
                while let d = peek, d == 0x2D || d == 0x5F || (48...57).contains(d) || (65...90).contains(d) || (97...122).contains(d) || d >= 0x80 { i += 1 }
                guard i > from else { throw ToolError("This is not a key TOML knows") }
                out.append(String(decoding: u[from..<i], as: UTF8.self))
            }
            skip(lines: false)
            guard peek == UInt8(ascii: ".") else { return out }
            i += 1
        }
    }

    private mutating func pair(into t: Table) throws {
        let path = try path()
        try expect("=")
        let target = try Self.table(path.dropLast(), in: t)
        target[path[path.count - 1]] = .plain(try value())
    }

    private mutating func value() throws -> JSONValue {
        skip(lines: false)
        guard let c = peek else { throw ToolError("A value is missing") }
        switch c {
        case UInt8(ascii: "\""), UInt8(ascii: "'"): return .string(try string())
        case UInt8(ascii: "["):
            i += 1
            var items: [JSONValue] = []
            while true {
                skip(lines: true)
                if peek == UInt8(ascii: "]") { i += 1; return .array(items) }
                if peek == UInt8(ascii: ",") { i += 1; continue }
                items.append(try value())
            }
        case UInt8(ascii: "{"):
            i += 1
            let t = Table()
            while true {
                skip(lines: true)
                if peek == UInt8(ascii: "}") { i += 1; return t.json }
                if peek == UInt8(ascii: ",") { i += 1; continue }
                try pair(into: t)
            }
        default:
            func bare() -> String {
                let from = i
                while let d = peek, ![0x2C, 0x5D, 0x7D, 0x23, 0x20, 0x09, 0x0A, 0x0D].contains(d) { i += 1 }
                return String(decoding: u[from..<i], as: UTF8.self)
            }
            var text = bare()
            guard !text.isEmpty else { throw ToolError("This is not a value TOML knows") }
            // "1979-05-27 07:32:00Z": a space may stand for the T.
            if text.count == 10, text.dropFirst(4).first == "-", i + 3 < u.count, u[i] == 0x20, (48...57).contains(u[i + 1]), (48...57).contains(u[i + 2]), u[i + 3] == 0x3A { i += 1; text += "T" + bare() }
            return try Self.scalar(text)
        }
    }

    private static func scalar(_ text: String) throws -> JSONValue {
        switch text {
        case "true": return .bool(true)
        case "false": return .bool(false)
        case "inf", "+inf": return .number("Infinity")
        case "-inf": return .number("-Infinity")
        case "nan", "+nan", "-nan": return .number("NaN")
        default: break
        }
        // A date or a time, with every digit of its seconds.
        if text.range(of: "^\\d{4}-\\d{2}-\\d{2}|^\\d{2}:\\d{2}", options: .regularExpression) != nil { return .string(text.replacingOccurrences(of: "t", with: "T").replacingOccurrences(of: "z", with: "Z")) }
        var s = text.replacingOccurrences(of: "_", with: "")
        for (prefix, radix) in [("0x", 16), ("0o", 8), ("0b", 2)] where s.hasPrefix(prefix) {
            guard let n = UInt64(s.dropFirst(2), radix: radix) else { throw ToolError("\(text) is too large for TOML") }
            return .number(String(n))
        }
        if s.hasPrefix("+") { s.removeFirst() }
        guard JSONNumber.order(s, "0") != nil else { throw ToolError("This is not a value TOML knows", hint: text) }
        // The exponent may start with a zero in TOML and in JSON alike.
        return .number(s)
    }

    private mutating func string() throws -> String {
        let q = u[i], isBasic = q == UInt8(ascii: "\"")
        let isLong = i + 2 < u.count && u[i + 1] == q && u[i + 2] == q
        i += isLong ? 3 : 1
        // A line break right after the opening quotes does not count.
        if isLong { if peek == 0x0D { i += 1 }; if peek == 0x0A { i += 1 } }
        var out: [UInt8] = []
        while let c = peek {
            i += 1
            if c == q {
                guard isLong else { return String(decoding: out, as: UTF8.self) }
                guard i + 1 < u.count, u[i] == q, u[i + 1] == q else { out.append(c); continue }
                i += 2
                // One or two quotes may stand before the closing three.
                while peek == q { out.append(q); i += 1 }
                return String(decoding: out, as: UTF8.self)
            }
            guard c == UInt8(ascii: "\\"), isBasic, let e = peek else { out.append(c); continue }
            i += 1
            func scalar(_ n: Int) throws {
                guard i + n <= u.count, let v = UInt32(String(decoding: u[i..<(i + n)], as: UTF8.self), radix: 16), let s = Unicode.Scalar(v) else { throw ToolError("This is not a character") }
                out.append(contentsOf: Array(String(Character(s)).utf8))
                i += n
            }
            switch e {
            case UInt8(ascii: "b"): out.append(8)
            case UInt8(ascii: "t"): out.append(9)
            case UInt8(ascii: "n"): out.append(10)
            case UInt8(ascii: "f"): out.append(12)
            case UInt8(ascii: "r"): out.append(13)
            case UInt8(ascii: "e"): out.append(27)
            case UInt8(ascii: "x"): try scalar(2)
            case UInt8(ascii: "u"): try scalar(4)
            case UInt8(ascii: "U"): try scalar(8)
            case 0x20, 0x09, 0x0A, 0x0D: while let d = peek, [0x20, 0x09, 0x0A, 0x0D].contains(d) { i += 1 }
            default: out.append(e)
            }
        }
        throw ToolError("This text is never closed")
    }
}

/// Writes tables in the order of the JSON, plain values before the tables of each, as TOML has to have them.
struct TOMLWriter {
    private var out = ""
    /// Whole numbers TOML has no room for, written as text.
    private(set) var tooLong: [String] = []

    static func write(_ v: JSONValue) -> (text: String, tooLong: [String]) {
        var w = TOMLWriter()
        w.table(v.objectValue ?? [], path: [])
        return (w.out, w.tooLong)
    }

    private static func key(_ k: String) -> String {
        !k.isEmpty && k.utf8.allSatisfy { $0 == 0x2D || $0 == 0x5F || (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) } ? k : quoted(k)
    }

    private static func quoted(_ s: String) -> String {
        var t = "\""
        for c in s.unicodeScalars {
            switch c {
            case "\"": t += "\\\""
            case "\\": t += "\\\\"
            case "\n": t += "\\n"
            case "\r": t += "\\r"
            case "\t": t += "\\t"
            default: if c.value < 0x20 || c.value == 0x7F { t += String(format: "\\u%04X", c.value) } else { t.unicodeScalars.append(c) }
            }
        }
        return t + "\""
    }

    /// A list of objects and nothing else, which is written as [[tables]].
    private static func tables(_ v: JSONValue) -> [[(key: String, value: JSONValue)]]? {
        guard case .array(let a) = v, !a.isEmpty else { return nil }
        let t = a.compactMap(\.objectValue)
        return t.count == a.count ? t : nil
    }

    private mutating func table(_ o: [(key: String, value: JSONValue)], path: [String]) {
        for (k, v) in o where !v.isNull && v.objectValue == nil && Self.tables(v) == nil { out += "\(Self.key(k)) = \(inline(v))\n" }
        for (k, v) in o {
            let here = path + [Self.key(k)], name = here.joined(separator: ".")
            if let t = v.objectValue {
                // A table that only holds tables needs no heading of its own.
                if t.isEmpty || t.contains(where: { !$0.value.isNull && $0.value.objectValue == nil && Self.tables($0.value) == nil }) { heading("[\(name)]") }
                table(t, path: here)
            } else if let list = Self.tables(v) {
                for t in list { heading("[[\(name)]]"); table(t, path: here) }
            }
        }
    }

    private mutating func heading(_ s: String) { out += (out.isEmpty ? "" : "\n") + s + "\n" }

    private mutating func inline(_ v: JSONValue) -> String {
        switch v {
        case .null: return "\"\""
        case .bool(let b): return b ? "true" : "false"
        case .string(let s): return Self.quoted(s)
        case .number(let n):
            switch n {
            case "Infinity": return "inf"
            case "-Infinity": return "-inf"
            case "NaN": return "nan"
            default: break
            }
            if n.contains(where: { ".eE".contains($0) }) || n == "-0" { return n }
            if Int64(n) != nil { return n }
            tooLong.append(n)
            return Self.quoted(n)
        case .array(let a): return "[" + a.filter { !$0.isNull }.map { inline($0) }.joined(separator: ", ") + "]"
        case .object(let o): return o.allSatisfy(\.value.isNull) ? "{}" : "{ " + o.filter { !$0.value.isNull }.map { "\(Self.key($0.key)) = \(inline($0.value))" }.joined(separator: ", ") + " }"
        }
    }
}
