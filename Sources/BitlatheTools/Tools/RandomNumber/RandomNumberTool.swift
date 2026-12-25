import Foundation
import BitlatheCore

public struct RandomNumberTool: DevTool {
    public static let id = "random.number"
    public static let name = "Random Number"
    public static let summary = "Random numbers in a range, dice and coin flips, each outcome as likely as the others"
    public static let category = ToolCategory.generate
    public static let symbol = "die.face.5"
    public static let keywords = ["random", "number", "integer", "dice", "die", "roll", "coin", "flip", "toss", "heads", "tails", "range", "pick", "draw", "lottery", "d20"]
    public static let io = ToolIO.generator
    public static let optionFields: [OptionField] = [
        .picker("kind", "Kind", [.init("number", "Number"), .init("dice", "Dice"), .init("coin", "Coin")], default: "number"),
        .text("low", "From", placeholder: "1", default: "1", visibleWhen: ("kind", ["number"])),
        .text("high", "To", placeholder: "100", default: "100", visibleWhen: ("kind", ["number"])),
        .stepper("decimals", "Decimals", min: 0, max: 6, default: 0, visibleWhen: ("kind", ["number"])),
        .toggle("unique", "No repeats", visibleWhen: ("kind", ["number"])),
        .toggle("total", "Add them up", visibleWhen: ("kind", ["number"])),
        .stepper("sides", "Sides", min: 2, max: 1000, default: 6, visibleWhen: ("kind", ["dice"])),
        .stepper("count", "Count", min: 1, max: 1000, default: 1),
    ]
    public struct Options: ToolOptions {
        public var kind = "number"
        public var low = "1"
        public var high = "100"
        public var decimals = 0
        public var unique = false
        public var total = false
        public var sides = 6
        public var count = 1
        public init() {}
    }
    public init() {}

    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let n = min(max(options.count, 1), 1000)
        switch options.kind {
        case "coin":
            let flips = (0..<n).map { _ in Bool.random() ? "Heads" : "Tails" }
            guard n > 1 else { return ToolOutput(text: flips[0]) }
            let heads = flips.filter { $0 == "Heads" }.count
            return ToolOutput(text: flips.joined(separator: "\n"), metadata: [MetaRow("Heads", String(heads)), MetaRow("Tails", String(n - heads))])
        case "dice":
            let rolls = (0..<n).map { _ in Int.random(in: 1...max(options.sides, 2)) }
            guard n > 1 else { return ToolOutput(text: String(rolls[0])) }
            return ToolOutput(text: rolls.map(String.init).joined(separator: "\n"), metadata: [
                MetaRow("Total", Readable.whole(rolls.reduce(0, +)), style: .mono, copy: String(rolls.reduce(0, +))), MetaRow("Rolls", rolls.map(String.init).joined(separator: ", "), style: .mono)])
        default:
            guard let a = Self.number(options.low), let b = Self.number(options.high) else { throw ToolError("Enter two numbers, such as 1 and 100") }
            // Counted in the smallest step, so that both ends are as likely as anything between them.
            let scale = pow(Decimal(10), min(max(options.decimals, 0), 6))
            guard let low = Self.steps(min(a, b) * scale, up: true), let high = Self.steps(max(a, b) * scale, up: false) else { throw ToolError("Those numbers are too large", hint: "Up to 15 digits") }
            guard low <= high else { throw ToolError("There is no whole number between \(options.low) and \(options.high)", hint: "Add some decimals") }
            guard !options.unique || high - low + 1 >= n else { throw ToolError("There are only \(Readable.whole(high - low + 1)) different numbers between \(options.low) and \(options.high)") }
            var picked: [Int] = [], seen: Set<Int> = []
            if options.unique, high - low < 100_000 { picked = Array((low...high).shuffled().prefix(n)) }
            while picked.count < n { let v = Int.random(in: low...high); if !options.unique || seen.insert(v).inserted { picked.append(v) } }
            let text = picked.map { options.decimals > 0 ? String(format: "%.\(options.decimals)f", NSDecimalNumber(decimal: Decimal($0) / scale).doubleValue) : String($0) }
            guard options.total, n > 1 else { return ToolOutput(text: text.joined(separator: "\n")) }
            let sum = picked.reduce(Decimal(0)) { $0 + Decimal($1) } / scale, average = NSDecimalNumber(decimal: sum).doubleValue / Double(n)
            func plain(_ d: Decimal) -> String { NSDecimalNumber(decimal: d).stringValue }
            let mean = String(format: "%.4g", locale: Locale(identifier: "en_US_POSIX"), average).contains("e") ? String(average) : average.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
            return ToolOutput(text: text.joined(separator: "\n"), metadata: [MetaRow("Total", plain(sum), style: .mono, copy: plain(sum)), MetaRow("Average", mean, style: .mono, copy: mean), MetaRow("Numbers", text.joined(separator: ", "), style: .mono)])
        }
    }

    private static func number(_ s: String) -> Decimal? {
        let t = s.trimmed().replacingOccurrences(of: ",", with: "")
        return t.wholeMatch(of: /-?(\d+(\.\d*)?|\.\d+)/) == nil ? nil : Decimal(string: t, locale: Locale(identifier: "en_US_POSIX"))
    }
    private static func steps(_ d: Decimal, up: Bool) -> Int? {
        var d = d, r = Decimal()
        NSDecimalRound(&r, &d, 0, up ? .up : .down)
        return abs(r) < Decimal(sign: .plus, exponent: 18, significand: 1) ? Int("\(r)") : nil
    }
}
