import Foundation

/// Tells a document that is still being typed from one with a mistake in it.
extension SmartBox {

    /// What is still to come when `text` is a sound beginning of a JSON or XML document that has not reached its end:
    /// the marks that would close it ("\"}]", "</a>"). Nil when it is complete, wrong, or something else altogether.
    ///
    /// JSON is read leniently (bare and single-quoted keys count), because the question is only whether to wait.
    public static func stillToClose(_ text: String) -> String? {
        let bytes = Array(text.utf8.prefix(100_001))
        guard bytes.count <= 100_000, let first = bytes.first(where: { !isSpace($0) }) else { return nil }
        switch first {
        case UInt8(ascii: "{"), UInt8(ascii: "["): return openJSON(bytes)
        case UInt8(ascii: "<"): return openMarkup(text)
        default: return nil
        }
    }

    private static func isSpace(_ b: UInt8) -> Bool { b == 32 || b == 9 || b == 10 || b == 13 }
    private static func isWordByte(_ b: UInt8) -> Bool {
        (48...57).contains(b) || (65...90).contains(b) || (97...122).contains(b) || b == 95 || b == 36 || b >= 128
    }

    private static func openJSON(_ s: [UInt8]) -> String? {
        /// What may come next.
        enum Wanted { case value, valueOrEnd, key, keyOrEnd, colon, commaOrEnd }
        var open: [UInt8] = []          // the closing brackets still to come, innermost last
        var wanted = Wanted.value
        var i = 0
        func rest(_ closing: String = "") -> String { closing + String(decoding: open.reversed(), as: UTF8.self) }

        while i < s.count {
            let b = s[i]
            if isSpace(b) { i += 1; continue }
            switch wanted {
            case .value, .valueOrEnd:
                switch b {
                case UInt8(ascii: "{"): open.append(UInt8(ascii: "}")); wanted = .keyOrEnd; i += 1
                case UInt8(ascii: "["): open.append(UInt8(ascii: "]")); wanted = .valueOrEnd; i += 1
                case UInt8(ascii: "]") where wanted == .valueOrEnd: open.removeLast(); wanted = .commaOrEnd; i += 1
                case UInt8(ascii: "\""), UInt8(ascii: "'"):
                    guard let end = endOfString(s, i) else { return rest(String(UnicodeScalar(b))) }
                    i = end; wanted = .commaOrEnd
                case UInt8(ascii: "-"), 48...57:
                    while i < s.count, isWordByte(s[i]) || s[i] == UInt8(ascii: ".") || s[i] == UInt8(ascii: "-") || s[i] == UInt8(ascii: "+") { i += 1 }
                    wanted = .commaOrEnd
                default:
                    var word = ""
                    while i < s.count, isWordByte(s[i]) { word.unicodeScalars.append(UnicodeScalar(s[i])); i += 1 }
                    guard !word.isEmpty else { return nil }
                    let known = ["true", "false", "null"]
                    guard known.contains(word) || (i == s.count && known.contains { $0.hasPrefix(word) }) else { return nil }
                    wanted = .commaOrEnd
                }
            case .key, .keyOrEnd:
                if b == UInt8(ascii: "}"), wanted == .keyOrEnd { open.removeLast(); wanted = .commaOrEnd; i += 1; continue }
                if b == UInt8(ascii: "\"") || b == UInt8(ascii: "'") {
                    guard let end = endOfString(s, i) else { return rest(String(UnicodeScalar(b))) }
                    i = end
                } else {
                    let start = i
                    while i < s.count, isWordByte(s[i]) { i += 1 }
                    guard i > start else { return nil }
                }
                wanted = .colon
            case .colon:
                guard b == UInt8(ascii: ":") else { return nil }
                wanted = .value; i += 1
            case .commaOrEnd:
                guard let end = open.last else { return nil }        // something after the end: a mistake
                if b == end { open.removeLast() } else if b == UInt8(ascii: ",") { wanted = end == UInt8(ascii: "}") ? .key : .value } else { return nil }
                i += 1
            }
        }
        return open.isEmpty ? nil : rest()
    }

    /// Just past the closing quote. Nil when the text ends first, or the line does (no string goes over a line end, so
    /// that one is open too).
    private static func endOfString(_ s: [UInt8], _ start: Int) -> Int? {
        var i = start + 1
        while i < s.count {
            if s[i] == UInt8(ascii: "\\") { i += 2; continue }
            if s[i] == s[start] { return i + 1 }
            i += 1
        }
        return nil
    }

    private static let voidTags: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr", "!doctype"]

    private static func openMarkup(_ text: String) -> String? {
        var open: [String] = []
        var rest = text[...]
        var hasTag = false
        while let at = rest.firstIndex(of: "<") {
            rest = rest[at...]
            let ends = rest.hasPrefix("<!--") ? "-->" : rest.hasPrefix("<![CDATA[") ? "]]>" : rest.hasPrefix("<?") ? "?>" : ">"
            guard let end = rest.range(of: ends) else {
                // The tag itself is being typed. "a < b" is not one.
                guard let next = rest.dropFirst().first else { return ">" }
                return next.isLetter || "/!?".contains(next) ? ">" : nil
            }
            let tag = rest[rest.index(after: at)..<end.lowerBound]
            rest = rest[end.upperBound...]
            if ends != ">" { continue }
            let isEnd = tag.hasPrefix("/")
            let name = String(tag.drop { $0 == "/" }.prefix { !$0.isWhitespace && $0 != "/" })
            guard let first = name.first, first.isLetter || first == "_" || first == "!" else { return nil }
            hasTag = true
            if isEnd {
                guard open.last == name else { return nil }
                open.removeLast()
                if open.isEmpty, !rest.allSatisfy(\.isWhitespace), !rest.contains("<") { return nil }
            } else if !tag.hasSuffix("/"), !voidTags.contains(name.lowercased()) { open.append(name) }
        }
        return hasTag && !open.isEmpty ? open.reversed().map { "</\($0)>" }.joined() : nil
    }
}
