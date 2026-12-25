import Foundation
import BitlatheCore

/// Shared implementation for the Prettier-backed formatters.
enum WebFormatting {
    static func format(_ text: String, parser: String, mode: String, indent: Int, printWidth: Int, singleQuote: Bool = false,
                       semi: Bool = true, language: CodeLanguage) async throws -> ToolOutput {
        guard !text.trimmed().isEmpty else { throw ToolError.emptyInput }
        let before = text.utf8.count
        let out: String
        do {
            out = try await written(text, parser: parser, mode: mode, indent: indent, printWidth: printWidth, singleQuote: singleQuote, semi: semi, language: language)
        } catch let e as ToolError { throw PlainErrors.web(e, language: language) }
        let after = out.utf8.count
        var lost = 0
        if mode == "minify" {
            func comments(_ s: String) -> Int {
                switch language {
                case .html: s.matches(of: /<!--(?!\[if)/).count
                case .css: Minify.commentCount(s, line: [])
                default: Minify.commentCount(s, line: ["//"], quotes: ["\"", "'", "`"])
                }
            }
            lost = max(comments(text) - comments(out), 0)
        }
        let meta = [MetaRow("Size", "\(ByteFormatter.string(before)) → \(ByteFormatter.string(after))")]
        return ToolOutput(text: out, language: language, metadata: mode == "minify" ? meta : [], warnings: Minify.commentsLeftOut(lost))
    }

    private static func written(_ text: String, parser: String, mode: String, indent: Int, printWidth: Int, singleQuote: Bool, semi: Bool,
                                language: CodeLanguage) async throws -> String {
        switch mode {
        case "minify":
            switch language {
            case .css: return Minify.css(text)
            case .html: return Minify.html(text)
            case .javascript, .typescript:
                return try await JSRuntime.shared.evaluate("""
                return Terser.minify(__source, { module: false, compress: true, mangle: __mangle === "1" }).then(function(r){ return r.code; });
                """, in: JSBundles.terser, arguments: ["__source": text, "__mangle": "1"])
            default:
                return text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
            }
        default:
            var opts: [String: Any] = ["tabWidth": indent, "printWidth": printWidth, "singleQuote": singleQuote, "semi": semi]
            if indent == 0 { opts["useTabs"] = true; opts["tabWidth"] = 4 }
            return try await Prettier.format(text, parser: parser, options: opts)
        }
    }

    static let indentField = OptionField.picker("indent", "Indent", [.init("2", "2 spaces"), .init("4", "4 spaces"), .init("0", "Tab")], default: "2", visibleWhen: ("mode", ["format"]))
    static let widthField = OptionField.stepper("printWidth", "Width", min: 40, max: 200, step: 10, default: 80, visibleWhen: ("mode", ["format"]), advanced: true)
    static let modeField = OptionField.mode([.init("format", "Format"), .init("minify", "Minify")], default: "format")
}

public struct WebFormatOptions: ToolOptions {
    public var mode = "format"
    public var indent = "2"
    public var printWidth = 80
    public var singleQuote = false
    public var semi = true
    public init() {}
}

public struct HTMLFormatTool: DevTool {
    public static let id = "html.format"
    public static let name = "HTML Formatter"
    public static let summary = "Format or minify HTML"
    public static let category = ToolCategory.format
    public static let symbol = "chevron.left.forwardslash.chevron.right"
    public static let keywords = ["html", "beautify", "prettify", "minify", "markup"]
    public static let io = ToolIO.text(.html, .html)
    public static let samples = [ToolSample("Page", "<!DOCTYPE html><html><head><title>Hi</title></head><body><div class=\"a\"><p>Hello <b>world</b></p><ul><li>One<li>Two</ul></div></body></html>")]
    public static let optionFields = [WebFormatting.modeField, WebFormatting.indentField, WebFormatting.widthField]
    public typealias Options = WebFormatOptions
    public init() {}
    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        try await WebFormatting.format(input.text, parser: "html", mode: options.mode, indent: Int(options.indent) ?? 2, printWidth: options.printWidth, language: .html)
    }
    public static func detect(_ s: String) -> DetectionScore? {
        let l = s.lowercased()
        if l.hasPrefix("<!doctype html") || l.hasPrefix("<html") { return DetectionScore(0.95, "HTML document") }
        guard s.hasPrefix("<"), s.hasSuffix(">"), !Detect.looksLikeJSX(s) else { return nil }
        // The first element (after any comment) has to be one HTML has.
        guard let r = l.range(of: "^(<!--[\\s\\S]*?-->\\s*)*<([a-z][a-z0-9]*)\\b", options: .regularExpression) else { return nil }
        let tag = l[r].split(separator: "<").last.map(String.init) ?? ""
        guard Detect.htmlTags.contains(tag), !["svg", "path", "g", "circle", "rect", "text", "title", "link", "data", "object", "source", "summary", "param", "map", "address", "time", "output"].contains(tag)
                || l.contains("<div") || l.contains("<p>") || l.contains("href=") else { return nil }
        return DetectionScore(s.contains("<%") ? 0.6 : 0.88, "HTML markup")
    }
}

public struct CSSFormatTool: DevTool {
    public static let id = "css.format"
    public static let name = "CSS Formatter"
    public static let summary = "Format or minify CSS"
    public static let category = ToolCategory.format
    public static let symbol = "paintbrush"
    public static let keywords = ["css", "stylesheet", "beautify", "minify"]
    public static let io = ToolIO.text(.css, .css)
    public static let samples = [ToolSample("Rules", ".card{display:flex;padding:8px 12px;color:#333}.card:hover{background:rgba(0,0,0,.05)}@media (max-width:600px){.card{padding:4px}}")]
    public static let optionFields = [WebFormatting.modeField, WebFormatting.indentField, WebFormatting.widthField]
    public typealias Options = WebFormatOptions
    public init() {}
    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        try await WebFormatting.format(input.text, parser: "css", mode: options.mode, indent: Int(options.indent) ?? 2, printWidth: options.printWidth, language: .css)
    }
    public static func detect(_ s: String) -> DetectionScore? {
        guard !s.hasPrefix("<"), !s.hasPrefix("{"), let sheet = Detect.styleSheet(s), sheet.kind == .css else { return nil }
        return DetectionScore(sheet.complete ? 0.92 : 0.75, "CSS rules")
    }
}

public struct SCSSFormatTool: DevTool {
    public static let id = "scss.format"
    public static let name = "SCSS Formatter"
    public static let summary = "Format SCSS"
    public static let category = ToolCategory.format
    public static let symbol = "paintbrush.pointed"
    public static let keywords = ["scss", "sass", "stylesheet", "beautify"]
    public static let io = ToolIO.text(.css, .css)
    public static let samples = [ToolSample("Nested", "$c:#333;.card{color:$c;&:hover{color:lighten($c,10%)}.title{font-weight:bold}}")]
    public static let optionFields = [WebFormatting.indentField, WebFormatting.widthField]
    public typealias Options = WebFormatOptions
    public init() {}
    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        try await WebFormatting.format(input.text, parser: "scss", mode: "format", indent: Int(options.indent) ?? 2, printWidth: options.printWidth, language: .css)
    }
    public static func detect(_ s: String) -> DetectionScore? {
        guard !s.hasPrefix("<"), !s.hasPrefix("{"), let sheet = Detect.styleSheet(s), sheet.kind == .scss else { return nil }
        return DetectionScore(sheet.complete ? 0.92 : 0.75, "SCSS syntax")
    }
}

public struct LESSFormatTool: DevTool {
    public static let id = "less.format"
    public static let name = "LESS Formatter"
    public static let summary = "Format LESS"
    public static let category = ToolCategory.format
    public static let symbol = "paintbrush.pointed.fill"
    public static let keywords = ["less", "stylesheet", "beautify"]
    public static let io = ToolIO.text(.css, .css)
    public static let samples = [ToolSample("Mixin", "@c:#333;.bordered(@w:2px){border:@w solid black}.box{color:@c;.bordered(4px)}")]
    public static let optionFields = [WebFormatting.indentField, WebFormatting.widthField]
    public typealias Options = WebFormatOptions
    public init() {}
    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        try await WebFormatting.format(input.text, parser: "less", mode: "format", indent: Int(options.indent) ?? 2, printWidth: options.printWidth, language: .css)
    }
    public static func detect(_ s: String) -> DetectionScore? {
        guard !s.hasPrefix("<"), !s.hasPrefix("{"), let sheet = Detect.styleSheet(s), sheet.kind == .less else { return nil }
        return DetectionScore(sheet.complete ? 0.9 : 0.75, "LESS syntax")
    }
}

public struct JavaScriptFormatTool: DevTool {
    public static let id = "js.format"
    public static let name = "JavaScript Formatter"
    public static let summary = "Format or minify JavaScript"
    public static let category = ToolCategory.format
    public static let symbol = "j.square"
    public static let keywords = ["javascript", "js", "beautify", "minify", "uglify", "terser", "prettier"]
    public static let io = ToolIO.text(.javascript, .javascript)
    public static let samples = [ToolSample("Function", "const add=(a,b)=>{return a+b};function greet(name){console.log(`Hi ${name}`)};export default {add,greet}")]
    public static let optionFields = [WebFormatting.modeField, WebFormatting.indentField, WebFormatting.widthField,
                                      .toggle("singleQuote", "Single quotes", visibleWhen: ("mode", ["format"])),
                                      .toggle("semi", "Semicolons", default: true, visibleWhen: ("mode", ["format"]))]
    public typealias Options = WebFormatOptions
    public init() {}
    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        try await WebFormatting.format(input.text, parser: "babel", mode: options.mode, indent: Int(options.indent) ?? 2, printWidth: options.printWidth,
                                       singleQuote: options.singleQuote, semi: options.semi, language: .javascript)
    }
    public static func detect(_ s: String) -> DetectionScore? {
        guard !s.hasPrefix("{"), !s.hasPrefix("[") else { return nil }
        if s.hasPrefix("<") { return Detect.looksLikeJSX(s) && s.hasSuffix(">") ? DetectionScore(0.8, "JSX") : nil }
        // Words such as "function", "import" and "let" also occur in sentences, so only whole constructs count.
        guard s.contains(where: { "{}();=".contains($0) }), Detect.otherLanguage(s) == nil, Detect.styleSheet(s) == nil else { return nil }
        let head = String(s.prefix(Detect.shapeSample))
        let constructs = [
            "(?m)^[ \\t]*(export )?(const|let|var)\\s+[\\w${}\\[\\], :]+=[^=]", "\\bfunction\\b\\s*\\*?\\s*\\w*\\s*\\([^)\\n]*\\)\\s*\\{", "[\\w)]\\s*=>\\s*[{(\\[\\w`'\"]", "\\bconsole\\.\\w+\\(",
            "\\brequire\\(\\s*['\"]", "(?m)^[ \\t]*import\\s+([\\w${},* \\n]+\\s+from\\s+)?['\"]", "(?m)^[ \\t]*export\\s+(default|const|function|class|async|\\{|\\*)", "\\b(document|window|process)\\.\\w+",
            "\\bmodule\\.exports\\b", "(?m)^[ \\t]*(\\} else )?if \\([^\\n]+\\) \\{", "\\bawait\\s+\\w+[.(]", "\\bnew \\w+\\(", "\\breturn\\b[^\\n]*;",
            "(?m)^[ \\t]*class \\w+( extends [\\w.]+)? \\{", "\\basync (function|\\()", "\\s(===|!==)\\s",
        ]
        let hits = constructs.filter { head.range(of: $0, options: .regularExpression) != nil }.count
        guard hits > 0 else { return nil }
        let isTyped = TypeScriptFormatTool.detect(s) != nil
        // One construct needs a bracket or semicolon to be code: `const add = (a, b) => a + b;`
        if hits == 1, !head.contains(";"), !head.contains("{") { return DetectionScore(0.5, "JavaScript syntax") }
        return DetectionScore(isTyped ? 0.6 : hits >= 3 ? 0.88 : hits == 2 ? 0.8 : 0.7, "JavaScript syntax")
    }
}

public struct TypeScriptFormatTool: DevTool {
    public static let id = "ts.format"
    public static let name = "TypeScript Formatter"
    public static let summary = "Format TypeScript and TSX"
    public static let category = ToolCategory.format
    public static let symbol = "t.square"
    public static let keywords = ["typescript", "ts", "tsx", "beautify", "prettier"]
    public static let io = ToolIO.text(.typescript, .typescript)
    public static let samples = [ToolSample("Interface", "interface User{id:number;name:string;tags?:string[]}export const load=async(id:number):Promise<User>=>{const r=await fetch(`/u/${id}`);return r.json()}")]
    public static let optionFields = [WebFormatting.indentField, WebFormatting.widthField, .toggle("singleQuote", "Single quotes"), .toggle("semi", "Semicolons", default: true)]
    public typealias Options = WebFormatOptions
    public init() {}
    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        try await WebFormatting.format(input.text, parser: "typescript", mode: "format", indent: Int(options.indent) ?? 2, printWidth: options.printWidth,
                                       singleQuote: options.singleQuote, semi: options.semi, language: .typescript)
    }
    public static func detect(_ s: String) -> DetectionScore? {
        guard !s.hasPrefix("<"), !s.hasPrefix("{"), !s.hasPrefix("["), Detect.otherLanguage(s) == nil else { return nil }
        let head = String(s.prefix(Detect.shapeSample))
        func has(_ p: String) -> Bool { head.range(of: p, options: .regularExpression) != nil }
        let declares = has("(?m)^[ \\t]*(export |declare )*(interface \\w+[^{\\n]*\\{|type \\w+(<[^>\\n]+>)?\\s*=|(const )?enum \\w+\\s*\\{|namespace \\w+\\s*\\{)")
        let primitive = has("[\\w?)\\]]\\s*:\\s*(readonly )?(string|number|boolean|any|void|unknown|never|null|undefined)\\b(\\[\\])?\\s*[;,)=|{}\\n]")
        // `name: string` alone is also YAML or a schema; it needs a keyword or a semicolon to be code.
        let code = has("\\b(function|const|let|class|import|export|return|private|public)\\b|=>")
        // GraphQL has interfaces too, with capitalised types and no semicolons.
        if declares, primitive || has(";[ \\t]*(\\n|\\}|$)|\\|") { return DetectionScore(0.9, "TypeScript syntax") }
        if code, primitive || has("\\)\\s*:\\s*[A-Z]\\w*(<[^\\n]*>)?\\s*(=>|\\{)|\\bas const\\b|\\bas [A-Z]\\w+|(const|let)\\s+\\w+\\s*:\\s*[A-Z]\\w*") { return DetectionScore(0.88, "TypeScript syntax") }
        return nil
    }
}

public struct GraphQLFormatTool: DevTool {
    public static let id = "graphql.format"
    public static let name = "GraphQL Formatter"
    public static let summary = "Format GraphQL queries and schemas"
    public static let category = ToolCategory.format
    public static let symbol = "point.3.filled.connected.trianglepath.dotted"
    public static let keywords = ["graphql", "gql", "query", "schema", "beautify"]
    public static let io = ToolIO.text(.graphql, .graphql)
    public static let samples = [ToolSample("Query", "query GetUser($id:ID!){user(id:$id){id name posts(first:10){edges{node{id title}}}}}")]
    public static let optionFields = [WebFormatting.indentField, WebFormatting.widthField]
    public typealias Options = WebFormatOptions
    public init() {}
    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        try await WebFormatting.format(input.text, parser: "graphql", mode: "format", indent: Int(options.indent) ?? 2, printWidth: options.printWidth, language: .graphql)
    }
    public static func detect(_ s: String) -> DetectionScore? {
        guard s.contains("{"), !s.contains(";"), Detect.otherLanguage(s) == nil else { return nil }
        func has(_ p: String) -> Bool { s.range(of: p, options: .regularExpression) != nil }
        if has("^\\s*(#[^\\n]*\\n\\s*)*(query|mutation|subscription)\\b\\s*\\w*\\s*(\\([^)]*\\))?\\s*(@\\w+[^{]*)?\\{") || has("^\\s*fragment \\w+ on \\w+\\s*\\{") { return DetectionScore(0.92, "GraphQL syntax") }
        // A schema: fields whose types are capitalised names.
        if has("^\\s*(\"\"\"[\\s\\S]*?\"\"\"\\s*|#[^\\n]*\\n\\s*)*(extend\\s+)?(type|input|interface|schema)\\b[^{=\\n]*\\{[^}]*:\\s*\\[*[A-Z]\\w*") { return DetectionScore(0.88, "GraphQL syntax") }
        if has("^\\s*enum \\w+\\s*\\{\\s*([A-Z_]+\\s*)+\\}") { return DetectionScore(0.7, "GraphQL syntax") }
        // A query without the word: { user(id: 1) { name } }
        if has("^\\{\\s*(\\w+\\s*:\\s*)?[A-Za-z_]\\w*\\s*(\\([^)]*\\))?\\s*\\{\\s*[A-Za-z_.]"), !has("\\{\\s*[\"']") { return DetectionScore(0.82, "GraphQL syntax") }
        return nil
    }
}

public struct ERBFormatTool: DevTool {
    public static let id = "erb.format"
    public static let name = "ERB Formatter"
    public static let summary = "Format HTML templates with embedded Ruby"
    public static let category = ToolCategory.format
    public static let symbol = "diamond"
    public static let keywords = ["erb", "ruby", "rails", "template", "beautify"]
    public static let io = ToolIO.text(.html, .html)
    public static let samples = [ToolSample("Template", "<div class=\"users\"><% @users.each do |u| %><p><%= u.name %></p><% end %></div>")]
    public static let optionFields = [WebFormatting.indentField, WebFormatting.widthField]
    public typealias Options = WebFormatOptions
    public init() {}
    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text
        guard !text.trimmed().isEmpty else { throw ToolError.emptyInput }
        // Protect <% ... %> tags as comments that Prettier keeps, then restore them.
        var tags: [String] = []
        let ns = text as NSString
        let re = try NSRegularExpression(pattern: "<%[\\s\\S]*?%>")
        var protected = ""
        var cursor = 0
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            protected += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            let tag = ns.substring(with: m.range)
            tags.append(tag)
            let isBlock = tag.range(of: "<%-?\\s*(if|unless|else|elsif|end|do|each|while|case|when)\\b|\\bdo\\s*(\\|[^|]*\\|)?\\s*-?%>", options: .regularExpression) != nil
            protected += isBlock ? "<!--ERB\(tags.count - 1)-->" : "<erb-\(tags.count - 1)></erb-\(tags.count - 1)>"
            cursor = NSMaxRange(m.range)
        }
        protected += ns.substring(from: cursor)
        var out = try await Prettier.format(protected, parser: "html", options: ["tabWidth": Int(options.indent) ?? 2, "printWidth": options.printWidth])
        for (i, tag) in tags.enumerated() {
            out = out.replacingOccurrences(of: "<!--ERB\(i)-->", with: tag)
            out = out.replacingOccurrences(of: "<erb-\(i)></erb-\(i)>", with: tag)
        }
        return ToolOutput(text: out, language: .html)
    }
    public static func detect(_ s: String) -> DetectionScore? {
        s.contains("<%") && s.contains("%>") && s.contains("<") ? DetectionScore(0.85, "ERB template") : nil
    }
}
