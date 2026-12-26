import Foundation
import BitlatheCore

/// What a tool's two sides are called: "YAML" to "JSON", "Text" to "SHA-256". One place, so the tool screen, its copy
/// button and VoiceOver all say the same thing. When nothing better is known the sides are
/// "Source" and "Result".
public struct PaneLabels: Equatable, Sendable {
    public var source: String
    public var result: String
    /// What the screen calls the result, in the words of the home page: "Decoded Base64" where the side is just "Text".
    public var title: String
    /// The option changes that turn the conversion round, for tools that work both ways. Empty when putting the
    /// result back in is all it takes (the direction is worked out from the text). Nil for one-way tools.
    public var reversal: OptionValues?

    public init(source: String, result: String, reversal: OptionValues? = nil) {
        self.source = source
        self.result = result
        title = result
        self.reversal = reversal
    }

    /// What an empty source asks for.
    public var invitation: String {
        guard source != "Source" else { return "Paste or type something to start" }
        // "Text" is an ordinary word inside a sentence. "Markdown", "JSON" and "TypeScript" are names.
        let first = source.prefix { $0 != " " }
        let isName = first == "Markdown" || first.dropFirst().contains { !$0.isLowercase }
        return "Paste or type \(isName ? source : source.prefix(1).lowercased() + source.dropFirst())"
    }

    @MainActor
    public init(_ session: ToolSession) {
        self.init(tool: session.tool, options: session.options, input: session.inputText, output: session.output)
    }

    public init(tool: AnyTool, options: OptionValues, input: String = "", output: ToolOutput? = nil) {
        let context = Context(tool: tool, options: options, input: input, output: output)
        self = context.formatter ?? context.direction ?? context.special ?? context.twoWay ?? context.fallback
        title = context.title(for: self)
    }
}

private struct Context {
    let tool: AnyTool
    let options: OptionValues
    let input: String
    let output: ToolOutput?

    private func value(_ key: String) -> String {
        (options[key] ?? tool.optionFields.first { $0.key == key }?.defaultValue)?.stringValue ?? ""
    }
    private func choices(_ key: String) -> [OptionChoice] {
        guard let field = tool.optionFields.first(where: { $0.key == key }) else { return [] }
        switch field.kind { case .segmented(let c), .picker(let c): return c; default: return [] }
    }
    private func label(_ key: String) -> String { choices(key).first { $0.value == value(key) }?.label ?? "" }

    // MARK: Titles

    /// The home page's name for this result. There is one table of them, `SmartBox.headline`.
    private var home: String {
        var filled = Dictionary(uniqueKeysWithValues: tool.optionFields.map { ($0.key, $0.defaultValue) })
        filled.merge(options) { _, new in new }
        return SmartBox.headline(tool, options: filled) ?? "Result"
    }

    func title(for labels: PaneLabels) -> String {
        if tool.id == "text.lines" { return home == "Result" ? labels.result : home }
        // Nothing has gone in, so there is no saying which way it went.
        guard labels.reversal != nil, labels.result != "Result" else { return labels.result }
        if tool.category == .convert || ["php.serialize", "binary.decode"].contains(tool.id) { return SmartBox.converted(to: labels.result) }
        return home == "Result" ? labels.result : home
    }

    // MARK: Formatters

    var formatter: PaneLabels? {
        guard tool.category == .format else { return nil }
        if tool.id == "text.lines" {
            let done = ["sort": "Sorted lines", "dedupe": "Unique lines", "reverse": "Reversed lines", "shuffle": "Shuffled lines",
                        "trim": "Trimmed lines", "removeEmpty": "Lines without blanks", "number": "Numbered lines",
                        "affix": "Lines with additions", "join": "Joined lines", "split": "Split lines", "stats": "Line counts", "array": "JSON array", "keep": "Matching lines", "drop": "Remaining lines",
                        "first": "First lines", "last": "Last lines", "skip": "Remaining lines", "skipLast": "Remaining lines", "replace": "Changed lines"]
            return PaneLabels(source: "Lines", result: done[value("operation")] ?? "Lines")
        }
        // SCSS, LESS and ERB are highlighted as their nearest language, so the name says more than the language does.
        let suffix = " Formatter"
        let what = tool.name.hasSuffix(suffix) ? String(tool.name.dropLast(suffix.count)) : named(tool.io.inputLanguage) ?? "Source"
        if let verdict = SmartBox.verdict(tool, options: options, output: output, failed: false) { return PaneLabels(source: what, result: verdict.title) }
        let done = ["minify": "Minified", "validate": "Checked"][value("mode")] ?? "Formatted"
        return PaneLabels(source: what, result: "\(done) \(what)")
    }

    // MARK: "YAML → JSON"

    /// Tools whose `direction` choices are written "A → B". On Auto the language of the result says which one ran.
    var direction: PaneLabels? {
        let pairs = choices("direction").compactMap { c -> (value: String, from: String, to: String)? in
            let sides = c.label.components(separatedBy: " → ")
            return sides.count == 2 ? (c.value, Self.side(sides[0]), Self.side(sides[1])) : nil
        }
        guard pairs.count == 2 else { return nil }
        let chosen = value("direction")
        if let i = pairs.firstIndex(where: { $0.value == chosen }) {
            return PaneLabels(source: pairs[i].from, result: pairs[i].to, reversal: ["direction": .string(pairs[1 - i].value)])
        }
        guard let output, !output.payload.isEmpty else { return PaneLabels(source: "\(pairs[0].from) or \(pairs[1].from)", result: "Result", reversal: [:]) }
        let ran = pairs.first { $0.to == named(output.language) } ?? pairs.first { $0.to != "JSON" } ?? pairs[0]
        return PaneLabels(source: ran.from, result: ran.to, reversal: [:])
    }

    private static func side(_ s: String) -> String {
        ["Query": "Query string", "plist": "Property list", "PHP": "PHP array"][s] ?? s
    }

    // MARK: Encode and decode

    /// Tools with a mode that has an opposite. The plain side is "Text" and the other is what it is encoded as.
    var twoWay: PaneLabels? {
        let opposites = [("encode", "decode"), ("escape", "unescape"), ("compress", "decompress"), ("encrypt", "decrypt"), ("serialize", "unserialize")]
        let offered = Set(choices("mode").map(\.value)), mode = value("mode")
        guard let pair = opposites.first(where: { offered.isSuperset(of: [$0.0, $0.1]) }) else { return nil }
        let plain: String, encoded: String
        switch tool.id {
        case "base64.text": (plain, encoded) = ("Text", "Base64")
        case "base32.text": (plain, encoded) = ("Text", "Base32")
        case "base58.text": (plain, encoded) = (value("inputHex") == "true" && mode == "encode" ? "Hex" : "Text", "Base58")
        case "base85.text": (plain, encoded) = ("Text", value("variant") == "rfc1924" ? "Base85" : label("variant"))
        case "url.encode": (plain, encoded) = ("Text", "URL-encoded")
        case "html.entities": (plain, encoded) = ("Text", "HTML entities")
        case "text.backslash": (plain, encoded) = ("Text", "Escaped text")
        case "unicode.escape": (plain, encoded) = ("Text", "Unicode escapes")
        case "punycode.idn": (plain, encoded) = ("Domain", "Punycode")
        case "quoted.printable": (plain, encoded) = ("Text", "Quoted-printable")
        case "string.escape": (plain, encoded) = ("Text", "\(label("language")) string")
        case "hex.text": (plain, encoded) = ("Text", label("format"))
        case "compress.text": (plain, encoded) = ("Text", value("algorithm") == "auto" ? "Compressed" : label("algorithm").replacingOccurrences(of: " (raw)", with: ""))
        case "aes.gcm": (plain, encoded) = ("Text", "Encrypted text")
        case "binary.decode":
            let format = value("format") == "auto" ? (output?.metadata.first { $0.label == "Format" }?.value ?? "Binary") : label("format")
            // Protobuf can be read without its schema, but not written.
            if format == "Protobuf" { return PaneLabels(source: format, result: "JSON") }
            (plain, encoded) = ("JSON", format)
        case "php.serialize":
            // On Auto the result says which way it went: JSON only comes out of unserialising.
            if mode == "auto" {
                guard let output, !output.payload.isEmpty else { return PaneLabels(source: "JSON or serialised PHP", result: "Result", reversal: [:]) }
                return output.language == .json ? PaneLabels(source: "Serialised PHP", result: "JSON", reversal: [:])
                                                : PaneLabels(source: "JSON", result: "Serialised PHP", reversal: [:])
            }
            (plain, encoded) = ("JSON", "Serialised PHP")
        default: (plain, encoded) = ("Text", "Encoded")
        }
        return mode == pair.1 ? PaneLabels(source: encoded, result: plain, reversal: ["mode": .string(pair.0)])
                              : PaneLabels(source: plain, result: encoded, reversal: ["mode": .string(pair.1)])
    }

    // MARK: Everything with a name of its own

    var special: PaneLabels? {
        func pair(_ a: String, _ b: String) -> PaneLabels { PaneLabels(source: a, result: b) }
        let mode = value("mode")
        switch tool.id {
        case "json.to-code": return pair("JSON", label("language"))
        case "curl.to-code": return pair("cURL", label("target"))
        case "code.to-curl": return pair("Code or HTTP request", "cURL")
        case "html.to-jsx": return pair("HTML", value("typescript") == "true" && value("component") == "true" ? "TSX" : "JSX")
        case "svg.to-css": return pair("SVG", value("output") == "uri" ? "Data URI" : "CSS")
        case "svg.to-code": return pair("SVG", label("target"))
        case "svg.optimize": return pair("SVG", "Optimised SVG")
        case "text.case": return pair("Text", value("target") == "all" ? "Every case" : label("target"))
        case "math.calc": return pair("Sum", "Answer")
        case "number.base": return pair("Number", home)
        case "convert.bytesize": return pair("Size", home)
        case "convert.units": return pair("Measurement", home)
        case "csv.viewer": return pair("CSV", "Table")
        case "data.pick": return pair("Data", ["keys": "Names", "values": "Values"][value("show")] ?? "Picked rows")
        case "log.view": return pair("Log text", ["errors": "Errors", "warnings": "Warnings"][value("level")] ?? "Log")
        case "code.view": return pair("Code", output?.metadata.first.map { $0.value == "Not recognised" ? "Coloured code" : Detect.codeName(language: $0.value) } ?? "Coloured code")
        case "base64.image": return output?.payload.kindName.hasPrefix("image") == true ? pair("Base64", "Image") : pair("Image", ["datauri": "Data URI", "raw": "Base64", "img": "HTML image", "css": "CSS"][value("output")] ?? "Base64")
        case "time.unix": return pair("Time", home)
        case "cron.parse": return pair("Cron expression", home)
        case "gha.visualize": return pair("Workflow", "Diagram")
        case "k8s.visualize": return pair("Manifests", home)
        case "url.parse": return pair("URL", home)
        case "useragent.parse": return pair("User agent", home)
        case "http.reference": return pair("Look up", "Matches")
        case "mime.lookup": return pair("Type or extension", home)
        case "chmod.calc": return pair("Mode", home)
        case "cidr.calc": return pair("Address block", home)
        case "semver.compare": return mode == "range" ? pair("Versions", "In range") : pair("Versions", "Sorted versions")
        case "env.inspect": return pair(".env", ["json": home, "values": home, "docker": "Docker flags", "compose": "Compose", "shell": "Shell exports", "k8s": "Kubernetes Secret", "k8sconfig": "Kubernetes ConfigMap"][value("output")] ?? label("output"))
        case "jwt.debug": return mode == "sign" ? PaneLabels(source: "Claims", result: "Signed token") : pair("Token", home)
        case "cert.x509": return pair("PEM certificate", home)
        case "ssh.fingerprint": return pair("Public key", home)
        case "regex.test": return pair("Test text", "Matches")
        case "string.inspect": return pair("Text", ["chars": "Characters", "issues": "Issues"][value("view")] ?? home)
        case "color.convert": return pair("Colour code", home)
        case "html.preview": return pair("HTML", home)
        case "markdown.preview": return pair("Markdown", "Rendered Markdown")
        case "hex.viewer": return pair("File or text", "Bytes")
        case "file.checksum": return pair("File", "Checksums")
        case "image.exif": return pair("Image", value("output") == "strip" ? "Image without metadata" : "Metadata")
        case "text.diff": return pair("Original", "Changed")
        case "id.generate":
            if mode == "decode" { return pair("ID", home) }
            return pair("Options", label("kind").components(separatedBy: " (")[0])
        case "hash.generate":
            let name = value("algorithm") == "all" ? "Every hash" : label("algorithm")
            return pair("Text", value("hmac") == "true" && value("algorithm") != "all" ? "HMAC \(name)" : name)
        case "password.hash": return mode == "verify" ? pair("Password", "Check") : pair("Password", "\(label("algorithm")) hash")
        case "random.string":
            let names = ["password": "Password", "passphrase": "Passphrase", "pin": "PIN"]
            return pair("Options", (names[value("kind")] ?? "Random string") + (value("count") == "1" ? "" : "s"))
        case "random.number": return pair("Options", ["dice": "Dice", "coin": "Coin"][value("kind")] ?? (value("count") == "1" ? "Number" : "Numbers"))
        case "lorem.ipsum": return pair("Options", "Placeholder text")
        case "fake.data": return pair("Options", "Fake data")
        case "key.generate": return pair("Options", value("kind") == "symmetric" ? "Secret key" : "Key pair")
        case "oauth.pkce": return pair("Verifier", "PKCE values")
        case "qr.code": return mode == "read" ? pair("QR image", "Contents") : pair("Text", "QR code")
        case "barcode": return mode == "read" ? pair("Barcode image", "Contents") : pair("Text", "\(label("symbology")) barcode")
        case "image.placeholder": return pair("Size", home)
        case "icon.set": return pair("Image", "Icon set")
        case "gitignore.build": return pair("Templates", ".gitignore")
        case "image.convert": return pair("Image", value("format") == "same" ? "Converted image" : "\(label("format")) image")
        case "ocr.text": return pair("Image", "Text")
        default: return nil
        }
    }

    // MARK: Scripts, pipelines, anything new

    var fallback: PaneLabels {
        let source = switch tool.io.input {
        case .image: "Image"
        case .file: "File"
        case .none: "Options"
        case .text, .binary: named(tool.io.inputLanguage) ?? "Source"
        }
        let result = switch tool.io.output {
        case .image: "Image"
        default: named(output?.language ?? .plain) ?? named(tool.io.outputLanguage) ?? "Result"
        }
        return PaneLabels(source: source, result: result == source ? "Result" : result)
    }

    private func named(_ language: CodeLanguage) -> String? { language == .plain ? nil : language.displayName }
}
