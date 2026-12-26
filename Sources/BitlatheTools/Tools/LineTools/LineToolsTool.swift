import Foundation
import BitlatheCore

public struct LineToolsTool: DevTool {
    public static let id = "text.lines"
    public static let name = "Line Tools"
    public static let summary = "Sort, dedupe, filter, reverse, trim, number, prefix, replace and join lines"
    public static let category = ToolCategory.format
    public static let symbol = "list.number"
    public static let keywords = ["lines", "sort", "unique", "dedupe", "reverse", "shuffle", "trim", "join", "split", "prefix", "suffix", "number", "filter", "grep", "contains", "replace", "first", "last", "head", "tail"]
    public static let samples = [ToolSample("Unsorted", "banana\napple\nCherry\napple\nfile10\nfile2\n\nfile1")]
    public static let optionFields: [OptionField] = [
        .picker("operation", "Operation", [
            .init("sort", "Sort"), .init("dedupe", "Remove duplicates"), .init("reverse", "Reverse"), .init("shuffle", "Shuffle"),
            .init("trim", "Trim whitespace"), .init("removeEmpty", "Remove empty lines"), .init("number", "Number lines"),
            .init("affix", "Add prefix / suffix"), .init("join", "Join lines"), .init("split", "Split by delimiter"),
            .init("extract", "Pull out"), .init("stats", "Count"),
            .init("keep", "Keep lines with"), .init("drop", "Drop lines with"), .init("first", "First lines"), .init("last", "Last lines"),
            .init("skip", "All but the first"), .init("skipLast", "All but the last"), .init("replace", "Find and replace"), .init("array", "JSON array"),
        ], default: "sort"),
        .segmented("find", "Pull out", [.init("urls", "Links"), .init("emails", "Email addresses"), .init("ips", "IP addresses"), .init("numbers", "Numbers"), .init("uuids", "UUIDs")], default: "urls", visibleWhen: ("operation", ["extract"])),
        .picker("sortMode", "Order", [.init("alpha", "A → Z"), .init("alphaDesc", "Z → A"), .init("natural", "Natural"), .init("numeric", "Numeric"), .init("numericDesc", "Numeric ↓"), .init("length", "By length"), .init("lengthDesc", "By length ↓")], default: "alpha", visibleWhen: ("operation", ["sort"])),
        .text("match", "Text", placeholder: "error", visibleWhen: ("operation", ["keep", "drop", "replace"])),
        .picker("how", "Where", [.init("contains", "Anywhere"), .init("starts", "At the start"), .init("ends", "At the end"), .init("is", "Whole line"), .init("over", "Number over"), .init("under", "Number under"), .init("longer", "Longer than"), .init("shorter", "Shorter than")], default: "contains", visibleWhen: ("operation", ["keep", "drop"])),
        .text("with", "Replace with", placeholder: "Nothing", visibleWhen: ("operation", ["replace"])),
        .stepper("n", "How many", min: 0, max: 1_000_000, default: 1, visibleWhen: ("operation", ["first", "last", "skip", "skipLast"])),
        .toggle("quoted", "Numbers in quotes", visibleWhen: ("operation", ["array"])),
        .toggle("caseInsensitive", "Ignore case", default: true, visibleWhen: ("operation", ["sort", "dedupe", "keep", "drop", "replace"])),
        .toggle("header", "First line stays on top", visibleWhen: ("operation", ["sort", "dedupe", "reverse", "shuffle", "keep", "drop"])),
        .toggle("keepFirstBlank", "Keep blanks", visibleWhen: ("operation", ["sort"])),
        .text("prefix", "Prefix", placeholder: "- ", visibleWhen: ("operation", ["affix"])),
        .text("suffix", "Suffix", placeholder: ",", visibleWhen: ("operation", ["affix"])),
        .text("delimiter", "Delimiter", placeholder: ", ", default: ", ", visibleWhen: ("operation", ["join", "split"])),
        .text("also", "Then", placeholder: "dedupe, trim", help: "More operations, in this order", advanced: true),
        .stepper("startAt", "Start", min: 0, max: 100000, default: 1, visibleWhen: ("operation", ["number"])),
    ]
    public struct Options: ToolOptions {
        public var operation = "sort"
        public var find = "urls"
        public var sortMode = "alpha"
        public var caseInsensitive = true
        /// "003252" is a code, not a number.
        public var quoted = false
        public var keepFirstBlank = false
        public var prefix = ""
        public var suffix = ""
        public var delimiter = ", "
        public var startAt = 1
        public var also = ""
        public var match = ""
        public var how = "contains"
        public var with = ""
        public var n = 1
        public var header = false
        public init() {}
    }
    public init() {}

    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text
        guard !text.isEmpty else { throw ToolError.emptyInput }
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isLineBreak).map { String($0).removingSuffix("\r") }
        if lines.last == "" && text.hasSuffix("\n") { lines.removeLast() }
        // "pear, apple, fig" is three things to sort, and goes back on one line.
        let names = [options.operation] + options.also.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let list = lines.count == 1 && names.allSatisfy { Self.onAList.contains($0.split(separator: " ").first.map(String.init) ?? $0) } ? InlineList.read(text) : nil
        if let list { lines = list.items }
        let original = lines.count
        var meta: [MetaRow] = [], top: String?
        if options.header, lines.count > 1 { top = lines.removeFirst() }
        func escaped(_ s: String) -> String { s.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\t", with: "\t") }
        // One after the other: "sort", then "dedupe".
        for name in names {
        // "first 3": a later step brings its own number.
        let parts = name.split(separator: " "), operation = parts.count == 2 ? String(parts[0]) : name, n = max(parts.count == 2 ? Int(parts[1]) ?? options.n : options.n, 0)
        let before = lines.count
        switch operation {
        case "upper", "lower", "title", "sentence": lines = lines.map { CaseConverterTool.convert($0, to: operation) }
        case "keep", "drop":
            guard !options.match.isEmpty else { throw ToolError("Which lines?", hint: "Enter the text to look for") }
            let test = try Self.test(options)
            lines = lines.filter { test($0) == (operation == "keep") }
        case "first": lines = Array(lines.prefix(n))
        case "last": lines = Array(lines.suffix(n))
        case "skip": lines = Array(lines.dropFirst(n))
        case "skipLast": lines = Array(lines.dropLast(n))
        case "replace":
            guard !options.match.isEmpty else { throw ToolError("Nothing to look for", hint: "Enter the text to replace") }
            let whole = lines.joined(separator: "\n"), find = escaped(options.match), how: String.CompareOptions = options.caseInsensitive ? .caseInsensitive : []
            var places = 0, at = whole.startIndex
            while at < whole.endIndex, let r = whole.range(of: find, options: how, range: at..<whole.endIndex) { places += 1; at = r.upperBound }
            lines = whole.replacingOccurrences(of: find, with: escaped(options.with), options: how).lines
            meta.append(MetaRow("Replaced", "\(places)"))
        case "array":
            let items = lines.filter { !$0.trimmed().isEmpty }.map { $0.trimmed() }, numbers = !options.quoted && !items.isEmpty && items.allSatisfy { $0.wholeMatch(of: /-?(0|[1-9]\d{0,15})(\.\d+)?/) != nil }
            return ToolOutput(text: JSONSerializer.string(.array(items.map { numbers ? .number($0) : .string($0) })), language: .json, metadata: [MetaRow("Items", "\(items.count)")])
        case "sort":
            let blanks = lines.filter(\.isEmpty)
            var items = options.keepFirstBlank ? lines : lines.filter { !$0.isEmpty }
            switch options.sortMode {
            case "alpha", "alphaDesc":
                items.sort { a, b in
                    let r = options.caseInsensitive ? a.caseInsensitiveCompare(b) : a.compare(b)
                    return r == .orderedAscending
                }
                if options.sortMode == "alphaDesc" { items.reverse() }
            case "natural":
                items.sort { a, b in a.compare(b, options: [.numeric, options.caseInsensitive ? .caseInsensitive : []]) == .orderedAscending }
            case "numeric", "numericDesc":
                let falls = options.sortMode == "numericDesc"
                items = items.map { ($0, Self.leadingNumber($0)) }.sorted { a, b in
                    switch (a.1, b.1) {
                    case let (x?, y?): x == y ? a.0 < b.0 : falls ? x > y : x < y
                    case (nil, nil): a.0 < b.0
                    default: b.1 == nil       // no number goes last
                    }
                }.map(\.0)
            case "length": items.sort { $0.count == $1.count ? $0 < $1 : $0.count < $1.count }
            case "lengthDesc": items.sort { $0.count == $1.count ? $0 < $1 : $0.count > $1.count }
            default: break
            }
            lines = items
            if !options.keepFirstBlank, !blanks.isEmpty { meta.append(MetaRow("Blank lines removed", "\(blanks.count)")) }
        case "dedupe":
            var seen = Set<String>()
            lines = lines.filter { l in
                let key = options.caseInsensitive ? l.lowercased() : l
                return seen.insert(key).inserted
            }
            meta.append(MetaRow("Duplicates removed", "\(before - lines.count)"))
        case "reverse": lines.reverse()
        case "shuffle": lines.shuffle()
        case "trim": lines = lines.map { $0.trimmingCharacters(in: .whitespaces) }
        case "removeEmpty":
            lines = lines.filter { !$0.trimmed().isEmpty }
            meta.append(MetaRow("Removed", "\(before - lines.count)"))
        case "number":
            let width = String(options.startAt + lines.count - 1).count
            lines = lines.enumerated().map { i, l in String(options.startAt + i).padding(toLength: width, withPad: " ", startingAt: 0).replacingOccurrences(of: " ", with: " ") + "  " + l }
            lines = lines.enumerated().map { i, _ in
                let n = String(options.startAt + i)
                return String(repeating: " ", count: width - n.count) + n + "  " + lines[i].drop { $0 != " " }.dropFirst(2)
            }
        case "affix": lines = lines.map { options.prefix + $0 + options.suffix }
        case "join":
            let delim = options.delimiter.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\t", with: "\t")
            return ToolOutput(text: lines.joined(separator: delim), metadata: [MetaRow("Lines joined", "\(lines.count)")])
        case "split":
            let delim = options.delimiter.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\t", with: "\t")
            guard !delim.isEmpty else { throw ToolError("Delimiter is empty") }
            lines = lines.joined(separator: "\n").components(separatedBy: delim).map { $0.trimmingCharacters(in: .whitespaces) }
        case "extract":
            let found = Self.extract(options.find, from: text)
            guard !found.isEmpty else { throw ToolError("None found in this text") }
            return ToolOutput(text: found.joined(separator: "\n"), metadata: [MetaRow("Found", "\(found.count)")])
        case "stats":
            // What is left by now, not what came in: "how many lines have error in them".
            let text = names.first == "stats" ? text : lines.joined(separator: "\n")
            let words = text.split { $0.isWhitespace || $0.isNewline }.count
            let chars = text.count
            let nonEmpty = lines.filter { !$0.trimmed().isEmpty }.count
            let unique = Set(lines).count
            let longest = lines.map(\.count).max() ?? 0
            let rows = [MetaRow("Lines", "\(names.first == "stats" ? original : lines.count)"), MetaRow("Non-empty lines", "\(nonEmpty)"), MetaRow("Unique lines", "\(unique)"),
                        MetaRow("Words", "\(words)"), MetaRow("Characters", "\(chars)"), MetaRow("Bytes (UTF-8)", "\(names.first == "stats" ? input.byteCount : text.utf8.count)"),
                        MetaRow("Longest line", "\(longest) chars")]
            return ToolOutput(text: "", metadata: rows)
        default: break
        }
        }
        if let top { lines.insert(top, at: 0) }
        meta.insert(MetaRow(list == nil ? "Lines" : "Items", "\(original) → \(lines.count)"), at: 0)
        return ToolOutput(text: list?.joined(lines) ?? lines.joined(separator: "\n"), metadata: meta)
    }

    /// What can be done to the items of a line without spreading them out first.
    private static let onAList: Set<String> = ["sort", "dedupe", "reverse", "shuffle", "affix", "upper", "lower", "title", "sentence", "trim", "keep", "drop", "first", "last", "skip", "skipLast"]

    private static func test(_ o: Options) throws -> (String) -> Bool {
        let match = o.match, how: String.CompareOptions = o.caseInsensitive ? .caseInsensitive : []
        switch o.how {
        case "starts": return { $0.trimmed().range(of: match, options: how.union(.anchored)) != nil }
        case "ends": return { $0.trimmed().range(of: match, options: how.union([.anchored, .backwards])) != nil }
        case "is": return { $0.trimmed().compare(match, options: how) == .orderedSame }
        case "over", "under", "longer", "shorter":
            guard let limit = DataPick.number(match) else { throw ToolError("“\(match)” is not a number") }
            switch o.how {
            case "over": return { leadingNumber($0).map { $0 > limit } ?? false }
            case "under": return { leadingNumber($0).map { $0 < limit } ?? false }
            case "longer": return { ExactNumber("\($0.count)")! > limit }
            default: return { ExactNumber("\($0.count)")! < limit }
            }
        default: return { $0.range(of: match, options: how) != nil }
        }
    }

    /// Every link, address, number or UUID in a text, once each, in the order they come.
    static func extract(_ kind: String, from text: String) -> [String] {
        let pattern = switch kind {
        case "emails": "[A-Za-z0-9._%+-]+@[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?(?:\\.[A-Za-z0-9-]+)*\\.[A-Za-z]{2,}"
        case "ips": "(?<![\\d.])(?:(?:25[0-5]|2[0-4]\\d|1?\\d?\\d)\\.){3}(?:25[0-5]|2[0-4]\\d|1?\\d?\\d)(?![\\d]|\\.\\d)"
        case "numbers": "(?<![\\w.])-?\\d+(?:,\\d{3})*(?:\\.\\d+)?(?![\\w]|\\.\\d)"
        case "uuids": "(?i)(?<![0-9a-f-])[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}(?![0-9a-f-])"
        default: "(?i)\\b(?:https?|ftp|wss?)://[^\\s<>\"'`\\\\]+"
        }
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var seen = Set<String>(), out: [String] = []
        for m in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let r = Range(m.range, in: text) else { continue }
            var s = String(text[r])
            // The full stop after a link, and the bracket around it, belong to the sentence.
            if kind == "urls" { while let last = s.last, ".,;:!?".contains(last) || last == ")" && !s.contains("(") || last == "]" && !s.contains("[") { s.removeLast() } }
            if seen.insert(s).inserted { out.append(s) }
        }
        return out
    }

    static func leadingNumber(_ s: String) -> ExactNumber? {
        guard let r = s.range(of: "-?(\\d{1,3}(,\\d{3})+(?![\\d,])|\\d+)(\\.\\d+)?", options: .regularExpression) else { return nil }
        return ExactNumber(s[r].replacingOccurrences(of: ",", with: ""))
    }
}
