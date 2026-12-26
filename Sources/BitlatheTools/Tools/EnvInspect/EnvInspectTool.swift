import Foundation
import BitlatheCore

public struct EnvInspectTool: DevTool {
    public static let id = "env.inspect"
    public static let name = ".env Inspector"
    public static let summary = "Parse and validate .env files, flag duplicates, mask secrets, and convert to JSON, Docker, shell or Kubernetes"
    public static let category = ToolCategory.inspect
    public static let symbol = "key.viewfinder"
    public static let keywords = ["env", "dotenv", "environment", "variables", "secrets", "docker", "kubernetes", "secret", "export", "config"]
    public static let io = ToolIO.text(.dotenv, .json)
    public static let samples = [ToolSample("Sample .env", "# Database\nDATABASE_URL=postgres://user:pass@localhost:5432/app\nAPI_KEY=sk_live_51Hxxxxxxxxxxxxxxxxxxxxxx\nDEBUG=true\nPORT=3000\nMESSAGE=\"Hello ${USER}\"\nEMPTY=\nPORT=3001\nbad key=1\nexport NODE_ENV=production")]
    public static let optionFields: [OptionField] = [
        .picker("output", "Show as", [.init("json", "JSON"), .init("values", "Names and values"), .init("docker", "docker run --env"), .init("compose", "Compose environment:"), .init("shell", "export …"), .init("k8s", "Kubernetes Secret"), .init("k8sconfig", "Kubernetes ConfigMap"), .init("dotenv", "Normalised .env"), .init("github", "GitHub Actions env")], default: "json"),
        .toggle("mask", "Hide secrets on screen", default: true, help: "Only on screen: Copy and Save always give the real values"),
        .toggle("expand", "Expand ${VAR} references", default: true),
        .text("secretName", "Secret name", placeholder: "app-secrets", default: "app-secrets", visibleWhen: ("output", ["k8s", "k8sconfig"])),
    ]
    public struct Options: ToolOptions {
        public var output = "json"
        public var mask = true
        public var expand = true
        public var secretName = "app-secrets"
        public init() {}
    }
    public init() {}

    public struct Entry: Sendable, Equatable {
        public var key: String
        public var value: String
        public var line: Int
        public var quoted: Bool
        public var isSecret: Bool
        public var comment: String?
        /// Single-quoted values are literal: no `$VAR` expansion.
        public var literal = false
        /// The value with a NUL before each `$` that was escaped, where there is one.
        var template: String?
        /// A later line sets the same key. It still counts for the lines between the two.
        var isReplaced = false
    }

    /// Names that mean something to hide. Hiding a harmless value costs a click, showing a password cannot be undone.
    static let secretPattern = "(?i)(secret|password|passwd|passphrase|pwd|pass$|(^|[_.-])pass[_.-]|token|(^|[_.-])keys?$|api[_-]?key|private[_-]?key|encryption[_-]?key|auth(?!or)|credential|access[_-]?key|signing|salt|dsn|cookie|webhook|connection[_-]?string|_url$|^url$)"
    /// Values that are keys or tokens whatever they are called.
    static let secretValuePattern = "^((sk|pk|rk|ghp|gho|ghs|xox[abprs]|AKIA|ASIA|AIza|ya29)[_-]?[A-Za-z0-9]{8,}|(sk|pk|rk)_(live|test)_|github_pat_|glpat-|npm_[A-Za-z0-9]{8,}|eyJ[\\w-]+\\.|-----BEGIN [A-Z ]*PRIVATE KEY)|://[^/:@]*:[^@/]+@"

    static func isSecret(_ key: String, _ value: String) -> Bool {
        guard !value.isEmpty else { return false }
        return key.range(of: secretPattern, options: .regularExpression) != nil || value.range(of: secretValuePattern, options: .regularExpression) != nil
    }

    public static func parse(_ text: String) -> (entries: [Entry], warnings: [(line: Int, message: String)]) {
        let all = parseAll(text)
        return (all.entries.filter { !$0.isReplaced }, all.warnings)
    }

    /// Whether a line cannot be read as it was meant. A name in small letters or an empty value is only worth a word.
    private static func isBroken(_ message: String) -> Bool { ["No '='", "Empty key", "Invalid key", "Unexpected text", "Unterminated"].contains { message.hasPrefix($0) } }

    static func parseAll(_ text: String) -> (entries: [Entry], warnings: [(line: Int, message: String)]) {
        var entries: [Entry] = []
        var warnings: [(Int, String)] = []
        let lines = text.components(separatedBy: "\n")
        var i = 0
        while i < lines.count {
            var line = lines[i].removingSuffix("\r")
            let lineNo = i + 1
            i += 1
            let trimmed = line.trimmed()
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if trimmed.hasPrefix("export ") { line = String(trimmed.dropFirst(7)) }
            guard let eq = line.firstIndex(of: "=") else { warnings.append((lineNo, "No '=' found: \"\(trimmed.prefix(40))\"")); continue }
            let key = line[..<eq].trimmed()
            var rawValue = String(line[line.index(after: eq)...])
            if key.isEmpty { warnings.append((lineNo, "Empty key")); continue }
            if key.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) == nil { warnings.append((lineNo, "Invalid key \"\(key)\" (use letters, digits and _)")) }
            else if key != key.uppercased(), key.range(of: "[a-z]", options: .regularExpression) != nil { warnings.append((lineNo, "Key \"\(key)\" is not UPPER_CASE")) }
            var value = rawValue.trimmed()
            var quoted = false
            var literal = false
            var template: String?
            var comment: String?
            if value.hasPrefix("\"") {
                // Multi-line double-quoted value
                var body = String(value.dropFirst())
                while !Self.endsQuoted(body, "\""), i < lines.count { body += "\n" + lines[i].removingSuffix("\r"); i += 1 }
                if let end = Self.closingQuote(body, "\"") {
                    let rest = body[body.index(after: end)...].trimmed()
                    if rest.hasPrefix("#") { comment = String(rest.dropFirst()).trimmed() } else if !rest.isEmpty { warnings.append((lineNo, "Unexpected text after closing quote")) }
                    body = String(body[..<end])
                } else { warnings.append((lineNo, "Unterminated double quote")) }
                value = BackslashTool.unescape(body)
                if body.contains("\\$") {
                    template = BackslashTool.unescape(body.replacingOccurrences(of: "(?<!\\\\)((?:\\\\\\\\)*)\\\\\\$", with: "$1\\\\0\\$", options: .regularExpression))
                    value = template?.replacingOccurrences(of: "\0", with: "") ?? value
                }
                quoted = true
            } else if value.hasPrefix("'") {
                var body = String(value.dropFirst())
                while !body.contains("'"), i < lines.count { body += "\n" + lines[i].removingSuffix("\r"); i += 1 }
                if let end = body.firstIndex(of: "'") {
                    let rest = body[body.index(after: end)...].trimmed()
                    if rest.hasPrefix("#") { comment = String(rest.dropFirst()).trimmed() }
                    body = String(body[..<end])
                } else { warnings.append((lineNo, "Unterminated single quote")) }
                value = body
                quoted = true
                literal = true
            } else {
                if let hash = value.range(of: " #") { comment = String(value[hash.upperBound...]).trimmed(); value = String(value[..<hash.lowerBound]).trimmed() }
                if value.contains(" "), !value.hasPrefix("`") { warnings.append((lineNo, "Unquoted value with spaces for \(key); quote it")) }
            }
            rawValue = ""
            let isSecret = isSecret(key, value)
            if let dup = entries.firstIndex(where: { $0.key == key && !$0.isReplaced }) {
                warnings.append((lineNo, "Duplicate key \(key) (first defined on line \(entries[dup].line)); last value wins"))
                entries[dup].isReplaced = true
            }
            if value.isEmpty { warnings.append((lineNo, "\(key) is empty")) }
            entries.append(Entry(key: key, value: value, line: lineNo, quoted: quoted, isSecret: isSecret, comment: comment, literal: literal, template: template))
        }
        return (entries, warnings)
    }

    static func endsQuoted(_ s: String, _ q: Character) -> Bool { closingQuote(s, q) != nil }
    static func closingQuote(_ s: String, _ q: Character) -> String.Index? {
        var i = s.startIndex
        while i < s.endIndex {
            if s[i] == "\\" { i = s.index(i, offsetBy: 2, limitedBy: s.endIndex) ?? s.endIndex; continue }
            if s[i] == q { return i }
            i = s.index(after: i)
        }
        return nil
    }

    public static func expand(_ entries: [Entry]) -> [Entry] { expanding(entries).entries }

    /// Fills in the references from the lines above each, as a shell does, and says which ones nothing was found for.
    static func expanding(_ entries: [Entry]) -> (entries: [Entry], missing: [(line: Int, message: String)]) {
        var map: [String: String] = [:], missing: [(line: Int, message: String)] = []
        var out = entries
        func filled(_ s: String, line: Int, depth: Int = 0) -> String {
            var result = "", i = s.startIndex
            while i < s.endIndex {
                let n = s.index(after: i)
                if s[i] == "\0", n < s.endIndex, s[n] == "$" { result += "$"; i = s.index(after: n); continue }
                guard s[i] == "$", n < s.endIndex else { result.append(s[i]); i = n; continue }
                if s[n] == "{", let close = closingBrace(s, from: n) {
                    let inner = s[s.index(after: n)..<close], name = String(inner.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
                    let rest = inner.dropFirst(name.count), value = map[name]
                    // With a colon an empty value counts as none.
                    let isSet = rest.hasPrefix(":") ? value?.isEmpty == false : value != nil
                    let sign = rest.drop { $0 == ":" }.first, other = depth < 20 ? { filled(String(rest.drop { $0 == ":" }.dropFirst()), line: line, depth: depth + 1) } : { "" }
                    switch sign {
                    case "-", "=": result += isSet ? value ?? "" : other()
                    case "+": result += isSet ? other() : ""
                    default:
                        if value == nil { missing.append((line, "${\(name)} is not set above this line, so it is empty")) }
                        result += value ?? ""
                    }
                    i = s.index(after: close)
                    continue
                }
                let name = String(s[n...].prefix { $0.isLetter || $0.isNumber || $0 == "_" })
                if let value = map[name] { result += value; i = s.index(n, offsetBy: name.count); continue }
                if name.first.map({ !$0.isNumber }) == true { missing.append((line, "$\(name) is not set above this line and stays as it is; a shell would leave it out")) }
                result.append("$")
                i = n
            }
            return result
        }
        for (i, e) in entries.enumerated() {
            if !e.literal { out[i].value = filled(e.template ?? e.value, line: e.line) }
            map[e.key] = out[i].value
        }
        return (out, missing)
    }

    /// The brace that ends `${A:-${B}}`, with those inside it passed over.
    private static func closingBrace(_ s: String, from open: String.Index) -> String.Index? {
        var depth = 0
        for i in s[open...].indices {
            if s[i] == "{" { depth += 1 } else if s[i] == "}" { depth -= 1; if depth == 0 { return i } }
        }
        return nil
    }

    public static func mask(_ v: String) -> String {
        // Of an address with a password in it, the rest is what one looks for. A query may hold a key of its own.
        if !v.contains("?"), let r = v.range(of: "(?<=://)[^/:@]*:[^@/]+(?=@[^@]*$)", options: .regularExpression) {
            return v[..<r.lowerBound] + (v[r].split(separator: ":", omittingEmptySubsequences: false).first ?? "") + ":••••" + v[r.upperBound...]
        }
        // The ends help to tell long keys apart. Of a password they would give away half.
        guard v.count >= 24 else { return String(repeating: "•", count: min(max(v.count, 4), 12)) }
        return v.prefix(3) + String(repeating: "•", count: min(v.count - 6, 12)) + v.suffix(3)
    }

    /// The first line as it can be shown where nobody asked to see it. Nil when there is nothing in it to hide.
    public static func maskedFirstLine(of text: String) -> String? {
        let sample = String(text.prefix(4000)), first = String(sample.prefix { !$0.isNewline })
        guard let entry = parse(sample).entries.first(where: { $0.line == 1 }) ?? parse(first).entries.first, entry.isSecret, let eq = first.firstIndex(of: "=") else { return nil }
        return String(first[...eq]) + String(mask(entry.value).prefix { !$0.isNewline })
    }

    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text
        guard !text.trimmed().isEmpty else { throw ToolError.emptyInput }
        var (entries, warns) = Self.parseAll(text)
        if options.expand {
            let filled = Self.expanding(entries)
            entries = filled.entries
            warns += filled.missing
        }
        entries.removeAll(where: \.isReplaced)
        let masks = options.mask && entries.contains(where: \.isSecret)
        // Secrets are hidden from whoever is looking over a shoulder, not from the file they are being copied into.
        let display = entries.map { e -> Entry in
            var e = e
            if masks, e.isSecret { e.value = Self.mask(e.value) }
            return e
        }
        // Names and values: read from the list, copied as the file they came from.
        if options.output == "values" {
            var result = ToolOutput(.none, metadata: display.map { e in
                MetaRow(e.key, e.value.isEmpty ? "(empty)" : e.value, style: .mono, copy: entries.first { $0.key == e.key }?.value ?? e.value)
            }, annotations: Self.annotations(warns, in: text), warnings: warns.map { "Line \($0.line): \($0.message)" }, isValid: !warns.contains { Self.isBroken($0.message) })
            result.whole = .text(text)
            return result
        }
        let (out, lang) = Self.write(display, as: options.output, name: options.secretName, masked: masks, expanded: options.expand)
        let secrets = entries.filter(\.isSecret).count
        var rows = [MetaRow("Variables", "\(entries.count)"), MetaRow("Secrets detected", "\(secrets)", style: secrets > 0 ? .warning : .plain)]
        for (e, real) in zip(display, entries) { rows.append(MetaRow(e.key, e.value, style: .mono, copy: real.value)) }
        var result = ToolOutput(text: out, language: lang, metadata: rows, annotations: Self.annotations(warns, in: text), warnings: warns.map { "Line \($0.line): \($0.message)" }, isValid: !warns.contains { Self.isBroken($0.message) })
        if masks { result.whole = .text(Self.write(entries, as: options.output, name: options.secretName, masked: false, expanded: options.expand).text) }
        return result
    }

    private static func annotations(_ warnings: [(line: Int, message: String)], in text: String) -> [Annotation] {
        warnings.map { w in
            let start = text.utf16Offset(line: w.line), end = text.utf16Offset(line: w.line + 1)
            return Annotation(.input, range: start..<max(start + 1, end - 1), style: .warning, tooltip: w.message)
        }
    }

    /// The variables in the chosen form. `masked` says their secrets are already hidden, which Base64 would undo.
    static func write(_ entries: [Entry], as output: String, name: String, masked: Bool, expanded: Bool = true) -> (text: String, language: CodeLanguage) {
        let name = name.isEmpty ? "app-secrets" : name
        func lines(_ separator: String = "\n", _ line: (Entry) -> String) -> String { entries.map(line).joined(separator: separator) }
        switch output {
        case "docker":
            return ("docker run \\\n" + lines(" \\\n") { "  --env \($0.key)=\(CurlParser.shellQuote($0.value))" } + " \\\n  image:tag", .shell)
        // Compose fills in $X itself, and takes $$ for a dollar. A reference that was left alone is meant to be one.
        case "compose": return ("environment:\n" + lines { "  \($0.key): \(JSONSerializer.quoted(expanded || $0.literal ? $0.value.replacingOccurrences(of: "$", with: "$$") : $0.template?.replacingOccurrences(of: "\0$", with: "$$") ?? $0.value))" }, .yaml)
        case "shell": return (lines { "export \($0.key)=\(CurlParser.shellQuote($0.value))" }, .shell)
        case "k8s":
            return ("apiVersion: v1\nkind: Secret\nmetadata:\n  name: \(name)\ntype: Opaque\ndata:\n"
                + lines { "  \($0.key): \(masked && $0.isSecret ? $0.value : Data($0.value.utf8).base64EncodedString())" }, .yaml)
        case "k8sconfig":
            return ("apiVersion: v1\nkind: ConfigMap\nmetadata:\n  name: \(name)\ndata:\n" + lines { "  \($0.key): \(JSONSerializer.quoted($0.value))" }, .yaml)
        case "dotenv":
            return (lines { e in
                // A dollar that is one, and not a reference, has to say so to whoever reads this next.
                let isPlain = expanded || e.literal
                let needsQuotes = e.value.isEmpty || e.value.contains { " #\n\r\t\"'`".contains($0) } || e.template != nil || isPlain && e.value.contains("$")
                let quoted = isPlain ? JSONSerializer.quoted(e.value).replacingOccurrences(of: "$", with: "\\$") : JSONSerializer.quoted(e.template ?? e.value).replacingOccurrences(of: "\\u0000$", with: "\\$")
                return "\(e.key)=\(needsQuotes ? quoted : e.value)" + (e.comment.map { "  # \($0)" } ?? "")
            }, .dotenv)
        case "github": return ("env:\n" + lines { "  \($0.key): \($0.isSecret ? "${{ secrets.\($0.key) }}" : JSONSerializer.quoted($0.value))" }, .yaml)
        default: return (JSONSerializer.string(.object(entries.map { (key: $0.key, value: .string($0.value)) })), .json)
        }
    }

    public static func detect(_ s: String) -> DetectionScore? {
        let lines = s.split(separator: "\n").map { $0.trimmed() }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
        // One assignment counts when the name cannot be anything else: DATABASE_URL=…, export NODE_ENV=…
        if lines.count == 1 { return lines[0].range(of: "^(export [A-Za-z_][A-Za-z0-9_]*|[A-Z][A-Z0-9]*_[A-Z0-9_]+|[A-Z]{4,})=\\S", options: .regularExpression) != nil ? DetectionScore(0.8, ".env variables", options: ["output": .string("values")]) : nil }
        guard lines.count >= 2 else { return nil }
        let kv = lines.filter { $0.range(of: "^(export )?[A-Z][A-Z0-9_]*=", options: .regularExpression) != nil }.count
        if kv >= 2 && kv * 10 >= lines.count * 7 { return DetectionScore(0.9, ".env variables", options: ["output": .string("values")]) }
        // server.port=8080, one per line (Java properties, lower-case .env files). Sections make it an INI file.
        let settings = lines.filter { $0.range(of: "^(export )?[A-Za-z_][\\w.-]*=\\S*( .*)?$", options: .regularExpression) != nil }.count
        return settings == lines.count ? DetectionScore(0.75, "Settings", options: ["output": .string("values")]) : nil
    }
}
