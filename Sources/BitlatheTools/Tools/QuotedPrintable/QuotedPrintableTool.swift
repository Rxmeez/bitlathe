import Foundation
import BitlatheCore

public struct QuotedPrintableTool: DevTool {
    public static let id = "quoted.printable"
    public static let seesLineEndings = true
    public static let name = "Quoted-Printable"
    public static let summary = "Encode and decode MIME quoted-printable text (and =?UTF-8?Q?…?= headers)"
    public static let category = ToolCategory.encode
    public static let symbol = "envelope"
    public static let keywords = ["quoted-printable", "mime", "email", "encode", "decode", "=?utf-8?q?"]
    public static let samples = [ToolSample("Encode", "Grüße aus München — a line that is long enough to need a soft line break somewhere around here."),
                                 ToolSample("Decode", "Gr=C3=BC=C3=9Fe aus M=C3=BCnchen =E2=80=94 soft=\nline break", options: ["mode": .string("decode")])]
    public static let optionFields: [OptionField] = [.encodeDecode]
    public struct Options: ToolOptions {
        public var mode = "encode"
        public init() {}
    }
    public init() {}

    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text
        guard !text.isEmpty else { throw ToolError.emptyInput }
        if options.mode == "encode" {
            var out = ""
            var lineLen = 0
            func emit(_ s: String) {
                if lineLen + s.count > 75 { out += "=\r\n"; lineLen = 0 }
                out += s
                lineLen += s.count
            }
            let bytes = Array(text.utf8)
            for (i, b) in bytes.enumerated() {
                if b == 0x0D, i + 1 < bytes.count, bytes[i + 1] == 0x0A { continue }
                if b == 0x0A { out += "\r\n"; lineLen = 0; continue }
                let isLast = i == bytes.count - 1 || bytes[i + 1] == 0x0A || (bytes[i + 1] == 0x0D)
                if (b >= 33 && b <= 126 && b != 61) || ((b == 32 || b == 9) && !isLast) { emit(String(UnicodeScalar(b))) }
                else { emit(String(format: "=%02X", b)) }
            }
            return ToolOutput(text: out.replacingOccurrences(of: "\r\n", with: "\n"))
        }
        var warnings: [String] = []
        // The rest of a message has a charset of its own, named in its headers.
        let named = text.captures("(?i)charset\\s*=\\s*\"?([A-Za-z0-9_.:-]+)")?[1]
        var isGuess = false
        func body(_ s: String) -> String {
            let bytes = Self.bytes(s)
            if let named, let t = Self.text(bytes, charset: named) { return t }
            if let t = Self.text(bytes, charset: "utf-8") { return t }
            isGuess = true
            return Self.text(bytes, charset: "windows-1252") ?? Self.text(bytes, charset: "iso-8859-1") ?? String(decoding: bytes, as: UTF8.self)
        }
        // =?ISO-8859-1?Q?=E9?= in a header. The space between two of them is not part of the text, and a letter may begin in one
        // and end in the next.
        let word = "=\\?[^?\\s]+\\?[QqBb]\\?[^?]*\\?="
        guard let words = try? NSRegularExpression(pattern: "\(word)(?:\\s+\(word))*"), let one = try? NSRegularExpression(pattern: word) else { return ToolOutput(text: body(text)) }
        var out = "", end = text.startIndex
        for m in words.matches(in: text, range: text.nsRange) {
            guard let r = Range(m.range, in: text) else { continue }
            out += body(String(text[end..<r.lowerBound]))
            end = r.upperBound
            var parts: [(charset: String, bytes: [UInt8], source: String)] = []
            for w in one.matches(in: text, range: m.range).compactMap({ Range($0.range, in: text) }) {
                let source = String(text[w])
                guard let c = source.captures("=\\?([^?*\\s]+)(?:\\*[^?]*)?\\?([QqBb])\\?([^?]*)\\?=") else { continue }
                let base64 = c[3].filter { !$0.isWhitespace && $0 != "=" }
                let bytes = c[2].lowercased() == "q" ? Self.bytes(c[3].replacingOccurrences(of: "_", with: " ")) : Data(base64Encoded: base64 + String(repeating: "=", count: (4 - base64.count % 4) % 4)).map(Array.init)
                guard let bytes else { parts.append(("", [], source)); continue }
                if let last = parts.last, last.charset == c[1].lowercased() { parts[parts.count - 1].bytes += bytes; parts[parts.count - 1].source += " " + source } else { parts.append((c[1].lowercased(), bytes, source)) }
            }
            for p in parts {
                if let t = Self.text(p.bytes, charset: p.charset) { out += t } else {
                    out += p.source
                    warnings.append("\(p.source.prefix(60)) is left as it is: \(p.charset.isEmpty ? "its Base64 is broken" : "its bytes are not \(p.charset)")")
                }
            }
        }
        out += body(String(text[end...]))
        if isGuess { warnings.append("These bytes are not UTF-8, and no charset is named, so they are read as Windows-1252") }
        return ToolOutput(text: out, warnings: warnings)
    }

    /// The bytes as text, or nil when they are none in that charset or nobody knows it.
    static func text(_ bytes: [UInt8], charset: String) -> String? {
        let encoding = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
        guard encoding != kCFStringEncodingInvalidId else { return nil }
        // The label says Latin 1 and the bytes are what Windows calls so: curly quotes sit where Latin 1 has nothing.
        let isWindows = charset.lowercased() == "iso-8859-1" && bytes.contains { (0x80...0x9F).contains($0) }
        return String(data: Data(bytes), encoding: isWindows ? .windowsCP1252 : String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding)))
    }

    static func bytes(_ s: String) -> [UInt8] {
        let u = Array(s.utf8)
        var out: [UInt8] = [], i = 0
        func hex(_ b: UInt8) -> UInt8? {
            switch b {
            case 0x30...0x39: b - 0x30
            case 0x41...0x46: b - 0x37
            case 0x61...0x66: b - 0x57
            default: nil
            }
        }
        while i < u.count {
            if u[i] == 0x3D {
                // A soft line break, which may have spaces before it.
                var j = i + 1
                while j < u.count, u[j] == 0x20 || u[j] == 0x09 { j += 1 }
                if j < u.count, u[j] == 0x0D || u[j] == 0x0A { i = u[j] == 0x0D && j + 1 < u.count && u[j + 1] == 0x0A ? j + 2 : j + 1; continue }
                if i + 2 < u.count, let a = hex(u[i + 1]), let b = hex(u[i + 2]) { out.append(a << 4 | b); i += 3; continue }
            }
            out.append(u[i])
            i += 1
        }
        return out
    }

    public static func detect(_ s: String) -> DetectionScore? {
        if s.range(of: "=\\?[\\w-]+\\?[QqBb]\\?[^?\\s]*\\?=", options: .regularExpression) != nil { return DetectionScore(0.9, "MIME encoded-word", options: ["mode": .string("decode")]) }
        // status=200 took=12 looks like it as well, so there must be an accented letter (=C3=A9), an escaped "=" or a soft line break.
        let n = s.matches(of: /=[0-9A-F]{2}/).count
        guard n >= 2, !s.contains("%"), s.range(of: "=[C-F][0-9A-F]=[89AB][0-9A-F]|=3D|=\\r?\\n", options: .regularExpression) != nil else { return nil }
        return DetectionScore(n >= 3 ? 0.75 : 0.65, "Quoted-printable", options: ["mode": .string("decode")])
    }
}
