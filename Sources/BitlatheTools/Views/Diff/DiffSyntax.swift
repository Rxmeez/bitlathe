import AppKit
import BitlatheCore
import BitlatheUI

/// The token at every character of both sides, so a comparison of code reads as code. Worked out once with the report, away
/// from the main thread; which colour a token gets is decided when it is drawn.
struct DiffSyntax: Sendable {
    let language: CodeLanguage
    private let tokens: [[UInt8]]
    /// Where each line of a side starts.
    private let starts: [[Int]]

    /// nil for prose, for anything not recognised, and for texts too long to be worth the wait.
    init?(_ r: DiffReport) {
        guard r.left.utf8.count <= Highlighter.sizeLimit, r.right.utf8.count <= Highlighter.sizeLimit else { return nil }
        let language = r.basis == .json ? .json : Self.guess(r.left, r.right, names: r.settings.names)
        guard language != .plain else { return nil }
        self.language = language
        tokens = [r.left, r.right].map { Highlighter.tokens(in: $0, language: language) }
        starts = [r.left, r.right].map { s in [0] + s.utf16.enumerated().compactMap { $1 == 0x0A ? $0 + 1 : nil } }
    }

    /// One file of a patch. Its name says what it is, and what its lines look like when it does not.
    struct Section { var name: String, left: [String], right: [String] }

    init?(_ sections: [Section]) {
        let texts = sections.map { [$0.left, $0.right].map { $0.joined(separator: "\n") } }
        guard texts.joined().reduce(0, { $0 + $1.utf8.count }) <= Highlighter.sizeLimit else { return nil }
        let languages = zip(sections, texts).map { Self.guess($1[0], $1[1], names: [$0.name]) }
        guard let first = languages.first(where: { $0 != .plain }) else { return nil }
        language = first
        var tokens: [[UInt8]] = [[], []], starts = [[0], [0]]
        for (k, language) in languages.enumerated() {
            for (side, text) in texts[k].enumerated() where !(side == 0 ? sections[k].left : sections[k].right).isEmpty {
                let from = tokens[side].count
                tokens[side] += (language == .plain ? Array(repeating: 0, count: text.utf16.count) : Highlighter.tokens(in: text, language: language)) + [0]
                starts[side] += text.utf16.enumerated().compactMap { $1 == 0x0A ? from + $0 + 1 : nil } + [tokens[side].count]
            }
        }
        self.tokens = tokens
        self.starts = starts
    }

    /// `Highlighter.Token.rawValue` of a character in a line, both counted from 0; 0 for plain text.
    func token(_ side: DiffSide, line: Int, at offset: Int) -> UInt8 {
        let s = side.rawValue
        guard starts[s].indices.contains(line) else { return 0 }
        let i = starts[s][line] + offset
        return tokens[s].indices.contains(i) ? tokens[s][i] : 0
    }

    // MARK: Which language

    static func guess(_ a: String, _ b: String, names: [String] = []) -> CodeLanguage {
        for name in names { if let l = extensions[(name as NSString).pathExtension.lowercased()] { return l } }
        let first = guess(String(a.prefix(6_000)))
        return first == .plain ? guess(String(b.prefix(6_000))) : first
    }

    private static let extensions: [String: CodeLanguage] = [
        "json": .json, "yml": .yaml, "yaml": .yaml, "xml": .xml, "plist": .xml, "svg": .xml, "html": .html, "htm": .html, "css": .css, "scss": .css,
        "js": .javascript, "jsx": .javascript, "mjs": .javascript, "ts": .typescript, "tsx": .typescript, "swift": .swift, "py": .python, "go": .go, "rs": .rust,
        "kt": .kotlin, "java": .java, "cs": .csharp, "php": .php, "rb": .ruby, "c": .java, "h": .java, "cpp": .java, "m": .java, "sql": .sql, "toml": .toml,
        "ini": .toml, "sh": .shell, "zsh": .shell, "bash": .shell, "env": .dotenv, "properties": .properties, "graphql": .graphql, "txt": .plain, "log": .plain,
    ]

    /// Cautious: colours on ordinary text would be noise, so it takes several signs before a text counts as code.
    private static func guess(_ s: String) -> CodeLanguage {
        func count(_ pattern: String) -> Int {
            (try? NSRegularExpression(pattern: pattern, options: .anchorsMatchLines))?.numberOfMatches(in: s, range: NSRange(location: 0, length: s.utf16.count)) ?? 0
        }
        let t = s.trimmed()
        guard let first = t.first else { return .plain }
        let lines = t.split(whereSeparator: \.isNewline).count
        if first == "{" || first == "[", count(#""\s*:"#) > 0 { return .json }
        if t.hasPrefix("#!") { return .shell }
        if first == "<", count("</[A-Za-z]|/>") > 0 { return t.lowercased().contains("<html") || t.lowercased().contains("<div") ? .html : .xml }
        if count(#"^\s*(?i:select\s.+|insert\s+into|update\s+\w+\s+set|create\s+(?:table|index|view)|alter\s+table|delete\s+from|from\s+\w+|where\s.+)"#) >= 2 { return .sql }
        let words = count(#"\b(?:func|function|def|class|struct|enum|import|const|let|var|return|public|private|static|void|package|fn|impl|interface|elif|else|for|while|if)\b(?!:)"#)
        let signs = count(#"[;{}]\s*$|=>|\)\s*(?:->.*)?[{:]\s*$|^\s*(?:import|from)\s+[\w.]+|\w\([^)]*\)\s*$"#)
        if words >= 2, signs >= 2 { return .javascript }     // one set of rules for all of these
        if count(#"^\s*[\w-]+\s*:\s*[^;{}]+;\s*$"#) >= 1, count(#"\{\s*$"#) >= 1 { return .css }
        if lines >= 2, count(#"^(?:export )?[A-Z][A-Z0-9_]*="#) * 10 >= lines * 6 { return .dotenv }
        if count(#"^\[[\w.\- "]+\]\s*$"#) >= 1, count(#"^\s*[\w.-]+\s*="#) >= 1 { return .toml }
        if lines >= 2, count(#"^\s*(?:- )?[\w./-]+:(?:\s|$)|^\s*- \S|^---$|^\s*#"#) * 10 >= lines * 8 { return .yaml }
        return .plain
    }
}

/// WCAG contrast, to decide where a token colour can still be read on a tinted line.
enum Contrast {
    static func ratio(_ a: NSColor, _ b: NSColor) -> Double {
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
    private static func luminance(_ c: NSColor) -> Double {
        guard let c = c.usingColorSpace(.sRGB) else { return 0 }
        func linear(_ v: CGFloat) -> Double { v <= 0.03928 ? Double(v) / 12.92 : pow((Double(v) + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
    }
}
