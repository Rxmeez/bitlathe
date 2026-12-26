import Foundation
import BitlatheCore

/// Parsers speak to the people who wrote them ("Parse error at token: «EOF»"). This says the same to whoever has the
/// text in front of them. Anything not listed keeps the parser's own words.
enum PlainErrors {
    private typealias Rule = (pattern: String, message: String, hint: String?)

    /// The first rule that fits, with its $1, $2… filled in.
    private static func apply(_ rules: [Rule], to raw: String) -> (message: String, hint: String?)? {
        let whole = NSRange(raw.startIndex..., in: raw)
        for rule in rules {
            guard let re = try? NSRegularExpression(pattern: rule.pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]),
                  let m = re.firstMatch(in: raw, range: whole) else { continue }
            func fill(_ s: String) -> String { re.replacementString(for: m, in: raw, offset: 0, template: s) }
            return (fill(rule.message), rule.hint.map(fill))
        }
        return nil
    }

    private static func numbers(_ pattern: String, in s: String) -> [Int]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive), let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (1..<m.numberOfRanges).compactMap { Range(m.range(at: $0), in: s).flatMap { Int(s[$0]) } }
    }

    // MARK: SQL

    static func sql(_ e: ToolError) -> ToolError {
        let raw = e.message
        let place = numbers("line (\\d+) column (\\d+)", in: raw) ?? []
        let dialect = "If it is right for your database, choose that under Dialect"
        let plain = apply([
            ("at token: «EOF»", "The SQL stops before it is finished", "A closing bracket or END is missing"),
            ("at token: \\)", "This closing bracket has no opening one", nil),
            ("at token: (.+?) at line", "“$1” does not fit here", dialect),
            ("Unexpected \"(['\"`]).*\" at line", "This quote is never closed", nil),
            ("Unexpected \"(.{1,40}?)\\s*\" at line", "“$1” is not standard SQL", dialect),
            ("Unexpected \"", "This is not standard SQL", dialect),
        ], to: raw)
        return ToolError(plain?.message ?? raw, line: place.first ?? e.line, column: place.count > 1 ? place[1] : e.column, hint: plain?.hint ?? e.hint)
    }

    // MARK: XML

    static func xml(_ raw: String, text: String) -> ToolError {
        let first = raw.split(whereSeparator: \.isLineBreak).first.map(String.init) ?? ""
        let line = numbers("^Line (\\d+):", in: first)?.first
        let cutOff = first.contains("Extra content at the end") || first.contains("expected '>'")
        if cutOff, let open = unclosedTag(in: text) {
            return ToolError("<\(open.name)> is never closed", line: open.line, hint: "Add </\(open.name)> where it ends")
        }
        let plain = apply([
            ("tag mismatch: (\\S+) line (\\d+) and (\\S+)", "<$1> is not closed before </$3>", "It was opened on line $2"),
            ("AttValue|attributes construct", "An attribute's value has to be in quotes", "Write it as name=\"value\""),
            ("Specification mandates value for attribute (\\S+)", "The attribute “$1” has no value", "XML wants one, as in $1=\"$1\""),
            ("Entity '(.+?)' not defined", "“&$1;” is not known in XML", "XML has &amp; &lt; &gt; &quot; and &apos;. Write others as numbers, such as &#160;"),
            ("EntityRef", "A bare & is not allowed", "Write it as &amp;"),
            ("Document is empty|zero length", "This does not start like XML", "XML starts with a tag, such as <note>"),
            ("Extra content at the end", "There is more after the outermost element ends", "XML has one element around everything else"),
            ("Attribute (\\S+) redefined", "The attribute “$1” is there twice", nil),
            ("Unescaped '<' not allowed in attributes", "A < inside an attribute's value", "The quote before it may never be closed. A real < is written &lt;"),
            ("Namespace prefix (\\S+) .*not defined", "The prefix “$1:” is not declared", "Add xmlns:$1=\"…\" to the outermost element"),
            ("Comment not terminated", "This comment is never closed", "Comments end with -->"),
            ("StartTag: invalid element name", "This < does not start a tag", "Write a real < as &lt;"),
            ("XML declaration allowed only at the start", "The <?xml …?> line has to come first", "There is something before it, perhaps a space"),
        ], to: first)
        let own = first.replacingOccurrences(of: "^Line \\d+:\\s*", with: "", options: .regularExpression)
        return ToolError(plain?.message ?? (own.isEmpty ? "This is not valid XML" : own), line: line, hint: plain?.hint)
    }

    /// The innermost element that is opened and never closed.
    static func unclosedTag(in text: String) -> (name: String, line: Int)? {
        let pattern = "<!--.*?-->|<!\\[CDATA\\[.*?\\]\\]>|<\\?.*?\\?>|<(/?)([A-Za-z_][\\w:.-]*)(?:\"[^\"]*\"|'[^']*'|[^>\"'/]|/(?!>))*(/?)>"
        guard let re = try? NSRegularExpression(pattern: pattern, options: .dotMatchesLineSeparators) else { return nil }
        let ns = text as NSString
        var open: [(name: String, at: Int)] = []
        re.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m, m.range(at: 2).location != NSNotFound else { return }
            let name = ns.substring(with: m.range(at: 2))
            if m.range(at: 1).length > 0 { if open.last?.name == name { open.removeLast() } } else if m.range(at: 3).length == 0 { open.append((name, m.range.location)) }
        }
        return open.last.map { ($0.name, ns.substring(to: $0.at).lineCount) }
    }

    // MARK: YAML

    static func yaml(_ problem: String, context: String?, line: Int?, column: Int?) -> ToolError {
        let raw = [problem, context].compactMap { $0 }.joined(separator: " | ")
        let plain = apply([
            ("undefined alias", "This alias points at nothing", "An alias such as *name needs &name earlier in the file"),
            ("mapping values are not allowed", "There is a colon here that does not fit", "Check the indentation, and put quotes around text that has “: ” in it"),
            ("cannot start any token.*", "This character cannot start a value", "Indent with spaces rather than tabs, and put quotes around text that starts with @, % or `"),
            ("expected ',' or '\\]'", "This list is never closed", "A ] or a comma is missing before here"),
            ("expected ',' or '\\}'", "This { is never closed", "A } or a comma is missing before here"),
            ("expected '-' indicator", "This line does not belong to the list above it", "Items of a list all start with - at the same indentation"),
            ("expected key", "This line does not line up with the ones above it", "Keys that belong together have the same indentation"),
            ("unexpected end of stream.*quoted|quoted scalar.*unexpected end", "This quote is never closed", nil),
            ("unknown escape character", "This escape does not exist", "In double quotes a backslash is written \\\\\\\\. Single quotes leave it alone"),
            ("could not find expected ':'", "This line has no colon", "A key is written “key: value”"),
            ("block scalar", "Nothing but a comment may follow | or >", "Start the text on the next line"),
            ("found a tab character|tab character", "There is a tab in the indentation", "YAML is indented with spaces"),
            ("found undefined tag handle", "This tag is not declared", nil),
        ], to: raw)
        return ToolError(plain?.message ?? problem.capitalizedFirst(), line: line, column: column, hint: plain?.hint)
    }

    // MARK: TOML

    static func toml(_ raw: String, line: Int?, column: Int?) -> ToolError {
        let plain = apply([
            ("cannot redefine existing table '(.+?)'", "The table [$1] is there twice", "Put its keys together under one heading"),
            ("cannot redefine existing \\S+(?: \\S+)? '(.+?)'", "“$1” is set twice", nil),
            ("could not determine value type", "This is not a value TOML knows", "Text needs quotes, as in name = \"value\""),
            ("table header: expected '\\]'", "This table's name is never closed", "A heading is written [name]"),
            ("parsing (?:\\S+ )?string: encountered end-of-file|expected '\"|string.*line", "This quote is never closed", nil),
            ("parsing array: encountered end-of-file", "This list is never closed", "A ] is missing"),
            ("inline table: encountered end-of-file", "This { is never closed", "A } is missing"),
            ("key-value pair: encountered end-of-file|expected a value|key-value pair: expected '='", "This key has no value", "A line is written name = value"),
            ("leading zeroes are prohibited", "Numbers cannot start with 0", "Put quotes around it to keep the zeros"),
        ], to: raw)
        let own = raw.replacingOccurrences(of: "^Error while parsing [^:]*: ", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\s*\\(at line \\d+, column \\d+\\)", with: "", options: .regularExpression).capitalizedFirst()
        return ToolError(plain?.message ?? own, line: line, column: column, hint: plain?.hint)
    }

    // MARK: CSS, HTML, JavaScript, GraphQL

    /// Prettier and Terser. The language decides what a closing bracket is called.
    static func web(_ e: ToolError, language: CodeLanguage) -> ToolError {
        // PostCSS errors come with the error's class stuck to their front ("CssUnclosed block").
        let raw = e.message.replacingOccurrences(of: "^Css(?=[A-Z])|^Syntax ?Error: ", with: "", options: .regularExpression)
        let plain = apply([
            ("^Unclosed block", "This rule is never closed", "A } is missing"),
            ("^Unclosed (string|quote)", "This quote is never closed", nil),
            ("^Unclosed comment", "This comment is never closed", "Comments end with */"),
            ("^Unclosed bracket", "This bracket is never closed", nil),
            ("^Unexpected \\}", "This } has no opening {", nil),
            ("^Unknown word (\\S+)", "“$1” does not fit here", "A { or a : may be missing"),
            ("^Unknown word", "This does not fit here", "A { or a : may be missing"),
            ("^Unexpected closing tag \"(.+?)\"", "</$1> closes nothing", "Its opening tag is missing, or another tag closed it already"),
            ("^Unclosed element \"(.+?)\"", "<$1> is never closed", nil),
            ("found <EOF>", "The query stops before it is finished", "A closing } may be missing"),
            ("^Expected (.+?), found (.+?)\\.?$", "$2 does not fit here", "$1 was expected"),
            ("^Unexpected token: eof|^Unexpected end of (input|file)|^'\\}' expected", "The code stops before it is finished", "A closing bracket may be missing"),
            ("^Unexpected token: \\w+ \\((.+)\\)", "“$1” does not fit here", nil),
            ("^Unexpected token$", "This does not fit here", "A bracket, comma or value may be missing just before it"),
            ("^Unterminated (string|template)", "This quote is never closed", nil),
            ("^Missing semicolon", "Two statements run together here", "A ; or an operator may be missing"),
            ("^Type expected", "A type is missing here", nil),
        ], to: raw)
        return ToolError(plain?.message ?? raw, line: e.line, column: e.column, hint: plain?.hint ?? e.hint)
    }
}
