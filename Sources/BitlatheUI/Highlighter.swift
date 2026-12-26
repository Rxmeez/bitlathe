import AppKit
import BitlatheCore

/// Regex-based syntax highlighter. Fast enough for the outputs tools produce; above 512 KB the editor asks only for the
/// part that is on screen (`whole`, `runs`).
public struct Highlighter: Sendable {
    public enum Token: UInt8, Sendable, CaseIterable { case keyword = 1, string, number, comment, key, punctuation, tag, attribute, error, warning }

    struct Rule: Sendable {
        let regex: NSRegularExpression
        let token: Token
        let group: Int
    }

    public static let sizeLimit = 512 * 1024

    nonisolated(unsafe) private static var cache: [CodeLanguage: [Rule]] = [:]
    private static let lock = NSLock()

    static func rules(for language: CodeLanguage) -> [Rule] {
        lock.lock(); defer { lock.unlock() }
        if let r = cache[language] { return r }
        let r = buildRules(language)
        cache[language] = r
        return r
    }

    private static func rule(_ pattern: String, _ token: Token, group: Int = 0, options: NSRegularExpression.Options = []) -> Rule? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        return Rule(regex: re, token: token, group: group)
    }

    private static let cKeywords = "\\b(?:abstract|as|async|await|break|case|catch|class|const|continue|def|default|defer|do|else|elif|enum|export|extends|extension|false|final|finally|fn|for|from|func|function|guard|if|impl|import|in|init|interface|internal|is|let|match|mut|new|nil|None|not|null|or|and|override|package|private|protected|protocol|pub|public|return|self|Self|static|struct|super|switch|this|throw|throws|trait|true|try|type|typealias|undefined|use|var|val|where|while|yield)\\b"

    /// The types a language comes with and writes in small letters. They have the colour of every other type.
    private static func builtInTypes(_ language: CodeLanguage) -> String? {
        switch language {
        // A name can be one of these too: "number: 1", "let object", "row.string".
        case .typescript: "(?<!\\.|let |const |var )\\b(?:string|number|boolean|unknown|any|never|object|bigint|symbol|void)\\b(?!\\s*\\??:|\\s*[.(])"
        case .go: "(?<!\\.)\\b(?:string|bool|byte|rune|error|any|u?int(?:8|16|32|64)?|uintptr|float(?:32|64)|complex(?:64|128))\\b(?!\\s*:)"
        case .rust: "\\b(?:[iu](?:8|16|32|64|128|size)|f32|f64|bool|char|str)\\b(?!\\s*:(?!:))"
        case .c: "\\b(?:void|int|long|short|char|float|double|bool|signed|unsigned|auto|\\w+_t)\\b"
        case .csharp: "\\b(?:void|string|object|bool|char|decimal|double|float|s?byte|n?u?int|u?long|u?short|dynamic)\\b"
        case .java: "\\b(?:void|int|long|short|byte|char|float|double|boolean)\\b"
        case .php: "(?<![$>:\\w])(?:string|int|float|bool|array|mixed|void|object|iterable|callable)\\b(?!\\s*\\()"
        case .python: "(?<!\\.)\\b(?:str|int|float|bool|bytes|complex|dict|list|tuple|set|frozenset|object)\\b"
        default: nil
        }
    }

    /// Strings that ordinary ones do not cover: raw ones, those over several lines, those with a word at each end. They
    /// come first, so that a quote inside does not end them. A group that remembers how one began has a name.
    private static func longStrings(_ language: CodeLanguage) -> [String] {
        let three = "\"\"\"[\\s\\S]*?\"\"\""
        switch language {
        case .swift: return ["(?<many>#+)\"\"\"[\\s\\S]*?\"\"\"\\k<many>", "(?<one>#+)\"[^\\n]*?\"\\k<one>", three]
        case .rust: return ["\\bb?r(?<raw>#*)\"[\\s\\S]*?\"\\k<raw>", "\\bb?\"(?:[^\"\\\\]|\\\\[\\s\\S])*\""]
        case .python:
            let prefix = "(?:\\b(?i:[rbfu]{1,2}))?"
            return [prefix + three, prefix + "'''[\\s\\S]*?'''", "\\b(?i:[rbfu]{1,2})(?:\"(?:[^\"\\\\\\n]|\\\\.)*\"|'(?:[^'\\\\\\n]|\\\\.)*')"]
        case .csharp: return ["\\$*" + three, "(?:\\$@|@\\$?)\"(?:[^\"]|\"\")*\"", "\\$\"(?:[^\"\\\\\\n]|\\\\.)*\""]
        case .java, .kotlin: return [three]
        case .c: return ["\\b(?:u8|[uUL])?R\"(?<end>[^()\\\\\\s]{0,16})\\([\\s\\S]*?\\)\\k<end>\""]
        case .go: return ["`[^`]*`"]
        case .javascript, .typescript: return ["`(?:[^`\\\\]|\\\\[\\s\\S])*`"]
        case .php: return ["<<<[ \\t]*['\"]?(?<word>[A-Za-z_]\\w*)['\"]?\\n[\\s\\S]*?(?<=\\n)[ \\t]*\\k<word>\\b"]
        case .ruby: return ["<<[~-]?['\"]?(?<word>[A-Z_]\\w*)['\"]?[^\\n]*\\n[\\s\\S]*?(?<=\\n)[ \\t]*\\k<word>\\b", "`(?:[^`\\\\]|\\\\.)*`"]
        default: return []
        }
    }

    private static func buildRules(_ language: CodeLanguage) -> [Rule] {
        var out: [Rule?] = []
        switch language {
        case .json:
            out = [
                rule("\"(?:[^\"\\\\]|\\\\.)*\"\\s*(?=:)", .key),
                // Later rules paint over earlier ones, so a string must not claim the keys, nor a number the digits in a string.
                rule("\"(?:[^\"\\\\]|\\\\.)*\"\\s*:|(\"(?:[^\"\\\\]|\\\\.)*\")", .string, group: 1),
                rule("\"(?:[^\"\\\\]|\\\\.)*\"|(-?\\b\\d+(?:\\.\\d+)?(?:[eE][+-]?\\d+)?\\b)", .number, group: 1),
                rule("\"(?:[^\"\\\\]|\\\\.)*\"|(\\b(?:true|false|null)\\b)", .keyword, group: 1),
                rule("\"(?:[^\"\\\\]|\\\\.)*\"|([{}\\[\\]:,])", .punctuation, group: 1),
                rule("\"(?:[^\"\\\\]|\\\\.)*\"|(//[^\\n]*|/\\*[\\s\\S]*?\\*/)", .comment, group: 1),
            ]
        case .yaml:
            out = [
                rule("^\\s*-?\\s*[A-Za-z0-9_.\\-\"' ]+?(?=\\s*:(?:\\s|$))", .key, options: .anchorsMatchLines),
                rule("\"(?:[^\"\\\\]|\\\\.)*\"|'(?:[^']|'')*'", .string),
                // A number is a whole value: "User 1" and "0 3 * * *" are text.
                rule("(?<=[:,-] |\\[)-?\\d+(?:\\.\\d+)?(?=\\s*(?:[,\\]#]|$))", .number, options: .anchorsMatchLines),
                // Not inside a string, which is matched first and has nothing in group 1.
                rule("\"(?:[^\"\\\\]|\\\\.)*\"|(\\b(?:true|false|null|yes|no|~)\\b)", .keyword, group: 1),
                rule("#[^\\n]*", .comment),
                rule("^---|^\\.\\.\\.", .punctuation, options: .anchorsMatchLines),
            ]
        case .toml:
            out = [
                rule("^\\s*\\[\\[?[^\\]]+\\]\\]?", .tag, options: .anchorsMatchLines),
                rule("^\\s*[A-Za-z0-9_.\\-\"']+(?=\\s*=)", .key, options: .anchorsMatchLines),
                rule("\"\"\"[\\s\\S]*?\"\"\"|'''[\\s\\S]*?'''|\"(?:[^\"\\\\]|\\\\.)*\"|'[^']*'", .string),
                rule("\\b-?\\d[\\d_]*(?:\\.\\d+)?(?:[eE][+-]?\\d+)?\\b|\\d{4}-\\d{2}-\\d{2}[T ]?[\\d:.Z+-]*", .number),
                rule("\\b(?:true|false|inf|nan)\\b", .keyword),
                rule("#[^\\n]*", .comment),
            ]
        case .xml, .html:
            out = [
                rule("<!--[\\s\\S]*?-->", .comment),
                rule("<!\\[CDATA\\[[\\s\\S]*?\\]\\]>", .string),
                rule("</?[A-Za-z][A-Za-z0-9:._-]*|/?>|<\\?|\\?>|<!DOCTYPE", .tag),
                rule("\\b[A-Za-z_:][A-Za-z0-9:._-]*(?==)", .attribute),
                rule("\"[^\"]*\"|'[^']*'", .string),
                rule("&[a-zA-Z#0-9]+;", .number),
            ]
        case .css:
            out = [
                rule("/\\*[\\s\\S]*?\\*/", .comment),
                rule("[.#]?[A-Za-z_-][\\w-]*(?=[^{}]*\\{)", .tag),
                rule("[A-Za-z-]+(?=\\s*:)", .key),
                rule("\"[^\"]*\"|'[^']*'", .string),
                rule("#[0-9a-fA-F]{3,8}\\b|-?\\b\\d+(?:\\.\\d+)?(?:px|em|rem|%|vh|vw|s|ms|deg|pt)?\\b", .number),
                rule("!important|@[a-z-]+", .keyword),
                rule("[{};:]", .punctuation),
            ]
        case .javascript, .typescript, .swift, .go, .rust, .kotlin, .java, .csharp, .c, .php, .python, .ruby:
            let comment = switch language {
            case .python, .ruby: "#[^\\n]*"
            case .php: "//[^\\n]*|/\\*[\\s\\S]*?\\*/|#(?!\\[)[^\\n]*"
            default: "//[^\\n]*|/\\*[\\s\\S]*?\\*/"
            }
            // A quote in Rust may be a lifetime ('a), and in Swift it is only a quote.
            let single = switch language {
            case .swift: ""
            case .rust, .c, .java, .kotlin, .csharp, .go: "|'(?:[^'\\\\\\n]|\\\\[^\\n]{1,8})'"
            default: "|'(?:[^'\\\\\\n]|\\\\.)*'"
            }
            let long = longStrings(language)
            let string = (long + ["\"(?:[^\"\\\\\\n]|\\\\.)*\""]).joined(separator: "|") + single
            // The named groups in there come before the one that is wanted.
            let after = 1 + long.reduce(0) { $0 + $1.components(separatedBy: "(?<").dropFirst().filter { $0.first?.isLetter == true }.count }
            // One pass over comments and strings for each colour: a keyword in a comment is only a word, and "//" in a
            // string is an address.
            let skip = "(?:\(string)|\(comment))|"
            out = [
                rule("(?:\(string))|(\(comment))", .comment, group: after),
                rule("(?:\(comment))|(\(string))", .string, group: 1),
                rule(skip + "(" + cKeywords + (language == .c || language == .swift ? "|#[a-z]+\\b" : language == .javascript ? "|void\\b" : "") + ")", .keyword, group: after),
                rule(skip + "(\\b0x[0-9a-fA-F_]+\\b|\\b\\d[\\d_]*(?:\\.\\d+)?(?:[eE][+-]?\\d+)?[fFLuUn]?\\b)", .number, group: after),
                builtInTypes(language).flatMap { rule(skip + "(\($0))", .tag, group: after) },
                rule(skip + "(@[A-Za-z_]\\w*|\\b(?!(?:None|Self|True|False)\\b)[A-Z][A-Za-z0-9_]*\\b)", .tag, group: after),
                rule(skip + "([{}()\\[\\];,])", .punctuation, group: after),
            ]
        case .log:
            out = [
                rule("\"[^\"\\n]*\"", .string),
                rule("\\b[\\w.]+=(?=\\S)", .comment),
                rule("^[ \\t]+(?:at |File |\\.\\.\\. )[^\\n]*", .comment, options: .anchorsMatchLines),
                rule("^\\[?\\d{4}[-/]\\d{2}[-/]\\d{2}[T ]\\d{2}:\\d{2}\\S*|^[A-Z][a-z]{2} [ \\d]\\d \\d{2}:\\d{2}:\\d{2}|\\[\\d{2}/[A-Z][a-z]{2}/\\d{4}:[^\\]\\n]*\\]", .comment, options: .anchorsMatchLines),
                rule("\\b(?:INFO|NOTICE)\\b|(?i:[\\[<](?:info|notice)[\\]>])|(?i:\\b(?:level|lvl|severity)[=:]\"?(?:info|notice)\\b)", .key),
                rule("\\b(?:TRACE|DEBUG)\\b|(?i:[\\[<](?:trace|debug)[\\]>])", .comment),
                rule("\\b(?:WARN|WARNING)\\b|(?i:[\\[<](?:warn|warning)[\\]>])|(?i:\\b(?:level|lvl|severity)[=:]\"?warn(?:ing)?\\b)|\\bwarning(?=: )|(?<=\" )4\\d\\d(?= (?:\\d|-))", .warning),
                rule("\\b(?:ERROR|ERR|FATAL|CRITICAL|CRIT|SEVERE|PANIC|EMERG|ALERT)\\b|(?i:[\\[<](?:error|err|fatal|critical|crit|severe|panic|emerg|alert)[\\]>])|(?i:\\b(?:level|lvl|severity)[=:]\"?(?:error|err|fatal|critical|crit|panic)\\b)|\\b(?:error|fatal|panic)(?=: )|\\b[\\w.]+(?:Error|Exception)\\b|(?<=\" )5\\d\\d(?= (?:\\d|-))", .error),
            ]
        case .sql:
            out = [
                rule("--[^\\n]*|/\\*[\\s\\S]*?\\*/", .comment),
                rule("'(?:[^']|'')*'", .string),
                rule("\\b(?i:select|from|where|insert|into|values|update|set|delete|create|table|drop|alter|add|column|index|view|join|inner|left|right|full|outer|on|as|and|or|not|null|is|in|like|between|group|by|order|having|limit|offset|union|all|distinct|case|when|then|else|end|exists|primary|key|foreign|references|default|constraint|unique|check|with|over|partition|desc|asc|returning|begin|commit|rollback|if|int|integer|varchar|text|boolean|timestamp|date|serial|bigint|decimal|numeric|true|false|cast|count|sum|avg|min|max|coalesce)\\b", .keyword),
                rule("\\b\\d+(?:\\.\\d+)?\\b", .number),
                rule("[();,]", .punctuation),
            ]
        case .markdown:
            out = [
                rule("^#{1,6} .*$", .keyword, options: .anchorsMatchLines),
                rule("\\*\\*[^*\\n]+\\*\\*|__[^_\\n]+__", .tag),
                rule("`[^`\\n]+`|```[\\s\\S]*?```", .string),
                rule("\\[[^\\]]*\\]\\([^)]*\\)", .key),
                rule("^\\s*(?:[-*+]|\\d+\\.) ", .punctuation, options: .anchorsMatchLines),
                rule("^>.*$", .comment, options: .anchorsMatchLines),
            ]
        case .graphql:
            out = [
                rule("#[^\\n]*", .comment),
                rule("\"(?:[^\"\\\\]|\\\\.)*\"|\"\"\"[\\s\\S]*?\"\"\"", .string),
                rule("\\b(?:query|mutation|subscription|fragment|on|type|input|enum|interface|union|scalar|schema|extend|directive|implements|true|false|null)\\b", .keyword),
                rule("\\$[A-Za-z_]\\w*|@[A-Za-z_]\\w*", .attribute),
                rule("\\b[A-Z][A-Za-z0-9_]*\\b", .tag),
                rule("\\b\\d+(?:\\.\\d+)?\\b", .number),
                rule("[{}()\\[\\]:!]", .punctuation),
            ]
        case .shell:
            out = [
                rule("#[^\\n]*", .comment),
                rule("\"(?:[^\"\\\\]|\\\\.)*\"|'[^']*'", .string),
                rule("(?<=\\s|^)-{1,2}[A-Za-z][\\w-]*", .attribute, options: .anchorsMatchLines),
                rule("\\$\\{?[A-Za-z_]\\w*\\}?", .key),
                rule("^\\s*[a-z][\\w.-]*", .keyword, options: .anchorsMatchLines),
                rule("\\\\$", .punctuation, options: .anchorsMatchLines),
            ]
        case .dotenv, .properties:
            out = [
                rule("#[^\\n]*|^;[^\\n]*", .comment, options: .anchorsMatchLines),
                rule("^\\s*(?:export\\s+)?[A-Za-z_][A-Za-z0-9_.]*(?=\\s*[=:])", .key, options: .anchorsMatchLines),
                rule("\"(?:[^\"\\\\]|\\\\.)*\"|'[^']*'", .string),
                rule("[=:]", .punctuation),
            ]
        case .csv:
            out = [
                rule("\"(?:[^\"]|\"\")*\"", .string),
                rule("(?<=^|,|;|\\t)-?\\d+(?:\\.\\d+)?(?=,|;|\\t|$)", .number, options: .anchorsMatchLines),
                rule("[,;\\t]", .punctuation),
            ]
        case .diff:
            out = [
                rule("^\\+.*$", .string, options: .anchorsMatchLines),
                rule("^-.*$", .tag, options: .anchorsMatchLines),
                rule("^@@.*@@.*$", .key, options: .anchorsMatchLines),
                rule("^(?:diff|index|---|\\+\\+\\+) .*$", .comment, options: .anchorsMatchLines),
            ]
        case .hex:
            out = [
                rule("^[0-9a-fA-F]{8}", .comment, options: .anchorsMatchLines),
                rule("\\|.*\\|$", .string, options: .anchorsMatchLines),
            ]
        case .regex:
            out = [
                rule("\\\\[dDwWsSbB.]|\\\\[0-9]", .keyword),
                rule("\\[(?:[^\\]\\\\]|\\\\.)*\\]", .string),
                rule("[()|]", .tag),
                rule("[*+?]\\??|\\{\\d+(?:,\\d*)?\\}", .number),
                rule("\\^|\\$", .attribute),
            ]
        case .plain:
            out = []
        }
        return out.compactMap { $0 }
    }

    /// Applies colours to the attributed string in place (foreground colour only).
    public static func highlight(_ storage: NSMutableAttributedString, language: CodeLanguage, colors: EditorTheme.Colors, range: NSRange? = nil) {
        let full = range ?? NSRange(location: 0, length: storage.length)
        // Above the size limit (or for plain text) one base-colour run is all the work we do: no per-token
        // attribute runs, no regex passes, no `storage.string` copy. This keeps a 10 MB output instant.
        if storage.length > sizeLimit || language == .plain {
            storage.addAttribute(.foregroundColor, value: NSColor(hex: colors.text), range: full)
            return
        }
        storage.removeAttribute(.foregroundColor, range: full)
        storage.addAttribute(.foregroundColor, value: NSColor(hex: colors.text), range: full)
        // Applying colour runs in ascending order: calling addAttribute once per regex match in match order is quadratic
        // in the number of attribute runs.
        let map = tokens(in: storage.string, language: language, range: full)
        let colorsByToken = Dictionary(uniqueKeysWithValues: Token.allCases.map { ($0.rawValue, NSColor(hex: Self.color(for: $0, colors))) })
        var runStart = 0
        var current = map.first ?? 0
        for k in 1...max(map.count, 1) {
            let tag = k < map.count ? map[k] : UInt8.max
            if tag != current {
                if let color = colorsByToken[current], runStart < map.count {
                    storage.addAttribute(.foregroundColor, value: color, range: NSRange(location: full.location + runStart, length: k - runStart))
                }
                runStart = k
                current = tag
            }
        }
    }

    /// Stretches of one colour, in order. Plain text between them is left out.
    static func runs(in string: String, language: CodeLanguage) -> [(range: Range<Int>, token: Token)] {
        let map = tokens(in: string, language: language)
        var out: [(range: Range<Int>, token: Token)] = [], start = 0
        for k in 0..<map.count where k + 1 == map.count || map[k + 1] != map[k] {
            if let token = Token(rawValue: map[k]) { out.append((start..<k + 1, token)) }
            start = k + 1
        }
        return out
    }

    /// The same part of the text from the start of a line to the end of one, so that nothing is cut in two. A line may be
    /// the whole document (minified JSON); then it starts at the nearest place that is not inside a string.
    static func whole(_ part: NSRange, in text: NSString, language: CodeLanguage) -> NSRange {
        let longest = 16 * 1024
        let lines = text.lineRange(for: part)
        var start = lines.location
        if part.location - start > longest {
            let from = part.location - longest / 4
            let lineStart = start
            var inString = false
            start = from
            if language == .json {
                UnitScan.positions(of: 0x22, in: text, range: NSRange(location: lineStart, length: part.location - lineStart)) { at in
                    if at >= from, !inString { return false }
                    var slashes = 0
                    while at - slashes > lineStart, text.character(at: at - slashes - 1) == 0x5C { slashes += 1 }
                    if !inString || slashes.isMultiple(of: 2) { inString.toggle() }
                    // The first place past the mark that is not in a string.
                    if at >= from, !inString { start = at + 1 }
                    return at < from || inString
                }
            }
        }
        let end = min(NSMaxRange(lines), NSMaxRange(part) + longest / 4)
        return NSRange(location: start, length: max(0, end - start))
    }

    /// The token at each UTF-16 unit of `range`, as `Token.rawValue`; 0 is plain text. Later rules paint over earlier ones.
    public static func tokens(in string: String, language: CodeLanguage, range: NSRange? = nil) -> [UInt8] {
        let full = range ?? NSRange(location: 0, length: string.utf16.count)
        var map = [UInt8](repeating: 0, count: full.length)
        for r in rules(for: language) {
            r.regex.enumerateMatches(in: string, options: [], range: full) { m, _, _ in
                guard let m else { return }
                let mr = m.range(at: r.group)
                guard mr.location != NSNotFound, mr.length > 0 else { return }
                let lo = mr.location - full.location
                for k in lo..<min(lo + mr.length, map.count) { map[k] = r.token.rawValue }
            }
        }
        return map
    }

    public static func color(for token: Token, _ c: EditorTheme.Colors) -> UInt32 {
        switch token {
        case .keyword: c.keyword
        case .string: c.string
        case .number: c.number
        case .comment: c.comment
        case .key: c.key
        case .punctuation: c.punctuation
        case .tag: c.tag
        case .attribute: c.attribute
        case .error: c.error
        case .warning: c.warning
        }
    }
}
