import Foundation

/// Amounts with a unit, and what they are in other units: "26.2 miles", "72 °F", "1 h 30 min", "5 ft 10 in".
public enum Quantity {

    public enum Dimension: String, CaseIterable, Sendable {
        case duration, length, weight, temperature, volume, area, speed
    }

    public struct Unit: Sendable, Equatable {
        public let dimension: Dimension
        /// As written after a number, and as the tool reads it: "km".
        public let symbol: String
        /// The name of its row: "Kilometres".
        public let label: String
        /// How many of the dimension's base unit one of these is (seconds, metres, grams, litres, square metres, metres a second).
        public let factor: Double
        /// Temperatures do not start at the same zero: kelvin = value * factor + offset.
        public let offset: Double
        let words: Set<String>

        public func base(_ value: Double) -> Double { value * factor + offset }
        public func value(ofBase b: Double) -> Double { (b - offset) / factor }

        /// "42.16 km", "22.22 °C", "5,400 seconds".
        public func text(_ value: Double) -> String { join(Readable.number(rounded(value))) }
        public func plain(_ value: Double) -> String { Readable.plain(rounded(value)) }
        public func join(_ number: String) -> String {
            guard dimension == .duration else { return "\(number) \(symbol)" }
            let name = label.lowercased()
            return "\(number) \(number == "1" ? name == "centuries" ? "century" : String(name.dropLast()) : name)"
        }
        /// A hundredth of a degree is as fine as anyone means.
        private func rounded(_ v: Double) -> Double { dimension == .temperature && v.isFinite ? (v * 100).rounded() / 100 : v }
        /// "miles", "°F", "days": in the middle of a sentence.
        public var name: String { dimension == .duration ? label.lowercased() : symbol }
    }

    public static let units: [Unit] = {
        func u(_ d: Dimension, _ symbol: String, _ label: String, _ factor: Double, _ words: String, offset: Double = 0) -> Unit {
            Unit(dimension: d, symbol: symbol, label: label, factor: factor, offset: offset, words: Set(words.split(separator: " ").map { $0.replacingOccurrences(of: "_", with: " ") } + [symbol.lowercased()]))
        }
        return [
            u(.duration, "ms", "Milliseconds", 1e-3, "msec msecs millis millisecond milliseconds"), u(.duration, "s", "Seconds", 1, "sec secs second seconds"), u(.duration, "min", "Minutes", 60, "m mins minute minutes"),
            u(.duration, "h", "Hours", 3600, "hr hrs hour hours"), u(.duration, "d", "Days", 86_400, "day days"), u(.duration, "wk", "Weeks", 604_800, "w wks week weeks"), u(.duration, "fortnights", "Fortnights", 1_209_600, "fortnight"),
            u(.duration, "y", "Years", 31_557_600, "yr yrs year years"), u(.duration, "decades", "Decades", 315_576_000, "decade"), u(.duration, "centuries", "Centuries", 3_155_760_000, "century"),
            u(.duration, "µs", "Microseconds", 1e-6, "us μs microsecond microseconds"), u(.duration, "ns", "Nanoseconds", 1e-9, "nanosecond nanoseconds"),
            u(.length, "km", "Kilometres", 1000, "kms kilometre kilometres kilometer kilometers"), u(.length, "miles", "Miles", 1609.344, "mi mile"), u(.length, "m", "Metres", 1, "metre metres meter meters"),
            u(.length, "ft", "Feet", 0.3048, "foot feet"), u(.length, "in", "Inches", 0.0254, "inch inches"), u(.length, "cm", "Centimetres", 0.01, "cms centimetre centimetres centimeter centimeters"),
            u(.length, "mm", "Millimetres", 0.001, "millimetre millimetres millimeter millimeters"), u(.length, "yd", "Yards", 0.9144, "yds yard yards"), u(.length, "nmi", "Nautical miles", 1852, "nautical_mile nautical_miles"),
            u(.length, "light years", "Light years", 9.4607304725808e15, "light_year light_years lightyear lightyears"),
            u(.weight, "kg", "Kilograms", 1000, "kgs kilo kilos kilogram kilograms kilogramme kilogrammes"), u(.weight, "lb", "Pounds", 453.59237, "lbs pound pounds"), u(.weight, "g", "Grams", 1, "gram grams gramme grammes"),
            u(.weight, "oz", "Ounces", 28.349523125, "ounce ounces"), u(.weight, "st", "Stone", 6350.29318, "stone stones"), u(.weight, "mg", "Milligrams", 0.001, "milligram milligrams"),
            u(.weight, "t", "Tonnes", 1_000_000, "tonne tonnes metric_ton metric_tons"), u(.weight, "US tons", "US tons", 907_184.74, "ton tons us_ton us_tons short_ton short_tons"),
            u(.temperature, "°C", "Celsius", 1, "c celsius centigrade degrees_c degrees_celsius degree_celsius deg_c degc degrees_centigrade", offset: 273.15),
            u(.temperature, "°F", "Fahrenheit", 5.0 / 9, "f fahrenheit farenheit degrees_f degrees_fahrenheit degree_fahrenheit deg_f degf", offset: 459.67 * 5 / 9), u(.temperature, "K", "Kelvin", 1, "kelvin kelvins"),
            u(.volume, "l", "Litres", 1, "litre litres liter liters"), u(.volume, "ml", "Millilitres", 0.001, "millilitre millilitres milliliter milliliters"), u(.volume, "US gal", "US gallons", 3.785411784, "gal gallon gallons us_gallon us_gallons"),
            u(.volume, "UK gal", "UK gallons", 4.54609, "uk_gallon uk_gallons imperial_gallon imperial_gallons"), u(.volume, "US pt", "US pints", 0.473176473, "us_pint us_pints"), u(.volume, "UK pt", "UK pints", 0.56826125, "pint pints uk_pint uk_pints"),
            u(.volume, "US cups", "US cups", 0.2365882365, "cup cups us_cup"), u(.volume, "US fl oz", "US fluid ounces", 0.0295735295625, "fl_oz fluid_ounce fluid_ounces"), u(.volume, "tbsp", "Tablespoons", 0.01478676478125, "tablespoon tablespoons"),
            u(.volume, "tsp", "Teaspoons", 0.00492892159375, "teaspoon teaspoons"), u(.volume, "m³", "Cubic metres", 1000, "m3 cubic_metre cubic_metres cubic_meter cubic_meters"),
            u(.area, "m²", "Square metres", 1, "m2 sqm sq_m square_metre square_metres square_meter square_meters"), u(.area, "ft²", "Square feet", 0.09290304, "ft2 sqft sq_ft square_foot square_feet"), u(.area, "acres", "Acres", 4046.8564224, "acre"),
            u(.area, "ha", "Hectares", 10_000, "hectare hectares"), u(.area, "km²", "Square kilometres", 1e6, "km2 sq_km square_kilometre square_kilometres square_kilometer square_kilometers"), u(.area, "sq mi", "Square miles", 2_589_988.110336, "square_mile square_miles"),
            u(.speed, "km/h", "Kilometres an hour", 1 / 3.6, "kph kmh kmph km_per_hour kilometres_per_hour kilometers_per_hour"), u(.speed, "mph", "Miles an hour", 0.44704, "miles_per_hour miles_an_hour mi/h"),
            u(.speed, "m/s", "Metres a second", 1, "mps metres_per_second meters_per_second"), u(.speed, "knots", "Knots", 1852.0 / 3600, "kn knot kt kts"),
        ]
    }()

    private static let byWord: [String: [Unit]] = {
        var out: [String: [Unit]] = [:]
        for u in units { for w in u.words { out[w, default: []].append(u) } }
        return out
    }()

    /// "m" is minutes or metres: the dimension decides, where it is known.
    public static func unit(_ word: String, in dimension: Dimension? = nil) -> Unit? {
        let w = word.lowercased().replacingOccurrences(of: "\u{3bc}", with: "µ").replacingOccurrences(of: "° ", with: "°")
        let found = byWord[w] ?? byWord[w.replacingOccurrences(of: "°", with: "")]
        return dimension == nil ? found?.first : found?.first { $0.dimension == dimension }
    }
    /// The units of one dimension, in the order they are worth showing.
    public static func units(of d: Dimension) -> [Unit] { units.filter { $0.dimension == d } }

    // MARK: - Reading an amount

    public struct Amount: Sendable, Equatable {
        public let parts: [Part]
        public struct Part: Sendable, Equatable { public let value: Double; public let unit: Unit }
        public var dimension: Dimension { parts[0].unit.dimension }
        public var base: Double { parts.count == 1 ? parts[0].unit.base(parts[0].value) : parts.reduce(0) { $0 + $1.unit.base($1.value) } }
        /// "26.2 miles", "5 ft 10 in".
        public var text: String { parts.map { $0.unit.join($0.value == $0.value.rounded() ? Readable.number($0.value) : String($0.value)) }.joined(separator: " ") }
    }

    /// "26.2 miles", "72°f", "1h 30m", "5'10\"". Every part has to measure the same thing.
    public static func amount(_ text: String, in dimension: Dimension? = nil) -> Amount? {
        guard text.utf8.count <= 60 else { return nil }
        var s = text.trimmingCharacters(in: .whitespaces).lowercased()
        s = s.replacing(/([a-z])2\b/) { "\($0.1)²" }.replacing(/([a-z])3\b/) { "\($0.1)³" }
        s = s.replacing(/(\d)\s*(?:'|′|’)(?=\s*\d|\s*$)/) { "\($0.1) ft " }.replacing(/(\d)\s*(?:"|″|”)\s*$/) { "\($0.1) in" }
        var parts: [Amount.Part] = []
        while !s.isEmpty {
            guard parts.count < 6, let m = s.prefixMatch(of: /([-−]?(?:\d{1,3}(?:,\d{3})+|\d+)?(?:\.\d+)?)\s*([^\d\s,.\-][^\d,.\-]*)(?:,\s*|\s+|$|(?=\d))/), !m.1.isEmpty,
                  let value = Double(m.1.replacing(",", with: "").replacing("−", with: "-")) else { return nil }
            let name = m.2.trimmingCharacters(in: .whitespaces).replacing(/\s+and$/, with: "")
            guard value.isFinite, let u = unit(name, in: dimension ?? parts.first?.unit.dimension) else { return nil }
            parts.append(.init(value: value, unit: u))
            s = String(s[m.range.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        guard let first = parts.first, first.unit.dimension != .temperature || parts.count == 1 else { return nil }
        // "1h 30m": from large to small, each unit once.
        guard zip(parts, parts.dropFirst()).allSatisfy({ $0.unit.factor > $1.unit.factor && $1.value >= 0 }) else { return nil }
        return Amount(parts: parts)
    }

    // MARK: - Reading a request

    /// "72f in celsius", "how many km in 26.2 miles", "miles to km", "seconds in a fortnight", "5 miles in km and m".
    public struct Request: Sendable, Equatable {
        public let amount: Amount
        public let targets: [Unit]
        init(amount: Amount, targets: [Unit]) { self.amount = amount; self.targets = targets }
        init(amount: Amount, target: Unit) { self.init(amount: amount, targets: [target]) }
    }

    /// "km and metres", "feet, inches": each of them has to be a unit of this dimension.
    private static func units(_ list: String, in d: Dimension) -> [Unit]? {
        let names = list.replacing(/\s*(?:,|&|\band\b)\s*/, with: "|").split(separator: "|").map(String.init)
        let found = names.compactMap { unit($0, in: d) }
        guard names.count > 1, found.count == names.count else { return nil }
        return found.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// "feet and inches", "hours and minutes": one amount said in two units, from large to small, and not two amounts.
    public static func together(_ units: [Unit]) -> String? {
        let pairs: Set<String> = ["yd ft", "ft in", "st lb", "lb oz", "wk d", "d h", "h min", "min s"]
        guard units.count > 1, zip(units, units.dropFirst()).allSatisfy({ pairs.contains("\($0.symbol) \($1.symbol)") }) else { return nil }
        let name = SmartBox.list(units.map { $0.label.lowercased() })
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    /// "5 ft 10.87 in": whole ones of each unit but the last.
    public static func text(ofBase base: Double, in units: [Unit]) -> String {
        guard let last = units.last else { return "" }
        // Counted in hundredths of the last unit, so that 59.999 minutes become an hour and not 60 minutes.
        let step = last.factor / 100
        var rest = (abs(base) / step).rounded(), parts: [String] = []
        for u in units.dropLast() {
            let size = u.factor / step, n = (rest / size + 1e-9).rounded(.down)
            if n > 0 { parts.append(u.text(n)) }
            rest = max(0, rest - n * size)
        }
        if rest >= 0.5 || parts.isEmpty { parts.append(last.text(rest.rounded() / 100)) }
        return (base < 0 ? "-" : "") + parts.joined(separator: " ")
    }

    public static func request(_ text: String) -> Request? {
        guard text.utf8.count <= 120, !text.contains(where: \.isNewline) else { return nil }
        var words = text.lowercased().split(separator: " ").map(String.init)
        var asks = false
        if let last = words.popLast() { words.append(last.trimmingCharacters(in: CharacterSet(charactersIn: "?.!="))) }
        let lead: Set<String> = ["what", "what's", "whats", "is", "are", "convert", "change", "turn", "calculate", "show", "me", "tell", "give", "how", "much", "many", "the", "there", "please"]
        while let first = words.first, lead.contains(first) { asks = asks || ["many", "much"].contains(first); words.removeFirst() }
        while let last = words.last, last.isEmpty || last == "please" { words.removeLast() }
        guard (3...12).contains(words.count) else { return nil }
        let joiners: Set<String> = ["in", "to", "into", "as", "is", "are", "equals", "=", "per"]
        for i in words.indices.dropFirst().dropLast() where joiners.contains(words[i]) {
            var left = words[..<i], right = words[(i + 1)...]
            while let last = left.last, ["there", "are", "is"].contains(last) { left.removeLast() }
            while let first = right.first, ["there", "are", "is", "in"].contains(first), right.count > 1 { right.removeFirst() }
            let l = left.joined(separator: " "), r = right.joined(separator: " ")
            let one = ["a", "an", "one", "each", "1"].contains(right.first ?? "") ? right.dropFirst().joined(separator: " ") : nil
            if ["in", "to", "into", "as", "is", "are", "equals", "="].contains(words[i]) {
                for d in Dimension.allCases {
                    // "72 f in c"
                    if let u = unit(r, in: d), let a = amount(l, in: d) { return Request(amount: a, target: u) }
                    // "5 miles in km and metres", "how many feet and inches in 180 cm"
                    if let u = units(r, in: d), let a = amount(l, in: d) { return Request(amount: a, targets: u) }
                    if words[i] != "to", let u = units(l, in: d), let a = amount(r, in: d) { return Request(amount: a, targets: u) }
                    // "km in 26.2 miles"
                    if words[i] != "to", let u = unit(l, in: d), let a = amount(r, in: d) { return Request(amount: a, target: u) }
                    // "seconds in a fortnight"
                    if words[i] == "in", let one, let u = unit(l, in: d), let of = unit(one, in: d) { return Request(amount: Amount(parts: [.init(value: 1, unit: of)]), target: u) }
                }
            }
            if words[i] == "per", l.count > 1, r.count > 1 || asks { for d in Dimension.allCases { if let u = unit(l, in: d), let of = unit(one ?? r, in: d) { return Request(amount: Amount(parts: [.init(value: 1, unit: of)]), target: u) } } }
            // "miles to km", "how many feet in mile": letters alone are too little to go on.
            if l.count > 1, r.count > 1, words.count == 3 || asks { for d in Dimension.allCases {
                if let a = unit(l, in: d), let b = unit(r, in: d), a != b {
                    let asksForLeft = asks && words[i] == "in"
                    return Request(amount: Amount(parts: [.init(value: 1, unit: asksForLeft ? b : a)]), target: asksForLeft ? a : b)
                }
            } }
        }
        return nil
    }
}

extension Quantity {
    /// "26.2 miles", "72 °F", "1h 30m", "5 ft 10 in": an amount and nothing else. "5 m", "10 in" and "3 c" could be a
    /// good many other things.
    public static func isUnmistakable(_ s: String) -> Bool {
        guard s.utf8.count <= 40, let a = amount(s) else { return false }
        if a.parts.count > 1 { return true }
        let name = s.drop { !$0.isLetter && !"°µ".contains($0) }.lowercased()
        return name.count > 1 && !["in", "st", "us", "kt", "kn", "mi", "yr", "wk", "ha", "hr", "hrs"].contains(name)
    }
}
