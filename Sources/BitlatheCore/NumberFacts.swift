import Foundation

/// What there is to say about a number: whether it is prime, its factors, and other ways to write it.
public enum NumberFacts {

    // MARK: Primes and factors

    /// Exact for every 64-bit number (Miller and Rabin, with the first twelve primes as witnesses).
    public static func isPrime(_ n: UInt64) -> Bool {
        let small: [UInt64] = [2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37]
        if n < 2 { return false }
        for p in small where n % p == 0 { return n == p }
        func times(_ a: UInt64, _ b: UInt64) -> UInt64 { let w = a.multipliedFullWidth(by: b); return n.dividingFullWidth(w).remainder }
        func power(_ base: UInt64, _ e: UInt64) -> UInt64 {
            var out: UInt64 = 1, b = base % n, e = e
            while e > 0 { if e & 1 == 1 { out = times(out, b) }; b = times(b, b); e >>= 1 }
            return out
        }
        let twos = (n - 1).trailingZeroBitCount, odd = (n - 1) >> UInt64(twos)
        for a in small {
            var x = power(a, odd)
            if x == 1 || x == n - 1 { continue }
            var composite = true
            for _ in 1..<max(twos, 1) { x = times(x, x); if x == n - 1 { composite = false; break } }
            if composite { return false }
        }
        return true
    }

    /// [(2, 3), (3, 2), (5, 1)] for 360. Nil for a number whose factors would take too long to find.
    public static func primeFactors(_ n: UInt64) -> [(prime: UInt64, power: Int)]? {
        guard n > 1 else { return [] }
        var rest = n, out: [(prime: UInt64, power: Int)] = [], p: UInt64 = 2
        while p <= 3_000_000, p * p <= rest {
            var k = 0
            while rest % p == 0 { rest /= p; k += 1 }
            if k > 0 { out.append((p, k)) }
            p += p == 2 ? 1 : 2
        }
        if rest > 1 {
            guard p * p > rest || isPrime(rest) else { return nil }
            out.append((rest, 1))
        }
        return out
    }

    /// "2³ × 3² × 5".
    static func product(_ factors: [(prime: UInt64, power: Int)]) -> String {
        let raised: [Character] = Array("⁰¹²³⁴⁵⁶⁷⁸⁹")
        func one(_ prime: UInt64, _ power: Int) -> String {
            let small = String(power).compactMap(\.wholeNumberValue).map { raised[$0] }
            return Readable.whole(prime) + (power == 1 ? "" : String(small))
        }
        return factors.map { one($0.prime, $0.power) }.joined(separator: " × ")
    }

    static func divisors(_ factors: [(prime: UInt64, power: Int)]) -> [UInt64]? {
        guard factors.reduce(1, { $0 * ($1.power + 1) }) <= 400 else { return nil }
        var out: [UInt64] = [1]
        for f in factors {
            var powers: [UInt64] = [1]
            for _ in 0..<f.power { powers.append(powers[powers.count - 1] * f.prime) }
            out = out.flatMap { d in powers.map { d * $0 } }
        }
        return out.sorted()
    }

    /// "is 7919 a prime number", "prime factors of 360", "divisors of 28".
    enum Question { case prime, primeFactors, divisors, next, previous }
    static func question(_ text: String) -> (Question, UInt64)? {
        guard text.utf8.count <= 120, case let low = text.lowercased(), ["prime", "factor", "divisor"].contains(where: { low.contains($0) }) else { return nil }
        let s = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " ?.!")).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let n = "(\\d{1,3}(?:,\\d{3})+|\\d{1,20})"
        func number(_ t: String) -> UInt64? { UInt64(t.replacingOccurrences(of: ",", with: "")) }
        let ask = "(?:(?:what is|what are|what's|show|show me|give me|tell me|find|list|get|calculate|work out) )?(?:all )?(?:the )?"
        if let g = s.captures("^(?:is|check if|check whether|tell me if|test if|whether) (?:the number )?\(n) (?:is )?(?:a )?prime(?: number)?(?: or not)?$") ?? s.captures("^is it prime:? \(n)$") ?? s.captures("^\(n) (?:is )?(?:a )?prime(?: number)?$") { return number(g[1]).map { (.prime, $0) } }
        if let g = s.captures("^\(ask)(?:prime factors?|prime factori[sz]ation|prime decomposition|factori[sz]ation) (?:of|for) (?:the number )?\(n)$") ?? s.captures("^(?:prime )?(?:factori[sz]e|factor) (?:the number )?\(n)$") { return number(g[1]).map { (.primeFactors, $0) } }
        if let g = s.captures("^\(ask)(?:factors|divisors) (?:of|for) (?:the number )?\(n)$") { return number(g[1]).map { (.divisors, $0) } }
        if let g = s.captures("^\(ask)(?:next|first) prime(?: number)? (?:after|above|over|greater than|larger than|bigger than) \(n)$") { return number(g[1]).map { (.next, $0) } }
        if let g = s.captures("^\(ask)(?:previous|last|largest|biggest) prime(?: number)? (?:before|below|under|less than|smaller than) \(n)$") { return number(g[1]).map { (.previous, $0) } }
        return nil
    }

    /// Nil for anything that is not such a question.
    public static func rows(for text: String) -> [MetaRow]? {
        guard let (question, n) = Self.question(text), n > 0 else { return nil }
        func near(_ step: Int64) -> UInt64? { var k = Int64(n) + step; while k > 1 { if isPrime(UInt64(k)) { return UInt64(k) }; k += step }; return nil }
        if question == .next || question == .previous {
            guard n < 1_000_000_000_000, let p = near(question == .next ? 1 : -1) else { return nil }
            return [MetaRow("Answer", Readable.whole(p), style: .mono, copy: String(p))]
        }
        let shown = Readable.whole(n), prime = isPrime(n), factors = primeFactors(n)
        let written: String? = factors.map { product($0) }
        let every: [UInt64]? = factors.flatMap { divisors($0) }
        let all: MetaRow? = every.map { (d: [UInt64]) in
            // "1, 2, 4": no comma inside a number, where commas stand between them.
            let list = d.map { String($0) }.joined(separator: ", ")
            return MetaRow("All factors", list)
        }
        var rows: [MetaRow] = []
        switch question {
        case .prime: rows = [MetaRow("Answer", prime ? "Yes, \(shown) is a prime number" : "No, \(shown) is not a prime number")]
        case .primeFactors:
            guard let written else { return nil }
            rows = [MetaRow("Answer", n == 1 ? "1 has no prime factors" : written)]
        case .divisors:
            guard let all else { return nil }
            rows = [MetaRow("Answer", all.value, copy: all.copyText), MetaRow("How many", String(all.value.components(separatedBy: ", ").count))]
        case .next, .previous: return nil
        }
        if question != .primeFactors, !prime, n > 1, let written { rows.append(MetaRow("Prime factors", written)) }
        if n == 1, question == .prime { rows.append(MetaRow("Why", "A prime has exactly two factors, itself and 1")) }
        if question == .primeFactors, prime { rows.append(MetaRow("Why", "\(shown) is a prime number")) }
        if question != .divisors, !prime, n > 1, let all { rows.append(all) }
        if n < 1_000_000_000_000 {
            if question == .prime { rows += [near(-1).map { MetaRow("Prime before", Readable.whole($0), copy: String($0)) }, near(1).map { MetaRow("Prime after", Readable.whole($0), copy: String($0)) }].compactMap { $0 } }
        }
        return rows
    }

    // MARK: A number by itself

    /// "7919", "3.14159", "-42", "1,234.5": a number and nothing else. One with a zero in front is a code, and more than
    /// fifteen digits an account or a card.
    public static func plain(_ text: String) -> String? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.utf8.count <= 24, s.wholeMatch(of: /[-−]?(?:(?:0|[1-9]\d*|[1-9]\d{0,2}(?:,\d{3})+)(?:\.\d+)?|\.\d+)/) != nil else { return nil }
        let digits = s.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "−", with: "-")
        return digits.filter(\.isNumber).count <= 15 ? digits : nil
    }

    /// The names of the facts below, all of which together are the answer.
    static func names(for number: String) -> String? { SmartBox.several(facts(about: number).map(\.label)) }

    public static func facts(about number: String) -> [MetaRow] {
        guard let exact = Decimal(string: number, locale: Locale(identifier: "en_US_POSIX")), let value = Double(number) else { return [] }
        var rows: [MetaRow] = []
        if number.contains(".") {
            let places = number.split(separator: ".", omittingEmptySubsequences: false).last?.count ?? 0
            func rounded(_ n: Int) -> String { var a = exact, b = Decimal(); NSDecimalRound(&b, &a, n, .plain); return "\(b)" }
            if places > 2 { rows.append(MetaRow("To 2 decimals", rounded(2), style: .mono)) }
            rows.append(MetaRow("Whole number", rounded(0), style: .mono))
            rows.append(MetaRow("As a percentage", "\(exact * 100)%", style: .mono))
            if let f = fraction(exact, places: places) { rows.append(MetaRow("As a fraction", f, style: .mono)) }
            if let f = near(value) { rows.append(MetaRow("Close to", f, style: .mono)) }
            if value > 0 { rows.append(root(value)) }
            return rows
        }
        guard let n = Int64(number) else { return [] }
        let size = n.magnitude, sign = n < 0 ? "-" : ""
        if let words = spelled(n) { rows.append(MetaRow("In words", words)) }
        if n > 1 { rows.append(MetaRow("Prime factors", isPrime(size) ? "None, it is a prime number" : primeFactors(size).map(product) ?? "")) }
        rows.append(MetaRow("Hex", sign + "0x" + String(size, radix: 16).uppercased(), style: .mono))
        rows.append(MetaRow("Binary", sign + "0b" + String(size, radix: 2), style: .mono))
        if n > 3, n <= 3999, let numeral = Roman.write(Int(n)) { rows.append(MetaRow("Roman numeral", numeral, style: .mono)) }
        if n > 1 { rows.append(root(value)) }
        return rows.filter { !$0.value.isEmpty }
    }

    private static func root(_ value: Double) -> MetaRow {
        // To six decimals: the root of 1,000,001 is not 1,000.
        let root = (value.squareRoot() * 1e6).rounded() / 1e6, style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...6)).locale(SmartBox.english)
        return MetaRow("Square root", root.formatted(style), style: .mono, copy: root.formatted(style.grouping(.never)))
    }

    /// "seven thousand nine hundred and nineteen".
    private static func spelled(_ n: Int64) -> String? {
        guard n.magnitude < 1_000_000_000_000 else { return nil }
        let f = NumberFormatter()
        f.locale = SmartBox.english
        f.numberStyle = .spellOut
        guard let said = f.string(from: NSNumber(value: n)) else { return nil }
        // The system leaves out the "and" of British English: "nine hundred and nineteen", "two thousand and six".
        let words = said.replacingOccurrences(of: "hundred (?!thousand|million|billion)", with: "hundred and ", options: .regularExpression)
        guard n.magnitude > 1000, (1...99).contains(n.magnitude % 1000), let r = words.range(of: "(?:thousand|million|billion) (?!.*(?:thousand|million|billion))", options: .regularExpression) else { return words }
        return words.replacingCharacters(in: r, with: words[r] + "and ")
    }

    /// 0.375 → "3/8", exactly.
    private static func fraction(_ d: Decimal, places: Int) -> String? {
        guard places <= 9, let top = Int64("\(d * pow(10, places))") else { return nil }
        let bottom = Int64(pow(10.0, Double(places)))
        func common(_ a: Int64, _ b: Int64) -> Int64 { b == 0 ? a : common(b, a % b) }
        let k = max(common(abs(top), bottom), 1)
        return bottom / k == 1 ? nil : "\(top / k)/\(bottom / k)"
    }

    /// 3.14159 → "355/113": the simplest fraction that comes to the same number as far as its digits go.
    private static func near(_ x: Double) -> String? {
        guard abs(x) < 1e6, x > 0 else { return nil }
        var (a, b, c, d) = (0.0, 1.0, 1.0, 0.0), rest = x
        for _ in 0..<12 {
            let k = rest.rounded(.down)
            (a, c) = (c, k * c + a); (b, d) = (d, k * d + b)
            // Nothing is gained from a fraction that is longer than the number, or is the number itself.
            if d >= 1000 { return nil }
            if abs(c / d - x) < 1e-12 { return nil }
            if abs(c / d - x) < 1e-5 * max(x, 1) { return d == 1 ? nil : "\(Int(c))/\(Int(d))" }
            guard rest - k > 1e-12 else { return nil }
            rest = 1 / (rest - k)
        }
        return nil
    }
}
