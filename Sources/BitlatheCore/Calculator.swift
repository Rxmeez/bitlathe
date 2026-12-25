import Foundation

/// Sums as people type them: `17% of 240`, `(12 + 8) * 3 / 4`, `2^16`, `sqrt 144`, `0xff + 1`, `240 + 20%`.
/// A small parser of its own, so odd input is an error with a reason and never a crash. Whole numbers and decimals are
/// kept exact (38 digits) for as long as the operations allow; the rest is floating point.
public enum Calculator {

    /// How the text was written, which decides whether it is a sum at all when nobody asked for one.
    public struct Result: Sendable, Equatable {
        public let value: Double
        /// The exact value, unless a root, a logarithm or sheer size took the exactness away.
        public let exact: Decimal?
        /// "17% of 240", "(12 + 8) × 3 ÷ 4": the sum, neatly.
        public let sum: String
        /// "$" or "£", when the numbers were money.
        public var currency = ""
        /// Hex, binary or bit operations were involved.
        public let isBitwise: Bool
        public let usesAngles: Bool

        public init(value: Double, exact: Decimal?, sum: String, isBitwise: Bool, usesAngles: Bool) {
            self.value = value; self.exact = exact; self.sum = sum; self.isBitwise = isBitwise; self.usesAngles = usesAngles
        }

        public var wholeNumber: Int? {
            if let exact { var e = exact, r = Decimal(); NSDecimalRound(&r, &e, 0, .plain); return r == exact && abs(exact) <= Decimal(Int.max) ? Int(NSDecimalNumber(decimal: r).stringValue) : nil }
            return value == value.rounded() && abs(value) < 9e15 ? Int(value) : nil
        }
        /// As shown: "40.8", "65,536", "3.33333333333".
        public var text: String { (value < 0 ? "-" : "") + currency + Calculator.write(self, grouped: true) }
        /// As pasted: "65536".
        public var plain: String { (value < 0 ? "-" : "") + Calculator.write(self, grouped: false) }
    }

    /// Works out `text`, all of which has to be a sum.
    public static func evaluate(_ text: String) throws -> Result {
        guard text.utf8.count <= 500 else { throw ToolError("That is too long for a sum", hint: "Up to 500 characters") }
        var parser = Parser(try tokens(in: text))
        let n = try parser.whole()
        guard n.x.isFinite else { throw ToolError("The answer is too large to work out") }
        var out = Result(value: n.x, exact: n.exact, sum: parser.neat, isBitwise: parser.isBitwise, usesAngles: parser.usesAngles)
        out.currency = parser.currency
        return out
    }

    // MARK: - Is it a sum?

    /// "what is 17% of 240?" → "17% of 240", and that it was a question.
    public static func withoutQuestion(_ text: String) -> (sum: String, asked: Bool) {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines), asked = false
        for end in ["please", "thanks", "?", "=", "equals", "="] {
            s = s.trimmingCharacters(in: .whitespaces)
            // "5 = 5?" says something; a trailing "=" is the key people press last.
            if s.lowercased().hasSuffix(end) { s = String(s.dropLast(end.count)); asked = true }
        }
        s = s.trimmingCharacters(in: .whitespaces)
        var changed = true
        while changed {
            changed = false
            for lead in leads where s.lowercased().hasPrefix(lead + " ") || lead.hasSuffix("=") && s.hasPrefix(lead) {
                s = s.dropFirst(lead.count).trimmingCharacters(in: .whitespaces); asked = true; changed = true
                break
            }
        }
        return (s, asked)
    }
    private static let leads = ["what is", "what's", "whats", "how much is", "calculate", "calc", "compute", "work out", "evaluate", "solve", "please", "can you", "could you", "the answer to", "the result of", "tell me", "hey", "="]

    public enum Likeness: Sendable { case no, probably, surely }

    /// Whether text that came without a question is a sum. Dates, phone numbers, versions, ranges, scores and fractions
    /// have the same characters, so a lone `-` or `/` without spaces round it is not enough.
    public static func looksLikeSum(_ text: String) -> Likeness {
        let s = text.trimmingCharacters(in: .whitespaces)
        guard (3...200).contains(s.utf8.count), !s.contains(where: \.isNewline), s.contains(where: { $0.isASCII && $0.isNumber }), let first = s.first, !"+-*/#".contains(first) || s.hasPrefix("-(") || s.dropFirst().first?.isNumber == true && first == "-",
              let list = try? tokens(in: s), (try? evaluate(s)) != nil else { return .no }
        var signs: [(sign: Sign, spaced: Bool)] = [], words = false, numbers: [Token] = []
        for t in list {
            switch t.kind {
            case .sign(let o): signs.append((o, t.spaceBefore && t.spaceAfter))
            case .function, .factorial, .power: words = true
            case .percent, .of, .off: words = words || t.kind != .percent
            case .number: numbers.append(t)
            case .open, .close, .constant: break
            }
        }
        // 02 and 007 are parts of dates, codes and phone numbers.
        if numbers.contains(where: { $0.text.count > 1 && $0.text.hasPrefix("0") && $0.text.dropFirst().first?.isNumber == true }) { return .no }
        if words { return .surely }
        guard let sign = signs.first else { return .no }
        let distinct = Set(signs.map(\.sign)), spaced = signs.allSatisfy(\.spaced), values = numbers.map(\.value.x)
        // "1 | 2 | 3" is a table's row and "a >> b" a prompt, unless the numbers are written for bits.
        if distinct.contains(where: \.isBitwise) { return numbers.contains { $0.isCode } ? .surely : .no }
        if distinct == [.minus], list.allSatisfy({ if case .sign = $0.kind { true } else if case .number = $0.kind { true } else { false } }) {
            guard signs.count == 1, values.count == 2 else { return spaced ? .surely : .no }
            let isYear = (1900...2100).contains(values[0]) && !numbers[0].text.contains(where: { ",.".contains($0) })
            // Going up it is a range; two years are a span; 555-1234 is a phone number.
            if values[0] <= values[1] || isYear && (1900...2100).contains(values[1]) { return .no }
            if spaced { return .surely }
            // "2-1" and "21-14" are scores.
            guard values[0] >= 100 || numbers.contains(where: { $0.text.contains(".") }) else { return .no }
            return isYear || numbers[0].text.count == 3 && numbers[1].text.count >= 3 ? .no : .probably
        }
        if distinct == [.divide], !spaced, list.allSatisfy({ if case .sign = $0.kind { true } else if case .number = $0.kind { true } else { false } }) {
            // 24/7, 3/4, 50/50, 24/12/2026 and 120/80 are not sums; 144/12 is.
            guard signs.count == 1, values.count == 2, values[0] >= 100, values[1] > 1, values[0] > values[1] else { return .no }
            if (1900...2100).contains(values[0]), values[1] <= 12 { return .no }
            return values[0].truncatingRemainder(dividingBy: values[1]) == 0 ? .surely : values[0] >= 1000 ? .probably : .no
        }
        // 100%20 is part of a web address.
        if distinct == [.modulo], !spaced, sign.sign == .modulo { return numbers.last.map { $0.text.count == 2 } == true ? .no : .surely }
        // 1920 × 1080 and 6x4 are sizes.
        if distinct == [.times], s.contains(where: { "x×X".contains($0) }), !s.contains("*") { return spaced && s.contains("×") ? .probably : .no }
        return .surely
    }

    // MARK: - Tokens

    enum Sign: String, Sendable {
        case plus = "+", minus = "−", times = "×", divide = "÷", modulo = "mod", and = "&", or = "|", xor = "xor", left = "<<", right = ">>"
        var isBitwise: Bool { [.and, .or, .xor, .left, .right].contains(self) }
        var strength: Int {
            switch self {
            case .or: 1
            case .xor: 2
            case .and: 3
            case .left, .right: 4
            case .plus, .minus: 5
            case .times, .divide, .modulo: 6
            }
        }
    }

    struct Token: Sendable {
        enum Kind: Sendable, Equatable { case number, constant, sign(Sign), power, percent, of, off, factorial, open, close, function(String) }
        var kind: Kind
        var text: String
        var value = Number(0)
        var spaceBefore = false, spaceAfter = false
        /// 0xff, 0b1010.
        var isCode = false
        var currency = ""
    }

    struct Number: Sendable {
        var x: Double
        var exact: Decimal?
        /// Written as a percentage: "+ 20%" means 20 % of what is before it.
        var isPercent = false
        init(_ x: Double, _ exact: Decimal? = nil) { self.x = x; self.exact = exact }
        init(exact d: Decimal) { x = NSDecimalNumber(decimal: d).doubleValue; exact = d.isNaN || !x.isFinite ? nil : d }
    }

    /// Words for signs and functions, longest first where one starts another.
    private static let phrases: [(words: [String], kind: Token.Kind)] = [
        (["to", "the", "power", "of"], .power), (["raised", "to"], .power), (["the", "square", "root", "of"], .function("sqrt")), (["square", "root", "of"], .function("sqrt")), (["square", "root"], .function("sqrt")), (["cube", "root", "of"], .function("cbrt")), (["root", "of"], .function("sqrt")),
        (["divided", "by"], .sign(.divide)), (["multiplied", "by"], .sign(.times)), (["percent", "of"], .of), (["per", "cent"], .percent),
        (["times"], .sign(.times)), (["plus"], .sign(.plus)), (["minus"], .sign(.minus)), (["over"], .sign(.divide)), (["mod"], .sign(.modulo)), (["modulo"], .sign(.modulo)),
        (["xor"], .sign(.xor)), (["percent"], .percent), (["of"], .of), (["off"], .off), (["x"], .sign(.times)),
        (["pi"], .constant), (["e"], .constant), (["tau"], .constant), (["π"], .constant), (["√"], .function("sqrt")),
    ]
    private static let functions: Set<String> = ["sqrt", "cbrt", "abs", "round", "floor", "ceil", "ln", "log", "log2", "log10", "exp", "sin", "cos", "tan", "asin", "acos", "atan"]
    /// The ones that are said without brackets: "sqrt 144". "floor 3" is in a building.
    private static let spoken: Set<String> = ["sqrt", "cbrt", "ln", "log2", "log10"]

    static func tokens(in text: String) throws -> [Token] {
        let s = Array(text), n = s.count
        var out: [Token] = [], i = 0
        func isDigit(_ c: Character) -> Bool { c.isASCII && c.isNumber }
        func add(_ kind: Token.Kind, _ from: Int, _ to: Int, value: Number = Number(0), isCode: Bool = false) {
            out.append(Token(kind: kind, text: String(s[from..<to]), value: value, spaceBefore: from > 0 && s[from - 1].isWhitespace, spaceAfter: to < n && s[to].isWhitespace, isCode: isCode))
        }
        while i < n {
            guard out.count < 200 else { throw ToolError("That is too long for a sum") }
            let c = s[i], next: Character = i + 1 < n ? s[i + 1] : " "
            if c.isWhitespace { i += 1; continue }
            if isDigit(c) || c == "." && isDigit(next) {
                let start = i
                if c == "0", "xXbBoO".contains(next) {
                    let radix = "xX".contains(next) ? 16 : "bB".contains(next) ? 2 : 8
                    i += 2
                    while i < n, s[i].isASCII, s[i].isLetter || s[i].isNumber || s[i] == "_" { i += 1 }
                    let digits = String(s[(start + 2)..<i]).replacingOccurrences(of: "_", with: "")
                    guard let v = UInt64(digits, radix: radix) else { throw ToolError("\(String(s[start..<i])) is not a \(radix == 16 ? "hex" : radix == 2 ? "binary" : "octal") number") }
                    add(.number, start, i, value: Number(exact: Decimal(v)), isCode: true)
                    continue
                }
                while i < n, isDigit(s[i]) || "._".contains(s[i]) || s[i] == "," && i + 1 < n && isDigit(s[i + 1]) { i += 1 }
                // 2e10, but not "2 e" or "2em".
                if i < n, s[i] == "e" || s[i] == "E", let d = i + 1 < n ? s[i + 1] : nil, isDigit(d) || "+-".contains(d) && i + 2 < n && isDigit(s[i + 2]) {
                    i += 2
                    while i < n, isDigit(s[i]) { i += 1 }
                }
                add(.number, start, i, value: try number(String(s[start..<i])))
                continue
            }
            if "$£€¥".contains(c), isDigit(next) || next == "." {
                i += 1
                let at = out.count, rest = String(s[i...])
                let digits = rest.prefix { isDigit($0) || ".,".contains($0) }
                add(.number, i, i + digits.count, value: try number(String(digits)))
                out[at].currency = String(c)
                i += digits.count
                continue
            }
            if c.isLetter || c == "π" || c == "√" {
                var words: [(text: String, end: Int)] = [], j = i
                while j < n, words.count < 4 {
                    let start = j
                    while j < n, s[j].isLetter || j > start && isDigit(s[j]) { j += 1 }
                    guard j > start else { if s[j] == "√", j == i { words.append(("√", j + 1)) }; break }
                    words.append((String(s[start..<j]).lowercased(), j))
                    while j < n, s[j] == " " { j += 1 }
                }
                if let p = phrases.first(where: { p in words.count >= p.words.count && zip(p.words, words).allSatisfy { $0 == $1.text } }) {
                    let end = words[p.words.count - 1].end
                    add(p.kind, i, end, value: p.kind == .constant ? Number(["pi": Double.pi, "π": .pi, "tau": 2 * .pi, "e": M_E][words[0].text] ?? 0) : Number(0))
                    i = end
                    continue
                }
                guard let w = words.first else { throw ToolError("\"\(c)\" does not belong in a sum") }
                // "144 squared", "5 cubed": the sign and its number at once.
                if w.text == "squared" || w.text == "cubed" {
                    add(.power, i, w.end)
                    out.append(Token(kind: .number, text: w.text == "squared" ? "2" : "3", value: Number(exact: w.text == "squared" ? 2 : 3)))
                    i = w.end
                    continue
                }
                guard functions.contains(w.text) else { throw ToolError("\"\(w.text)\" does not belong in a sum", hint: "Try 17% of 240, (12 + 8) * 3 or sqrt 144") }
                var after = w.end
                while after < n, s[after] == " " { after += 1 }
                guard after < n, s[after] == "(" || spoken.contains(w.text) else { throw ToolError("Write \(w.text) with brackets, as in \(w.text)(2)") }
                add(.function(w.text), i, w.end)
                i = w.end
                continue
            }
            let pair = String([c, next])
            switch pair {
            case "**": add(.power, i, i + 2); i += 2; continue
            case "<<": add(.sign(.left), i, i + 2); i += 2; continue
            case ">>": add(.sign(.right), i, i + 2); i += 2; continue
            default: break
            }
            let kind: Token.Kind
            switch c {
            case "+": kind = .sign(.plus)
            case "-", "−": kind = .sign(.minus)
            case "*", "×", "·": kind = .sign(.times)
            case "/", "÷": kind = .sign(.divide)
            case "&": kind = .sign(.and)
            case "|": kind = .sign(.or)
            case "^": kind = .power
            case "%":
                // "10 % 3" is what is left over; "20% of 80" and "240 + 20%" are percentages.
                var j = i + 1
                while j < n, s[j] == " " { j += 1 }
                kind = j < n && (isDigit(s[j]) || s[j] == "(") ? .sign(.modulo) : .percent
            case "!": kind = .factorial
            case "(": kind = .open
            case ")": kind = .close
            default: throw ToolError("\"\(c)\" does not belong in a sum")
            }
            add(kind, i, i + 1)
            i += 1
        }
        return out
    }

    /// "1,000.5", "1_000", "2e10". A comma only where it groups thousands, and one point.
    private static func number(_ s: String) throws -> Number {
        let bad = ToolError("\(s) is not a number")
        let mantissa = s.prefix { !"eE".contains($0) }
        if mantissa.contains(",") { guard mantissa.wholeMatch(of: /\d{1,3}(,\d{3})+(\.\d+)?/) != nil else { throw bad } }
        let digits = s.filter { $0 != "," && $0 != "_" }
        guard digits.count(where: { $0 == "." }) <= 1, !s.hasSuffix("."), !s.contains(",") || !s.contains("_"), let x = Double(digits), x.isFinite else { throw bad }
        if digits.count > 36 || digits.contains(where: { "eE".contains($0) }) && abs(x) > 1e30 { return Number(x) }
        let exact = Decimal(string: digits, locale: Locale(identifier: "en_US_POSIX"))
        return Number(x, exact?.isNaN == false ? exact : nil)
    }

    // MARK: - Working it out

    private struct Parser {
        let t: [Token]
        var i = 0, depth = 0
        var isBitwise = false, usesAngles = false
        var currency: String { let all = Set(t.map(\.currency)).subtracting([""]); return all.count == 1 ? all.first ?? "" : "" }

        init(_ tokens: [Token]) { t = tokens; isBitwise = tokens.contains { $0.isCode } }

        var kind: Token.Kind? { i < t.count ? t[i].kind : nil }

        mutating func whole() throws -> Number {
            guard !t.isEmpty else { throw ToolError.emptyInput }
            guard Set(t.map(\.currency)).subtracting([""]).count <= 1 else { throw ToolError("Two currencies in one sum") }
            var v = try expression(0)
            // "20% off 80"
            if kind == .off, v.isPercent { i += 1; let of = try expression(0); v = try apply(.minus, of, v) }
            guard i == t.count else { throw ToolError("There is something missing before \"\(t[i].text)\"") }
            return v
        }

        mutating func expression(_ weakest: Int) throws -> Number {
            depth += 1
            defer { depth -= 1 }
            guard depth < 64 else { throw ToolError("Too many brackets inside each other") }
            var left = try unary()
            while case .sign(let sign)? = kind, sign.strength > weakest {
                i += 1
                let right = try expression(sign.strength)
                left = try apply(sign, left, right)
            }
            return left
        }

        mutating func unary() throws -> Number {
            depth += 1
            defer { depth -= 1 }
            guard depth < 64 else { throw ToolError("Too many signs in a row") }
            if kind == .sign(.minus) { i += 1; let v = try unary(); var out = Number(-v.x, v.exact.map { -$0 }); out.isPercent = v.isPercent; return out }
            if kind == .sign(.plus) { i += 1; return try unary() }
            return try power()
        }

        mutating func power() throws -> Number {
            let base = try suffixed()
            guard kind == .power else { return base }
            i += 1
            return try raise(base, to: try unary())      // from the right: 2^3^2 is 2^9
        }

        mutating func suffixed() throws -> Number {
            var v = try atom()
            while let k = kind {
                if k == .factorial { i += 1; v = try factorial(v) }
                else if k == .percent {
                    i += 1
                    v = Number(v.x / 100, v.exact.map { $0 / 100 })
                    v.isPercent = true
                    // "17% of 240"
                    if kind == .of { i += 1; v = try apply(.times, plain(v), try unary()) }
                } else if k == .of, t[i].text.lowercased().hasPrefix("percent") {
                    i += 1
                    v = try apply(.times, Number(v.x / 100, v.exact.map { $0 / 100 }), try unary())
                } else { break }
            }
            return v
        }

        private func plain(_ v: Number) -> Number { var v = v; v.isPercent = false; return v }

        mutating func atom() throws -> Number {
            guard i < t.count else { throw ToolError("The sum stops too early") }
            let token = t[i]
            i += 1
            switch token.kind {
            case .number, .constant: return token.value
            case .open:
                let v = try expression(0)
                guard kind == .close else { throw ToolError("A bracket is not closed") }
                i += 1
                return plain(v)
            case .function(let name):
                let v: Number
                if kind == .open { v = try atom() } else { v = try unary() }
                return try call(name, v)
            case .close: throw ToolError("There is nothing before \")\"")
            default: throw ToolError("There is something missing before \"\(token.text)\"")
            }
        }

        mutating func call(_ name: String, _ v: Number) throws -> Number {
            func rounded(_ mode: NSDecimalNumber.RoundingMode, _ x: Double) -> Number {
                guard var e = v.exact else { return Number(x) }
                var r = Decimal()
                NSDecimalRound(&r, &e, 0, mode)
                return Number(exact: r)
            }
            switch name {
            case "sqrt":
                guard v.x >= 0 else { throw ToolError("A negative number has no real square root") }
                return exactly(v.x.squareRoot()) { $0 * $0 == v.exact }
            case "cbrt": return exactly(Foundation.cbrt(v.x)) { $0 * $0 * $0 == v.exact }
            case "abs": return Number(abs(v.x), v.exact.map { abs($0) })
            case "round": return rounded(.plain, v.x.rounded())
            case "floor": return rounded(.down, v.x.rounded(.down))
            case "ceil": return rounded(.up, v.x.rounded(.up))
            case "ln", "log", "log10", "log2":
                guard v.x > 0 else { throw ToolError("Only a number above zero has a logarithm") }
                return Number(name == "ln" ? Foundation.log(v.x) : name == "log2" ? Foundation.log2(v.x) : Foundation.log10(v.x))
            case "exp": return Number(Foundation.exp(v.x))
            default:
                usesAngles = true
                if ["asin", "acos"].contains(name), abs(v.x) > 1 { throw ToolError("\(name) takes a number from -1 to 1") }
                let x: Double = switch name {
                case "sin": Foundation.sin(v.x)
                case "cos": Foundation.cos(v.x)
                case "tan": Foundation.tan(v.x)
                case "asin": Foundation.asin(v.x)
                case "acos": Foundation.acos(v.x)
                default: Foundation.atan(v.x)
                }
                return Number(abs(x) < 1e-15 ? 0 : x)      // sin(pi)
            }
        }

        /// A root that comes out whole is exact.
        private func exactly(_ x: Double, _ proves: (Decimal) -> Bool) -> Number {
            guard abs(x) < 1e12, x == x.rounded() else { return Number(x) }
            let d = Decimal(x)
            return proves(d) ? Number(x, d) : Number(x)
        }

        func factorial(_ v: Number) throws -> Number {
            guard v.x >= 0, v.x == v.x.rounded(), v.x <= 170 else { throw ToolError("A factorial needs a whole number from 0 to 170") }
            var x = 1.0, e: Decimal? = 1
            for k in stride(from: 2, through: Int(v.x), by: 1) { x *= Double(k); e = k <= 33 ? e.map { $0 * Decimal(k) } : nil }
            return Number(x, e)
        }

        func raise(_ a: Number, to b: Number) throws -> Number {
            let x = Foundation.pow(a.x, b.x)
            if x.isNaN { throw ToolError("That power has no real answer") }
            if a.x == 0, b.x < 0 { throw ToolError("Dividing by zero has no answer") }
            guard x.isFinite else { throw ToolError("The answer is too large to work out") }
            if let base = a.exact, b.x == b.x.rounded(), (0...1000).contains(b.x), abs(x) < 1e36 {
                var out = Decimal(1)
                for _ in 0..<Int(b.x) { out *= base }
                // More than 38 digits were needed somewhere ("1.23456789^9"): then it is not exact.
                if !out.isNaN, digits(base) * Int(b.x) <= 38 { return Number(exact: out) }
            }
            return Number(x)
        }
        private func digits(_ d: Decimal) -> Int { NSDecimalNumber(decimal: d).stringValue.count(where: \.isNumber) }

        mutating func apply(_ sign: Sign, _ a: Number, _ b: Number) throws -> Number {
            // "240 + 20%" is 240 and a fifth of it; "5% + 3%" is 8%.
            if b.isPercent, sign == .plus || sign == .minus, !a.isPercent {
                let part = try apply(.times, a, plain(b))
                return try apply(sign, a, part)
            }
            func both(_ x: Double, _ e: (Decimal, Decimal) -> Decimal) -> Number {
                guard let p = a.exact, let q = b.exact else { return Number(x) }
                let d = e(p, q)
                return d.isNaN || abs(x) > 1e36 ? Number(x) : Number(x, d)
            }
            switch sign {
            case .plus: var v = both(a.x + b.x, +); v.isPercent = a.isPercent && b.isPercent; return v
            case .minus: var v = both(a.x - b.x, -); v.isPercent = a.isPercent && b.isPercent; return v
            case .times: return both(a.x * b.x, *)
            case .divide:
                guard b.x != 0 else { throw ToolError("Dividing by zero has no answer") }
                return both(a.x / b.x, /)
            case .modulo:
                guard b.x != 0 else { throw ToolError("Dividing by zero has no answer") }
                if let p = Int(exactly: a.x), let q = Int(exactly: b.x) { return Number(exact: Decimal(p.remainderReportingOverflow(dividingBy: q).partialValue)) }
                return Number(a.x.truncatingRemainder(dividingBy: b.x))
            case .and, .or, .xor, .left, .right:
                isBitwise = true
                guard let p = bits(a), let q = bits(b) else { throw ToolError("\(sign.rawValue) needs whole numbers of up to 63 bits") }
                switch sign {
                case .and: return Number(exact: Decimal(p & q))
                case .or: return Number(exact: Decimal(p | q))
                case .xor: return Number(exact: Decimal(p ^ q))
                default:
                    guard (0...62).contains(q), p >= 0 else { throw ToolError("Shifting takes a number from 0 to 62") }
                    if sign == .right { return Number(exact: Decimal(p >> q)) }
                    guard p == 0 || p.leadingZeroBitCount > q else { throw ToolError("The answer needs more than 63 bits") }
                    return Number(exact: Decimal(p << q))
                }
            }
        }
        private func bits(_ v: Number) -> Int? { v.exact.flatMap { Int(NSDecimalNumber(decimal: $0).stringValue) } }

        /// The sum as a book would print it.
        var neat: String {
            var out = ""
            for (k, token) in t.enumerated() {
                let before = k > 0 ? t[k - 1].kind : nil
                let isPrefix: Bool = switch before { case nil, .open?, .sign?, .power?, .function?, .of?: true; default: false }
                switch token.kind {
                case .number: out += token.currency + token.text
                case .constant: out += token.text.lowercased() == "pi" ? "π" : token.text
                case .sign(let s): out += isPrefix && s == .minus ? "-" : isPrefix && s == .plus ? "" : " \(s.rawValue) "
                case .power: out += "^"
                case .percent: out += "%"
                case .of: out += token.text.lowercased().hasPrefix("percent") ? "% of " : " of "
                case .off: out += " off "
                case .factorial: out += "!"
                case .open: out += "("
                case .close: out += ")"
                case .function(let f): out += f == "sqrt" ? "√" : f == "cbrt" ? "∛" : k + 1 < t.count && t[k + 1].kind == .open ? f : f + " "
                }
            }
            return out
        }
    }

    // MARK: - Writing the answer

    private static func write(_ r: Result, grouped: Bool) -> String {
        let grouping: Decimal.FormatStyle.Configuration.Grouping = grouped ? .automatic : .never
        if var e = r.exact.map({ abs($0) }), abs(r.value) < 1e36 {
            // 12 significant digits, or every digit of a whole number.
            var out = Decimal()
            let whole = max(0, Int(floor(log10(max(abs(r.value), 1)))) + 1)
            NSDecimalRound(&out, &e, abs(r.value) < 1 && r.value != 0 ? min(30, 11 - Int(floor(log10(abs(r.value))))) : max(0, 12 - whole), .plain)
            if abs(r.value) >= 1e-9 || r.value == 0 { return out.formatted(.number.precision(.fractionLength(0...30)).grouping(grouping).locale(Readable.locale)) }
        }
        let x = abs(r.value)
        if x >= 1e15 || x < 1e-9 && x > 0 { return Readable.scientific(x, digits: 12, grouped: grouped) }
        if x == 0 { return "0" }
        let decimals = max(0, 11 - Int(floor(log10(x))))
        return x.formatted(.number.precision(.fractionLength(0...min(decimals, 20))).grouping(grouped ? .automatic : .never).locale(Readable.locale))
    }
}
