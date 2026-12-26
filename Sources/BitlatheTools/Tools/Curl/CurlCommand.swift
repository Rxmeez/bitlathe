import Foundation
import BitlatheCore

/// A parsed HTTP request shared by cURL → code and code → cURL.
struct HTTPRequestModel {
    /// One field of a multipart form: a text, or the path of a file.
    struct FormPart {
        var name: String
        var value: String
        var isFile = false
        var filename: String?
        var type: String?
    }
    var method = "GET"
    var url = ""
    var headers: [(String, String)] = []
    var body: String?
    /// The path of a file whose contents are the body.
    var bodyFile: String?
    var form: [FormPart] = []
    var basicAuth: (String, String)?
    var insecure = false
    var followRedirects = false
    var compressed = false
    var timeout: Double?
    var proxy: String?
    /// What the result does not say, in words for the person who reads it.
    var warnings: [String] = []

    func header(_ name: String) -> String? { headers.first { $0.0.lowercased() == name.lowercased() }?.1 }
    var contentType: String? { header("content-type") }
    /// The body as JSON, when it is sent as JSON and writing it as a literal loses nothing.
    var json: JSONValue? {
        guard let body, contentType?.lowercased().contains("json") == true, let v = try? JSONParser.parse(body) else { return nil }
        func isSafe(_ v: JSONValue) -> Bool {
            switch v {
            case .number(let n):
                // 12345678901234567890 is another number once JavaScript has read it.
                guard let d = Double(n), d.isFinite else { return false }
                return Decimal(string: n) == Decimal(string: "\(d)")
            case .array(let a): return a.allSatisfy(isSafe)
            case .object(let o): return Set(o.map(\.key)).count == o.count && o.allSatisfy { isSafe($0.value) && $0.key != "__proto__" }
            default: return true
            }
        }
        switch v { case .array, .object: return isSafe(v) ? v : nil; default: return nil }
    }
    mutating func warn(_ s: String) { if !warnings.contains(s) { warnings.append(s) } }

    /// A header sent twice means the same as one with both values, and most languages keep headers in a dictionary.
    mutating func mergeHeaders() {
        var out: [(String, String)] = []
        for h in headers {
            if let i = out.firstIndex(where: { $0.0.lowercased() == h.0.lowercased() }), h.0.lowercased() != "host" { out[i].1 += (h.0.lowercased() == "cookie" ? "; " : ", ") + h.1 } else { out.append(h) }
        }
        headers = out
    }
}

enum CurlParser {
    struct Words {
        var words: [String] = []
        /// `$TOKEN` and `$(date)` as written: the shell would put a value there.
        var variables: [String] = []
        /// What stands after `|`, `>`, `;` or `&&`.
        var rest = ""
    }

    /// Reads one command as a POSIX shell does. Works on bytes, as `$'\xC3\xA9'` is one character made of two.
    static func read(_ command: String) -> Words {
        let s = Array(unescapedForWindows(command.replacingOccurrences(of: "\r\n", with: "\n")).utf8)
        var out = Words(), current: [UInt8] = [], hasWord = false, i = 0
        func at(_ k: Int) -> UInt8 { k < s.count ? s[k] : 0 }
        func isName(_ b: UInt8) -> Bool { (48...57).contains(b) || (65...90).contains(b) || (97...122).contains(b) || b == 95 }
        func isBlank(_ b: UInt8) -> Bool { b == 32 || b == 9 || b == 10 || b == 13 }
        func end() { if hasWord { out.words.append(String(decoding: current, as: UTF8.self)) }; current = []; hasWord = false }
        /// Copies a variable or a command in brackets as it is.
        func variable() {
            var j = i + 1
            if s[i] == UInt8(ascii: "`") {
                while j < s.count, s[j] != UInt8(ascii: "`") { j += 1 }
                j += 1
            } else if at(j) == UInt8(ascii: "(") || at(j) == UInt8(ascii: "{") {
                let open = s[j], close: UInt8 = open == UInt8(ascii: "(") ? UInt8(ascii: ")") : UInt8(ascii: "}")
                var depth = 0
                repeat { depth += at(j) == open ? 1 : at(j) == close ? -1 : 0; j += 1 } while depth > 0 && j < s.count
            } else { while isName(at(j)) { j += 1 } }
            j = min(j, s.count)
            let word = String(decoding: s[i..<j], as: UTF8.self)
            if !out.variables.contains(word) { out.variables.append(word) }
            current += s[i..<j]
            i = j
        }
        func startsVariable() -> Bool { s[i] == UInt8(ascii: "`") || s[i] == UInt8(ascii: "$") && (isName(at(i + 1)) || at(i + 1) == UInt8(ascii: "{") || at(i + 1) == UInt8(ascii: "(")) }
        while i < s.count {
            let c = s[i]
            switch c {
            case UInt8(ascii: "'"):
                hasWord = true
                i += 1
                while i < s.count, s[i] != c { current.append(s[i]); i += 1 }
                i += 1
            case UInt8(ascii: "\""):
                hasWord = true
                i += 1
                while i < s.count, s[i] != c {
                    // Between double quotes a backslash is itself unless one of these follows: "\n" is two characters.
                    if s[i] == UInt8(ascii: "\\"), i + 1 < s.count, "$`\"\\\n".utf8.contains(s[i + 1]) {
                        if s[i + 1] != 10 { current.append(s[i + 1]) }
                        i += 2
                    } else if startsVariable() { variable() } else { current.append(s[i]); i += 1 }
                }
                i += 1
            case UInt8(ascii: "$") where at(i + 1) == UInt8(ascii: "'"):
                hasWord = true
                i += 2
                ansi(s, &i, into: &current)
            case UInt8(ascii: "$") where at(i + 1) == UInt8(ascii: "\""): i += 1
            case UInt8(ascii: "\\"):
                if i + 1 < s.count, s[i + 1] != 10 { current.append(s[i + 1]); hasWord = true }
                i += 2
            case UInt8(ascii: "#") where !hasWord:
                while i < s.count, s[i] != 10 { i += 1 }
            case UInt8(ascii: "|"), UInt8(ascii: ";"), UInt8(ascii: ">"), UInt8(ascii: "<"), UInt8(ascii: "&"):
                // An address pasted without its quotes has & in it, and nobody means the shell's.
                if c == UInt8(ascii: "&"), i + 1 < s.count, !isBlank(s[i + 1]), s[i + 1] != c { current.append(c); hasWord = true; i += 1; continue }
                if c == UInt8(ascii: ">") || c == UInt8(ascii: "<"), current == [UInt8(ascii: "1")] || current == [UInt8(ascii: "2")] { i -= 1; current = []; hasWord = false }
                end()
                out.rest = String(decoding: s[i...], as: UTF8.self).trimmed()
                if out.rest == ";" || out.rest == "&" { out.rest = "" }
                return out
            case _ where isBlank(c):
                end()
                i += 1
                guard c == 10 else { continue }
                // A line that starts with an option belongs to the command, though its backslash was lost.
                while i < s.count, isBlank(s[i]) { i += 1 }
                if i < s.count, s[i] != UInt8(ascii: "-"), s[i] != UInt8(ascii: "#"), out.words.contains(where: { $0.contains("://") }) {
                    out.rest = String(decoding: s[i...], as: UTF8.self).trimmed()
                    return out
                }
            case _ where startsVariable():
                hasWord = true
                variable()
            default:
                current.append(c)
                hasWord = true
                i += 1
            }
        }
        end()
        return out
    }

    /// The inside of `$'…'`, up to and with its closing quote.
    private static func ansi(_ s: [UInt8], _ i: inout Int, into out: inout [UInt8]) {
        func number(_ digits: Int, _ radix: Int) -> UInt32? {
            var n: UInt32 = 0, seen = 0
            while seen < digits, i < s.count, let d = Character(UnicodeScalar(s[i])).hexDigitValue, d < radix { n = n * UInt32(radix) + UInt32(d); i += 1; seen += 1 }
            return seen > 0 ? n : nil
        }
        let plain: [UInt8: UInt8] = [97: 7, 98: 8, 101: 27, 69: 27, 102: 12, 110: 10, 114: 13, 116: 9, 118: 11]
        while i < s.count, s[i] != UInt8(ascii: "'") {
            guard s[i] == UInt8(ascii: "\\"), i + 1 < s.count else { out.append(s[i]); i += 1; continue }
            let e = s[i + 1]
            i += 2
            switch e {
            case _ where plain[e] != nil: out.append(plain[e]!)
            case 48...55:
                i -= 1
                out.append(UInt8(truncatingIfNeeded: number(3, 8) ?? 0))
            case UInt8(ascii: "x"): if let n = number(2, 16) { out.append(UInt8(n)) } else { out += [92, e] }
            case UInt8(ascii: "u"), UInt8(ascii: "U"):
                guard var n = number(e == UInt8(ascii: "u") ? 4 : 8, 16) else { out += [92, e]; continue }
                // Browsers copy an emoji as two halves.
                if (0xD800..<0xDC00).contains(n), i + 1 < s.count, s[i] == 92, s[i + 1] == e {
                    let back = i
                    i += 2
                    if let low = number(4, 16), (0xDC00..<0xE000).contains(low) { n = 0x10000 + (n - 0xD800) << 10 + (low - 0xDC00) } else { i = back }
                }
                out += Array(String(UnicodeScalar(n) ?? "\u{FFFD}").utf8)
            case UInt8(ascii: "c"): if i < s.count { out.append(s[i] & 31); i += 1 }
            case 92, 39, 34, 63: out.append(e)
            default: out += [92, e]
            }
        }
        i += 1
    }

    /// "Copy as cURL (cmd)" writes ^ before what cmd.exe would act on.
    private static func unescapedForWindows(_ s: String) -> String {
        guard s.contains("^\"") || s.contains("^\n") else { return s }
        return s.replacing(/\^([\s\S])/) { $0.1 == "\n" ? " " : String($0.1) }.replacing(/\$/, with: "\\$").replacing(/`/, with: "\\`")
    }

    /// Long options that take a value (from `curl --help all`), so that the value of one that is not translated is not read as the address.
    private static let takesValue = Set("""
    abstract-unix-socket alt-svc aws-sigv4 cacert capath cert cert-type ciphers config connect-timeout connect-to continue-at cookie cookie-jar create-file-mode crlfile curves data data-ascii data-binary data-raw data-urlencode delegation dns-interface dns-ipv4-addr dns-ipv6-addr dns-servers doh-url dump-header ech egd-file engine etag-compare etag-save expect100-timeout form form-string ftp-account ftp-alternative-to-user ftp-method ftp-port ftp-ssl-ccc-mode happy-eyeballs-timeout-ms haproxy-clientip header hostpubmd5 hostpubsha256 hsts interface ipfs-gateway json keepalive-cnt keepalive-time key key-type krb libcurl limit-rate local-port login-options mail-auth mail-from mail-rcpt max-filesize max-redirs max-time netrc-file noproxy oauth2-bearer output output-dir parallel-max pass pinnedpubkey preproxy proto proto-default proto-redir proxy proxy-cacert proxy-capath proxy-cert proxy-cert-type proxy-ciphers proxy-crlfile proxy-header proxy-key proxy-key-type proxy-pass proxy-pinnedpubkey proxy-service-name proxy-tls13-ciphers proxy-tlsauthtype proxy-tlspassword proxy-tlsuser proxy-user proxy1.0 pubkey quote random-file range rate referer request request-target resolve retry retry-delay retry-max-time sasl-authzid service-name socks4 socks4a socks5 socks5-gssapi-service socks5-hostname speed-limit speed-time stderr telnet-option tftp-blksize time-cond tls-max tls13-ciphers tlsauthtype tlspassword tlsuser trace trace-ascii trace-config unix-socket upload-file url url-query user user-agent variable vlan-priority write-out
    """.split { $0 == " " || $0 == "\n" }.map(String.init))
    /// The short options that are translated, and those that take a value, by their long names.
    private static let short: [Character: String] = [
        "X": "request", "H": "header", "d": "data", "F": "form", "u": "user", "A": "user-agent", "e": "referer", "b": "cookie", "k": "insecure", "L": "location", "I": "head", "G": "get", "s": "silent", "S": "show-error", "#": "progress-bar",
        "m": "max-time", "x": "proxy", "T": "upload-file", "r": "range", "g": "globoff", "o": "output", "w": "write-out", "c": "cookie-jar", "E": "cert", "K": "config", "C": "continue-at", "D": "dump-header", "P": "ftp-port", "h": "help", "U": "proxy-user", "Q": "quote",
        "y": "speed-time", "Y": "speed-limit", "t": "telnet-option", "z": "time-cond",
    ]

    static func parse(_ command: String) throws -> HTTPRequestModel {
        var read = Self.read(command.trimmed())
        if let first = read.words.first, ["$", "%", ">", "#"].contains(first) { read.words.removeFirst() }
        guard let first = read.words.first, ["curl", "curl.exe"].contains(first.split(separator: "/").last.map(String.init) ?? "") else {
            throw ToolError("Command must start with curl", hint: "Example: curl -X POST https://api.example.com -d '{\"a\":1}'")
        }
        let words = Array(read.words.dropFirst())
        var req = HTTPRequestModel(), i = 0, method: String?, removed: Set<String> = [], urls: [String] = [], untranslated: [String] = []
        var data = "", hasData = false, dataFiles: [String] = [], isGet = false, isJSON = false, queries: [String] = [], isHead = false, isLiteralURL = false, optionsEnd = false, upload: String?

        func addData(_ s: String, join: String = "&") { data += (hasData ? join : "") + s; hasData = true }
        func fromFile(_ path: String) { dataFiles.append(path) }
        func encoded(_ s: String) -> String {
            guard let cut = s.firstIndex(where: { $0 == "=" || $0 == "@" }) else { return form(s) }
            let name = String(s[..<cut]), value = String(s[s.index(after: cut)...])
            if s[cut] == "@" { fromFile(value); return "" }
            return (name.isEmpty ? "" : name + "=") + form(value)
        }
        func form(_ s: String) -> String { percent(s).replacingOccurrences(of: "%20", with: "+") }
        func apply(_ name: String, _ value: String, as written: String) {
            switch name {
            case "request": method = value
            case "header":
                if value.hasPrefix("@") { req.warn("The headers in the file \(value.dropFirst()) are left out") } else if let colon = value.firstIndex(of: ":") {
                    let k = value[..<colon].trimmed(), v = value[value.index(after: colon)...].trimmed()
                    // "Accept:" with nothing after it stops curl from sending that header.
                    if v.isEmpty { removed.insert(k.lowercased()) } else { req.headers.append((k, v)) }
                } else if value.hasSuffix(";") { req.headers.append((String(value.dropLast()).trimmed(), "")) } else { req.warn("“\(value)” is not a header, so curl does not send it") }
            case "data", "data-ascii": if value.hasPrefix("@") { fromFile(String(value.dropFirst())); req.warn("curl takes the line ends out of a file sent with -d, and this code sends them") } else { addData(value) }
            case "data-binary": if value.hasPrefix("@") { fromFile(String(value.dropFirst())) } else { addData(value) }
            case "data-raw": addData(value)
            case "data-urlencode": let e = encoded(value); if dataFiles.isEmpty || !e.isEmpty { addData(e) } else { req.warn("curl encodes the contents of \(dataFiles.last ?? "") for a form, and this code sends them as they are") }
            case "json":
                isJSON = true
                if value.hasPrefix("@") { fromFile(String(value.dropFirst())) } else { addData(value, join: "") }
            case "url-query": queries.append(value.hasPrefix("+") ? String(value.dropFirst()) : encoded(value))
            case "form", "form-string": req.form.append(formPart(value, isLiteral: name == "form-string", &req))
            case "user":
                let kv = value.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                req.basicAuth = (kv[0], kv.count > 1 ? kv[1] : "")
                if kv.count == 1 { req.warn("curl asks for the password of \(kv[0]); the code has an empty one") }
            case "oauth2-bearer": req.headers.append(("Authorization", "Bearer " + value))
            case "user-agent": if !value.isEmpty { req.headers.append(("User-Agent", value)) }
            case "referer":
                let v = value.removingSuffix(";auto")
                if !v.isEmpty { req.headers.append(("Referer", v)) }
            case "cookie": if value.contains("=") { req.headers.append(("Cookie", value)) } else { req.warn("The cookies in the file \(value) are left out") }
            case "range": req.headers.append(("Range", "bytes=" + value))
            case "max-time": req.timeout = Double(value)
            case "proxy": req.proxy = value.contains("://") ? value : "http://" + value
            case "upload-file": upload = value
            case "url": urls.append(value)
            default: untranslated.append(takesValue.contains(name) ? "\(written) \(value)" : written)
            }
        }
        func flag(_ name: String, as written: String) {
            switch name {
            case "insecure": req.insecure = true
            case "location": req.followRedirects = true
            case "location-trusted": req.followRedirects = true; untranslated.append(written)
            case "head": isHead = true
            case "get": isGet = true
            case "compressed": req.compressed = true
            case "globoff": isLiteralURL = true
            // About what curl prints while it works, and the code prints none of it.
            case "silent", "show-error", "progress-bar", "no-progress-meter", "basic", "no-buffer": break
            default: untranslated.append(written)
            }
        }
        while i < words.count {
            let word = words[i]
            i += 1
            func value() -> String { defer { i += 1 }; return i < words.count ? words[i] : "" }
            if optionsEnd || !word.hasPrefix("-") || word == "-" { urls.append(word) } else if word == "--" { optionsEnd = true } else if word == "--next" || word == "-:" {
                req.warn("Only the first of the requests is translated: what follows \(word) is left out")
                break
            } else if word.hasPrefix("--") {
                let name = String(word.dropFirst(2))
                if takesValue.contains(name) { apply(name, value(), as: word) } else { flag(name, as: word) }
            } else {
                // -sSLd 'a=1' and -XPOST: letters one after another, and the rest of the word is the value.
                var letters = word.dropFirst()
                while let l = letters.popFirst() {
                    let name = short[l] ?? String(l), written = "-\(l)"
                    guard takesValue.contains(name) else { flag(name, as: written); continue }
                    apply(name, letters.isEmpty ? value() : String(letters), as: written)
                    break
                }
            }
        }
        guard var url = urls.first, !url.isEmpty else { throw ToolError("No URL found in the curl command") }
        if urls.count > 1 { req.warn("Only the first address is translated, not \(urls.dropFirst().joined(separator: ", "))") }
        if !isLiteralURL, url.contains(where: { "{}[]".contains($0) }), !url.contains("://["), !read.variables.contains(where: { url.contains($0) }) { req.warn("curl reads {a,b} and [1-9] in an address as several addresses, and the code asks for one") }
        // curl guesses http, not https.
        if !url.contains("://") { url = "http://" + url }
        if let hash = url.firstIndex(of: "#") { url = String(url[..<hash]) }
        if let m = url.firstMatch(of: /^([a-zA-Z]+:\/\/)([^\/?@]*)@/) {
            let kv = m.2.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map { String($0).removingPercentEncoding ?? String($0) }
            if req.basicAuth == nil { req.basicAuth = (kv[0], kv.count > 1 ? kv[1] : "") }
            url.replaceSubrange(m.range, with: String(m.1))
        }
        if isGet, hasData { queries.append(data); hasData = false }
        if !queries.isEmpty { url += (url.contains("?") ? url.hasSuffix("?") || url.hasSuffix("&") ? "" : "&" : "?") + queries.joined(separator: "&") }
        if let upload {
            req.bodyFile = upload
            if url.hasSuffix("/") { url += percent(upload.split(separator: "/").last.map(String.init) ?? "") }
        }
        req.url = url
        if hasData { req.body = data }
        if let file = dataFiles.first {
            if isGet { req.warn("curl puts the contents of \(dataFiles.joined(separator: ", ")) in the address; they are left out") } else {
                if hasData { req.warn("The contents of \(dataFiles.joined(separator: ", ")) are left out: only one thing can be the body") } else {
                    req.bodyFile = file
                    if dataFiles.count > 1 { req.warn("Only \(file) is sent, not \(dataFiles.dropFirst().joined(separator: ", "))") }
                }
            }
        }
        let sends = req.body != nil || req.bodyFile != nil && upload == nil
        func add(_ k: String, _ v: String) { if req.header(k) == nil, !removed.contains(k.lowercased()) { req.headers.append((k, v)) } }
        if isJSON, sends { add("Content-Type", "application/json"); add("Accept", "application/json") } else if sends {
            if req.contentType == nil, let b = req.body?.trimmed(), b.hasPrefix("{") || b.hasPrefix("["), (try? JSONParser.parse(b)) != nil {
                req.warn("curl sends this JSON as a form, as no Content-Type is given. For JSON, add -H 'Content-Type: application/json'")
            }
            add("Content-Type", "application/x-www-form-urlencoded")
        }
        if req.header("authorization") != nil { req.basicAuth = nil }
        req.method = method ?? (isHead ? "HEAD" : upload != nil ? "PUT" : sends || !req.form.isEmpty ? "POST" : "GET")
        if !req.form.isEmpty {
            if sends || upload != nil { req.warn("curl refuses -F together with other data. Only the form is sent"); req.body = nil; req.bodyFile = nil }
            // The code makes its own boundary, so a header that names another one would be wrong.
            req.headers.removeAll { $0.0.lowercased() == "content-type" }
        }
        req.mergeHeaders()
        if !untranslated.isEmpty { req.warn("Not translated: \(untranslated.joined(separator: ", "))") }
        for v in read.variables { req.warn("\(v) stands for a value that only the shell knows. The code has it as written") }
        if !read.rest.isEmpty { req.warn("What follows the command is left out: \(read.rest.count > 60 ? String(read.rest.prefix(60)) + "…" : read.rest)") }
        return req
    }

    private static func formPart(_ s: String, isLiteral: Bool, _ req: inout HTTPRequestModel) -> HTTPRequestModel.FormPart {
        let cut = s.firstIndex(of: "=") ?? s.endIndex
        var part = HTTPRequestModel.FormPart(name: String(s[..<cut]), value: cut < s.endIndex ? String(s[s.index(after: cut)...]) : "")
        guard !isLiteral else { return part }
        // photo.png;type=image/png;filename="a b.png". The value ends at the first ; that is not in quotes.
        if let m = part.value.wholeMatch(of: /([@<]?(?:"(?:[^"\\]|\\.)*"|[^;]*))((?:;[\s\S]*)?)/) {
            func bare(_ v: some StringProtocol) -> String { v.count > 1 && v.hasPrefix("\"") && v.hasSuffix("\"") ? String(v.dropFirst().dropLast()).replacing(/\\(["\\])/) { String($0.1) } : String(v) }
            let mark = m.1.first.map { "@<".contains($0) } == true ? String(m.1.prefix(1)) : ""
            part.value = mark + bare(m.1.dropFirst(mark.count))
            for p in m.2.matches(of: /;\s*([^;="]*)(?:=("(?:[^"\\]|\\.)*"|[^;]*))?/) {
                let v = bare((p.2 ?? "").trimmed())
                switch p.1 {
                case "type": part.type = v
                case "filename": part.filename = v
                case "headers", "encoder": req.warn("Not translated: \(p.1)= in -F \(part.name)")
                default: req.warn("curl leaves out “\(p.0)” in -F \(part.name), as ; ends the value. --form-string sends it")
                }
            }
        }
        if part.value.hasPrefix("@") || part.value.hasPrefix("<") {
            let sendsAsText = part.value.hasPrefix("<")
            part.value = String(part.value.dropFirst())
            part.isFile = true
            if sendsAsText { req.warn("curl sends the contents of \(part.value) as a text field, and the code sends them as a file") }
            part.filename = part.filename ?? part.value.split(separator: "/").last.map(String.init)
            part.type = part.type ?? mediaType(part.value)
        }
        return part
    }

    /// What curl says a file is, from its name.
    static func mediaType(_ path: String) -> String {
        let types = ["gif": "image/gif", "jpg": "image/jpeg", "jpeg": "image/jpeg", "png": "image/png", "svg": "image/svg+xml", "txt": "text/plain", "htm": "text/html", "html": "text/html", "pdf": "application/pdf", "xml": "application/xml"]
        return types[path.split(separator: ".").last.map { $0.lowercased() } ?? ""] ?? "application/octet-stream"
    }

    /// Percent encoding that leaves only the unreserved characters.
    static func percent(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? s
    }

    static func toCurl(_ r: HTTPRequestModel, multiline: Bool = true) -> String {
        var parts = ["curl"]
        // -X HEAD would wait for a body that never comes.
        if r.method == "HEAD", r.body == nil { parts.append("-I") } else if r.method != "GET" || r.body != nil || !r.form.isEmpty { parts.append("-X \(shellQuote(r.method))") }
        if r.followRedirects { parts.append("-L") }
        if r.insecure { parts.append("-k") }
        if r.compressed { parts.append("--compressed") }
        if let t = r.timeout { parts.append("-m \(CodeGen.number(t))") }
        if let p = r.proxy { parts.append("-x \(shellQuote(p))") }
        if r.url.contains(where: { "{}[]".contains($0) }) { parts.append("-g") }
        for (k, v) in r.headers { parts.append("-H \(shellQuote(v.isEmpty ? "\(k);" : "\(k): \(v)"))") }
        // Without this, curl would call any body a form.
        if r.body != nil || r.bodyFile != nil, r.contentType == nil { parts.append("-H 'Content-Type:'") }
        if let (u, p) = r.basicAuth { parts.append("-u \(shellQuote("\(u):\(p)"))") }
        for f in r.form {
            if f.isFile {
                parts.append("-F \(shellQuote("\(f.name)=@\(f.value)" + (f.type.map { ";type=\($0)" } ?? "") + (f.filename.map { $0 == f.value.split(separator: "/").last.map(String.init) ? "" : ";filename=\($0)" } ?? "")))")
            } else { parts.append((f.value.hasPrefix("@") || f.value.hasPrefix("<") || f.value.contains(";") || f.value.hasPrefix("\"") ? "--form-string " : "-F ") + shellQuote("\(f.name)=\(f.value)")) }
        }
        if let b = r.body { parts.append((b.hasPrefix("@") ? "--data-raw " : "-d ") + shellQuote(b)) }
        if let f = r.bodyFile { parts.append("--data-binary \(shellQuote("@" + f))") }
        parts.append(shellQuote(r.url))
        return multiline && parts.count > 2 ? parts.joined(separator: " \\\n  ") : parts.joined(separator: " ")
    }

    static func shellQuote(_ s: String) -> String {
        if s.wholeMatch(of: /[A-Za-z0-9_.\/:@%+-][A-Za-z0-9_.\/:=@%+-]*/) != nil { return s }
        return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
