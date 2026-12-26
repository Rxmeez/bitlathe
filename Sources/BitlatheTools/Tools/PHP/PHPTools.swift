import Foundation
import BitlatheCore

public struct PHPArrayJSONTool: DevTool {
    public static let id = "php.array-json"
    public static let name = "PHP Array ⇄ JSON"
    public static let summary = "Convert PHP array literals to JSON and back"
    public static let category = ToolCategory.convert
    public static let symbol = "p.square"
    public static let keywords = ["php", "array", "json", "convert", "laravel"]
    public static let io = ToolIO.text(.php, .json)
    public static let samples = [ToolSample("PHP → JSON", "[\n  'name' => 'Bitlathe',\n  'tags' => ['mac', 'dev'],\n  'meta' => array('version' => 1.5, 'stable' => true, 'next' => null),\n]"),
                                 ToolSample("JSON → PHP", #"{"name":"Bitlathe","tags":["mac","dev"],"count":3}"#, options: ["direction": .string("json2php")])]
    public static let optionFields: [OptionField] = [
        .segmented("direction", "Direction", [.init("auto", "Auto"), .init("php2json", "PHP → JSON"), .init("json2php", "JSON → PHP")], default: "auto"),
        .segmented("syntax", "Syntax", [.init("short", "[ ]"), .init("long", "array( )")], default: "short", visibleWhen: ("direction", ["auto", "json2php"])),
    ]
    public struct Options: ToolOptions {
        public var direction = "auto"
        public var syntax = "short"
        public init() {}
    }
    public init() {}
    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text.trimmed()
        guard !text.isEmpty else { throw ToolError.emptyInput }
        let toJSON: Bool = switch options.direction {
        case "php2json": true
        case "json2php": false
        default: text.hasPrefix("<?") || text.contains(/=>/) && (try? JSONParser.parse(text, options: .json5)) == nil || text.contains(/^(?:return\b|\$\w+\s*=)?\s*array\s*\(/.ignoresCase()) || text.contains(/^(?:return\b|\$\w+\s*=)/)
        }
        if toJSON {
            var p = PHPLiteralParser(text)
            let (v, warnings) = try p.parse().inJSON()
            return ToolOutput(text: JSONSerializer.string(v), language: .json, warnings: warnings + p.unknowns.map { "\($0) is known only when PHP runs. The JSON has it as text" })
        }
        let v = try JSONParser.parse(text, options: .json5)
        return ToolOutput(text: Self.php(v, long: options.syntax == "long", level: 0) + ";", language: .php, warnings: Self.rounded(v))
    }

    /// PHP makes a float of a whole number past 9223372036854775807, and a float holds 17 digits at most.
    static func rounded(_ v: JSONValue) -> [String] {
        func first(_ v: JSONValue) -> String? {
            switch v {
            case .number(let n): return Int(n) == nil && JSONNumber.fitsDouble(n) == false ? n : nil
            case .array(let a): return a.lazy.compactMap(first).first
            case .object(let o): return o.lazy.compactMap { first($0.value) }.first
            default: return nil
            }
        }
        return first(v).map { ["\($0) is more than a PHP number holds: PHP will round it. Quote it to keep it."] } ?? []
    }

    /// A number as PHP writes it.
    static func number(_ s: String) -> String {
        switch s {
        case "Infinity": "INF"
        case "-Infinity": "-INF"
        case "NaN": "NAN"
        default: s
        }
    }

    /// PHP keeps a key that is a whole number, written the usual way, as one. "01" and "-0" stay text.
    static func isIntegerKey(_ k: String) -> Bool { Int(k).map(String.init) == k }

    /// The entries of a PHP array as JSON has them: a later one replaces an earlier one with the same key, and 0, 1, 2 … make a list.
    static func json(_ pairs: [(key: String, value: JSONValue)]) -> JSONValue {
        var at: [String: Int] = [:], out: [(key: String, value: JSONValue)] = []
        for p in pairs { if let i = at[p.key] { out[i].value = p.value } else { at[p.key] = out.count; out.append(p) } }
        return out.enumerated().allSatisfy { $0.element.key == String($0.offset) } ? .array(out.map(\.value)) : .object(out)
    }

    static func php(_ v: JSONValue, long: Bool, level: Int) -> String {
        let pad = String(repeating: "    ", count: level + 1)
        let end = String(repeating: "    ", count: level)
        let open = long ? "array(" : "["
        let close = long ? ")" : "]"
        switch v {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .number(let s): return PHPKeys.number(s)
        case .string(let s): return CodeGen.phpQ(s)
        case .array(let a):
            if a.isEmpty { return open + close }
            return open + "\n" + a.map { pad + php($0, long: long, level: level + 1) + "," }.joined(separator: "\n") + "\n" + end + close
        case .object(let o):
            if o.isEmpty { return open + close }
            return open + "\n" + o.map { pad + CodeGen.phpQ($0.key) + " => " + php($0.value, long: long, level: level + 1) + "," }.joined(separator: "\n") + "\n" + end + close
        }
    }

    public static func detect(_ s: String) -> DetectionScore? {
        guard s.contains("=>") else { return nil }
        // `[1, 2].map(x => x)` has an arrow too; PHP's follows a key.
        guard s.range(of: "(['\"][^'\"\\n]*['\"]|\\b\\d+|::\\w+)\\s*=>\\s*", options: .regularExpression) != nil else { return nil }
        if s.hasPrefix("[") || s.contains(/^array\s*\(/.ignoresCase()) || s.hasPrefix("$") || s.hasPrefix("<?php") || s.hasPrefix("return [") { return DetectionScore(0.85, "PHP array literal") }
        return nil
    }
}

/// What PHP makes of array keys, shared by the readers and writers of its two formats.
enum PHPKeys {
    /// '5' and 5 are one key, and '05', '-0' and '5.0' are texts.
    static func integer(_ key: String) -> Int? { key.wholeMatch(of: /0|-?[1-9]\d*/) != nil ? Int(key) : nil }

    /// The later of two values with one key counts, in the place of the first.
    static func unique(_ pairs: [(key: String, value: JSONValue)]) -> [(key: String, value: JSONValue)] {
        var at: [String: Int] = [:], out: [(key: String, value: JSONValue)] = []
        for p in pairs { if let i = at[p.key] { out[i].value = p.value } else { at[p.key] = out.count; out.append(p) } }
        return out
    }

    /// An array whose keys are 0, 1, 2 … is a list, as json_encode has it.
    static func json(_ pairs: [(key: String, value: JSONValue)]) -> JSONValue {
        let pairs = unique(pairs)
        return pairs.enumerated().allSatisfy { $0.element.key == String($0.offset) } ? .array(pairs.map(\.value)) : .object(pairs)
    }

    /// A number as PHP writes it. JSON5 has some that PHP and JSON do not.
    static func number(_ s: String) -> String {
        let bare = s.hasPrefix("+") ? String(s.dropFirst()) : s, digits = bare.hasPrefix("-") ? String(bare.dropFirst()) : bare, sign = bare.hasPrefix("-") ? "-" : ""
        if digits == "Infinity" { return sign + "INF" }
        if digits == "NaN" { return "NAN" }
        // -0 is a whole number in PHP, which has no sign at zero.
        return bare == "-0" ? "-0.0" : bare
    }
}

/// Reads PHP array literals, as people write them and as var_export() prints them. Works on bytes, as "\xC3\xA9" is one letter.
struct PHPLiteralParser {
    private let s: [UInt8]
    private var pos = 0
    /// Constants and calls, whose value only PHP knows. They are kept as text.
    private(set) var unknowns: [String] = []
    init(_ text: String) { s = Array(text.utf8) }

    mutating func parse() throws -> JSONValue {
        skip()
        if has("<?php") { pos += 5 } else if has("<?=") { pos += 3 }
        skip()
        if let m = rest(80).prefixMatch(of: /(?:return\b|(?:const\s+)?\$?\w+(?:->\w+|\[[^\]\n]*\])*\s*=(?![=>]))/.ignoresCase()), !m.output.lowercased().hasPrefix("array") { pos += m.output.utf8.count }
        skip()
        let v = try value()
        skip()
        if at(0) == UInt8(ascii: ";") { pos += 1; skip() }
        if has("?>") { pos += 2; skip() }
        if pos < s.count { throw error("Unexpected '\(rest(1))'") }
        return v
    }

    private func at(_ k: Int) -> UInt8 { pos + k < s.count ? s[pos + k] : 0 }
    private func has(_ word: StaticString) -> Bool { HTMLPiece.has(s, pos, word) }
    private func rest(_ n: Int) -> String { String(String(decoding: s[min(pos, s.count)..<min(pos + n * 4, s.count)], as: UTF8.self).prefix(n)) }
    private func isDigit(_ b: UInt8) -> Bool { (48...57).contains(b) }
    private func isName(_ b: UInt8) -> Bool { isDigit(b) || HTMLPiece.isLetter(b) || b == 95 || b >= 0x80 }

    private func error(_ m: String) -> ToolError {
        let before = String(decoding: s[0..<min(pos, s.count)], as: UTF8.self), (l, c) = before.lineAndColumn(utf16Offset: before.utf16.count)
        return ToolError(m, line: l, column: c)
    }

    private mutating func skip() {
        while pos < s.count {
            if HTMLPiece.isSpace(s[pos]) || s[pos] == 0x0B { pos += 1 } else if has("//") || at(0) == UInt8(ascii: "#") && at(1) != UInt8(ascii: "[") { while pos < s.count, s[pos] != 10 { pos += 1 } } else if has("/*") { pos = HTMLPiece.find(s, "*/", from: pos + 2).map { $0 + 2 } ?? s.count } else { return }
        }
    }

    /// A value, and what is joined to it with a full stop.
    private mutating func value() throws -> JSONValue {
        skip()
        let start = pos
        var v = try operand()
        while true {
            let before = pos
            skip()
            if at(0) == UInt8(ascii: "."), !isDigit(at(1)) {
                pos += 1
                skip()
                let next = try operand()
                func text(_ v: JSONValue) -> String? { switch v { case .string(let s): s; case .number(let n): n; case .bool(let b): b ? "1" : ""; case .null: ""; default: nil } }
                guard let a = text(v), let b = text(next) else { throw error("An array cannot be joined to text") }
                v = .string(a + b)
                continue
            }
            if pos >= s.count || ",)];".utf8.contains(at(0)) || has("=>") || has("?>") { pos = before; return v }
            // 60 * 24, $a ?? 'b' and the like
            return unknown(from: start)
        }
    }

    private mutating func unknown(from start: Int) -> JSONValue {
        pos = max(pos, start)
        var depth = 0
        while pos < s.count {
            let c = at(0)
            if c == UInt8(ascii: "'") || c == UInt8(ascii: "\"") { _ = try? string(); continue }
            if "([{".utf8.contains(c) { depth += 1 } else if ")]}".utf8.contains(c) { if depth == 0 { break }; depth -= 1 } else if depth == 0, c == UInt8(ascii: ",") || c == UInt8(ascii: ";") || has("=>") { break }
            pos += 1
        }
        let source = String(decoding: s[start..<min(pos, s.count)], as: UTF8.self).trimmed()
        if !unknowns.contains(source) { unknowns.append(source) }
        return .string(source)
    }

    private mutating func operand() throws -> JSONValue {
        guard pos < s.count else { throw error("Unexpected end of input") }
        let c = at(0), start = pos
        if c == UInt8(ascii: "[") { pos += 1; return try array(close: UInt8(ascii: "]")) }
        if c == UInt8(ascii: "'") || c == UInt8(ascii: "\"") { return .string(try string()) }
        if isDigit(c) || c == UInt8(ascii: ".") && isDigit(at(1)) { return .number(try number()) }
        if c == UInt8(ascii: "-") || c == UInt8(ascii: "+") {
            pos += 1
            skip()
            if rest(3).uppercased() == "INF", !isName(at(3)) { pos += 3; return .number(c == UInt8(ascii: "-") ? "-Infinity" : "Infinity") }
            guard isDigit(at(0)) || at(0) == UInt8(ascii: ".") else { return unknown(from: start) }
            let n = try number()
            return .number(c == UInt8(ascii: "-") && n != "0" ? "-" + n : n)
        }
        if c == UInt8(ascii: "("), let m = rest(24).prefixMatch(of: /\(\s*(object|array|string)\s*\)/.ignoresCase()) { pos += m.output.0.utf8.count; skip(); return try operand() }
        guard isName(c) || c == UInt8(ascii: "\\") || c == UInt8(ascii: "$") else { throw error("Unexpected '\(rest(1))'") }
        while isName(at(0)) || at(0) == UInt8(ascii: "\\") || at(0) == UInt8(ascii: "$") || has("::") || at(0) == UInt8(ascii: ":") && at(-1) == UInt8(ascii: ":") { pos += 1 }
        let word = String(decoding: s[start..<pos], as: UTF8.self)
        switch word.lowercased() {
        case "true": return .bool(true)
        case "false": return .bool(false)
        case "null": return .null
        case "inf", "\\inf": return .number("Infinity")
        case "nan", "\\nan": return .number("NaN")
        case "array":
            skip()
            guard at(0) == UInt8(ascii: "(") else { return unknown(from: start) }
            pos += 1
            return try array(close: UInt8(ascii: ")"))
        case let w where w.hasSuffix("::__set_state"): // an object, as var_export() prints it
            skip()
            guard at(0) == UInt8(ascii: "(") else { return unknown(from: start) }
            pos += 1
            let v = try value()
            skip()
            guard at(0) == UInt8(ascii: ")") else { throw error("Expected ')'") }
            pos += 1
            return v
        default: return unknown(from: start)
        }
    }

    /// 0x1F, 0b11, 0o17 and 017 too, in the form JSON has.
    private mutating func number() throws -> String {
        let start = pos
        func isIn(_ b: UInt8, _ more: StaticString) -> Bool { isDigit(b) || b == 95 || more.withUTF8Buffer { $0.contains(b) } }
        let second = at(1) | 0x20
        if at(0) == 48, second == UInt8(ascii: "x") || second == UInt8(ascii: "b") || second == UInt8(ascii: "o") {
            pos += 2
            while isIn(at(0), "abcdefABCDEF") { pos += 1 }
            let digits = String(decoding: s[start + 2..<pos], as: UTF8.self).replacingOccurrences(of: "_", with: "")
            guard let n = UInt64(digits, radix: second == UInt8(ascii: "x") ? 16 : second == UInt8(ascii: "b") ? 2 : 8) else { throw error("Invalid number \(String(decoding: s[start..<pos], as: UTF8.self))") }
            return String(n)
        }
        while isIn(at(0), ".eE") || (at(0) == UInt8(ascii: "-") || at(0) == UInt8(ascii: "+")) && at(-1) | 0x20 == UInt8(ascii: "e") { pos += 1 }
        var n = String(decoding: s[start..<pos], as: UTF8.self).replacingOccurrences(of: "_", with: "")
        guard Double(n) != nil || n.hasSuffix(".") && Double(n + "0") != nil else { throw error("Invalid number \(n)") }
        if n.count > 1, n.hasPrefix("0"), n.allSatisfy(\.isNumber) {
            guard let octal = UInt64(n, radix: 8) else { throw error("Invalid number \(n)") }
            return String(octal)
        }
        if n.hasPrefix(".") { n = "0" + n }
        return n.replacing(/\.(?=$|[eE])/, with: ".0").replacing(/^0+(?=\d)/, with: "")
    }

    private mutating func string() throws -> String {
        let quote = at(0)
        pos += 1
        var out: [UInt8] = []
        while pos < s.count {
            let c = s[pos]
            if c == quote { pos += 1; return String(decoding: out, as: UTF8.self) }
            guard c == 92, pos + 1 < s.count else {
                if quote == 34, c == UInt8(ascii: "$"), isName(at(1)), !isDigit(at(1)) || at(1) == UInt8(ascii: "{") {
                    var j = pos + 1
                    while j < s.count, isName(s[j]) { j += 1 }
                    let name = String(decoding: s[pos..<j], as: UTF8.self)
                    if !unknowns.contains(name) { unknowns.append(name) }
                }
                out.append(c)
                pos += 1
                continue
            }
            let e = s[pos + 1]
            pos += 2
            if quote == 39 { if e != 39 && e != 92 { out.append(92) }; out.append(e); continue }
            func digits(_ n: Int, _ radix: Int) -> UInt32? {
                var v: UInt32 = 0, seen = 0
                while seen < n, pos < s.count, let d = Character(UnicodeScalar(s[pos])).hexDigitValue, d < radix { v = v &* UInt32(radix) &+ UInt32(d); pos += 1; seen += 1 }
                return seen > 0 ? v : nil
            }
            switch e {
            case UInt8(ascii: "n"): out.append(10)
            case UInt8(ascii: "t"): out.append(9)
            case UInt8(ascii: "r"): out.append(13)
            case UInt8(ascii: "v"): out.append(11)
            case UInt8(ascii: "e"): out.append(27)
            case UInt8(ascii: "f"): out.append(12)
            case 92, 34, UInt8(ascii: "$"): out.append(e)
            case 48...55: pos -= 1; out.append(UInt8(truncatingIfNeeded: digits(3, 8) ?? 0))
            case UInt8(ascii: "x"): if let v = digits(2, 16) { out.append(UInt8(v)) } else { out += [92, e] }
            case UInt8(ascii: "u") where at(0) == UInt8(ascii: "{"):
                pos += 1
                guard let v = digits(8, 16), at(0) == UInt8(ascii: "}"), let u = UnicodeScalar(v) else { throw error("Invalid \\u{…}") }
                pos += 1
                out += Array(String(u).utf8)
            default: out += [92, e]
            }
        }
        throw error("Unterminated string")
    }

    private mutating func array(close: UInt8) throws -> JSONValue {
        var pairs: [(key: String, value: JSONValue)] = [], next = 0
        while true {
            skip()
            guard pos < s.count else { throw error("Unterminated array") }
            if at(0) == close { pos += 1; break }
            if has("...") {
                let start = pos
                _ = unknown(from: start)
            } else {
                let first = try value()
                skip()
                var key = String(next), v = first
                if has("=>") {
                    pos += 2
                    switch first {
                    case .string(let s): key = s
                    case .number(let n): key = n.contains(where: { ".eE".contains($0) }) ? Double(n).map { abs($0) < 9e18 ? String(Int($0)) : n } ?? n : n
                    case .bool(let b): key = b ? "1" : "0"
                    case .null: key = ""
                    default: throw error("An array cannot be a key")
                    }
                    v = try value()
                }
                if let n = PHPKeys.integer(key), n >= next || pairs.isEmpty && n < 0 { next = n &+ 1 }
                pairs.append((key, v))
            }
            skip()
            if at(0) == UInt8(ascii: ",") { pos += 1; continue }
            if at(0) == close { pos += 1; break }
            throw error("Expected ',' or '\(Character(UnicodeScalar(close)))'")
        }
        return PHPKeys.json(pairs)
    }
}

public struct PHPSerializeTool: DevTool {
    public static let id = "php.serialize"
    public static let name = "PHP Serialize / Unserialize"
    public static let summary = "Convert between PHP serialize() format and JSON"
    public static let category = ToolCategory.convert
    public static let symbol = "shippingbox"
    public static let keywords = ["php", "serialize", "unserialize", "session", "json"]
    public static let samples = [ToolSample("Unserialize", "a:3:{s:4:\"name\";s:8:\"Bitlathe\";s:5:\"count\";i:3;s:4:\"tags\";a:2:{i:0;s:3:\"mac\";i:1;s:3:\"dev\";}}"),
                                 ToolSample("Serialize", #"{"name":"Bitlathe","ok":true,"ratio":0.5,"items":[1,2]}"#, options: ["mode": .string("serialize")])]
    public static let optionFields: [OptionField] = [
        .mode([.init("auto", "Auto"), .init("unserialize", "Unserialize"), .init("serialize", "Serialize")], default: "auto"),
    ]
    public struct Options: ToolOptions {
        public var mode = "auto"
        public init() {}
    }
    public init() {}
    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text.trimmed()
        guard !text.isEmpty else { throw ToolError.emptyInput }
        let unserialize: Bool = switch options.mode {
        case "unserialize": true
        case "serialize": false
        default: text.range(of: "^[aOsibdN]:", options: .regularExpression) != nil
        }
        if unserialize {
            var p = PHPUnserializer(text)
            let v = try p.parse()
            return ToolOutput(text: JSONSerializer.string(v), language: .json, warnings: p.warnings)
        }
        let v = try JSONParser.parse(text, options: .json5)
        return ToolOutput(text: Self.serialize(v), language: .php, warnings: PHPArrayJSONTool.rounded(v))
    }

    static func serialize(_ v: JSONValue) -> String {
        switch v {
        case .null: return "N;"
        case .bool(let b): return "b:\(b ? 1 : 0);"
        case .number(let s): 
            if PHPKeys.integer(s) != nil { return "i:\(s);" }
            if s.lowercased().hasPrefix("0x"), let n = Int(s.dropFirst(2), radix: 16) { return "i:\(n);" }
            return "d:\(PHPKeys.number(s));"
        case .string(let s): return "s:\(s.utf8.count):\"\(s)\";"
        case .array(let a): return "a:\(a.count):{" + a.enumerated().map { "i:\($0.offset);" + serialize($0.element) }.joined() + "}"
        case .object(let all):
            let o = PHPKeys.unique(all)
            return "a:\(o.count):{" + o.map { (PHPKeys.integer($0.key).map { "i:\($0);" } ?? "s:\($0.key.utf8.count):\"\($0.key)\";") + serialize($0.value) }.joined() + "}"
        }
    }

    public static func detect(_ s: String) -> DetectionScore? {
        s.range(of: "^(a:\\d+:\\{|O:\\d+:\"|s:\\d+:\"[\\s\\S]*\";$|i:-?\\d+;$|b:[01];$|N;$)", options: .regularExpression) != nil ? DetectionScore(0.9, "PHP serialized data") : nil
    }
}

struct PHPUnserializer {
    let bytes: [UInt8]
    var pos = 0
    private(set) var warnings: [String] = []
    /// The values so far, for R:2; which means "the second one again".
    private var seen: [JSONValue?] = []
    init(_ s: String) { bytes = Array(s.utf8) }

    func error(_ m: String) -> ToolError { ToolError(m, hint: "At byte offset \(pos)") }

    mutating func parse() throws -> JSONValue {
        let v = try value()
        if pos < bytes.count { throw error("There is more text after the end of the value") }
        return v
    }

    mutating func value() throws -> JSONValue {
        if pos < bytes.count, bytes[pos] == UInt8(ascii: "R") || bytes[pos] == UInt8(ascii: "r") {
            let isNew = bytes[pos] == UInt8(ascii: "r")
            pos += 1
            try expect(UInt8(ascii: ":"))
            guard let n = Int(try readUntil(UInt8(ascii: ";"))), n > 0, n <= seen.count else { throw error("This refers to a value that is not here") }
            if seen[n - 1] == nil { warnings.append("A value that contains itself is null in the JSON") }
            let v = seen[n - 1] ?? .null
            if isNew { seen.append(v) }
            return v
        }
        let slot = seen.count
        seen.append(nil)
        let v = try plain()
        seen[slot] = v
        return v
    }

    mutating func expect(_ c: UInt8) throws {
        guard pos < bytes.count, bytes[pos] == c else { throw error("Expected '\(Character(UnicodeScalar(c)))'") }
        pos += 1
    }

    mutating func readUntil(_ c: UInt8) throws -> String {
        let start = pos
        while pos < bytes.count, bytes[pos] != c { pos += 1 }
        guard pos < bytes.count else { throw error("Unexpected end of data") }
        let s = String(decoding: bytes[start..<pos], as: UTF8.self)
        pos += 1
        return s
    }

    private mutating func plain() throws -> JSONValue {
        guard pos < bytes.count else { throw error("Unexpected end of data") }
        let t = bytes[pos]
        pos += 1
        switch t {
        case UInt8(ascii: "N"): try expect(UInt8(ascii: ";")); return .null
        case UInt8(ascii: "b"): try expect(UInt8(ascii: ":")); let v = try readUntil(UInt8(ascii: ";")); return .bool(v == "1")
        case UInt8(ascii: "i"): try expect(UInt8(ascii: ":")); return .number(try readUntil(UInt8(ascii: ";")))
        case UInt8(ascii: "d"):
            try expect(UInt8(ascii: ":"))
            let v = try readUntil(UInt8(ascii: ";"))
            guard Double(v) != nil, !["INF", "-INF", "NAN"].contains(v) else { warnings.append("JSON has no \(v), so it is null"); return .null }
            return .number(v.contains(where: { ".eE".contains($0) }) ? v : v + ".0")
        case UInt8(ascii: "s"):
            try expect(UInt8(ascii: ":"))
            guard let len = Int(try readUntil(UInt8(ascii: ":"))) else { throw error("Invalid string length") }
            try expect(UInt8(ascii: "\""))
            guard len >= 0, len <= bytes.count - pos else { throw error("String length \(len) exceeds data") }
            let s = String(decoding: bytes[pos..<pos + len], as: UTF8.self)
            if !Array(s.utf8).elementsEqual(bytes[pos..<pos + len]) { warnings.append("A text that is not UTF-8 has lost some of its bytes") }
            pos += len
            try expect(UInt8(ascii: "\""))
            try expect(UInt8(ascii: ";"))
            return .string(s)
        case UInt8(ascii: "E"): // Suit:Hearts
            try expect(UInt8(ascii: ":"))
            _ = try readUntil(UInt8(ascii: ":"))
            try expect(UInt8(ascii: "\""))
            let name = try readUntil(UInt8(ascii: "\""))
            try expect(UInt8(ascii: ";"))
            return .string(name.replacingOccurrences(of: ":", with: "::"))
        case UInt8(ascii: "a"):
            try expect(UInt8(ascii: ":"))
            guard let count = Int(try readUntil(UInt8(ascii: ":"))), count >= 0 else { throw error("Invalid array length") }
            try expect(UInt8(ascii: "{"))
            var pairs: [(key: String, value: JSONValue)] = []
            for _ in 0..<count {
                let k = try plain()
                let v = try value()
                pairs.append((key: k.stringValue ?? XMLJSON.scalar(k), value: v))
            }
            try expect(UInt8(ascii: "}"))
            return PHPKeys.json(pairs)
        case UInt8(ascii: "O"):
            try expect(UInt8(ascii: ":"))
            _ = try readUntil(UInt8(ascii: ":"))
            try expect(UInt8(ascii: "\""))
            let cls = try readUntil(UInt8(ascii: "\""))
            try expect(UInt8(ascii: ":"))
            guard let count = Int(try readUntil(UInt8(ascii: ":"))), count >= 0 else { throw error("Invalid object length") }
            try expect(UInt8(ascii: "{"))
            var pairs: [(key: String, value: JSONValue)] = [(key: "__class", value: .string(cls))]
            for _ in 0..<count {
                let k = try plain()
                let v = try value()
                var key = k.stringValue ?? XMLJSON.scalar(k)
                key = key.replacingOccurrences(of: "\0", with: ":")
                pairs.append((key: key, value: v))
            }
            try expect(UInt8(ascii: "}"))
            return .object(pairs)
        default:
            throw error("Unknown type marker '\(Character(UnicodeScalar(t)))'")
        }
    }
}
