import Foundation
import BitlatheCore

public struct SemverTool: DevTool {
    public static let id = "semver.compare"
    public static let name = "Semver Comparator"
    public static let summary = "Parse, compare and sort semantic versions, and test them against npm/Cargo-style ranges"
    public static let category = ToolCategory.inspect
    public static let symbol = "number.circle"
    public static let keywords = ["semver", "version", "range", "caret", "tilde", "compare", "sort", "npm", "cargo", "bump"]
    public static let samples = [ToolSample("Sort versions", "1.10.0\n1.2.0\n1.2.0-beta.2\n1.2.0-beta.11\n2.0.0-rc.1\n1.2.0+build.5"), ToolSample("Range test", "^1.2.3", options: ["range": .string("^1.2.3"), "mode": .string("range")]),
                                 ToolSample("Single", "2.3.4-alpha.1+sha.abc")]
    public static let optionFields: [OptionField] = [
        .mode([.init("sort", "Parse & sort"), .init("range", "Test range")], default: "sort"),
        .text("range", "Range", placeholder: "^1.2.3 || >=2.0.0 <3.0.0", visibleWhen: ("mode", ["range"])),
        .toggle("includePrerelease", "Include pre-releases in ranges", visibleWhen: ("mode", ["range"])),
    ]
    public struct Options: ToolOptions {
        public var mode = "sort"
        public var range = ""
        public var includePrerelease = false
        public init() {}
    }
    public init() {}

    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text.trimmed()
        guard !text.isEmpty else { throw ToolError.emptyInput }
        let lines = text.lines.map { $0.trimmed() }.filter { !$0.isEmpty }
        var versions: [Semver] = []
        var invalid: [String] = []
        for l in lines { if let v = Semver(l) { versions.append(v) } else { invalid.append(l) } }
        if options.mode == "range" {
            let rangeText = options.range.isEmpty ? (lines.count == 1 && Semver(lines[0]) == nil ? lines[0] : "") : options.range
            guard !rangeText.isEmpty else { throw ToolError("Enter a range in the options (e.g. ^1.2.3)") }
            // A version that is not one is said to be so, not passed over.
            let unread = lines == [rangeText] ? [] : invalid
            let range = try SemverRange(rangeText)
            var rows = [MetaRow("Range", rangeText, style: .mono), MetaRow("Means", range.explanation)]
            if versions.isEmpty {
                guard unread.isEmpty else { throw ToolError("“\(unread[0])” is not a version", hint: "Expected MAJOR.MINOR.PATCH[-prerelease][+build]") }
                return ToolOutput(text: range.explanation, metadata: rows)
            }
            var out: [String] = []
            for v in versions {
                let ok = range.satisfies(v, includePrerelease: options.includePrerelease)
                rows.append(MetaRow(v.description, ok ? "satisfies" : "does not satisfy", style: ok ? .success : .danger))
                out.append("\(ok ? "✓" : "✗") \(v)")
            }
            if let max = versions.filter({ range.satisfies($0, includePrerelease: options.includePrerelease) }).max() { rows.append(MetaRow("Max satisfying", max.description, style: .success)) }
            let fitting = versions.filter { range.satisfies($0, includePrerelease: options.includePrerelease) }.map(\.description)
            rows.insert(versions.count == 1 ? MetaRow("Answer", fitting.isEmpty ? "No, \(versions[0]) is outside \(rangeText)" : "Yes, \(versions[0]) satisfies \(rangeText)", style: fitting.isEmpty ? .danger : .success)
                        : MetaRow("Answer", fitting.isEmpty ? "None of them" : fitting.joined(separator: ", "), copy: fitting.joined(separator: "\n")), at: 0)
            return ToolOutput(text: out.joined(separator: "\n"), metadata: rows, warnings: Self.leftOut(unread))
        }
        guard !versions.isEmpty else { throw ToolError("No valid semantic versions found", hint: "Expected MAJOR.MINOR.PATCH[-prerelease][+build]") }
        if versions.count == 1, invalid.isEmpty {
            let v = versions[0]
            let rows = [
                MetaRow("Major", "\(v.major)"), MetaRow("Minor", "\(v.minor)"), MetaRow("Patch", "\(v.patch)"),
                MetaRow("Pre-release", v.prerelease.isEmpty ? "None" : v.prerelease.joined(separator: "."), style: .mono), MetaRow("Build metadata", v.build.isEmpty ? "None" : v.build.joined(separator: "."), style: .mono),
                MetaRow("Stability", v.major == 0 ? "Initial development (0.x): anything may change" : (v.prerelease.isEmpty ? "Stable" : "Pre-release")),
                MetaRow("Next patch", v.bumped(.patch).description, style: .mono), MetaRow("Next minor", v.bumped(.minor).description, style: .mono), MetaRow("Next major", v.bumped(.major).description, style: .mono),
                MetaRow("^ range", "\(v.caretRange)", style: .mono), MetaRow("~ range", "\(v.tildeRange)", style: .mono),
            ]
            return ToolOutput(text: v.description, metadata: rows)
        }
        let sorted = versions.sorted()
        var rows = [MetaRow("Versions", "\(versions.count) valid" + (invalid.isEmpty ? "" : ", \(invalid.count) invalid: \(invalid.joined(separator: ", "))"), style: invalid.isEmpty ? .plain : .warning)]
        if let lo = sorted.first, let hi = sorted.last { rows.append(MetaRow("Lowest", lo.description, style: .mono)); rows.append(MetaRow("Highest", hi.description, style: .mono)) }
        if let stable = sorted.last(where: { $0.prerelease.isEmpty }) { rows.append(MetaRow("Highest stable", stable.description, style: .mono)) }
        if versions.count == 2 {
            let c = versions[0] < versions[1] ? "<" : (versions[0] == versions[1] ? "==" : ">")
            let newer = max(versions[0], versions[1])
            rows.insert(c == "==" ? MetaRow("Answer", "They are equal") : MetaRow("Answer", "\(newer) is newer", copy: newer.description), at: 0)
            rows.append(MetaRow("Comparison", "\(versions[0]) \(c) \(versions[1])", style: .mono))
            rows.append(MetaRow("Difference", versions[0].diffKind(versions[1])))
        }
        return ToolOutput(text: sorted.map(\.description).joined(separator: "\n"), metadata: rows, warnings: Self.leftOut(invalid))
    }

    /// Said beside the result, so that a list that comes out shorter does not pass for the whole.
    private static func leftOut(_ invalid: [String]) -> [String] {
        guard !invalid.isEmpty else { return [] }
        let names = invalid.prefix(5).map { "“\($0.prefix(40))”" }.joined(separator: ", ") + (invalid.count > 5 ? " and \(invalid.count - 5) more" : "")
        return ["Left out, not a version: \(names)"]
    }

    public static func detect(_ s: String) -> DetectionScore? {
        guard s.utf8.count <= 16 * 1024 else { return nil }   // version lists and ranges are short; parsing a huge paste costs ~0.6 s
        let lines = s.split(whereSeparator: \.isLineBreak).map { $0.trimmed() }
        if lines.count >= 2, lines.allSatisfy({ Semver($0) != nil }) { return DetectionScore(0.85, "List of versions") }
        if lines.count == 1, Semver(lines[0]) != nil, s.contains(".") , s.range(of: "^v?\\d+\\.\\d+\\.\\d+", options: .regularExpression) != nil { return DetectionScore(s.contains("-") || s.hasPrefix("v") ? 0.88 : 0.75, "Semantic version") }
        if lines.count == 1, lines[0].count <= 200, (try? SemverRange(lines[0])) != nil, s.range(of: "^[\\^~><=]", options: .regularExpression) != nil { return DetectionScore(0.85, "Version range", options: ["mode": .string("range")]) }
        return nil
    }
}

public struct Semver: Comparable, CustomStringConvertible, Sendable, Hashable {
    public var major: Int, minor: Int, patch: Int
    public var prerelease: [String]
    public var build: [String]

    public init(major: Int, minor: Int, patch: Int, prerelease: [String] = [], build: [String] = []) {
        self.major = major; self.minor = minor; self.patch = patch; self.prerelease = prerelease; self.build = build
    }

    public init?(_ s: String) {
        var t = s.trimmed()
        if t.hasPrefix("v") || t.hasPrefix("V") || t.hasPrefix("=") { t.removeFirst() }
        guard let m = t.captures("^(0|[1-9]\\d*)\\.(0|[1-9]\\d*)\\.(0|[1-9]\\d*)(?:-([0-9A-Za-z.-]+))?(?:\\+([0-9A-Za-z.-]+))?$") else { return nil }
        guard let a = Int(m[1]), let b = Int(m[2]), let c = Int(m[3]), max(a, b, c) < .max else { return nil }
        major = a; minor = b; patch = c
        prerelease = m[4].isEmpty ? [] : m[4].components(separatedBy: ".")
        build = m[5].isEmpty ? [] : m[5].components(separatedBy: ".")
        if (prerelease + build).contains("") || prerelease.contains(where: { ($0.allSatisfy(\.isNumber) && $0.count > 1 && $0.hasPrefix("0")) }) { return nil }
    }

    public var description: String {
        var s = "\(major).\(minor).\(patch)"
        if !prerelease.isEmpty { s += "-" + prerelease.joined(separator: ".") }
        if !build.isEmpty { s += "+" + build.joined(separator: ".") }
        return s
    }

    public static func < (a: Semver, b: Semver) -> Bool {
        if a.major != b.major { return a.major < b.major }
        if a.minor != b.minor { return a.minor < b.minor }
        if a.patch != b.patch { return a.patch < b.patch }
        if a.prerelease.isEmpty != b.prerelease.isEmpty { return !a.prerelease.isEmpty }
        for (x, y) in zip(a.prerelease, b.prerelease) {
            if x == y { continue }
            let xIsNumber = x.utf8.allSatisfy { (48...57).contains($0) }, yIsNumber = y.utf8.allSatisfy { (48...57).contains($0) }
            if xIsNumber != yIsNumber { return xIsNumber }
            // Neither starts with a zero, so the longer is the larger.
            if xIsNumber, x.count != y.count { return x.count < y.count }
            return x < y
        }
        return a.prerelease.count < b.prerelease.count
    }

    public static func == (a: Semver, b: Semver) -> Bool { a.major == b.major && a.minor == b.minor && a.patch == b.patch && a.prerelease == b.prerelease }

    public enum Part { case major, minor, patch }
    public func bumped(_ p: Part) -> Semver {
        switch p {
        case .major: Semver(major: major + 1, minor: 0, patch: 0)
        case .minor: Semver(major: major, minor: minor + 1, patch: 0)
        case .patch: Semver(major: major, minor: minor, patch: prerelease.isEmpty ? patch + 1 : patch)
        }
    }
    public var caretRange: String {
        if major > 0 { return ">=\(description) <\(major + 1).0.0" }
        if minor > 0 { return ">=\(description) <0.\(minor + 1).0" }
        return ">=\(description) <0.0.\(patch + 1)"
    }
    public var tildeRange: String { ">=\(description) <\(major).\(minor + 1).0" }

    public func diffKind(_ other: Semver) -> String {
        if major != other.major { return "major" }
        if minor != other.minor { return "minor" }
        if patch != other.patch { return "patch" }
        if prerelease != other.prerelease { return "prerelease" }
        return "none"
    }
}

/// Ranges as npm reads them: ^, ~, >, >=, <, <=, =, x/X/* wildcards, hyphen ranges, || unions. The rules are those of its
/// `semver` package, step for step, so `1.2.3 || >= 2` means here what it means in package.json. Commas, which Cargo puts
/// between conditions, are spaces.
public struct SemverRange: Sendable {
    struct Comparator: Sendable { var op: String; var version: Semver }
    private let sets: [[Comparator]], setsWithPrereleases: [[Comparator]]
    public let explanation: String

    public init(_ text: String) throws {
        let alternatives = text.replacingOccurrences(of: ",", with: " ").components(separatedBy: "||")
        let read = try alternatives.map { try Self.read($0, withPrereleases: false) }
        // "*" among others is all there is: no other part lets a pre-release in.
        func settled(_ sets: [[Comparator]]) -> [[Comparator]] { sets.contains(where: \.isEmpty) ? [[]] : sets }
        sets = settled(read.map(\.comparators))
        setsWithPrereleases = settled(try alternatives.map { try Self.read($0, withPrereleases: true).comparators })
        explanation = read.map { $0.says.isEmpty ? "any version" : $0.says.joined(separator: " and ") }.joined(separator: ", or ").capitalizedFirst()
    }

    /// "1", "1.2.x", "v1.2.3-beta": the parts that are given.
    private struct Partial {
        let major: Int?, minor: Int?, patch: Int?, prerelease: String
        /// "x.1" and "1.x.3" leave out the middle of a version.
        let hasGap: Bool

        init?(_ s: Substring) {
            guard let m = s.wholeMatch(of: /[v=]*(0|[1-9]\d*|[xX*])(?:\.(0|[1-9]\d*|[xX*])(?:\.(0|[1-9]\d*|[xX*])(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?)?)?/) else { return nil }
            func part(_ s: Substring?) -> Int? { s.flatMap { Int($0) } }
            if [m.1, m.2 ?? "", m.3 ?? ""].contains(where: { $0.first?.isNumber == true && (Int($0) ?? .max) >= Int.max - 1 }) { return nil }
            major = part(m.1); minor = major == nil ? nil : part(m.2); patch = minor == nil ? nil : part(m.3)
            prerelease = m.4.map(String.init) ?? ""
            hasGap = major == nil && part(m.2) != nil || part(m.2) == nil && part(m.3) != nil
        }

        /// What is left out becomes 0.
        func version() throws -> Semver {
            let s = "\(major ?? 0).\(minor ?? 0).\(patch ?? 0)" + (prerelease.isEmpty || patch == nil ? "" : "-" + prerelease)
            guard let v = Semver(s) else { throw ToolError("“\(s)” is not a version") }
            return v
        }
        /// The first version after all that begin with these parts.
        var next: Semver { minor == nil ? Semver(major: (major ?? 0) + 1, minor: 0, patch: 0) : Semver(major: major ?? 0, minor: (minor ?? 0) + 1, patch: 0) }
        var written: String { [major, minor, patch].compactMap { $0 }.map(String.init).joined(separator: ".") + (prerelease.isEmpty ? "" : "-" + prerelease) }
    }

    private static func read(_ text: String, withPrereleases: Bool) throws -> (comparators: [Comparator], says: [String]) {
        let t = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var out: [Comparator] = [], says: [String] = []
        /// The very first of a version, before its alphas.
        func first(_ v: Semver) -> Semver { var v = v; if v.prerelease.isEmpty { v.prerelease = ["0"] }; return v }
        func from(_ v: Semver, isGiven: Bool) { out.append(Comparator(op: ">=", version: withPrereleases && !isGiven ? first(v) : v)) }
        // "Below 2.0.0" leaves out 2.0.0-beta as well.
        func below(_ v: Semver) { out.append(Comparator(op: "<", version: first(v))) }

        if let m = t.wholeMatch(of: /(\S+) - (\S+)/), let low = Partial(m.1), let high = Partial(m.2) {
            // As below: npm takes a v before a whole version, and not "1.2 - =1.4.0".
            for (word, side) in [(m.1, low), (m.2, high)] where side.patch != nil && !["", "v"].contains(word.prefix { !$0.isNumber }) { throw ToolError("“\(word)” is not a version in a range") }
            let isWhole = high.patch != nil
            if low.major != nil { from(try low.version(), isGiven: !low.prerelease.isEmpty) }
            if high.major != nil {
                let v = try high.version()
                if !isWhole { below(high.next) } else if high.prerelease.isEmpty, withPrereleases { below(Semver(major: v.major, minor: v.minor, patch: v.patch + 1)) } else { out.append(Comparator(op: "<=", version: v)) }
            }
            says.append(low.major == nil ? (high.major == nil ? "any version" : "up to \(high.written) inclusive") : "from \(try low.version())" + (high.major == nil ? "" : " up to \(high.written) inclusive"))
            return (out, says)
        }
        // "> 1.2" is ">1.2".
        for word in t.replacing(#/([<>]=?|=|\^|~>?) /#, with: { $0.1 }).split(separator: " ") {
            guard let m = word.wholeMatch(of: #/(\^|~>?|[<>]=?|=)?(.*)/#), let p = Partial(m.2) else {
                throw ToolError("“\(word)” is not a version in a range", hint: "Such as ^1.2.3, ~1.2, >=1.2 <2, 1.x or 1.2 - 1.4")
            }
            let op = m.1.map(String.init) ?? "", v = try p.version()
            switch op {
            case "^":
                guard p.major != nil else { continue }
                from(v, isGiven: p.patch != nil)
                let upper = v.major > 0 || p.minor == nil ? Semver(major: v.major + 1, minor: 0, patch: 0)
                    : v.minor > 0 || p.patch == nil ? Semver(major: 0, minor: v.minor + 1, patch: 0) : Semver(major: 0, minor: 0, patch: v.patch + 1)
                below(upper)
                says.append("\(v) or newer, without breaking changes (< \(upper))")
            case "~", "~>":
                guard p.major != nil else { continue }
                from(v, isGiven: p.patch != nil)
                let upper = p.minor == nil ? p.next : Semver(major: v.major, minor: v.minor + 1, patch: 0)
                below(upper)
                says.append("\(v) or newer patch releases (< \(upper))")
            default:
                guard !p.hasGap else { throw ToolError("“\(word)” leaves out the middle of a version") }
                if p.major == nil {
                    // Nothing comes before or after every version.
                    if op == ">" || op == "<" { below(Semver(major: 0, minor: 0, patch: 0)); says.append("no version") }
                } else if p.patch == nil {
                    switch op {
                    case ">": from(p.next, isGiven: false); says.append("at least \(p.next)")
                    case ">=": from(v, isGiven: false); says.append("at least \(v)")
                    case "<": below(v); says.append("less than \(v)")
                    case "<=": below(p.next); says.append("less than \(p.next)")
                    default: from(v, isGiven: false); below(p.next); says.append("any \(p.written) release")
                    }
                } else {
                    // npm takes one v before a whole version, and "==1.2.3" for a mistake.
                    guard ["", "v"].contains(m.2.prefix { !$0.isNumber }) else { throw ToolError("“\(word)” is not a version in a range") }
                    out.append(Comparator(op: op.isEmpty ? "=" : op, version: v))
                    says.append("\(Self.word(op)) \(v)")
                }
            }
        }
        return (out, says)
    }

    static func word(_ op: String) -> String {
        switch op {
        case ">": "greater than"
        case ">=": "at least"
        case "<": "less than"
        case "<=": "at most"
        default: "exactly"
        }
    }

    public func satisfies(_ v: Semver, includePrerelease: Bool = false) -> Bool {
        (includePrerelease ? setsWithPrereleases : sets).contains { set in
            let ok = set.allSatisfy { c in
                switch c.op {
                case ">": v > c.version
                case ">=": v >= c.version
                case "<": v < c.version
                case "<=": v <= c.version
                default: v == c.version
                }
            }
            guard ok, !v.prerelease.isEmpty, !includePrerelease else { return ok }
            // A pre-release only fits where the range names one of the same version.
            return set.contains { !$0.version.prerelease.isEmpty && $0.version.major == v.major && $0.version.minor == v.minor && $0.version.patch == v.patch }
        }
    }
}
