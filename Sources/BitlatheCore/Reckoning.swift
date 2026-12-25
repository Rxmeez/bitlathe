import Foundation

/// Everyday sums said in words: splitting a bill, a tip, VAT, the average or total of some numbers. Every word has to fit
/// one of the forms below; a sentence with anything else in it is not one of these.
public enum Reckoning {

    public struct Result: Sendable, Equatable {
        /// "15% tip on 48": what was asked, neatly.
        public let title: String
        /// The answer first, then what goes with it.
        public let rows: [MetaRow]
    }

    // MARK: Reading

    private static let number = #"\d[\d,]*(?:\.\d+)?|\.\d+"#
    /// An amount, with a currency sign or a plain word for one. Three groups: the sign, the digits, the word.
    private static let amount = "([$£€¥]?) ?(\(number))(?: ?(pounds?|dollars?|euros?|quid|bucks))?"
    private static let percent = "(\(number)) ?(?:%|percent|per cent)"

    /// The sentence without its question, its punctuation and its courtesies.
    static func tidy(_ text: String) -> String {
        var s = Calculator.withoutQuestion(text.split(whereSeparator: \.isWhitespace).joined(separator: " ")).sum.lowercased()
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " ?!.:;"))
        for lead in ["give me ", "show me ", "find ", "get ", "what would ", "what'll ", "how much would ", "how much does ", "how much do ", "how much "] where s.hasPrefix(lead) { s = String(s.dropFirst(lead.count)) }
        for tail in [" be", " come to", " cost", " for me"] where s.hasSuffix(tail) { s = String(s.dropLast(tail.count)) }
        return s
    }

    private struct Money {
        let value: Decimal, sign: String, isMoney: Bool
        init?(_ sign: String, _ digits: String, _ word: String) {
            guard let v = Reckoning.decimal(digits) else { return nil }
            value = v
            self.sign = sign.isEmpty ? word.hasPrefix("dollar") || word == "bucks" ? "$" : word.hasPrefix("euro") ? "€" : word.isEmpty ? "" : "£" : sign
            isMoney = !self.sign.isEmpty || digits.contains(".")
        }
        /// "£42.83"; whole amounts stay whole.
        func row(_ label: String, _ v: Decimal, tail: String = "") -> MetaRow {
            let r = Reckoning.rounded(v, 2), whole = Reckoning.rounded(v, 0) == r
            let plain = whole ? "\(Reckoning.rounded(v, 0))" : String(format: "%.2f", NSDecimalNumber(decimal: r).doubleValue)
            return MetaRow(label, (v < 0 ? "-" : "") + sign + Reckoning.grouped(plain.removingPrefix("-")) + tail, style: .mono, copy: plain)
        }
        var said: String { row("", value).value }
    }

    static func decimal(_ s: String) -> Decimal? {
        let digits = s.replacingOccurrences(of: ",", with: "")
        // Commas have to stand where thousands do: "1,20" is a price in another country, or a slip.
        if s.contains(","), s.wholeMatch(of: /\d{1,3}(,\d{3})+(\.\d+)?/) == nil { return nil }
        guard digits.count <= 24, let d = Decimal(string: digits, locale: Locale(identifier: "en_US_POSIX")), d.isFinite else { return nil }
        return d
    }
    static func rounded(_ d: Decimal, _ places: Int) -> Decimal { var d = d, r = Decimal(); NSDecimalRound(&r, &d, places, .plain); return r }
    /// Commas between thousands, whatever the size and the decimals.
    static func grouped(_ plain: String) -> String {
        let parts = plain.split(separator: ".", maxSplits: 1), whole = String(parts.first ?? "")
        var out = ""
        for (i, c) in whole.enumerated() { if i > 0, (whole.count - i) % 3 == 0, c != "-", out != "-" { out.append(",") }; out.append(c) }
        return out + (parts.count > 1 ? "." + parts[1] : "")
    }

    /// The answer to `text`, or nil when it is not one of these questions.
    public static func result(for text: String) -> Result? {
        guard text.utf8.count <= 4000, text.contains(where: { $0.isASCII && $0.isNumber }) else { return nil }
        let s = tidy(text)
        if s.utf8.count <= 200 { if let r = split(s) ?? tip(s) ?? tax(s) { return r } }
        return list(s)
    }

    /// The first of `forms` that is the whole of `s`, with its groups. `{A}` is an amount (three groups), `{P}` a percentage.
    private static func match(_ s: String, _ forms: [String]) -> (form: Int, groups: [String])? {
        for (i, form) in forms.enumerated() {
            let pattern = "^" + form.replacingOccurrences(of: "{A}", with: amount).replacingOccurrences(of: "{P}", with: percent) + "$"
            if let g = s.captures(pattern) { return (i, Array(g.dropFirst())) }
        }
        return nil
    }

    // MARK: Splitting

    private static let people = "(?: (?:people|persons?|friends|of us|ways?|parts?|guests|diners|equal parts))?"
    private static let amongst = "(?:between|among|amongst|by|across|with|for|into|in)"

    private static func split(_ s: String) -> Result? {
        let s = counted(s).replacingOccurrences(of: " (equally|evenly|equal|even)\\b", with: "", options: .regularExpression)
        let bill = "(?:a |the |my |our )?(?:(?:bill|total|cost|check|tab|restaurant bill|dinner)(?: of| for)? )?"
        let forms = [
            "(?:split|divide|share)(?: up)? \(bill){A}(?: bill)?(?: \(amongst))? (\\d+)\(people)",
            "{A}(?: bill)? (?:split|divided|shared)(?: \(amongst))? (\\d+)\(people)",
            "{A} (?:between|among|amongst|each for) (\\d+)\(people)",
            "(?:split|divide|share)(?: up)? \(bill){A}(?: bill)? (\\d+)-ways?",
        ]
        guard let (form, g) = match(s, forms), let money = Money(g[0], g[1], g[2]), let n = Int(g[3]), (1...100_000).contains(n) else { return nil }
        // "divide 100 by 4" is a plain sum, unless it is about people or money.
        if s.hasPrefix("divide "), !money.isMoney, s.range(of: "people|person|friends|of us|ways?|guests|diners|between|among", options: .regularExpression) == nil { return nil }
        _ = form
        return Result(title: "\(money.said) split between \(n)", rows: shares(money, n) + [money.row("Total", money.value)])
    }

    /// "three ways" as "3 ways".
    private static func counted(_ s: String) -> String {
        var s = s
        for (i, word) in ["two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve"].enumerated() { s = s.replacingOccurrences(of: "\\b\(word)\\b", with: String(i + 2), options: .regularExpression) }
        return s
    }

    /// What each pays, and who pays the odd penny when it does not come out even.
    private static func shares(_ money: Money, _ n: Int) -> [MetaRow] {
        let pence = rounded(money.value * 100, 0), low = roundedDown(pence / Decimal(n)), odd = NSDecimalNumber(decimal: pence - low * Decimal(n)).intValue
        var rows = [money.row("Each", money.value / Decimal(n), tail: " each")]
        if odd > 0, pence / 100 == money.value {
            rows.append(MetaRow("To the penny", "\(odd) \(odd == 1 ? "pays" : "pay") \(money.row("", (low + 1) / 100).value), \(n - odd) \(n - odd == 1 ? "pays" : "pay") \(money.row("", low / 100).value)"))
        }
        return rows
    }
    private static func roundedDown(_ d: Decimal) -> Decimal { var d = d, r = Decimal(); NSDecimalRound(&r, &d, 0, .down); return r }

    // MARK: Tips

    private static func tip(_ s: String) -> Result? {
        guard s.contains("tip") || s.contains("gratuity") || s.contains("service") else { return nil }
        var s = counted(s).replacingOccurrences(of: "gratuity|service charge", with: "tip", options: .regularExpression), n: Int?
        if let g = s.captures("^(.*?),?(?: and)?(?: then)? (?:(?:split|divided|shared)(?: \(amongst))?|between|among) (\\d+)\(people)$"), let k = Int(g[2]), k > 0, k <= 100_000 { s = g[1]; n = k }
        let bill = "(?:a |the |my |our )?(?:(?:bill|total|meal|dinner|lunch)(?: of| for)? )?"
        let first = ["(?:a |the )?{P} tip (?:on|for|of|to|from) \(bill){A}(?: bill| meal)?", "(?:a |the )?tip of {P} (?:on|for|to) \(bill){A}(?: bill| meal)?", "{P} of \(bill){A} (?:as a|for a|for the|as|in) tip", "tip {P} (?:on|of) \(bill){A}(?: bill| meal)?",
                     "(?:is |should i )?(?:tip|the tip)(?: be)? (?:on|for) \(bill){A} (?:at|with|of) {P}"]
        let adding = ["add (?:a )?{P} tip (?:to|on|onto) \(bill){A}(?: bill| meal)?", "\(bill){A}(?: bill| meal)? (?:plus|\\+|with|and|including) (?:a )?{P} tip", "add (?:a )?tip of {P} to \(bill){A}"]
        let rate: Decimal, money: Money, wantsTotal: Bool
        if let (form, g) = match(s, first) {
            let r = form == 4 ? g[3] : g[0], a = form == 4 ? 0 : 1
            guard let p = decimal(r), let m = Money(g[a], g[a + 1], g[a + 2]) else { return nil }
            (rate, money, wantsTotal) = (p, m, false)
        } else if let (form, g) = match(s, adding) {
            let r = form == 1 ? g[3] : g[0], a = form == 1 ? 0 : 1
            guard let p = decimal(r), let m = Money(g[a], g[a + 1], g[a + 2]) else { return nil }
            (rate, money, wantsTotal) = (p, m, true)
        } else { return nil }
        guard rate <= 1000 else { return nil }
        let tip = money.value * rate / 100, total = money.value + tip
        var rows = [money.row("Tip", tip), money.row("With the tip", total)]
        if wantsTotal { rows.reverse() }
        if let n { rows = shares(Money(money.sign, "\(rounded(total, 2))", "") ?? money, n) + rows }
        rows.append(money.row("Bill", money.value))
        return Result(title: "\(rate)% tip on \(money.said)" + (n.map { ", split between \($0)" } ?? ""), rows: rows)
    }

    // MARK: VAT and other taxes

    /// The United Kingdom's standard rate, for "add vat to 100". Other taxes have no usual rate and have to come with one.
    private static let vatRate = Decimal(20)

    private static func tax(_ s: String) -> Result? {
        guard let g = s.captures("\\b(vat|gst|sales tax|tax)\\b") else { return nil }
        let t = "(?:the )?(?:vat|gst|sales tax|tax)", at = "(?: (?:at |of )?{P})?", price = "(?:a |the )?(?:(?:price|bill|total|cost|amount|invoice)(?: of)? )?", ending = "(?: bill| invoice)?"
        // Each form, where its amount and its rate are among the groups, and what it asks for.
        enum Wish { case tax, with, without, inside }
        let forms: [(String, amount: Int, rate: [Int], wish: Wish)] = [
            ("(?:add|put|include) (?:{P} )?\(t)\(at) (?:to|on|onto) \(price){A}\(ending)", 2, [0, 1], .with),
            ("\(price){A} (?:plus|\\+|with|and) (?:{P} )?\(t)\(at)", 0, [3, 4], .with),
            ("(?:remove|take|subtract|deduct|exclude|strip|take off|take away|take out) (?:{P} )?\(t)\(at)(?: off| out| away)? ?(?:from|off|of|in) \(price){A}\(ending)", 2, [0, 1], .without),
            ("\(price){A} (?:without|excluding|exclusive of|ex|minus|less|net of|before) (?:{P} )?\(t)\(at)", 0, [3, 4], .without),
            ("(?:is )?(?:the )?(?:{P} )?\(t)\(at) (?:is )?(?:in|included in|inside|within|contained in) \(price){A}\(ending)\(at)", 2, [0, 1, 5], .inside),
            ("(?:is )?(?:a |the )?(?:{P} )?\(t)\(at) (?:on|for|of) \(price){A}\(ending)\(at)", 2, [0, 1, 5], .tax),
        ]
        for f in forms {
            guard let (_, found) = match(s, [f.0]) else { continue }
            let rates = f.rate.map { found[$0] }.filter { !$0.isEmpty }
            guard rates.count <= 1, let money = Money(found[f.amount], found[f.amount + 1], found[f.amount + 2]) else { return nil }
            guard let rate = rates.first.map({ decimal($0) }) ?? (g[1] == "vat" ? vatRate : nil), rate > 0, rate <= 1000 else { return nil }
            let name = g[1] == "vat" || g[1] == "gst" ? g[1].uppercased() : g[1].capitalizedFirst()
            let from = f.wish == .without || f.wish == .inside
            let net = from ? money.value / (1 + rate / 100) : money.value, part = from ? money.value - net : net * rate / 100
            let with = money.row("With \(name == "Tax" || name == "Sales tax" ? name.lowercased() : name)", net + part), without = money.row("Without \(name == "Tax" || name == "Sales tax" ? name.lowercased() : name)", net), only = money.row(name, part)
            let said = name.hasSuffix("tax") || name == "Tax" ? name.lowercased() : name
            let title: String, rows: [MetaRow]
            switch f.wish {
            case .with: (title, rows) = ("\(money.said) plus \(rate)% \(said)", [with, only, without])
            case .without: (title, rows) = ("\(money.said) without \(rate)% \(said)", [without, only, with])
            case .inside: (title, rows) = ("\(rate)% \(said) in \(money.said)", [only, without, with])
            case .tax: (title, rows) = ("\(rate)% \(said) on \(money.said)", [only, with, without])
            }
            return Result(title: title, rows: rows + [MetaRow("Rate", "\(rate)%" + (rates.isEmpty ? ", the UK standard rate" : ""))])
        }
        return nil
    }

    // MARK: Lists of numbers

    public enum Statistic: String, Sendable, CaseIterable {
        case total = "Total", average = "Average", median = "Median", smallest = "Smallest", largest = "Largest", count = "Count"

        /// The words for it. "Sum of" is a total and "avg" an average.
        static let words: [(String, Statistic)] = [
            ("grand total|total|sum up|sum total|sum|add up|add together|add|tot up|totals|sums", .total), ("average|avg|arithmetic mean|mean", .average), ("median", .median),
            ("smallest|lowest|minimum|min|least", .smallest), ("largest|highest|maximum|max|biggest|greatest", .largest),
        ]
        static func leading(_ s: String) -> (Statistic, String)? {
            let s = s.removingPrefix("the ")
            for (names, kind) in words { if let g = s.captures("^(?:\(names))\\b ?(.*)$") { return (kind, g[1]) } }
            return nil
        }
    }

    private static func list(_ s: String) -> Result? {
        var s = s
        var found = Statistic.leading(s)
        // "3, 4 and 5 on average", "12 15 18 total".
        if found == nil, let g = s.captures("^([\\d$£€].*?)[,:;]? (?:in )?(?:on )?(?:the )?(total|sum|average|mean|median|added up|added together)$") {
            found = (g[2] == "average" || g[2] == "mean" ? .average : g[2] == "median" ? .median : .total, g[1])
        }
        guard let (kind, tail) = found else { return nil }
        // "add 3 to 5" is 8, not 3 + 4 + 5.
        if s.hasPrefix("add "), let g = s.captures("^add (?:up )?([-\\d.,$£€¥]+) to ([-\\d.,$£€¥]+)$") { s = "\(g[1]) \(g[2])" } else { s = tail }
        for noise in ["(?:value |number )?(?:of|for|from|in|out of) ", "up ", "(?:all )?(?:of )?(?:the |these |those |this |my )?(?:following )?(?:numbers?|values?|figures|amounts|prices|list|scores)?(?: of)?[: ]+(?=[\\d$£€.-])"] {
            if let r = s.range(of: "^" + noise, options: .regularExpression) { s.removeSubrange(r) }
        }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " :"))
        // "sum of 1 to 100".
        if kind == .total || kind == .average, let g = s.captures("^(?:all )?(?:the )?(?:numbers |integers )?(?:from )?(\\d{1,9}) (?:to|through) (\\d{1,9})$"), let a = Int(g[1]), let b = Int(g[2]), a < b {
            let total = Decimal(a + b) * Decimal(b - a + 1) / 2, mean = Decimal(a + b) / 2
            let rows = [plain("Total", total), plain("Average", mean), MetaRow("Count", Readable.whole(b - a + 1), copy: String(b - a + 1))]
            return Result(title: "\(kind.rawValue) of \(a) to \(b)", rows: kind == .total ? rows : [rows[1], rows[0], rows[2]])
        }
        guard let (numbers, sign) = numbers(in: s), numbers.count >= 2 else { return nil }
        return Result(title: "\(kind.rawValue) of \(numbers.count) numbers", rows: rows(for: numbers, leading: kind, sign: sign))
    }

    private static func plain(_ label: String, _ d: Decimal) -> MetaRow { MetaRow(label, grouped("\(d)"), style: .mono, copy: "\(d)") }

    /// "3, 4 and 5", "1,200, 300", "10 20 30", "£3.50, £4". Nil when anything in it is not a number.
    static func numbers(in s: String) -> (values: [Decimal], sign: String)? {
        let pieces = s.replacingOccurrences(of: " and ", with: " ").replacingOccurrences(of: "[;+&|]", with: " ", options: .regularExpression).split(whereSeparator: \.isWhitespace).map(String.init)
        var out: [Decimal] = [], signs: Set<String> = []
        func read(_ t: String) -> Bool {
            var t = t, minus = false
            if t.hasPrefix("-") || t.hasPrefix("−") { minus = true; t = String(t.dropFirst()) }
            if let c = t.first, "$£€¥".contains(c) { signs.insert(String(c)); t = String(t.dropFirst()) }
            guard t.first?.isNumber == true || t.hasPrefix("."), t.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") }), let d = decimal(t) else { return false }
            out.append(minus ? -d : d)
            return true
        }
        for piece in pieces {
            let t = piece.trimmingCharacters(in: CharacterSet(charactersIn: ","))
            if t.isEmpty { continue }
            // "1,200" among others is a number with a comma; by itself, "100,200,300" is a list.
            if pieces.count > 1, t.contains(","), read(t) { continue }
            for part in t.split(separator: ",") { guard read(String(part)) else { return nil } }
        }
        return out.isEmpty || signs.count > 1 || out.count > 100_000 ? nil : (out, signs.first ?? "")
    }

    /// The total, the average and the rest, with the one that was asked for first.
    public static func rows(for numbers: [Decimal], leading: Statistic, sign: String = "") -> [MetaRow] {
        let sorted = numbers.sorted(), n = sorted.count, total = numbers.reduce(0, +)
        func row(_ kind: Statistic, _ v: Decimal) -> MetaRow {
            let exact = "\(v)"
            // Money to the penny; a division that never ends to as many places as mean something.
            let shown = !sign.isEmpty && rounded(v, 2) != v || exact.count > 14 && exact.contains(".") ? rounded(v, sign.isEmpty ? 4 : 2) : v
            let text = !sign.isEmpty && rounded(shown, 0) != shown ? String(format: "%.2f", NSDecimalNumber(decimal: shown).doubleValue) : "\(shown)"
            return MetaRow(kind.rawValue, (shown < 0 ? "-" : "") + sign + grouped(text.removingPrefix("-")), style: .mono, copy: text)
        }
        let middle = n % 2 == 1 ? sorted[n / 2] : (sorted[n / 2 - 1] + sorted[n / 2]) / 2
        var rows = [row(.total, total), row(.average, total / Decimal(n)), row(.median, middle), row(.smallest, sorted[0]), row(.largest, sorted[n - 1]), MetaRow("Count", Readable.whole(n), style: .mono, copy: String(n))]
        if let i = rows.firstIndex(where: { $0.label == leading.rawValue }) { rows.insert(rows.remove(at: i), at: 0) }
        return rows
    }
}

// MARK: - A column of a table

/// The numbers in one column of CSV or TSV. The first line names the columns and is never counted.
public struct TableColumn: Sendable {
    public let name: String
    public let values: [Decimal]
    public let sign: String
    /// Cells with something in them that is not a number.
    public let others: Int
    public let empty: Int

    /// The names on the first line, or nil when the text is not a table with at least one row under it.
    static func header(of text: String) -> (names: [String], separator: Character)? {
        let lines = text.split(whereSeparator: \.isNewline).prefix(3)
        guard lines.count >= 2, let first = lines.first else { return nil }
        for c in [",", "\t", ";", "|"] as [Character] where first.contains(c) {
            let names = cells(String(first), c).first ?? []
            guard names.count >= 2, cells(String(lines[lines.startIndex + 1]), c).first?.count == names.count else { continue }
            return (names, c)
        }
        // A single column: "qty" and then numbers.
        return first.contains(where: \.isLetter) && lines.dropFirst().allSatisfy({ Reckoning.decimal($0.trimmed()) != nil }) ? ([first.trimmed()], ",") : nil
    }

    private static func folded(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// The column that `said` names: "qty", "Unit Price", "unit_price".
    static func position(of said: String, in names: [String]) -> Int? {
        let wanted = folded(said)
        guard !wanted.isEmpty else { return nil }
        let found = names.indices.filter { folded(names[$0]) == wanted }
        if found.count == 1 { return found[0] }
        // "quantities" for "quantity" and "prices" for "price", when only one fits.
        let near = names.indices.filter { let n = folded(names[$0]); return !n.isEmpty && (n + "s" == wanted || n == wanted + "s" || n.hasSuffix("y") && n.dropLast() + "ies" == wanted) }
        return found.isEmpty && near.count == 1 ? near[0] : nil
    }

    public init?(named said: String, in text: String) {
        guard let (names, separator) = Self.header(of: text), let at = Self.position(of: said, in: names) else { return nil }
        var values: [Decimal] = [], signs: Set<String> = [], others = 0, empty = 0
        for row in Self.cells(text, separator).dropFirst() {
            if row.count == 1, row[0].trimmed().isEmpty { continue }
            let cell = row.indices.contains(at) ? row[at].trimmed() : ""
            if cell.isEmpty { empty += 1; continue }
            if let found = Reckoning.numbers(in: cell), found.values.count == 1 || Reckoning.decimal(cell) != nil {
                values.append(Reckoning.decimal(cell) ?? found.values[0])
                if !found.sign.isEmpty { signs.insert(found.sign) }
            } else if let d = Reckoning.decimal(cell.filter { !"$£€¥ ".contains($0) }), cell.first?.isNumber != true { values.append(d); signs.insert(String(cell.prefix(1))) } else { others += 1 }
        }
        guard signs.count <= 1 else { return nil }
        name = names[at].trimmed(); self.values = values; sign = signs.first ?? ""; self.others = others; self.empty = empty
    }

    /// Rows of cells, with quotes as spreadsheets write them.
    private static func cells(_ text: String, _ separator: Character) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], cell = "", quoted = false
        var it = text.makeIterator(), next = it.next()
        while let c = next {
            next = it.next()
            if quoted {
                if c == "\"" { if next == "\"" { cell.append("\""); next = it.next() } else { quoted = false } } else { cell.append(c) }
            } else if c == "\"", cell.allSatisfy(\.isWhitespace) { quoted = true; cell = "" }
            else if c == separator { row.append(cell); cell = "" }
            else if c.isNewline { row.append(cell); rows.append(row); row = []; cell = "" }
            else { cell.append(c) }
        }
        if !cell.isEmpty || !row.isEmpty { row.append(cell); rows.append(row) }
        return rows
    }
}

// MARK: - Money of two countries

/// "20 usd to eur" needs today's rate, and Bitlathe never goes online. It says so, and guesses nothing.
public enum Currency {
    private static let codes: [String: String] = {
        var out: [String: String] = [:]
        for c in "USD EUR GBP JPY CHF CAD AUD NZD SEK NOK DKK PLN CZK HUF INR CNY HKD SGD KRW BRL MXN ZAR AED SAR ILS THB IDR MYR PHP VND PKR BDT EGP NGN KES UAH RON BGN ISK TWD ARS CLP COP BTC ETH TRY".split(separator: " ") { out[c.lowercased()] = String(c) }
        func add(_ words: String, _ code: String) { for w in words.split(separator: " ") { out[String(w)] = code } }
        add("$ dollar dollars bucks", "USD"); add("€ euro euros", "EUR"); add("£ pound pounds quid sterling", "GBP"); add("¥ yen", "JPY"); add("rupee rupees", "INR"); add("yuan renminbi rmb", "CNY")
        add("franc francs", "CHF"); add("bitcoin bitcoins", "BTC"); add("won", "KRW"); add("peso pesos", "MXN"); add("zloty", "PLN"); add("lira", "TRY"); add("krona kronor", "SEK"); add("krone kroner", "NOK"); add("rand", "ZAR"); add("dirham dirhams", "AED")
        return out
    }()
    /// Words in many sentences besides ones about money: not enough by themselves.
    private static let doubtful: Set<String> = ["try", "won", "pound", "pounds", "all", "cop", "rand", "lira", "php"]

    public struct Exchange: Sendable, Equatable { public let amount: String, from: String, to: String }

    /// Two currencies and at most one amount, with nothing else said.
    public static func exchange(in text: String) -> Exchange? {
        guard text.utf8.count <= 100 else { return nil }
        let spaced = text.lowercased().replacingOccurrences(of: "([$€£¥]|(?<=\\d)(?=[a-z])|/|=)", with: " $1 ", options: .regularExpression)
        var amount: String?, found: [String] = [], sure = false, linked = false
        for piece in spaced.split(whereSeparator: \.isWhitespace) {
            let w = piece.trimmingCharacters(in: CharacterSet(charactersIn: "?!.,:;"))
            if w.isEmpty { continue }
            if let code = codes[w] { found.append(code); sure = sure || !doubtful.contains(w); continue }
            if w.first?.isNumber == true, amount == nil, Reckoning.decimal(w) != nil { amount = w; continue }
            if ["to", "in", "into", "/", "=", "as", "is", "are", "vs", "for", "against"].contains(w) { linked = true; continue }
            guard ["what", "what's", "whats", "how", "much", "many", "convert", "change", "exchange", "rate", "the", "a", "an", "of", "from", "please", "worth", "current", "today", "today's", "todays", "now", "us", "american", "british", "canadian", "australian", "and", "between", "does", "get", "i", "me", "show", "give", "price", "one"].contains(w) else { return nil }
        }
        guard found.count == 2, found[0] != found[1], sure, amount != nil || linked || spaced.contains("rate") else { return nil }
        return Exchange(amount: amount ?? "1", from: found[0], to: found[1])
    }

    public static func rows(for e: Exchange) -> [MetaRow] {
        [MetaRow("Answer", "This needs today's exchange rate, and Bitlathe works offline"),
         MetaRow("With a rate", "Look up what 1 \(e.from) is in \(e.to), then type the sum: \(e.amount.replacingOccurrences(of: ",", with: "")) * the rate")]
    }
}
