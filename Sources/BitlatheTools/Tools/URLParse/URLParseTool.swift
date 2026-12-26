import Foundation
import BitlatheCore

public struct URLParseTool: DevTool {
    public static let id = "url.parse"
    public static let name = "URL Parser"
    public static let summary = "Break a URL into its host, path, query parameters and the rest"
    public static let category = ToolCategory.inspect
    public static let symbol = "link.badge.plus"
    public static let keywords = ["url", "parse", "query", "params", "host", "path", "fragment", "uri", "builder"]
    public static let samples = [ToolSample("API URL", "https://user:pass@api.example.com:8443/v1/search?q=bitlathe&page=2&tags=a&tags=b&empty=#results")]
    public static let optionFields: [OptionField] = [
        .toggle("decode", "Decode values", default: true),
        .segmented("clean", "Address", [.init("keep", "As it is"), .init("tracking", "Without tracking"), .init("query", "Without the query")], default: "keep"),
    ]
    public struct Options: ToolOptions {
        public var decode = true
        public var clean = "keep"
        public init() {}
    }
    public init() {}

    static func parse(_ text: String) throws -> WebAddress {
        var s = text.trimmed()
        let notURL = ToolError("This is not a web address", hint: "One looks like https://example.com/page?id=1")
        // "mailto:" and "urn:" have a scheme too; the colon of "localhost:3000" is before a port.
        let bare = s.range(of: "^[A-Za-z][A-Za-z0-9+.-]*:(//|[^\\s\\d]\\S*$|\\+?\\d{6,})", options: .regularExpression) == nil
        // With no scheme to go by, only something that could be a host counts: "not a url" and "hello" are words.
        if bare, !s.hasPrefix("/"), !s.hasPrefix("?") {
            let host = s.prefix { !"/?#".contains($0) }
            let shape = "^([^\\s@/]+@)?(localhost|\\[[0-9a-fA-F:.]+\\]|[\\p{L}\\p{N}_-]+(\\.[\\p{L}\\p{N}_-]+)+\\.?|[\\p{L}\\p{N}_-]+(?=:\\d))(:\\d{1,5})?$"
            guard host.range(of: shape, options: .regularExpression) != nil else { throw notURL }
        }
        if bare {
            if s.hasPrefix("//") { s = "https:" + s } else if s.hasPrefix("/") || s.hasPrefix("?") { s = "https://localhost" + s } else { s = "https://" + s }
        }
        guard let address = WebAddress(s) else {
            if let m = s.firstMatch(of: /:(\d{5,9})(?=$|[\/?#])/), let n = Int(m.1), n > 65_535 { throw ToolError("\(n) is not a port", hint: "Ports go up to 65535") }
            throw notURL
        }
        return address
    }

    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text.trimmed()
        guard !text.isEmpty else { throw ToolError.emptyInput }
        if options.clean != "keep" {
            let results = try text.split(whereSeparator: \.isNewline).map { try Self.cleaned(String($0), all: options.clean == "query") }
            let removed = results.flatMap(\.removed)
            let urls = results.map(\.url).joined(separator: "\n")
            return ToolOutput(text: urls, metadata: [MetaRow("Address", urls, style: .mono), MetaRow("Removed", removed.isEmpty ? "Nothing" : removed.joined(separator: ", "))])
        }
        let p = try Self.parse(text)
        let query = p.parameters
        func shown(_ s: String) -> String { options.decode ? PercentDecoded(s).text : s }
        var rows = [MetaRow("Scheme", p.scheme, style: .mono)]
        if !p.user.isEmpty { rows.append(MetaRow("User", shown(p.user), style: .mono)) }
        if let pw = p.password, !pw.isEmpty { rows.append(MetaRow("Password", shown(pw), style: .mono)) }
        if let host = p.host, !host.isEmpty {
            rows.append(MetaRow("Host", host, style: .mono))
            // The name people read, beside the one the network uses.
            if host.contains("xn--"), let name = try? Punycode.decodeDomain(host) { rows.append(MetaRow("Unicode host", name)) }
            let labels = host.split(separator: ".")
            if labels.count >= 2, !host.hasPrefix("["), host.wholeMatch(of: /[\d.]+/) == nil {
                let own = Self.isShared(labels) ? 3 : 2
                rows.append(MetaRow("Domain", labels.suffix(own).joined(separator: "."), style: .mono))
                if labels.count > own { rows.append(MetaRow("Subdomain", labels.dropLast(own).joined(separator: "."), style: .mono)) }
                rows.append(MetaRow("TLD", labels.suffix(own - 1).joined(separator: "."), style: .mono))
            }
            rows.append(MetaRow("Port", p.port.map(String.init) ?? Self.defaultPort(p.scheme).map { "\($0) (default)" } ?? "None", style: .mono))
        }
        if p.isOpaque {
            if p.scheme == "data", let comma = p.path.firstIndex(of: ",") {
                let head = p.path[..<comma]
                rows.append(MetaRow("Type", head.isEmpty || head.hasPrefix(";") ? "text/plain" + head : String(head), style: .mono))
                rows.append(MetaRow("Data", String(p.path[p.path.index(after: comma)...]), style: .mono))
            } else { rows.append(MetaRow(p.scheme == "mailto" ? "To" : "Path", shown(p.path), style: .mono)) }
        } else {
            rows.append(MetaRow("Path", options.decode ? p.shownPath : p.path, style: .mono))
            let segments = p.path.split(separator: "/").map { shown(String($0)) }
            if !segments.isEmpty { rows.append(MetaRow("Path segments", segments.enumerated().map { "[\($0.offset)] \($0.element)" }.joined(separator: "  "), style: .mono)) }
            if let last = segments.last, let dot = last.lastIndex(of: "."), dot != last.startIndex { rows.append(MetaRow("Extension", String(last[last.index(after: dot)...]), style: .mono)) }
        }
        if !p.isOpaque || !query.isEmpty { rows.append(MetaRow("Query parameters", "\(query.count)")) }
        for (k, v) in query { rows.append(MetaRow("  \(k)", options.decode ? v : (v.addingPercentEncoding(withAllowedCharacters: URLEncodeTool.componentAllowed) ?? v), style: .mono)) }
        if let f = p.fragment { rows.append(MetaRow("Fragment", shown(f), style: .mono)) }
        rows.append(MetaRow("Normalised", p.href, style: .mono))
        // A name that comes twice is a list: in an object the second would hide the first.
        var values: [(key: String, value: JSONValue)] = []
        for (k, v) in query {
            guard let i = values.firstIndex(where: { $0.key == k }) else { values.append((k, .string(v))); continue }
            if case .array(let list) = values[i].value { values[i].value = .array(list + [.string(v)]) } else { values[i].value = .array([values[i].value, .string(v)]) }
        }
        let json = JSONSerializer.string(.object([
            (key: "scheme", value: .string(p.scheme)), (key: "host", value: p.host.map { .string($0) } ?? .null),
            (key: "port", value: p.port.map { .number($0) } ?? .null), (key: "path", value: .string(p.shownPath)),
            (key: "query", value: .object(values)), (key: "fragment", value: p.fragment.map { .string(PercentDecoded($0).text) } ?? .null),
        ]))
        return ToolOutput(text: json, language: .json, facets: [OutputFacet("Rebuilt URL", text: p.href)], metadata: rows, warnings: options.decode ? PercentDecoded.warning(p.broken) : [])
    }

    /// In example.co.uk the part anyone can register under is co.uk.
    private static func isShared(_ labels: [Substring]) -> Bool {
        labels.count > 2 && labels[labels.count - 1].count == 2 && ["co", "com", "org", "net", "ac", "gov", "edu", "ne", "or", "go", "gob", "gouv", "mil", "nom", "sch", "ltd", "plc", "web", "gen", "firm", "ind"].contains(labels[labels.count - 2])
    }

    /// Parameters that only say where a click came from.
    private static let trackers: Set<String> = ["fbclid", "gclid", "gclsrc", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "twclid", "ttclid", "li_fat_id", "igshid", "igsh", "mc_cid", "mc_eid", "_ga", "_gl", "_hsenc", "_hsmi",
                                                "vero_id", "mkt_tok", "oly_anon_id", "oly_enc_id", "rb_clickid", "s_cid", "wickedid", "ref_src", "ref_url", "srsltid", "epik", "scid"]

    /// The address without its tracking parameters, or without its query. What stays is not touched, so it still works.
    static func cleaned(_ line: String, all: Bool) throws -> (url: String, removed: [String]) {
        let url = line.trimmed()
        _ = try parse(url)
        guard let start = url.firstIndex(of: "?"), start < url.firstIndex(of: "#") ?? url.endIndex else { return (url, []) }
        let end = url.firstIndex(of: "#") ?? url.endIndex
        var kept: [Substring] = [], removed: [String] = []
        for pair in url[url.index(after: start)..<end].split(separator: "&") {
            let name = pair.prefix { $0 != "=" }.lowercased()
            if all || name.hasPrefix("utm_") || trackers.contains(name) { removed.append(name) } else { kept.append(pair) }
        }
        return (url[..<start] + (kept.isEmpty ? "" : "?" + kept.joined(separator: "&")) + url[end...], removed)
    }

    static func defaultPort(_ scheme: String?) -> Int? {
        switch scheme?.lowercased() {
        case "http", "ws": 80
        case "https", "wss": 443
        case "ftp": 21
        case "ssh", "sftp": 22
        case "smtp": 25
        case "postgres", "postgresql": 5432
        case "mysql": 3306
        case "redis": 6379
        case "mongodb": 27017
        default: nil
        }
    }

    public static func detect(_ s: String) -> DetectionScore? {
        guard Detect.isSingleLine(s), !s.contains(" "), s.utf8.count < 32 * 1024 else { return nil }
        if s.range(of: "^[a-z][a-z0-9+.-]*://[^\\s]+$", options: [.regularExpression, .caseInsensitive]) != nil {
            return DetectionScore(WebAddress(s)?.host?.isEmpty == false ? 0.95 : 0.75, "URL")
        }
        if s.range(of: "^(www\\.)[a-z0-9-]+(\\.[a-z0-9-]+)+([/?#]\\S*)?$", options: [.regularExpression, .caseInsensitive]) != nil { return DetectionScore(0.85, "URL without scheme") }
        if s.range(of: "^(localhost|(\\d{1,3}\\.){3}\\d{1,3})((:\\d{2,5})/\\S*|/([^\\d\\s]\\S*)?)$|^localhost:\\d{2,5}$", options: [.regularExpression, .caseInsensitive]) != nil { return DetectionScore(0.8, "URL without scheme") }
        if s.range(of: "^[a-z0-9-]+(\\.[a-z0-9-]+)+(/[^\\s]*)?(\\?[^\\s]*)?$", options: [.regularExpression, .caseInsensitive]) != nil, s.contains("/") || s.contains("?"),
           s.range(of: "^[a-z0-9.-]*\\.[a-z]{2,}[/?]", options: [.regularExpression, .caseInsensitive]) != nil { return DetectionScore(0.65, "URL without scheme") }
        return nil
    }
}
