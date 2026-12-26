import Foundation
import BitlatheCore

/// Reads the values in a snippet of JavaScript or Python: enough of both to understand a call to an HTTP library, and nothing is run.
struct SnippetReader {
    indirect enum Value {
        case text(String), number(String), bool(Bool), null
        case list([Value])
        case table([(key: String, value: Value)])
        case call(String, [Value], [(key: String, value: Value)])
        /// Something only the running program knows, as written.
        case unknown(String)

        subscript(_ key: String) -> Value? { if case .table(let t) = self { return t.last { $0.key == key }?.value }; return nil }
        var isNull: Bool { if case .null = self { return true }; return false }
    }

    private let s: [Character]
    private var i = 0
    private(set) var variables: [String: Value] = [:]
    private(set) var calls: [(name: String, args: [Value], named: [(key: String, value: Value)])] = []
    /// Pieces of text whose value is not in the snippet, such as `token` or `${id}`.
    private(set) var unknowns: [String] = []
    private var depth = 0

    init(_ text: String) {
        s = Array(text.replacingOccurrences(of: "\r\n", with: "\n"))
        while i < s.count {
            let start = i
            skipSpace()
            guard i < s.count else { break }
            if isNameStart(s[i]) {
                let name = readName()
                if ["const", "let", "var", "await", "return", "async", "export", "default", "print", "if", "with", "try", "new"].contains(name) { continue }
                skipSpace()
                // TypeScript says what a variable is before its value.
                if at(0) == ":", at(1) != "=", let m = String(s[i..<min(i + 80, s.count)]).prefixMatch(of: /:\s*[\w<>\[\], |.]+(?==[^=>])/) { i += m.output.count }
                if at(0) == "=", at(1) != "=", at(1) != ">" { i += 1; variables[name] = value() } else if at(0) == "(" { _ = finish(name) } else if at(0) == "{", name == "console.log" { i += 1 }
            } else if "\"'`".contains(s[i]) { _ = string() } else { i += 1 }
            if i == start { i += 1 }
        }
    }

    private func at(_ k: Int) -> Character { i + k < s.count ? s[i + k] : "\0" }
    private func isNameStart(_ c: Character) -> Bool { c.isLetter || c == "_" || c == "$" }
    private mutating func skipSpace() {
        while i < s.count {
            if s[i].isWhitespace { i += 1 } else if s[i] == "#" || s[i] == "/" && at(1) == "/" { while i < s.count, s[i] != "\n" { i += 1 } } else if s[i] == "/", at(1) == "*" {
                i += 2
                while i < s.count, !(s[i] == "*" && at(1) == "/") { i += 1 }
                i += 2
            } else if s[i] == "\\", at(1) == "\n" { i += 2 } else { return }
        }
    }
    /// `requests.post`, `process.env.TOKEN`
    private mutating func readName() -> String {
        let start = i
        while i < s.count, isNameStart(s[i]) || s[i].isNumber || s[i] == "." && isNameStart(at(1)) { i += 1 }
        return String(s[start..<i])
    }

    /// A value, and what is added to it with +.
    private mutating func value() -> Value {
        depth += 1
        defer { depth -= 1 }
        guard depth < 200 else { i = s.count; return .null }
        skipSpace()
        let start = i
        var v = operand()
        while true {
            let before = i
            skipSpace()
            if case .text(let a) = v, "\"'".contains(at(0)) || "fbru".contains(at(0)) && "\"'".contains(at(1)), case .text(let b) = operand() { v = .text(a + b); continue } // "a" "b" in Python
            if case .text = v, String(s[i..<min(i + 8, s.count)]) == ".encode(", let end = s[i...].firstIndex(of: ")") { i = end + 1; continue }
            if at(0) == "+" {
                i += 1
                skipSpace()
                let from = i, next = operand()
                func piece(_ v: Value, _ source: String) -> String? { switch v { case .text(let t): t; case .number(let n): n; case .unknown(let u): "${\(u)}"
                    case .call("btoa", let a, _): if case .text(let t)? = a.first { Data(t.utf8).base64EncodedString() } else { nil }
                    default: nil
                    } }
                if let a = piece(v, ""), let b = piece(next, String(s[from..<i])) { v = .text(a + b); continue }
                return note(start)
            }
            if ",)]};\0".contains(at(0)) || s[min(before, s.count)..<min(i, s.count)].contains("\n") { i = before; return v }
            // Anything else, such as a ? b : c or items[0], is known only when it runs.
            skipToEnd()
            return note(start)
        }
    }
    /// Passes the rest of an expression, with its brackets.
    private mutating func skipToEnd() {
        var open = 0
        while i < s.count {
            let c = s[i]
            if "\"'`".contains(c) { _ = string(); continue }
            if "([{".contains(c) { open += 1 } else if ")]}".contains(c) { if open == 0 { return }; open -= 1 } else if open == 0, c == "," || c == ";" || c == "\n" { return }
            i += 1
        }
    }
    private mutating func note(_ start: Int) -> Value {
        let source = String(s[start..<min(i, s.count)]).trimmed()
        if !source.isEmpty, !unknowns.contains(source) { unknowns.append(source) }
        return .unknown(source)
    }

    private mutating func operand() -> Value {
        skipSpace()
        let start = i, c = at(0)
        if "\"'`".contains(c) { return string() }
        if "fbruFBRU".contains(c) {
            let two = "\"'".contains(at(1)) ? 1 : "\"'".contains(at(2)) && "fbruFBRU".contains(at(1)) ? 2 : 0
            if two > 0 {
                let prefix = String(s[i..<i + two]).lowercased()
                i += two
                return string(isRaw: prefix.contains("r"), hasHoles: prefix.contains("f"))
            }
        }
        if c.isNumber || (c == "-" || c == ".") && (at(1).isNumber || at(1) == ".") {
            i += 1
            while at(0).isNumber || at(0).isLetter || ".".contains(at(0)) || at(0) == "_" || "+-".contains(at(0)) && "eE".contains(at(-1)) { i += 1 }
            let n = String(s[start..<i]).replacingOccurrences(of: "_", with: "")
            return Double(n) != nil ? .number(n.hasPrefix(".") ? "0" + n : n) : note(start)
        }
        switch c {
        case "{":
            i += 1
            var out: [(key: String, value: Value)] = []
            while i < s.count {
                skipSpace()
                if at(0) == "}" { i += 1; break }
                if at(0) == "," { i += 1; continue }
                let from = i
                if at(0) == ".", at(1) == "." { i += 3; _ = value(); _ = note(from); continue }
                if at(0) == "*", at(1) == "*" { i += 2; _ = value(); _ = note(from); continue }
                var key: String
                if at(0) == "[" { skipToEnd(); key = String(s[from..<min(i, s.count)]) } else {
                    switch operand() {
                    case .text(let t): key = t
                    case .number(let n): key = n
                    case .unknown(let u): key = u; unknowns.removeAll { $0 == u }
                    case .bool(let b): key = b ? "true" : "false"
                    default: key = String(s[from..<min(i, s.count)]).trimmed()
                    }
                }
                skipSpace()
                if at(0) == ":" { i += 1; out.append((key, value())) } else {
                    out.append((key, variables[key] ?? note(from))) // { name }
                    if ",}".contains(at(0)) == false { skipToEnd() }
                }
                if i == from { i += 1 }
            }
            return .table(out)
        case "[", "(":
            let close: Character = c == "[" ? "]" : ")"
            i += 1
            var out: [Value] = [], commas = 0
            while i < s.count {
                skipSpace()
                if at(0) == close { i += 1; break }
                if at(0) == "," { i += 1; commas += 1; continue }
                let from = i
                out.append(value())
                if i == from { i += 1 }
            }
            return c == "(" && commas == 0 && out.count == 1 ? out[0] : .list(out)
        default: break
        }
        guard isNameStart(c) else { if i < s.count, !",)]};".contains(c) { i += 1; skipToEnd() }; return note(start) }
        let name = readName()
        switch name {
        case "true", "True": return .bool(true)
        case "false", "False": return .bool(false)
        case "null", "None", "undefined": return .null
        case "await", "new": return operand()
        default: break
        }
        skipSpace()
        if at(0) == "(" { return finish(name) }
        return variables[name] ?? note(start)
    }

    /// A call, from its bracket on.
    private mutating func finish(_ name: String) -> Value {
        let start = i - name.count
        i += 1
        var args: [Value] = [], named: [(key: String, value: Value)] = []
        let known = unknowns.count
        while i < s.count {
            skipSpace()
            if at(0) == ")" { i += 1; break }
            if at(0) == "," { i += 1; continue }
            let from = i
            if isNameStart(at(0)) {
                let key = readName()
                skipSpace()
                if at(0) == "=", at(1) != "=", at(1) != ">" { i += 1; named.append((key, value())); continue }
                i = from
            }
            args.append(value())
            if i == from { i += 1 }
        }
        calls.append((name, args, named))
        guard Self.understood.contains(name) || Self.isRequest(name) else {
            // What its arguments are does not matter when nobody knows what it makes of them.
            unknowns.removeSubrange(min(known, unknowns.count)...)
            return note(max(start, 0))
        }
        return .call(name, args, named)
    }
    static let understood: Set<String> = ["JSON.stringify", "json.dumps", "URLSearchParams", "Headers", "FormData", "open", "AbortSignal.timeout", "HTTPBasicAuth", "requests.auth.HTTPBasicAuth", "btoa", "readFile", "Blob", "URL", "fs.createReadStream", "createReadStream", "fs.readFileSync", "readFileSync", "https.Agent", "urlencode", "dict", "Request"]
    static func isRequest(_ name: String) -> Bool { name == "fetch" || name == "window.fetch" || name.wholeMatch(of: /(?:axios|requests|httpx|session|client|http|\$http|api)(?:\.(?:get|post|put|patch|delete|head|options|request))?/) != nil }

    private mutating func string(isRaw: Bool = false, hasHoles: Bool = false) -> Value {
        let quote = at(0), isLong = quote != "`" && at(1) == quote && at(2) == quote
        i += isLong ? 3 : 1
        var out = ""
        while i < s.count {
            let c = s[i]
            if c == quote, !isLong || at(1) == quote && at(2) == quote { i += isLong ? 3 : 1; return .text(out) }
            if c == "\n", quote != "`", !isLong { return .text(out) }
            if c == "\\", !isRaw {
                let e = at(1)
                i += 2
                switch e {
                case "n": out += "\n"
                case "r": out += "\r"
                case "t": out += "\t"
                case "b": out += "\u{8}"
                case "f": out += "\u{c}"
                case "v": out += "\u{b}"
                case "0": out += "\0"
                case "\n": break
                case "x", "u", "U":
                    var units: [UInt32] = []
                    func digits(_ n: Int) -> UInt32? { i + n <= s.count ? UInt32(String(s[i..<i + n]), radix: 16) : nil }
                    if at(0) == "{", let end = s[i...].firstIndex(of: "}") { units = [UInt32(String(s[i + 1..<end]), radix: 16) ?? 0xFFFD]; i = end + 1 } else {
                        let n = e == "x" ? 2 : e == "u" ? 4 : 8
                        guard let first = digits(n) else { out += "\\\(e)"; continue }
                        units = [first]
                        i += n
                        if (0xD800..<0xDC00).contains(first), at(0) == "\\", at(1) == "u" {
                            i += 2
                            if let low = digits(4) { units = [0x10000 + (first - 0xD800) << 10 + (low &- 0xDC00)]; i += 4 }
                        }
                    }
                    out.unicodeScalars.append(UnicodeScalar(units[0]) ?? "\u{FFFD}")
                default: out += "\\\"'`/".contains(e) || quote == "`" ? String(e) : "\\\(e)"
                }
                continue
            }
            if quote == "`" && c == "$" && at(1) == "{" || hasHoles && c == "{" && at(1) != "{" {
                let from = i
                i += c == "$" ? 2 : 1
                let inside = i
                var open = 1
                while i < s.count, open > 0 { open += s[i] == "{" ? 1 : s[i] == "}" ? -1 : 0; i += 1 }
                let name = String(s[inside..<max(inside, i - 1)])
                switch variables[name.trimmed()] {
                case .text(let t)?: out += t
                case .number(let n)?: out += n
                default:
                    let hole = String(s[from..<i])
                    if !unknowns.contains(hole) { unknowns.append(hole) }
                    out += hole
                }
                continue
            }
            if hasHoles, c == "{" || c == "}", at(1) == c { i += 1 }
            out.append(c)
            i += 1
        }
        return .text(out)
    }
}

/// Makes a request of a call to fetch, axios or requests.
struct RequestReader {
    private var r = HTTPRequestModel()
    private let reader: SnippetReader
    typealias Value = SnippetReader.Value

    static func read(_ text: String) throws -> HTTPRequestModel {
        var me = RequestReader(reader: SnippetReader(text))
        guard try me.find() else { throw ToolError("Could not find a URL in the snippet", hint: "Paste a fetch(), axios, requests call or a raw HTTP request") }
        return me.r
    }
    private init(reader: SnippetReader) { self.reader = reader }

    private mutating func find() throws -> Bool {
        let requests = reader.calls.filter { SnippetReader.isRequest($0.name) && ($0.args.first != nil || !$0.named.isEmpty) }
        // A client of another name, such as s.post("https://…").
        guard let call = requests.first ?? reader.calls.first(where: { c in c.name.firstMatch(of: /\.(?:get|post|put|patch|delete|head|options)$/) != nil && c.args.first.flatMap(text)?.contains("://") == true }) else { return false }
        if requests.count > 1 { r.warn("Only the first of \(requests.count) requests is in the command") }
        let verb = call.name.split(separator: ".").last.map(String.init) ?? "", isVerb = ["get", "post", "put", "patch", "delete", "head", "options"].contains(verb) && call.name.contains(".")
        if isVerb { r.method = verb.uppercased() }
        var args = call.args
        if call.name.hasSuffix("fetch") {
            if case .call("Request", let inner, _)? = args.first { args = inner }
            guard let url = text(args.first) else { return false }
            r.url = url
            if args.count > 1 { fetch(args[1]) }
        } else if call.name.hasPrefix("requests") || call.name.hasPrefix("httpx") || !call.named.isEmpty {
            python(verb, args, call.named)
        } else {
            var config: Value?
            if !isVerb, case .table? = args.first { config = args[0] } else {
                r.url = text(args.first) ?? ""
                let sends = ["POST", "PUT", "PATCH"].contains(r.method)
                if isVerb, sends { config = args.count > 2 ? args[2] : nil } else { config = args.count > 1 ? args[1] : nil }
                if let config { axios(config) }
                if isVerb, sends, args.count > 1 { axiosBody(args[1]) }
                config = nil
            }
            if let config { axios(config) }
        }
        guard !r.url.isEmpty else { return false }
        if !r.url.contains("://"), !r.url.hasPrefix("$") { r.warn("The address is only a part of one: \(r.url)") }
        let used = reader.unknowns.filter { u in r.url.contains(u) || r.body?.contains(u) == true || r.headers.contains { $0.1.contains(u) } || r.form.contains { $0.value.contains(u) } || r.basicAuth.map { $0.0.contains(u) || $0.1.contains(u) } == true || r.bodyFile == u }
        for u in used { r.warn("\(u) is known only when the code runs. The command has it as written") }
        let lost = reader.unknowns.filter { $0.hasPrefix("...") || $0.hasPrefix("**") }
        if !lost.isEmpty { r.warn("Left out, as its value is not in the snippet: \(lost.joined(separator: ", "))") }
        if let laterType, r.contentType == nil { r.headers.append(("Content-Type", laterType)) }
        r.mergeHeaders()
        return true
    }

    // MARK: Libraries

    private mutating func fetch(_ options: Value) {
        guard case .table(let fields) = options else { return r.warn("The options are not in the snippet, so only the address is in the command") }
        for (key, v) in fields {
            switch key {
            case "method": r.method = (text(v) ?? "GET").uppercased()
            case "headers": headers(v)
            case "body": body(v, stringType: "text/plain;charset=UTF-8")
            case "signal": if case .call("AbortSignal.timeout", let a, _) = v, case .number(let n)? = a.first, let ms = Double(n) { r.timeout = ms / 1000 } else { r.warn("Left out: \(key)") }
            case "mode", "cache", "keepalive", "priority", "referrerPolicy", "integrity", "next": break // about the browser, not the request
            case "referrer": if let t = text(v), t.contains("://") { r.headers.append(("Referer", t)) }
            case "credentials": if text(v) == "include" { r.warn("credentials: \"include\" sends the browser's cookies, which are not in the snippet") }
            default: r.warn("Left out: \(key)")
            }
        }
    }

    private mutating func axios(_ config: Value) {
        guard case .table(let fields) = config else { return r.warn("The options are not in the snippet, so they are left out") }
        for (key, v) in fields {
            switch key {
            case "method": r.method = (text(v) ?? "GET").uppercased()
            case "url": r.url = text(v) ?? ""
            case "baseURL": break
            case "headers": headers(v)
            case "params", "data": break
            case "auth": if let u = text(v["username"]) { r.basicAuth = (u, text(v["password"]) ?? "") }
            case "timeout": if case .number(let n) = v, let ms = Double(n), ms > 0 { r.timeout = ms / 1000 }
            case "responseType", "validateStatus", "withCredentials", "transformRequest", "maxRedirects", "maxBodyLength", "maxContentLength": if key == "maxRedirects" || key == "withCredentials" { r.warn("Left out: \(key)") }
            case "httpsAgent": if case .call(_, let a, _) = v, case .bool(false)? = a.first?["rejectUnauthorized"] { r.insecure = true } else { r.warn("Left out: \(key)") }
            case "proxy":
                if let host = text(v["host"]) { r.proxy = "\(text(v["protocol"]) ?? "http")://\(host)" + (text(v["port"]).map { ":\($0)" } ?? "") }
            default: r.warn("Left out: \(key)")
            }
        }
        if let base = text(config["baseURL"]), !r.url.contains("://") { r.url = base.removingSuffix("/") + "/" + (r.url.hasPrefix("/") ? String(r.url.dropFirst()) : r.url) }
        if let p = config["params"] { addQuery(pairs(p, spaces: "+", listSuffix: "[]", dropsNull: true)) }
        if let d = config["data"] { axiosBody(d) }
    }
    private mutating func axiosBody(_ v: Value) {
        if v.isNull { return }
        if case .table = v, r.contentType?.contains("x-www-form-urlencoded") == true { r.body = pairs(v, spaces: "+", listSuffix: "[]", dropsNull: true); return }
        if case .text = v { return body(v, stringType: "application/x-www-form-urlencoded") }
        if case .table = v { return setJSON(v) }
        if case .list = v { return setJSON(v) }
        body(v, stringType: "application/x-www-form-urlencoded")
    }

    private mutating func python(_ verb: String, _ args: [Value], _ named: [(key: String, value: Value)]) {
        var args = args, fields = named
        if verb == "request" { r.method = (text(args.first ?? named.last { $0.key == "method" }?.value) ?? "GET").uppercased(); if !args.isEmpty { args.removeFirst() } }
        r.url = text(args.first ?? named.last { $0.key == "url" }?.value) ?? ""
        // requests.get(url, params) and requests.post(url, data, json)
        for (n, v) in args.dropFirst().enumerated() { 
            let names = r.method == "GET" ? ["params"] : ["data", "json"]
            fields.insert((n < names.count ? names[n] : "argument \(n + 2)", v), at: 0)
        }
        for (key, v) in fields where !v.isNull {
            switch key {
            case "method", "url": break
            case "params": if case .text(let t) = v { addQuery(t) } else { addQuery(pairs(v, spaces: "+", listSuffix: "", dropsNull: true)) }
            case "headers": headers(v)
            case "json": break
            case "data", "content":
                switch v {
                case .table, .list:
                    if fields.contains(where: { $0.key == "files" && !$0.value.isNull }) { for (k, x) in items(v) { r.form.append(.init(name: k, value: plain(x))) } } else {
                        r.body = pairs(v, spaces: "+", listSuffix: "", dropsNull: true)
                        if r.contentType == nil { r.headers.append(("Content-Type", "application/x-www-form-urlencoded")) }
                    }
                default: body(v, stringType: nil)
                }
            case "files": for (k, f) in items(v) { r.form.append(file(k, f)) }
            case "auth":
                switch v {
                case .list(let a) where a.count == 2, .call("HTTPBasicAuth", let a, _) where a.count == 2, .call("requests.auth.HTTPBasicAuth", let a, _) where a.count == 2: r.basicAuth = (plain(a[0]), plain(a[1]))
                default: r.warn("Left out: auth")
                }
            case "timeout":
                if case .number(let n) = v { r.timeout = Double(n) } else if case .list(let a) = v, case .number(let n)? = a.last { r.timeout = Double(n) }
            case "verify": if case .bool(false) = v { r.insecure = true } else if case .bool = v {} else { r.warn("Left out: verify") }
            case "cookies": let c = items(v).map { "\($0.0)=\(plain($0.1))" }.joined(separator: "; "); if !c.isEmpty { r.headers.append(("Cookie", c)) }
            case "allow_redirects", "follow_redirects": if case .bool(true) = v { r.followRedirects = true }
            case "proxies": if let p = text(v["https"] ?? v["http"]) { r.proxy = p }
            case "stream": break
            default: r.warn("Left out: \(key)")
            }
        }
        if let v = fields.last(where: { $0.key == "json" })?.value, !v.isNull, r.body == nil, r.form.isEmpty { setJSON(v) }
    }

    // MARK: Pieces

    private mutating func headers(_ v: Value) {
        var v = v
        if case .call("Headers", let a, _) = v { v = a.first ?? .null }
        if case .unknown(let u) = v { return r.warn("Left out, as its value is not in the snippet: \(u)") }
        for (k, x) in items(v) where !x.isNull {
            if case .bool(false) = x { continue } // axios: do not send it
            r.headers.append((k, plain(x)))
        }
    }

    private mutating func setJSON(_ v: Value) {
        r.body = JSONSerializer.string(json(v), options: .minified)
        if r.contentType == nil { r.headers.append(("Content-Type", "application/json")) }
    }

    private mutating func body(_ v: Value, stringType: String?) {
        func type(_ t: String) { if r.contentType == nil { r.headers.append(("Content-Type", t)) } }
        // The headers may come after the body in the options, so the type of a string is decided at the end.
        switch v {
        case .text(let t): r.body = t; if let stringType { later(stringType) }
        case .call("JSON.stringify", let a, _), .call("json.dumps", let a, _):
            r.body = JSONSerializer.string(json(a.first ?? .null), options: .minified)
            if let stringType { later(stringType) }
        case .call("URLSearchParams", let a, _), .call("urlencode", let a, _):
            if case .text(let t)? = a.first { r.body = t.removingPrefix("?") } else { r.body = pairs(a.first ?? .null, spaces: "+", listSuffix: "", dropsNull: false) }
            type("application/x-www-form-urlencoded")
        case .call("FormData", _, _):
            for c in reader.calls where c.name.hasSuffix(".append") && c.args.count > 1 { r.form.append(file(plain(c.args[0]), c.args.count > 2 ? .list([c.args[2], c.args[1]]) : c.args[1])) }
            // The code leaves the boundary to the library.
            r.headers.removeAll { $0.0.lowercased() == "content-type" }
        case .call:
            if let path = path(v) { r.bodyFile = path } else { r.warn("Left out: the body") }
        case .null: break
        case .unknown(let u): r.body = u
        default: r.body = plain(v)
        }
    }
    private var laterType: String?
    private mutating func later(_ t: String) { laterType = t }

    private mutating func addQuery(_ q: String) {
        guard !q.isEmpty else { return }
        let q = q.removingPrefix("?"), parts = r.url.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let base = String(parts[0])
        r.url = base + (base.contains("?") ? base.hasSuffix("?") || base.hasSuffix("&") ? "" : "&" : "?") + q
    }

    /// `open("a.png", "rb")` and the like.
    private func path(_ v: Value) -> String? {
        guard case .call(let name, let a, _) = v else { return nil }
        if name == "Blob", case .list(let inner)? = a.first, let first = inner.first { return path(first) }
        guard ["open", "readFile", "fs.createReadStream", "createReadStream", "fs.readFileSync", "readFileSync"].contains(name) else { return nil }
        return text(a.first)
    }
    /// A field of a form: a text, a file, or (name, file, type).
    private mutating func file(_ name: String, _ v: Value) -> HTTPRequestModel.FormPart {
        var part = HTTPRequestModel.FormPart(name: name, value: ""), what = v
        if case .list(let a) = v, a.count > 1 { part.filename = text(a[0]); what = a[1]; if a.count > 2 { part.type = text(a[2]) } }
        if let p = path(what) { part.value = p; part.isFile = true } else { part.value = plain(what) }
        if case .call("Blob", let a, _) = what {
            part.type = text((a.count > 1 ? a[1]["type"] : nil)) ?? part.type
            if !part.isFile, case .list(let inner)? = a.first { part.value = inner.map { plain($0) }.joined() }
        }
        if !part.isFile, part.filename != nil { r.warn("curl can send only a file on disk as a file: \(name) is sent as a text field"); part.filename = nil }
        return part
    }

    private func items(_ v: Value) -> [(String, Value)] {
        switch v {
        case .table(let t): return t.map { ($0.key, $0.value) }
        case .list(let a): return a.compactMap { if case .list(let p) = $0, p.count == 2 { return (plain(p[0]), p[1]) }; return nil }
        case .call("dict", _, let named): return named.map { ($0.key, $0.value) }
        case .call("URLSearchParams", let a, _): return a.first.map(items) ?? []
        default: return []
        }
    }
    /// a=1&b=2, as forms and addresses have it.
    private func pairs(_ v: Value, spaces: String, listSuffix: String, dropsNull: Bool) -> String {
        if case .text(let t) = v { return t }
        if case .unknown(let u) = v { return u }
        func enc(_ s: String) -> String { reader.unknowns.contains(where: { s.contains($0) }) ? s : CurlParser.percent(s).replacingOccurrences(of: "%20", with: spaces) }
        return items(v).flatMap { k, x -> [String] in
            if x.isNull, dropsNull { return [] }
            if case .list(let a) = x { return a.map { enc(k + listSuffix) + "=" + enc(plain($0)) } }
            return [enc(k) + "=" + enc(plain(x))]
        }.joined(separator: "&")
    }

    private func text(_ v: Value?) -> String? {
        switch v {
        case .text(let t)?: t
        case .number(let n)?: n
        case .unknown(let u)?: u
        case .call("URL", let a, _)?: a.count > 1 ? URL(string: text(a[0]) ?? "", relativeTo: URL(string: text(a[1]) ?? ""))?.absoluteString : text(a.first)
        default: nil
        }
    }
    private func plain(_ v: Value) -> String {
        switch v {
        case .text(let t): t
        case .number(let n): n
        case .bool(let b): isPython ? (b ? "True" : "False") : b ? "true" : "false"
        case .null: isPython ? "None" : "null"
        case .unknown(let u): u
        case .call("btoa", let a, _): Data((a.first.map(plain) ?? "").utf8).base64EncodedString()
        case .call(let name, _, _): "\(name)(…)"
        case .list, .table: JSONSerializer.string(json(v), options: .minified)
        }
    }
    private var isPython: Bool { reader.calls.contains { $0.name.hasPrefix("requests") || $0.name.hasPrefix("httpx") } }
    private func json(_ v: Value) -> JSONValue {
        switch v {
        case .text(let t): .string(t)
        case .number(let n): Double(n) != nil && (try? JSONParser.parse(n)) != nil ? .number(n) : .string(n)
        case .bool(let b): .bool(b)
        case .null: .null
        case .list(let a): .array(a.map(json))
        case .table(let t): .object(t.map { ($0.key, json($0.value)) })
        case .call("dict", _, let named): .object(named.map { ($0.key, json($0.value)) })
        case .call, .unknown: .string(plain(v))
        }
    }
}
