import Foundation
import os

// MARK: - What text looks like, beyond what a tool can open
//
// Two uses. Detectors ask before claiming something ("is this really CSS, or a Swift struct?"), and the Smart Box says
// what an unknown paste looks like ("Stack trace") instead of only that it does not know.

public extension Detect {

    /// Only the start is examined: a language or a log gives itself away in the first lines, and it bounds the cost.
    static let shapeSample = 8 * 1024

    // MARK: Programming languages without a formatter here

    /// The name of a language Bitlathe has no formatter for ("Swift", "Python"). Nil for JavaScript, TypeScript, CSS and
    /// everything else. Every bracket language looks a little like CSS or JavaScript, so those detectors ask this first.
    static func otherLanguage(_ s: String) -> String? {
        languageCache.withLock { cache in
            // About ten detectors ask about the same text in a row.
            if let cache, cache.text == s { return cache.answer }
            let answer = findOtherLanguage(s)
            cache = (s, answer)
            return answer
        }
    }

    private static let languageCache = OSAllocatedUnfairLock<(text: String, answer: String?)?>(initialState: nil)

    private static func findOtherLanguage(_ text: String) -> String? {
        guard text.hasNewline || text.contains("{") || text.contains("(") || text.hasPrefix("#") else { return nil }
        let s = String(text.prefix(shapeSample))
        func has(_ p: String) -> Bool { matches(p, s) }
        if s.hasPrefix("#!") { return has("^#![^\\n]*python") ? "Python" : has("^#![^\\n]*(node|deno|bun)") ? nil : has("^#![^\\n]*ruby") ? "Ruby" : "Shell script" }
        if s.hasPrefix("<?php") { return "PHP" }
        if s.hasPrefix("<") { return nil }
        if has("(?m)^[ \\t]*#include[ \\t]*[<\"]|\\bint main[ \\t]*\\(") { return "C" }
        // Said only in Swift. Asked early, because generics and semicolons in strings look like Rust or Java.
        if has("(?m)^import (Foundation|SwiftUI|AppKit|UIKit|Combine|Observation|XCTest|Testing|SwiftData|\\w+Kit)[ \\t]*$|^[ \\t]*guard [^\\n]+ else \\{|: some View\\b"
                + "|^[ \\t]*((public|private|internal|static|final|override|mutating) )*func \\w+(<[^>\\n]*>)?\\((_ \\w+|\\w+ \\w+|\\w+): ") { return "Swift" }
        if has("(?m)^package \\w+[ \\t]*$|^type \\w+ (struct|interface)[ \\t]*\\{|^func \\(\\w+ \\*?\\w+\\) |\\bfmt\\.[A-Z]\\w+\\(") { return "Go" }
        if has("(?m)^[ \\t]*(pub )?(fn \\w+[ \\t]*[(<]|(struct|trait|mod) \\w+[^\\n;]*\\{[ \\t]*$[^;]*,[ \\t]*$)|^[ \\t]*pub (enum|mod|use|type) |^impl\\b[^\\n]*\\{|\\blet mut \\w|\\w!\\([^\\n]*\\);|^use \\w+::|\\b(Vec|Option|Result|HashMap|Box|Arc|Rc)<[\\w&<>, ]+>|: (&str|&?[iu](8|16|32|64|128|size))\\b|\\(\\|\\w+\\| ") { return "Rust" }
        if has("(?m)^[ \\t]*(from [\\w.]+ import |(async )?def \\w+\\([^\\n]*\\)[^\\n{]*:[ \\t]*(#.*)?$|class \\w+(\\([^)\\n]*\\))?:[ \\t]*$|if __name__|(for|while|if|elif|with|try|except)\\b[^\\n{]*:[ \\t]*$)")
            // "import Foundation" alone could be Swift, and so could "return": then the rest must not look like it.
            || has("(?m)^import \\w+(\\.\\w+)*( as \\w+)?[ \\t]*$") && !has("(?m)[{;][ \\t]*$|^[ \\t]*((public|private|static|final|override) )*(let|var|func|val|fun) "),
           has("(?m)^[ \\t]*(def|class|from|for|while|if|elif|with|try|except|print|return|raise)\\b|^import [a-z_.]+[ \\t]*$") { return "Python" }
        if has("(?m)^[ \\t]*(data class \\w|(override |suspend |private )*fun [\\w<>.]+\\(|val \\w+(: [\\w<>?]+)? = )") { return "Kotlin" }
        if !has("(?m)\\bconst \\w|;[ \\t]*$"),
           has("(?m)^[ \\t]*(@\\w+(\\([^)\\n]*\\))? )*((public|private|internal|fileprivate|final|static|override|mutating|open|nonisolated) )*(func \\w+[^\\n]*\\{|(struct|class|enum|actor|extension|protocol) [\\w.]+[^\\n]*\\{|init\\()|^import [A-Z]\\w+[ \\t]*$|\\bguard let |\\bif let \\w+[ \\t]*[={]|(?m)^[ \\t]*(let|var) \\w+: \\[?[A-Z]") { return "Swift" }
        if has("(?m)^[ \\t]*(import java|package [\\w.]+;)|System\\.out\\.|public static void|^[ \\t]*(public|private|protected) (static |final |abstract )*(class|enum|record|[\\w<>\\[\\]]+) \\w+[ \\t]*[({]") { return "Java" }
        if has("(?m)^using [\\w.]+;[ \\t]*$|^namespace [\\w.]+") { return "C#" }
        if has("(?m)^[ \\t]*end[ \\t]*$"), has("(?m)^[ \\t]*(def \\w|class [A-Z]|module [A-Z]|attr_|require )|\\bdo( \\|[^|\\n]*\\|)?[ \\t]*$") { return "Ruby" }
        if has("(?m)^[ \\t]*(fi|done|esac)[ \\t]*$"), has("(?m)\\b(then|do)[ \\t]*$") { return "Shell script" }
        if has("(?m)^FROM \\S+"), has("(?m)^(RUN|COPY|ADD|CMD|WORKDIR|ENTRYPOINT|EXPOSE|ENV) ") { return "Dockerfile" }
        // YAML never indents with a tab; a Makefile always does.
        if has("(?m)^[\\w./%$()-]+:[^=\\n]*\\n\\t\\S") { return "Makefile" }
        if has("(?m)^(resource|variable|provider|module|data|output|terraform|locals)[ \\t]+(\"[^\"\\n]+\"[ \\t]*){0,2}\\{") { return "Terraform" }
        if has("(?m)^[ \\t]*(server|http|events|location [^{\\n]+|upstream [\\w.-]+)[ \\t]*\\{"), has("(?m)^[ \\t]*[a-z_]+ [^:{\\n]+;[ \\t]*$") { return "nginx" }
        if has("(?m)^syntax[ \\t]*=[ \\t]*\"proto|^[ \\t]*(message|service) \\w+[ \\t]*\\{[^}]*(= ?\\d+;|\\brpc )") { return "Protocol Buffers" }
        return nil
    }

    /// The language of a piece of code, as a title ("Swift code", "Dockerfile"). Nil where `otherLanguage` is.
    static func codeName(_ s: String) -> String? { otherLanguage(s).map(codeName(language:)) }

    public static func codeName(language: String) -> String {
        ["Shell script", "Dockerfile", "Makefile"].contains(language) ? language : language == "nginx" ? "nginx settings" : "\(language) code"
    }

    // MARK: Logs, traces, headers

    static func looksLikeStackTrace(_ text: String) -> Bool {
        let s = String(text.prefix(shapeSample))
        return matches("Traceback \\(most recent call last\\)|(?m)^[ \\t]+at [^\\n]+[:(]\\S*\\d|^[ \\t]+File \"[^\"\\n]+\", line \\d+|^goroutine \\d+ \\[|panicked at |^Exception in thread |^Caused by: ", s)
    }

    /// The start of a log line: a time, a level, or a web server's client address, with something after it.
    static let logPrefix = "(?:\\[?\\d{4}[-/]\\d{2}[-/]\\d{2}[T ]\\d{2}:\\d{2}(?::\\d{2})?\\S*[ \\t]+\\S|[A-Z][a-z]{2} [ \\d]\\d \\d{2}:\\d{2}:\\d{2} \\S|\\[?(?:TRACE|DEBUG|INFO|NOTICE|WARN|WARNING|ERROR|FATAL|CRITICAL)\\]?[: \\t]\\s*\\S|\\S+ \\S+ \\S+ \\[\\d{2}/[A-Z][a-z]{2}/\\d{4}:|(?:level|ts|time|lvl)=\\S+ \\w+=)"

    static func looksLikeLog(_ text: String) -> Bool {
        let lines = text.prefix(shapeSample).split(whereSeparator: \.isLineBreak).prefix(12)
        let hits = lines.filter { String($0.prefix(200)).range(of: "^" + logPrefix, options: .regularExpression) != nil }.count
        return hits > 0 && hits * 2 >= lines.count
    }

    /// A log whose first entry is followed by a long trace is a log all the same; a trace on its own is not.
    static func startsLikeLog(_ text: String) -> Bool {
        String(text.prefix(200)).range(of: "^" + logPrefix, options: .regularExpression) != nil
    }

    /// "Name: value" lines as HTTP (or e-mail) writes them, with or without the status line. YAML reads them too, but
    /// nobody wants headers reformatted as YAML.
    static func looksLikeHeaders(_ text: String) -> Bool {
        let head = text.prefix(shapeSample).replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")[0]
        var lines = head.split(whereSeparator: \.isLineBreak).map(String.init)
        let hasStatus = lines.first?.hasPrefix("HTTP/") == true
        if hasStatus { lines.removeFirst() }
        guard lines.count >= (hasStatus ? 1 : 2) else { return false }
        guard lines.allSatisfy({ $0.range(of: "^[A-Za-z][A-Za-z0-9-]*:[ \\t]?\\S?", options: .regularExpression) != nil }) else { return false }
        let known: Set<String> = ["host", "accept", "server", "location", "date", "cookie", "authorization", "connection", "vary", "etag", "via", "origin",
                                  "referer", "allow", "age", "expires", "pragma", "range", "upgrade", "subject", "to", "from", "cc"]
        let named = lines.filter { line in
            let name = line.prefix { $0 != ":" }
            // "to: json" in small letters is a setting; the same words with a capital head an email.
            if ["to", "from", "cc", "subject", "date", "range", "age", "location"].contains(name) { return false }
            return known.contains(name.lowercased()) || (name.contains("-") && name.first?.isUppercase == true)
        }.count
        return hasStatus || named * 2 > lines.count
    }

    /// What follows the headers of a response. With redirects followed there are several heads, one after another.
    public static func httpBody(of s: String) -> String? {
        var rest = s[...]
        while rest.hasPrefix("HTTP/"), let gap = rest.range(of: "\n\n") { rest = rest[gap.upperBound...] }
        let body = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        return rest.startIndex == s.startIndex || body.isEmpty || body.hasPrefix("HTTP/") ? nil : body
    }

    // MARK: Style sheets

    enum StyleSheet: Sendable, Equatable { case css, scss, less }

    /// Reads the text as a style sheet: selectors, then `property: value` pairs. Nil as soon as something could not be
    /// one, so `payload: {"a":1}` or a Swift struct never passes, which a single pattern cannot promise.
    /// `complete` is false when a block is still open at the end.
    static func styleSheet(_ text: String) -> (kind: StyleSheet, complete: Bool)? {
        guard text.contains("{"), text.contains(":") || text.contains("}") else { return nil }
        let s = Array(text.unicodeScalars)
        var i = 0, parens = 0, rules = 0, declarations = 0
        var blocks: [Bool] = []                 // one per open block; true for an at-rule such as @media
        var segment = String.UnicodeScalarView()
        var scss = false, less = false

        func trimmed() -> String { String(segment).trimmingCharacters(in: .whitespacesAndNewlines) }
        /// `color: red`, `--x: 1`, `$x: 1`, `@x: 1`, `@include y`, `.mixin()`.
        func declaration(_ d: String) -> Bool {
            if d.isEmpty { return true }
            if d.hasPrefix("$") { scss = true; return d.contains(":") }
            if d.hasPrefix("@") {
                let name = String(d.dropFirst().prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
                if scssRules.contains(name) { scss = true; return true }
                if cssRules.contains(name) { return true }
                if d.dropFirst(name.count + 1).first.map({ $0 == ":" || $0 == " " }) == true, d.contains(":") { less = true; return true }
                return false
            }
            if !blocks.isEmpty, wholeMatch("\\.[\\w-]+(\\([^)]*\\))?", d) { less = true; return true }
            guard !blocks.isEmpty, let colon = d.firstIndex(of: ":") else { return false }
            let name = d[..<colon].trimmingCharacters(in: .whitespaces), value = d[d.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, wholeMatch("--[\\w-]+|-?[a-z][a-z-]*", name) else { return false }
            if value.contains("$") { scss = true } else if value.contains("@"), !value.contains("\"") { less = true }
            declarations += 1
            return true
        }
        func selector(_ d: String) -> Bool {
            guard !d.isEmpty, d.count < 2000 else { return false }
            if d.hasPrefix("@") {
                let name = String(d.dropFirst().prefix { $0.isLetter || $0 == "-" })
                if scssRules.contains(name) { scss = true; return true }
                return cssRules.contains(name)
            }
            if d.contains("&") { scss = true }
            // Attribute parts and arguments may hold anything; what is left must be tags, classes, ids and combinators.
            let bare = d.replacingOccurrences(of: "\\[[^\\]]*\\]|\\([^)]*\\)", with: "", options: .regularExpression)
            guard bare.range(of: "^[\\w\\s.#:*>+~&,%\\\\-]+$", options: .regularExpression) != nil,
                  bare.range(of: ":(\\s|$)", options: .regularExpression) == nil else { return false }
            for word in bare.split(whereSeparator: { $0.isWhitespace || ",>+~".contains($0) }) {
                let tag = word.prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
                guard !tag.isEmpty else { continue }                    // starts with . # : * & or %
                if word.hasSuffix("%"), tag.allSatisfy(\.isNumber) { continue }
                guard htmlTags.contains(tag.lowercased()) || tag == "from" || tag == "to" || (tag.contains("-") && tag.first?.isLetter == true) else { return false }
            }
            // A rule inside a rule (not inside @media) is SCSS.
            if blocks.last == false { scss = true }
            return true
        }

        while i < s.count {
            let c = s[i], next = i + 1 < s.count ? s[i + 1] : "\0"
            if c == "/", next == "*" {
                i += 2
                while i + 1 < s.count, !(s[i] == "*" && s[i + 1] == "/") { i += 1 }
                i += 2; continue
            }
            if c == "/", next == "/", parens == 0 {
                while i < s.count, s[i] != "\n" { i += 1 }
                scss = true; continue
            }
            if c == "\"" || c == "'" {
                segment.append(c); i += 1
                while i < s.count, s[i] != c { if s[i] == "\\" { i += 1 }; if s[min(i, s.count - 1)] == "\n" { return nil }; i += 1 }
                segment.append(c); i += 1; continue
            }
            if c == "#", next == "{" {
                scss = true
                while i < s.count, s[i] != "}" { i += 1 }
                segment.append(contentsOf: "x".unicodeScalars); i += 1; continue
            }
            switch c {
            case "(": parens += 1; segment.append(c)
            case ")": parens = max(0, parens - 1); segment.append(c)
            case "{" where parens == 0:
                let d = trimmed()
                guard selector(d) else { return nil }
                blocks.append(d.hasPrefix("@")); rules += 1; segment = .init()
            case "}" where parens == 0:
                guard !blocks.isEmpty, declaration(trimmed()) else { return nil }
                blocks.removeLast(); segment = .init()
            case ";" where parens == 0:
                guard declaration(trimmed()) else { return nil }
                segment = .init()
            default: segment.append(c)
            }
            i += 1
        }
        // A long document arrives cut off, so its last piece may be half a rule.
        let truncated = text.utf8.count >= DetectionEngine.sampleLimit - 4
        guard rules > 0, declarations > 0 || scss || (rules > 0 && blocks.isEmpty && s.last == "}"), truncated || trimmed().isEmpty || !blocks.isEmpty else { return nil }
        return (less ? .less : scss ? .scss : .css, blocks.isEmpty || truncated)
    }

    private static let cssRules: Set<String> = ["media", "supports", "font-face", "keyframes", "-webkit-keyframes", "-moz-keyframes", "layer", "container", "page",
                                                "property", "import", "charset", "namespace", "tailwind", "apply", "starting-style", "scope", "theme", "utility"]
    private static let scssRules: Set<String> = ["mixin", "include", "function", "if", "else", "each", "for", "while", "use", "forward", "extend", "return", "content"]
    static let htmlTags: Set<String> = Set("""
        a abbr address area article aside audio b base bdi bdo blockquote body br button canvas caption cite code col colgroup data datalist dd del details dfn dialog \
        div dl dt em embed fieldset figcaption figure footer form h1 h2 h3 h4 h5 h6 head header hgroup hr html i iframe img input ins kbd label legend li link main map \
        mark menu meta meter nav noscript object ol optgroup option output p param picture pre progress q rp rt ruby s samp script search section select slot small source \
        span strong style sub summary sup svg table tbody td template textarea tfoot th thead time title tr track u ul var video wbr path circle rect g line text \
        polygon center font tt
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    // MARK: Markup

    /// Well-formed XML, by the system parser (which fetches nothing). Documents that define entities are not expanded.
    static func parsesAsXML(_ s: String) -> Bool {
        guard s.hasPrefix("<"), s.utf8.count < DetectionEngine.sampleLimit - 4, !s.contains("<!ENTITY") else { return false }
        let parser = XMLParser(data: Data(s.utf8))
        parser.shouldResolveExternalEntities = false
        return parser.parse()
    }

    /// Tags written as JavaScript: `onClick={…}`, `className=`, `<Button`.
    static func looksLikeJSX(_ s: String) -> Bool {
        matches("<[A-Za-z][\\w.]*(\\s[^<>]*)?\\s[\\w-]+=\\{|\\sclassName=[\"{]|^<>|<[A-Z]\\w*[^<>]*>\\s*\\{", String(s.prefix(shapeSample)))
    }

    // MARK: One-line things people paste that no tool opens

    /// A plain noun for text that is recognisable but not something a tool reads ("File path", "Stack trace").
    /// Nil: just words.
    static func shape(_ raw: String) -> Shape? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        let head = String(s.prefix(shapeSample))
        if !head.hasNewline, head.count <= 300 {
            if wholeMatch("-?(\\d+|\\d{1,3}([, ]\\d{3})+)(\\.\\d+)?|-?\\.\\d+", head) { return .number }
            if wholeMatch("[-+]?[$€£¥₹]\\s?\\d[\\d,.]*\\s?[kKmMbB]?|\\d[\\d,.]*\\s?([$€£¥₹]|USD|EUR|GBP|JPY)", head) { return .money }
            if wholeMatch("-?\\d+([.,]\\d+)?\\s?%", head) { return .percentage }
            if wholeMatch("([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}|([0-9A-Fa-f]{4}\\.){2}[0-9A-Fa-f]{4}", head) { return .macAddress }
            if let digest = digest(head) { return digest }
            if wholeMatch(emailPattern, head) { return .email }
            if wholeMatch("\\+?\\(?\\d[\\d\\s().-]{6,18}\\d", head), (7...15).contains(head.filter(\.isNumber).count), head.first == "+" || head.first == "(" || matches("\\d{3,4}[ .-]\\d{4}$", head) { return .phone }
            if wholeMatch("(~|\\.{1,2})?/[^\\s:*?\"<>|][^:*?\"<>|\\n]*|[A-Za-z]:\\\\[^:*?\"<>|\\n]*|[\\w.@-]+(/[\\w.@ -]+)+\\.\\w{1,8}", head), !head.hasPrefix("//") { return .path }
            if wholeMatch("[\\w.-]+@[\\w.-]+:[\\w./~-]+", head) { return .gitRemote }
            if wholeMatch("SHA256:[A-Za-z0-9+/]{43}=?", head) { return .keyFingerprint }
            if let name = credential(head) { return .credential(name) }
            if SmartBox.looksSecret(head), !head.contains(" ") { return .secret }
            if matches(errorLine, head) { return .errorMessage }
            if wholeMatch("([a-z0-9]([a-z0-9-]*[a-z0-9])?\\.)+(com|org|net|io|dev|app|co|uk|de|fr|eu|gov|edu|info|ai|me|example)", head.lowercased()) { return .domain }
            if head.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation || $0.value == 0xFE0F }), !head.contains(where: { $0.isLetter || $0.isNumber }) { return .emoji }
            if matches("^(\\$ |% )?(sudo )?(npm|npx|yarn|pnpm|git|docker|kubectl|helm|brew|pip3?|apt(-get)?|terraform|aws|gcloud|gh|cargo|ssh|scp|rsync|wget|chown|systemctl|xcodebuild|swift) [\\w./-]", head)
                || matches("^(\\$ |% )?(sudo )?(cd|ls|rm|mv|cp|cat|echo|grep|find|make|node|python3?|go|tar|mkdir|sed|awk|kill|ps) [^.!?]*(\\s-{1,2}\\w|/|\\|)", head) { return .command }
        }
        if looksLikeStackTrace(head) { return .stackTrace }
        if let name = commandError(head) { return .commandError(name) }
        if looksLikeLog(head) { return .log }
        if let language = otherLanguage(s) {
            return .code(codeName(language: language))
        }
        if looksLikeHeaders(head) { return head.lowercased().contains("subject:") ? .emailMessage : .headers }
        let parts = s.prefix(64 * 1024).split(whereSeparator: { ",;\n".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if parts.count >= 2 {
            if parts.allSatisfy({ wholeMatch(emailPattern, $0) }) { return .emailList }
            if parts.allSatisfy({ $0.count < 2048 && matches("^https?://\\S+$", $0) }) { return .urlList }
        }
        if matches("(?m)^[ \\t]*\\[[^\\]\\n]+\\][ \\t]*$", head), matches("(?m)^[ \\t]*[\\w.-]+[ \\t]*=", head) { return .ini }
        if looksLikeCode(head) { return .code(somewhatLikeCode(head)) }
        return nil
    }

    /// Lines of a program in a language `otherLanguage` cannot name for sure: assignments, calls, statements. Two at least.
    static func looksLikeCode(_ text: String) -> Bool {
        let lines = text.prefix(shapeSample).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(40)
        guard lines.count >= 2 else { return false }
        let line = "^(?:[$@\\w.\\[\\]'\":>-]+\\s*(?:[-+*/|]?=|:=)\\s*\\S?.*|(?:puts|echo|print|return|if|else|elsif|elif|for|foreach|while|def|func|fn|function|var|let|const|end|import|require|use|raise|throw|unless|local)\\b(?![^=(\\[{$'\"]*[.!?]$).*|[$@\\w.>:-]+\\(.*\\)?;?|[\\])}]+[;,)]*|(?://|#|<\\?|\\?>).*|.*;)$"
        let isCertain = matches("[\\w\\])]\\[[^\\]\\n]*\\]|\\w\\(|;[ \\t]*(?:\\n|$)|(?m)^[ \\t]*(?:puts|echo|print|return|def|let|const|var)\\b[^\\n]*[=\"'$(]|^[ \\t]*end$", lines.joined(separator: "\n"))
        return isCertain && lines.count(where: { wholeMatch(line, $0) }) * 10 >= lines.count * 7
    }

    private static func somewhatLikeCode(_ s: String) -> String {
        if matches("\\?>|(?m)^[ \\t]*\\$\\w+[^=\\n]*=[^\\n]*;|\\$_[A-Z]+\\[|\\$this->", s) { return codeName(language: "PHP") }
        if matches("(?m)^[ \\t]*(?:puts|require|attr_\\w+|unless|elsif) |\\w\\[:\\w+\\]|\\bdo \\|", s) { return codeName(language: "Ruby") }
        if matches("(?m)^[ \\t]*(?:const|let|var) \\w|===|=> ", s) { return codeName(language: "JavaScript") }
        return "Code"
    }

    /// "TypeError: Cannot read properties of undefined", "java.lang.NullPointerException: …": the first line of a trace.
    private static let errorLine = "^(?:Uncaught |Unhandled |Exception in thread \\S+ )?(?:[a-z_]\\w*\\.)*[A-Z]\\w*(?:Error|Exception|Warning)(?: \\[\\w+\\])?: \\S"

    /// "npm ERR! code ERESOLVE", "fatal: not a git repository", "main.c:3:5: error: …", "zsh: command not found: foo".
    static func commandError(_ s: String) -> String? {
        let first = String(s.prefix { !$0.isNewline })
        let lines = s.split(whereSeparator: \.isNewline)
        for (start, name) in [("npm (?:ERR!|error\\b)", "npm error"), ("(?: ?ERR_PNPM_\\w+|\\s?ERROR?\\s+pnpm)", "pnpm error"), ("yarn error|error (?:An unexpected error|Command failed)", "Yarn error"),
                              ("curl: \\(\\d+\\) ", "curl error"), ("E: \\S", "apt error"), ("CMake Error", "CMake error"), ("make(?:\\[\\d+\\])?: \\*\\*\\* ", "make error"),
                              ("(?:fatal|error): .*\\b(?:git|repository|refs?|branch|pathspec|merge|commit|remote|rebase|checkout|index)\\b", "Git error"),
                              ("(?:zsh|bash|sh|fish|-bash|-zsh|/bin/sh)(?:: line \\d+)?: .*(?:not found|denied|No such file|syntax error|unexpected|unbound)", "Shell error"),
                              ("[\\w./-]+: .*(?:No such file or directory|Permission denied|Operation not permitted|command not found|Is a directory|Not a directory|Connection refused)$", "Shell error")] where matches("^(?:" + start + ")", first) { return name }
        let compiler = "^\\S+\\.\\w{1,5}(?::\\d+(?::\\d+)?|\\(\\d+(?:,\\d+)?\\)): (?:fatal )?(?:error|warning)\\b"
        if matches(compiler, first) || matches("^(?:error|warning)\\[\\w+\\]: ", first) { return lines.count(where: { matches(compiler, String($0)) }) > 1 ? "Compiler messages" : "Compiler message" }
        if matches("^(?:error|fatal|fatal error): \\S", first) { return "Error message" }
        return nil
    }

    /// What the best known of these errors mean, in a sentence. Only the ones whose own words do not say it.
    static func meaning(ofError s: String) -> String? {
        let known: [(String, String)] = [
            ("ERESOLVE", "Two packages ask for different versions of the same package."), ("E404", "The registry has no package, or no version, by that name."),
            ("EACCES", "The folder may not be written to by this user."), ("ENOENT", "A file or folder it needs is not there."), ("EADDRINUSE", "Another program already listens on that port."),
            ("ECONNREFUSED", "Nothing answers at that address and port."), ("ETIMEDOUT", "The other side did not answer in time."), ("ENOTFOUND", "The host name could not be looked up."),
            ("ECONNRESET", "The other side closed the connection."), ("EINTEGRITY", "What was downloaded is not what the lock file expects."), ("EBADENGINE", "The package wants another version of Node.js."),
            ("ELIFECYCLE", "A script in package.json ended with an error of its own."), ("EPERM", "The system did not allow it. A file may be in use."), ("ENOSPC", "The disk is full, or too many files are watched."),
            ("E401", "The registry wants you to log in."), ("E403", "The registry does not let this account do that."), ("EMFILE", "Too many files are open at once."),
        ]
        return known.first { matches("\\b" + $0.0 + "\\b", String(s.prefix(shapeSample))) }?.1
    }

    /// Keys that say themselves whose they are.
    static func credential(_ s: String) -> String? {
        guard s.count <= 300, s.count >= 16, !s.contains(where: \.isWhitespace) else { return nil }
        return credentials.first { wholeMatch($0.0, s) }?.1
    }
    private static let credentials: [(String, String)] = [
        ("AKIA[0-9A-Z]{16}", "AWS access key ID"), ("ASIA[0-9A-Z]{16}", "AWS access key ID, temporary"), ("(AROA|AIDA|AGPA|ANPA)[0-9A-Z]{16,17}", "AWS IAM identifier"),
        ("ghp_[A-Za-z0-9]{30,}", "GitHub personal access token"), ("github_pat_[A-Za-z0-9_]{40,}", "GitHub personal access token"), ("gho_[A-Za-z0-9]{30,}", "GitHub OAuth token"), ("gh[us]_[A-Za-z0-9]{30,}", "GitHub app token"), ("ghr_[A-Za-z0-9]{30,}", "GitHub refresh token"), ("glpat-[\\w-]{20,}", "GitLab personal access token"),
        ("sk_live_[A-Za-z0-9]{6,}", "Stripe secret key, live"), ("sk_test_[A-Za-z0-9]{6,}", "Stripe secret key, test"), ("rk_(live|test)_[A-Za-z0-9]{6,}", "Stripe restricted key"), ("pk_(live|test)_[A-Za-z0-9]{6,}", "Stripe publishable key"), ("whsec_[A-Za-z0-9]{16,}", "Webhook signing secret"),
        ("xoxb-[A-Za-z0-9-]{10,}", "Slack bot token"), ("xoxp-[A-Za-z0-9-]{10,}", "Slack user token"), ("xapp-[A-Za-z0-9-]{10,}", "Slack app token"), ("xox[ars]-[A-Za-z0-9-]{10,}", "Slack token"),
        ("AIza[\\w-]{35}", "Google API key"), ("ya29\\.[\\w-]{20,}", "Google OAuth token"), ("sk-ant-[\\w-]{20,}", "Anthropic API key"), ("sk-(proj-)?[\\w-]{20,}", "API key, in the form OpenAI uses"), ("hf_[A-Za-z0-9]{30,}", "Hugging Face token"),
        ("npm_[A-Za-z0-9]{36}", "npm access token"), ("pypi-[\\w-]{40,}", "PyPI token"), ("SG\\.[\\w-]{20,}\\.[\\w-]{40,}", "SendGrid API key"), ("dop_v1_[a-f0-9]{64}", "DigitalOcean token"),
    ]

    private static let emailPattern = "[A-Za-z0-9._%+'-]+@[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+"

    /// A hash, as tools print it: bare, `sha256:…`, or followed by a file name.
    private static func digest(_ s: String) -> Shape? {
        guard let r = s.range(of: "^(?:(?:md5|sha-?\\d+)[:=-])?([0-9a-fA-F]+)(?:  ?\\*?[^\\s].*)?$", options: [.regularExpression, .caseInsensitive]), r.upperBound == s.endIndex else { return nil }
        var t = s[...]
        if let sep = t.firstIndex(where: { ":=".contains($0) }) ?? (t.lowercased().hasPrefix("sha") ? t.lastIndex(of: "-") : nil) { t = t[t.index(after: sep)...] }
        let hex = t.prefix { $0.isHexDigit }
        // All digits, or one digit over and over, is a number or somebody leaning on a key.
        guard hex.contains(where: \.isLetter), hex.contains(where: \.isNumber), Set(hex).count > 4 else { return nil }
        switch hex.count {
        case 32: return .digest("MD5 or similar digest")
        case 40: return .digest("SHA-1 hash or Git commit")
        case 56: return .digest("SHA-224 hash")
        case 64: return .digest("SHA-256 hash")
        case 96: return .digest("SHA-384 hash")
        case 128: return .digest("SHA-512 hash")
        case 7...12 where hex.count == s.count: return .digest("Short Git commit")
        default: return nil
        }
    }

    enum Shape: Sendable, Equatable {
        case number, money, percentage, phone, email, emailList, urlList, path, macAddress, gitRemote, keyFingerprint, secret, domain, emoji, command
        case stackTrace, log, headers, emailMessage, ini, errorMessage
        /// What a program run in a terminal says went wrong, by the program's name where it gives one ("npm error").
        case commandError(String)
        /// A key with a well-known shape, by the name its maker gives it.
        case credential(String)
        case code(String), digest(String)

        /// A noun for people.
        public var name: String {
            switch self {
            case .number: "Number"
            case .money: "Amount of money"
            case .percentage: "Percentage"
            case .phone: "Phone number"
            case .email: "Email address"
            case .emailList: "Email addresses"
            case .urlList: "Web addresses"
            case .path: "File path"
            case .macAddress: "MAC address"
            case .gitRemote: "Git remote"
            case .keyFingerprint: "SSH key fingerprint"
            case .secret: "Secret key"
            case .domain: "Domain name"
            case .emoji: "Emoji"
            case .command: "Shell command"
            case .stackTrace: "Stack trace"
            case .log: "Log output"
            case .headers: "HTTP headers"
            case .emailMessage: "Email message"
            case .ini: "INI settings"
            case .errorMessage: "Error message"
            case .code(let n), .digest(let n), .credential(let n), .commandError(let n): n
            }
        }
    }
}
