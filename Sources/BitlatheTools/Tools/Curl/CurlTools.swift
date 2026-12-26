import Foundation
import BitlatheCore

public struct CurlToCodeTool: DevTool {
    public static let id = "curl.to-code"
    public static let name = "cURL → Code"
    public static let summary = "Turn a curl command into Swift, Python, JavaScript, Node, Go, Rust, PHP or Ruby"
    public static let category = ToolCategory.convert
    public static let symbol = "terminal"
    public static let keywords = ["curl", "http", "request", "fetch", "axios", "requests", "urlsession", "reqwest", "convert", "code"]
    public static let io = ToolIO.text(.shell, .swift)
    public static let samples = [ToolSample("POST JSON", "curl -X POST https://api.example.com/v1/users \\\n  -H 'Content-Type: application/json' \\\n  -H 'Authorization: Bearer TOKEN' \\\n  -d '{\"name\": \"Ada\", \"admin\": true}'")]
    public static let optionFields: [OptionField] = [
        .picker("target", "Target", [.init("swift", "Swift URLSession"), .init("python", "Python requests"), .init("fetch", "JavaScript fetch"), .init("axios", "Node axios"),
                                     .init("go", "Go net/http"), .init("rust", "Rust reqwest"), .init("php", "PHP cURL"), .init("ruby", "Ruby Net::HTTP"), .init("http", "Raw HTTP")], default: "swift"),
    ]
    public struct Options: ToolOptions {
        public var target = "swift"
        public init() {}
    }
    public init() {}
    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text
        guard !text.trimmed().isEmpty else { throw ToolError.emptyInput }
        var r = try CurlParser.parse(text)
        let (code, lang): (String, CodeLanguage) = switch options.target {
        case "python": (CodeGen.python(&r), .python)
        case "fetch": (CodeGen.fetch(&r), .javascript)
        case "axios": (CodeGen.axios(&r), .javascript)
        case "go": (CodeGen.go(&r), .go)
        case "rust": (CodeGen.rust(&r), .rust)
        case "php": (CodeGen.php(&r), .php)
        case "ruby": (CodeGen.ruby(&r), .ruby)
        case "http": (CodeGen.rawHTTP(&r), .plain)
        default: (CodeGen.swift(&r), .swift)
        }
        var meta = [MetaRow("Method", r.method), MetaRow("URL", r.url, style: .mono), MetaRow("Headers", "\(r.headers.count)")]
        if let b = r.body { meta.append(MetaRow("Body", r.json != nil ? "JSON (\(b.utf8.count) bytes)" : "\(b.utf8.count) bytes")) }
        if let f = r.bodyFile { meta.append(MetaRow("Body", f, style: .mono)) }
        if !r.form.isEmpty { meta.append(MetaRow("Form fields", "\(r.form.count)")) }
        return ToolOutput(text: code, language: lang, metadata: meta, warnings: r.warnings)
    }
    public static func detect(_ s: String) -> DetectionScore? {
        // "curl to post json to localhost" is about a command and is not one: a command goes on with an option or an address.
        s.range(of: "^curl(?:\\.exe)?\\s+(?:\\\\\\s*)?(?:-|[\"'$]|https?:|\\{\\{|<|localhost\\b|\\d+\\.\\d+\\.|\\[|[\\w-]+(?:\\.[\\w-]+)+|[\\w.-]+(?::\\d+|/))", options: .regularExpression) != nil ? DetectionScore(0.95, "curl command") : nil
    }
}

public struct CodeToCurlTool: DevTool {
    public static let id = "code.to-curl"
    public static let name = "Code / HTTP → cURL"
    public static let summary = "Build a curl command from a raw HTTP request, fetch() call, axios or Python requests snippet"
    public static let category = ToolCategory.convert
    public static let symbol = "terminal.fill"
    public static let keywords = ["curl", "http", "request", "fetch", "axios", "reverse", "convert"]
    public static let io = ToolIO.text(.plain, .shell)
    public static let samples = [ToolSample("Raw HTTP", "POST /v1/items HTTP/1.1\nHost: api.example.com\nContent-Type: application/json\nAuthorization: Bearer abc\n\n{\"name\":\"Widget\"}"),
                                 ToolSample("fetch()", "await fetch(\"https://api.example.com/items?limit=5\", {\n  method: \"POST\",\n  headers: { \"Content-Type\": \"application/json\", \"X-Key\": \"k1\" },\n  body: JSON.stringify({ a: 1 })\n})")]
    public static let optionFields: [OptionField] = [.toggle("multiline", "Multi-line", default: true)]
    public struct Options: ToolOptions {
        public var multiline = true
        public init() {}
    }
    public init() {}
    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        // The end stays as it is: it may belong to the body.
        let text = String(input.text.drop(while: \.isWhitespace))
        guard !text.isEmpty else { throw ToolError.emptyInput }
        let r = try Self.parse(text)
        return ToolOutput(text: CurlParser.toCurl(r, multiline: options.multiline), language: .shell,
                          metadata: [MetaRow("Method", r.method), MetaRow("URL", r.url, style: .mono)], warnings: r.warnings)
    }

    static func parse(_ text: String) throws -> HTTPRequestModel {
        if text.range(of: "^[A-Z]+ \\S+ HTTP/\\d", options: .regularExpression) != nil { return try parseRaw(text) }
        if text.hasPrefix("http://") || text.hasPrefix("https://") { return HTTPRequestModel(method: "GET", url: text.split(whereSeparator: \.isLineBreak)[0].trimmed()) }
        return try RequestReader.read(text)
    }

    static func parseRaw(_ text: String) throws -> HTTPRequestModel {
        // The head may end its lines in either way, and the body is not touched: a multipart one needs its own.
        let cut = text.firstMatch(of: /\r?\n[ \t]*\r?\n/.matchingSemantics(.unicodeScalar))?.range, head = text[..<(cut?.lowerBound ?? text.endIndex)], lines = head.split(whereSeparator: \.isNewline)
        let first = lines[0].split(separator: " ")
        guard first.count >= 2 else { throw ToolError("Invalid request line") }
        var r = HTTPRequestModel()
        r.method = String(first[0])
        var host = "", length: Int?
        for l in lines.dropFirst() {
            guard let c = l.firstIndex(of: ":") else { r.warn("“\(l)” is not a header, so it is left out"); continue }
            let k = l[..<c].trimmed(), v = l[l.index(after: c)...].trimmed()
            switch k.lowercased() {
            case "host": host = v
            case "content-length": length = Int(v)
            default: r.headers.append((k, v))
            }
        }
        let path = String(first[1])
        if path.contains("://") { r.url = path } else {
            guard !host.isEmpty else { throw ToolError("The request does not say which host it is for", hint: "Add a line such as Host: example.com") }
            // A request does not say whether it was encrypted. On this Mac, or on port 80, it was not.
            let isPlain = host.wholeMatch(of: /(?:localhost|127\.[\d.]+|\[::1\])(?::\d+)?|.*:80/) != nil
            r.url = (isPlain ? "http://" : "https://") + host + path
        }
        if let cut {
            let body = String(text[cut.upperBound...])
            // The length says whether the last line end belongs to the body or to the paste.
            if let length, length <= body.utf8.count { r.body = String(decoding: body.utf8.prefix(length), as: UTF8.self) } else { r.body = String(body.reversed().drop(while: \.isNewline).reversed()) }
            if r.body?.isEmpty == true { r.body = nil }
        }
        return r
    }

    public static func detect(_ s: String) -> DetectionScore? {
        if s.range(of: "^(GET|POST|PUT|PATCH|DELETE|HEAD|OPTIONS) \\S+ HTTP/[\\d.]+", options: .regularExpression) != nil { return DetectionScore(0.95, "Raw HTTP request") }
        guard s.contains("http"), s.contains("fetch(") || s.contains("axios") || s.contains("requests.") else { return nil }
        // One call is a request; a call somewhere in a file is a file.
        let isCall = s.count < 4000 && s.range(of: "^(?:(?:const|let|var)\\s+[\\w{}, ]+=\\s*|\\w+\\s*=\\s*|return\\s+)?(?:await\\s+)?(?:fetch|axios(?:\\.\\w+)?|requests\\.\\w+)\\(\\s*[\"'`{]", options: .regularExpression) != nil
        return DetectionScore(isCall ? 0.85 : 0.5, "HTTP client code")
    }
}
