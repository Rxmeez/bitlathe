import Foundation
import BitlatheCore

public struct CaseConverterTool: DevTool {
    public static let id = "text.case"
    public static let name = "Case Converter"
    public static let summary = "camelCase, PascalCase, snake_case, kebab-case, CONSTANT_CASE, Title, Sentence, dot.case and path/case at once"
    public static let category = ToolCategory.convert
    public static let symbol = "textformat"
    public static let keywords = ["case", "camel", "pascal", "snake", "kebab", "constant", "title", "sentence", "upper", "lower", "dot", "path", "slug", "backwards", "rot13"]
    public static let samples = [ToolSample("Identifier", "userProfileImageURL"), ToolSample("Sentence", "The quick brown fox jumps over the lazy dog")]
    public static let optionFields: [OptionField] = [
        .picker("target", "Show", [.init("all", "All variants"), .init("camel", "camelCase"), .init("pascal", "PascalCase"), .init("snake", "snake_case"), .init("kebab", "kebab-case"),
                                   .init("constant", "CONSTANT_CASE"), .init("title", "Title Case"), .init("sentence", "Sentence case"), .init("dot", "dot.case"), .init("path", "path/case"),
                                   .init("upper", "UPPER CASE"), .init("lower", "lower case"), .init("header", "Header-Case"), .init("swap", "sWAP cASE"), .init("slug", "slug"), .init("reverse", "Reversed"), .init("rot13", "ROT13")], default: "all"),
        .toggle("perLine", "Convert each line", default: true),
        .toggle("accents", "Keep accents", help: "é stays é, in place of e", visibleWhen: ("target", ["slug"])),
    ]
    public struct Options: ToolOptions {
        public var target = "all"
        public var perLine = true
        public var accents = false
        public init() {}
    }
    public init() {}

    static let variants: [(String, String)] = [
        ("camel", "camelCase"), ("pascal", "PascalCase"), ("snake", "snake_case"), ("kebab", "kebab-case"), ("constant", "CONSTANT_CASE"),
        ("title", "Title Case"), ("sentence", "Sentence case"), ("dot", "dot.case"), ("path", "path/case"), ("header", "Header-Case"),
        ("upper", "UPPER CASE"), ("lower", "lower case"), ("swap", "sWAP cASE"), ("slug", "slug"),
    ]

    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text
        guard !text.trimmed().isEmpty else { throw ToolError.emptyInput }
        let lines = options.perLine ? text.components(separatedBy: "\n") : [text]
        func convert(_ s: String, _ v: String) -> String { v == "slug" ? Self.slug(s, keepsAccents: options.accents) : Self.convert(s, to: v) }
        func apply(_ v: String) -> String {
            lines.map { line in
                // "userId, createdAt, isActive" is three names, and stays a list of three.
                if !["upper", "lower", "swap", "reverse", "rot13", "sentence"].contains(v), let list = InlineList.read(line), list.isOfNames { return list.map { convert($0, v) } }
                return convert(line, v)
            }.joined(separator: "\n")
        }
        if options.target == "all" {
            let facets = Self.variants.map { OutputFacet($0.1, text: apply($0.0)) }
            let listing = Self.variants.map { "\($0.1.padding(toLength: 16, withPad: " ", startingAt: 0)) \(apply($0.0))" }.joined(separator: "\n")
            return ToolOutput(text: listing, facets: facets, metadata: [MetaRow("Words", "\(Self.words(text).count)")])
        }
        return ToolOutput(text: apply(options.target))
    }

    /// For an address: plain letters, digits and hyphens. "Héllo Wörld: the Sequel!" → "hello-world-the-sequel".
    static func slug(_ s: String, keepsAccents: Bool = false) -> String {
        let plain = keepsAccents ? s : s.applyingTransform(StringTransform("Any-Latin; Latin-ASCII"), reverse: false) ?? s
        let bare = plain.filter { $0 != "'" && $0 != "’" }
        // "userProfileURL" is a name of three words; in a title "iPhone" is one.
        let isName = !s.trimmed().contains(where: \.isWhitespace)
        return (isName ? words(bare) : bare.split { !$0.isLetter && !$0.isNumber }.map(String.init)).map { $0.lowercased() }.joined(separator: "-")
    }

    static func words(_ s: String) -> [String] {
        var out: [String] = []
        var current = ""
        let chars = Array(s)
        for (i, c) in chars.enumerated() {
            if c.isLetter || c.isNumber {
                if !current.isEmpty, let last = current.last {
                    let boundary = (last.isLowercase && c.isUppercase)
                        || (last.isNumber != c.isNumber && !(last.isNumber && c.isNumber))
                        || (last.isUppercase && c.isUppercase && i + 1 < chars.count && chars[i + 1].isLowercase)
                    if boundary { out.append(current); current = "" }
                }
                current.append(c)
            } else if !current.isEmpty { out.append(current); current = "" }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// Written text, and not a name in code: its commas and full stops stay.
    private static func isProse(_ s: String) -> Bool {
        s.contains(" ") && !s.contains("_") && s.range(of: "[a-z][A-Z]", options: .regularExpression) == nil && s.contains { ",.;:!?'’\"()".contains($0) }
    }

    /// "THE END. IT STOPS." → "The end. It stops."
    private static func prose(_ s: String, everyWord: Bool) -> String {
        var out = "", starts = true, inWord = false
        for c in s.lowercased() {
            if c.isLetter || c.isNumber { out += starts || everyWord && !inWord ? String(c).uppercased() : String(c); starts = false; inWord = true; continue }
            if ".!?".contains(c) { starts = true } else if starts, !c.isWhitespace, !"\"'’”)(“‘".contains(c) { starts = false }
            if c != "'" && c != "’" { inWord = false }
            out.append(c)
        }
        return out
    }

    static func convert(_ s: String, to target: String) -> String {
        if target == "sentence" || target == "title", isProse(s) { return prose(s, everyWord: target == "title") }
        let w = words(s)
        let lower = w.map { $0.lowercased() }
        switch target {
        case "camel": return lower.enumerated().map { $0.offset == 0 ? $0.element : $0.element.capitalizedFirst() }.joined()
        case "pascal": return lower.map { $0.capitalizedFirst() }.joined()
        case "snake": return lower.joined(separator: "_")
        case "kebab": return lower.joined(separator: "-")
        case "slug": return slug(s)
        case "constant": return lower.map { $0.uppercased() }.joined(separator: "_")
        case "title": return lower.map { $0.capitalizedFirst() }.joined(separator: " ")
        case "sentence": return lower.enumerated().map { $0.offset == 0 ? $0.element.capitalizedFirst() : $0.element }.joined(separator: " ")
        case "dot": return lower.joined(separator: ".")
        case "path": return lower.joined(separator: "/")
        case "header": return lower.map { $0.capitalizedFirst() }.joined(separator: "-")
        case "upper": return s.uppercased()
        case "lower": return s.lowercased()
        case "reverse": return String(s.reversed())
        case "rot13":
            return String(String.UnicodeScalarView(s.unicodeScalars.map { u in
                guard let start: UInt32 = (65...90).contains(u.value) ? 65 : (97...122).contains(u.value) ? 97 : nil else { return u }
                return UnicodeScalar((u.value - start + 13) % 26 + start) ?? u
            }))
        case "swap": return String(s.map { $0.isUppercase ? Character($0.lowercased()) : Character($0.uppercased()) })
        default: return s
        }
    }

    public static func detect(_ s: String) -> DetectionScore? {
        guard Detect.isSingleLine(s), s.count < 80, s.range(of: "^[A-Za-z][A-Za-z0-9]*([_-][A-Za-z0-9]+)*$", options: .regularExpression) != nil else { return nil }
        let parts = words(s)
        guard parts.count >= 2 else { return nil }
        // helloWorldFoo, user_first_name: whole words. aSdFgHjK and tokens with digits in them are not names.
        let named = parts.filter { $0.count >= 2 && $0.allSatisfy(\.isLetter) }.count
        guard named * 2 > parts.count, s.count >= parts.count * 3, !SmartBox.looksSecret(s) else { return DetectionScore(0.35, "Identifier → other cases") }
        return DetectionScore(s.contains("_") || s.contains("-") ? 0.62 : 0.6, "Identifier → other cases")
    }
}
