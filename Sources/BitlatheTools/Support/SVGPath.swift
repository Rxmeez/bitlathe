import Foundation

/// SVG path data, read the way the specification says: `M1.04.5a8 8 0 01.5.5` has seven numbers after its a, two of them flags.
struct SVGPath {
    struct Command: Equatable {
        var letter: Character
        var numbers: [Double]
        var isRelative: Bool { letter.isLowercase }
        var kind: Character { Character(letter.uppercased()) }
    }
    var commands: [Command] = []
    /// False when something in it is not path data. A browser draws what comes before that.
    var isWhole = true

    private static let counts: [Character: Int] = ["M": 2, "L": 2, "H": 1, "V": 1, "C": 6, "S": 4, "Q": 4, "T": 2, "A": 7, "Z": 0]

    init(_ d: String) {
        var s = Scanner(d)
        s.space()
        while let b = s.peek {
            let letter = Character(Unicode.Scalar(b)), kind = Character(letter.uppercased())
            guard let count = Self.counts[kind], !commands.isEmpty || kind == "M" else { isWhole = false; return }
            s.i += 1
            s.space()
            guard count > 0 else { commands.append(Command(letter: letter, numbers: [])); continue }
            var next = letter
            repeat {
                var numbers: [Double] = []
                while numbers.count < count {
                    guard let n = kind == "A" && (numbers.count == 3 || numbers.count == 4) ? s.flag() : s.number() else { isWhole = false; return }
                    numbers.append(n)
                    s.comma()
                }
                commands.append(Command(letter: next, numbers: numbers))
                // More pairs after a move are lines.
                if next == "M" { next = "L" } else if next == "m" { next = "l" }
            } while s.startsNumber
        }
    }

    /// The numbers of a list such as `points`, `viewBox` or a transform's arguments. nil when there is anything else in it.
    static func numbers(_ list: String) -> [Double]? {
        var s = Scanner(list), out: [Double] = []
        s.space()
        while s.peek != nil {
            guard let n = s.number() else { return nil }
            out.append(n)
            s.comma()
        }
        return out
    }

    private struct Scanner {
        let b: [UInt8]
        var i = 0
        init(_ s: String) { b = Array(s.utf8) }
        var peek: UInt8? { i < b.count ? b[i] : nil }
        var startsNumber: Bool { peek.map { isDigit($0) || $0 == 0x2E || $0 == 0x2D || $0 == 0x2B } ?? false }
        func isDigit(_ c: UInt8) -> Bool { (0x30...0x39).contains(c) }
        mutating func space() { while let c = peek, c == 0x20 || (0x09...0x0D).contains(c) { i += 1 } }
        mutating func comma() { space(); if peek == 0x2C { i += 1; space() } }
        mutating func flag() -> Double? {
            guard let c = peek, c == 0x30 || c == 0x31 else { return nil }
            i += 1
            return c == 0x31 ? 1 : 0
        }
        mutating func number() -> Double? {
            let start = i
            if peek == 0x2D || peek == 0x2B { i += 1 }
            let first = i
            while let c = peek, isDigit(c) { i += 1 }
            var digits = i - first
            if peek == 0x2E { i += 1; while let c = peek, isDigit(c) { i += 1; digits += 1 } }
            guard digits > 0 else { i = start; return nil }
            if peek == 0x65 || peek == 0x45 {
                var j = i + 1
                if j < b.count, b[j] == 0x2D || b[j] == 0x2B { j += 1 }
                if j < b.count, isDigit(b[j]) { i = j; while let c = peek, isDigit(c) { i += 1 } }
            }
            return Double(String(decoding: b[start..<i], as: UTF8.self))
        }
    }

    // MARK: Writing

    /// A number as short as it goes, with at least so many decimals and so many digits that count: 0.00234 with two decimals is
    /// nothing, with three significant digits it is itself.
    static func text(_ v: Double, decimals: Int, significant: Int = 0) -> String {
        guard v != 0, v.isFinite else { return "0" }
        let size = Int(floor(log10(abs(v))))
        var s = String(format: "%.*f", min(max(decimals, significant - 1 - size, 0), 15), v)
        if s.contains(".") {
            while s.last == "0" { s.removeLast() }
            if s.last == "." { s.removeLast() }
        }
        return s == "-0" ? "0" : s
    }

    /// Numbers side by side with no more between them than keeps them apart.
    static func join(_ numbers: [String]) -> String {
        var out = "", last = ""
        for n in numbers {
            let short = n.hasPrefix("0.") ? String(n.dropFirst()) : n.hasPrefix("-0.") ? "-" + n.dropFirst(2) : n
            if !last.isEmpty, short.first != "-", !(short.first == "." && last.contains(".")) { out += " " }
            out += short
            last = short
        }
        return out
    }

    /// The path with rounded numbers. What rounding took from one step of a relative path is made up for in the next, so that a
    /// long outline still ends where it began.
    func rounded(decimals: Int) -> String {
        var out = "", x = 0.0, y = 0.0, startX = 0.0, startY = 0.0      // where the path is
        var px = 0.0, py = 0.0, pStartX = 0.0, pStartY = 0.0           // where the written one is
        var before: Character?
        let step = pow(10, Double(decimals))
        func round(_ v: Double) -> Double { (v * step).rounded() / step }
        for c in commands {
            var n = c.numbers
            let rel = c.isRelative
            /// Moves the point written at `i` (x) and `i + 1` (y) to the nearest place that can be written.
            func place(_ i: Int) { n[i] = rel ? round(x + n[i] - px) : round(n[i]); n[i + 1] = rel ? round(y + n[i + 1] - py) : round(n[i + 1]) }
            let raw = c.numbers
            var end: (Double, Double)?
            switch c.kind {
            case "H": n[0] = rel ? round(x + n[0] - px) : round(n[0]); end = (rel ? x + raw[0] : raw[0], y)
            case "V": n[0] = rel ? round(y + n[0] - py) : round(n[0]); end = (x, rel ? y + raw[0] : raw[0])
            case "A": place(5); end = (rel ? x + raw[5] : raw[5], rel ? y + raw[6] : raw[6])
            case "Z": (x, y, px, py) = (startX, startY, pStartX, pStartY)
            default:
                for i in stride(from: 0, to: n.count, by: 2) { place(i) }
                end = (rel ? x + raw[raw.count - 2] : raw[raw.count - 2], rel ? y + raw[raw.count - 1] : raw[raw.count - 1])
            }
            if let end {
                (x, y) = end
                switch c.kind {
                case "H": px = rel ? px + n[0] : n[0]
                case "V": py = rel ? py + n[0] : n[0]
                default: px = rel ? px + n[n.count - 2] : n[n.count - 2]; py = rel ? py + n[n.count - 1] : n[n.count - 1]
                }
                if c.kind == "M" { (startX, startY, pStartX, pStartY) = (x, y, px, py) }
            }
            func t(_ i: Int) -> String { Self.text(n[i], decimals: decimals) }
            var body: String
            if c.kind == "A" {
                // A flag is one digit, so nothing has to come after it.
                let radii = [Self.text(raw[0], decimals: decimals + 1, significant: 3), Self.text(raw[1], decimals: decimals + 1, significant: 3), Self.text(raw[2], decimals: decimals)]
                body = Self.join(radii) + " " + (raw[3] == 0 ? "0" : "1") + (raw[4] == 0 ? "0" : "1") + Self.join([t(5), t(6)])
            } else { body = Self.join(n.indices.map(t)) }
            // The letter may be left out when it is the one before. The numbers then only need to stay apart.
            if c.letter == before, c.kind != "M", c.kind != "Z" { if body.first != "-" { body = " " + body } } else { out.append(c.letter) }
            out += body
            before = c.letter
        }
        return out
    }
}

/// A matrix, as `transform` writes it: x' = ax + cy + e, y' = bx + dy + f.
struct SVGTransform: Equatable {
    var a = 1.0, b = 0.0, c = 0.0, d = 1.0, e = 0.0, f = 0.0
    var isIdentity: Bool { self == SVGTransform() }

    /// First `inner`, then this one.
    func after(_ inner: SVGTransform) -> SVGTransform {
        SVGTransform(a: a * inner.a + c * inner.b, b: b * inner.a + d * inner.b, c: a * inner.c + c * inner.d, d: b * inner.c + d * inner.d,
                     e: a * inner.e + c * inner.f + e, f: b * inner.e + d * inner.f + f)
    }

    struct Step { var name: String; var numbers: [Double] }

    /// `translate(1 2) rotate(45)` as steps, or nil when it is not a list of those.
    static func steps(_ text: String) -> [Step]? {
        var out: [Step] = []
        var rest = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        while !rest.isEmpty {
            guard let m = rest.firstMatch(of: /^(matrix|translate|scale|rotate|skewX|skewY)\s*\(([^()]*)\)[\s,]*/), let numbers = SVGPath.numbers(String(m.2)) else { return nil }
            let allowed: Set<Int> = switch m.1 { case "matrix": [6]; case "translate", "scale": [1, 2]; case "rotate": [1, 3]; default: [1] }
            guard allowed.contains(numbers.count) else { return nil }
            out.append(Step(name: String(m.1), numbers: numbers))
            rest = rest[m.range.upperBound...]
        }
        return out
    }

    init(a: Double = 1, b: Double = 0, c: Double = 0, d: Double = 1, e: Double = 0, f: Double = 0) { (self.a, self.b, self.c, self.d, self.e, self.f) = (a, b, c, d, e, f) }

    init(_ steps: [Step]) {
        self.init()
        for s in steps {
            let n = s.numbers
            switch s.name {
            case "matrix": self = after(SVGTransform(a: n[0], b: n[1], c: n[2], d: n[3], e: n[4], f: n[5]))
            case "translate": self = after(SVGTransform(e: n[0], f: n.count > 1 ? n[1] : 0))
            case "scale": self = after(SVGTransform(a: n[0], d: n.count > 1 ? n[1] : n[0]))
            case "rotate":
                let t = n[0] * .pi / 180, turn = SVGTransform(a: cos(t), b: sin(t), c: -sin(t), d: cos(t))
                self = n.count == 3 ? after(SVGTransform(e: n[1], f: n[2])).after(turn).after(SVGTransform(e: -n[1], f: -n[2])) : after(turn)
            case "skewX": self = after(SVGTransform(c: tan(n[0] * .pi / 180)))
            default: self = after(SVGTransform(b: tan(n[0] * .pi / 180)))
            }
        }
    }

    /// How many times larger it draws.
    var zoom: Double { max(abs(a), abs(b), abs(c), abs(d)) }

    /// The steps with rounded numbers. A factor keeps digits that count, not decimals: scale(0.00234) with two of those is scale(0).
    static func text(_ steps: [Step], decimals: Int) -> String {
        steps.map { s in
            // cos(90°) comes out as 0.00000000000000006.
            let largest = s.name == "matrix" ? s.numbers.prefix(4).map(abs).max() ?? 0 : 0
            return s.name + "(" + s.numbers.enumerated().map { i, v in
                if i < 4, abs(v) < largest * 1e-7 { return "0" }
                let moves = s.name == "translate" || s.name == "matrix" && i > 3 || s.name == "rotate" && i > 0
                return moves ? SVGPath.text(v, decimals: decimals, significant: 3) : s.name == "matrix" || s.name == "scale" ? SVGPath.text(v, decimals: 0, significant: decimals + 4) : SVGPath.text(v, decimals: decimals + 1, significant: 3)
            }.joined(separator: ",") + ")"
        }.joined()
    }
}
