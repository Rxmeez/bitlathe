import Foundation
import BitlatheCore

/// Writes a request in each language. What a language cannot say is added to the request's warnings.
enum CodeGen {
    static func number(_ d: Double) -> String { d == d.rounded() && abs(d) < 1e15 ? String(Int(d)) : "\(d)" }

    // MARK: Strings

    /// A quoted string. JSON's escapes are right for JavaScript and Python; the others differ in the rare ones.
    private static func quoted(_ s: String, _ control: (UInt32) -> String, extra: [Character: String] = [:]) -> String {
        var out = "\""
        for c in s.unicodeScalars {
            switch c {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case _ where c.value < 32 || c.value == 127 || c.value == 0x2028 || c.value == 0x2029: out += control(c.value)
            default: if let e = extra[Character(c)] { out += e } else { out.unicodeScalars.append(c) }
            }
        }
        return out + "\""
    }
    private static func hex(_ v: UInt32) -> String { let h = String(v, radix: 16); return String(repeating: "0", count: max(0, 4 - h.count)) + h }
    static func q(_ s: String) -> String { quoted(s, { "\\u" + hex($0) }) }
    private static func braced(_ s: String) -> String { quoted(s, { "\\u{" + String($0, radix: 16) + "}" }) }
    /// `#{…}` and `#$x` in a Ruby string are code.
    private static func rubyQ(_ s: String) -> String { quoted(s, { "\\u" + hex($0) }, extra: ["#": "\\#"]) }
    static func phpQ(_ s: String) -> String { "'" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'") + "'" }

    /// JSON is full of quotes, so it is easier to read between #" and "#.
    private static func raw(_ s: String, open: String, plain: (String) -> String) -> String {
        guard s.contains("\""), !s.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { return plain(s) }
        var hashes = "#"
        while s.contains("\"" + hashes) || s.contains("\\" + hashes) { hashes += "#" }
        return "\(open)\(hashes)\"\(s)\"\(hashes)"
    }
    private static func swiftQ(_ s: String) -> String { raw(s, open: "", plain: braced) }
    private static func rustQ(_ s: String) -> String { raw(s, open: "r", plain: braced) }
    private static func goQ(_ s: String) -> String { s.contains("\"") && !s.contains("`") && !s.contains("\r") ? "`\(s)`" : q(s) }

    private static func literal(_ v: JSONValue, by pad: String = "") -> String { JSONSerializer.string(v).indented(by: pad).trimmingCharacters(in: .whitespaces) }
    static func pythonLiteral(_ v: JSONValue, _ pad: String = "") -> String {
        let inner = pad + "    "
        switch v {
        case .null: return "None"
        case .bool(let b): return b ? "True" : "False"
        case .number(let n): return n
        case .string(let s): return q(s)
        case .array(let a): return a.isEmpty ? "[]" : "[\n" + a.map { "\(inner)\(pythonLiteral($0, inner)),\n" }.joined() + pad + "]"
        case .object(let o): return o.isEmpty ? "{}" : "{\n" + o.map { "\(inner)\(q($0.key)): \(pythonLiteral($0.value, inner)),\n" }.joined() + pad + "}"
        }
    }
    static func basic(_ auth: (String, String)) -> String { "Basic " + Data("\(auth.0):\(auth.1)".utf8).base64EncodedString() }

    // MARK: Languages

    static func swift(_ r: inout HTTPRequestModel) -> String {
        if r.insecure { r.warn("Not translated: -k. URLSession accepts any certificate only through a delegate") }
        if r.proxy != nil { r.warn("Not translated: -x. Set connectionProxyDictionary on the session's configuration") }
        var s = "import Foundation\n\nvar request = URLRequest(url: URL(string: \(swiftQ(WebAddress.strict(r.url))))!)\nrequest.httpMethod = \(braced(r.method))\n"
        if let t = r.timeout { s += "request.timeoutInterval = \(number(t))\n" }
        for (k, v) in r.headers { s += "request.setValue(\(swiftQ(v)), forHTTPHeaderField: \(braced(k)))\n" }
        if let (u, p) = r.basicAuth { s += "request.setValue(\"Basic \" + Data(\(swiftQ("\(u):\(p)")).utf8).base64EncodedString(), forHTTPHeaderField: \"Authorization\")\n" }
        if let b = r.body { s += "request.httpBody = Data(\(swiftQ(b)).utf8)\n" }
        if let f = r.bodyFile { s += "request.httpBody = try Data(contentsOf: URL(fileURLWithPath: \(braced(f))))\n" }
        if !r.form.isEmpty {
            s += """

            let boundary = "Boundary-\\(UUID().uuidString)"
            request.setValue("multipart/form-data; boundary=\\(boundary)", forHTTPHeaderField: "Content-Type")
            var body = Data()
            func addPart(_ headers: String, _ contents: Data) {
                body.append(Data("--\\(boundary)\\r\\n\\(headers)\\r\\n\\r\\n".utf8))
                body.append(contents)
                body.append(Data("\\r\\n".utf8))
            }

            """
            for f in r.form { s += "addPart(\(braced(partHeaders(f))), \(f.isFile ? "try Data(contentsOf: URL(fileURLWithPath: \(braced(f.value))))" : "Data(\(swiftQ(f.value)).utf8)"))\n" }
            s += "body.append(Data(\"--\\(boundary)--\\r\\n\".utf8))\nrequest.httpBody = body\n"
        }
        return s + "\nlet (data, response) = try await URLSession.shared.data(for: request)\nprint((response as! HTTPURLResponse).statusCode)\nprint(String(decoding: data, as: UTF8.self))\n"
    }
    /// The lines above a part of a multipart body.
    private static func partHeaders(_ f: HTTPRequestModel.FormPart) -> String {
        func name(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
        return "Content-Disposition: form-data; name=\"\(name(f.name))\"" + (f.filename.map { "; filename=\"\(name($0))\"" } ?? "") + (f.type.map { "\r\nContent-Type: \($0)" } ?? "")
    }

    static func python(_ r: inout HTTPRequestModel) -> String {
        var s = "import requests\n\nurl = \(q(r.url))\n", args = ["url"]
        let json = r.json
        if !r.headers.isEmpty { s += "headers = {\n" + r.headers.map { "    \(q($0.0)): \(q($0.1)),\n" }.joined() + "}\n"; args.append("headers=headers") }
        if let json { s += "payload = \(pythonLiteral(json))\n"; args.append("json=payload") } else if let b = r.body {
            s += "data = \(q(b))\(b.utf8.allSatisfy { $0 < 128 } ? "" : ".encode()")\n"
            args.append("data=data")
        }
        if let f = r.bodyFile { s += "data = open(\(q(f)), \"rb\")\n"; args.append("data=data") }
        if !r.form.isEmpty {
            // A field with no file name is a plain field, and a list keeps two of the same name.
            s += "files = [\n" + r.form.map { f in
                let what = f.isFile ? "open(\(q(f.value)), \"rb\")" : q(f.value)
                return "    (\(q(f.name)), (\(f.filename.map(q) ?? "None"), \(what)\(f.type.map { ", \(q($0))" } ?? ""))),\n"
            }.joined() + "]\n"
            args.append("files=files")
        }
        if let (u, p) = r.basicAuth { 
            // requests writes these in Latin-1 unless they are bytes already.
            func bytes(_ s: String) -> String { q(s) + (s.utf8.allSatisfy { $0 < 128 } ? "" : ".encode()") }
            args.append("auth=(\(bytes(u)), \(bytes(p)))")
        }
        if r.insecure { args.append("verify=False") }
        if let t = r.timeout { args.append("timeout=\(number(t))") }
        if let p = r.proxy { args.append("proxies={\"http\": \(q(p)), \"https\": \(q(p))}") }
        let isCommon = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"].contains(r.method)
        return s + "\nresponse = requests.\(isCommon ? r.method.lowercased() + "(" : "request(\(q(r.method)), ")\(args.joined(separator: ", ")))\nprint(response.status_code)\nprint(response.text)\n"
    }

    /// FormData for fetch and axios, and whether files are read.
    private static func javaScriptForm(_ r: inout HTTPRequestModel) -> String {
        "const form = new FormData();\n" + r.form.map { f in
            guard f.isFile || f.type != nil else { return "form.append(\(q(f.name)), \(q(f.value)));\n" }
            let blob = "new Blob([\(f.isFile ? "await readFile(\(q(f.value)))" : q(f.value))]\(f.type.map { ", { type: \(q($0)) }" } ?? ""))"
            return "form.append(\(q(f.name)), \(blob)\(f.filename.map { ", \(q($0))" } ?? ""));\n"
        }.joined() + "\n"
    }
    private static func readsFiles(_ r: HTTPRequestModel) -> Bool { r.bodyFile != nil || r.form.contains(where: \.isFile) }

    static func fetch(_ r: inout HTTPRequestModel) -> String {
        if r.insecure { r.warn("Not translated: -k. fetch() always checks the certificate") }
        if r.proxy != nil { r.warn("Not translated: -x. fetch() has no setting for a proxy") }
        if ["GET", "HEAD"].contains(r.method), r.body != nil || r.bodyFile != nil || !r.form.isEmpty { r.warn("fetch() refuses a body with \(r.method)") }
        let json = r.json
        if r.basicAuth != nil || !r.headers.isEmpty, r.form.isEmpty, r.header("cookie") != nil || r.header("user-agent") != nil || r.header("host") != nil { r.warn("A browser sets Cookie, User-Agent and Host itself. This works in Node") }
        var s = readsFiles(r) ? "import { readFile } from \"node:fs/promises\";\n\n" : ""
        var headers = r.headers.map { "    \(q($0.0)): \(q($0.1)),\n" }.joined()
        if let auth = r.basicAuth { headers += "    \"Authorization\": " + ("\(auth.0)\(auth.1)".utf8.allSatisfy { $0 < 128 } ? "\"Basic \" + btoa(\(q("\(auth.0):\(auth.1)")))" : q(basic(auth))) + ",\n" }
        var options = "  method: \(q(r.method)),\n" + (headers.isEmpty ? "" : "  headers: {\n\(headers)  },\n")
        if let json { options += "  body: JSON.stringify(\(literal(json, by: "  "))),\n" } else if let b = r.body { options += "  body: \(q(b)),\n" }
        if let f = r.bodyFile { options += "  body: await readFile(\(q(f))),\n" }
        if !r.form.isEmpty { s += javaScriptForm(&r); options += "  body: form,\n" }
        if let t = r.timeout { options += "  signal: AbortSignal.timeout(\(number(t * 1000))),\n" }
        return s + "const response = await fetch(\(q(r.url)), {\n\(options)});\n\nconsole.log(response.status);\nconsole.log(await response.text());\n"
    }

    static func axios(_ r: inout HTTPRequestModel) -> String {
        let json = r.json
        var s = "import axios from \"axios\";\n" + (readsFiles(r) ? "import { readFile } from \"node:fs/promises\";\n" : "") + (r.insecure ? "import https from \"node:https\";\n" : "") + "\n"
        if !r.form.isEmpty { s += javaScriptForm(&r) }
        s += "const response = await axios({\n  method: \(q(r.method.lowercased())),\n  url: \(q(r.url)),\n"
        var headers = r.headers.map { "    \(q($0.0)): \(q($0.1)),\n" }.joined()
        // axios would call a body it knows nothing about a form.
        if r.body != nil || r.bodyFile != nil, r.contentType == nil { headers += "    \"Content-Type\": false,\n" }
        if !headers.isEmpty { s += "  headers: {\n\(headers)  },\n" }
        if let json { s += "  data: \(literal(json, by: "  ")),\n" } else if let b = r.body {
            s += "  data: \(q(b)),\n"
            // axios writes a string again as JSON when the header says JSON.
            if r.contentType?.lowercased().contains("json") == true { s += "  transformRequest: [(data) => data],\n" }
        }
        if let f = r.bodyFile { s += "  data: await readFile(\(q(f))),\n" }
        if !r.form.isEmpty { s += "  data: form,\n" }
        if let (u, p) = r.basicAuth { s += "  auth: { username: \(q(u)), password: \(q(p)) },\n" }
        if let t = r.timeout { s += "  timeout: \(number(t * 1000)),\n" }
        if r.insecure { s += "  httpsAgent: new https.Agent({ rejectUnauthorized: false }),\n" }
        if let p = r.proxy {
            if let u = URLComponents(string: p), let host = u.host { s += "  proxy: { protocol: \(q(u.scheme ?? "http")), host: \(q(host)), port: \(u.port ?? 1080) },\n" } else { r.warn("Not translated: -x \(p)") }
        }
        return s + "});\n\nconsole.log(response.status);\nconsole.log(response.data);\n"
    }

    static func go(_ r: inout HTTPRequestModel) -> String {
        var imports: Set<String> = ["fmt", "io", "net/http"], lines: [String] = [], body = "nil"
        let check = ["if err != nil {", "\tpanic(err)", "}"]
        if let b = r.body { imports.insert("strings"); lines.append("body := strings.NewReader(\(goQ(b)))"); body = "body" }
        if let f = r.bodyFile {
            // From memory, as a file has no length that net/http would send.
            imports.formUnion(["os", "bytes"])
            lines += ["contents, err := os.ReadFile(\(q(f)))"] + check
            body = "bytes.NewReader(contents)"
        }
        if !r.form.isEmpty {
            imports.formUnion(["bytes", "mime/multipart"])
            lines += ["var body bytes.Buffer", "form := multipart.NewWriter(&body)"]
            for f in r.form {
                guard f.isFile || f.type != nil else { lines.append("form.WriteField(\(q(f.name)), \(goQ(f.value)))"); continue }
                imports.insert("net/textproto")
                let headers = partHeaders(f).components(separatedBy: "\r\n").map { l in let kv = l.components(separatedBy: ": "); return "\(q(kv[0])): {\(goQ(kv[1...].joined(separator: ": ")))}" }.joined(separator: ", ")
                lines.append("{")
                lines += ["\tpart, err := form.CreatePart(textproto.MIMEHeader{\(headers)})"] + check.map { "\t" + $0 }
                if f.isFile {
                    imports.insert("os")
                    lines += ["\tcontents, err := os.ReadFile(\(q(f.value)))"] + check.map { "\t" + $0 } + ["\tpart.Write(contents)"]
                } else { lines.append("\tpart.Write([]byte(\(goQ(f.value))))") }
                lines.append("}")
            }
            lines.append("form.Close()")
            body = "&body"
        }
        lines += ["req, err := http.NewRequest(\(q(r.method)), \(q(r.url)), \(body))"] + check
        for (k, v) in r.headers { lines.append(k.lowercased() == "host" ? "req.Host = \(q(v))" : "req.Header.Set(\(q(k)), \(goQ(v)))") }
        if !r.form.isEmpty { lines.append("req.Header.Set(\"Content-Type\", form.FormDataContentType())") }
        if let (u, p) = r.basicAuth { lines.append("req.SetBasicAuth(\(q(u)), \(q(p)))") }
        var client = "http.DefaultClient"
        if r.insecure || r.timeout != nil || r.proxy != nil {
            lines.append("")
            var fields: [String] = [], transport: [String] = []
            if let t = r.timeout { imports.insert("time"); fields.append("Timeout: \(number(t * 1000)) * time.Millisecond") }
            if r.insecure { imports.insert("crypto/tls"); transport.append("TLSClientConfig: &tls.Config{InsecureSkipVerify: true}") }
            if let p = r.proxy { imports.insert("net/url"); lines += ["proxy, err := url.Parse(\(q(p)))"] + check; transport.append("Proxy: http.ProxyURL(proxy)") }
            if !transport.isEmpty { fields.append("Transport: &http.Transport{\(transport.joined(separator: ", "))}") }
            lines.append("client := &http.Client{\(fields.joined(separator: ", "))}")
            client = "client"
        }
        lines += ["", "resp, err := \(client).Do(req)"] + check + ["defer resp.Body.Close()", "", "data, _ := io.ReadAll(resp.Body)", "fmt.Println(resp.Status)", "fmt.Println(string(data))"]
        // Only the lines Bitlathe writes are indented: a body between backquotes may have lines of its own.
        return "package main\n\nimport (\n" + imports.sorted().map { "\t\"\($0)\"\n" }.joined() + ")\n\nfunc main() {\n" + lines.map { $0.isEmpty ? "\n" : "\t\($0)\n" }.joined() + "}\n"
    }

    static func rust(_ r: inout HTTPRequestModel) -> String {
        if r.compressed { r.warn("For --compressed, turn on reqwest's gzip feature") }
        if !r.form.isEmpty { r.warn("Turn on reqwest's multipart feature") }
        var s = "#[tokio::main]\nasync fn main() -> Result<(), Box<dyn std::error::Error>> {\n"
        var builder = ""
        if r.insecure { builder += "\n        .danger_accept_invalid_certs(true)" }
        if let p = r.proxy { builder += "\n        .proxy(reqwest::Proxy::all(\(rustQ(p)))?)" }
        s += builder.isEmpty ? "    let client = reqwest::Client::new();\n" : "    let client = reqwest::Client::builder()\(builder)\n        .build()?;\n"
        if !r.form.isEmpty {
            s += "    let form = reqwest::multipart::Form::new()" + r.form.map { f in
                guard f.isFile || f.type != nil else { return "\n        .text(\(rustQ(f.name)), \(rustQ(f.value)))" }
                var part = f.isFile ? "reqwest::multipart::Part::bytes(std::fs::read(\(rustQ(f.value)))?)" : "reqwest::multipart::Part::text(\(rustQ(f.value)))"
                if let n = f.filename { part += ".file_name(\(rustQ(n)))" }
                if let t = f.type { part += ".mime_str(\(rustQ(t)))?" }
                return "\n        .part(\(rustQ(f.name)), \(part))"
            }.joined() + ";\n"
        }
        let isCommon = ["GET", "POST", "PUT", "DELETE", "PATCH", "HEAD"].contains(r.method)
        s += "    let response = client\n        \(isCommon ? ".\(r.method.lowercased())(\(rustQ(r.url)))" : ".request(reqwest::Method::from_bytes(b\(braced(r.method)))?, \(rustQ(r.url)))")\n"
        for (k, v) in r.headers { s += "        .header(\(rustQ(k)), \(rustQ(v)))\n" }
        if let (u, p) = r.basicAuth { s += "        .basic_auth(\(rustQ(u)), Some(\(rustQ(p))))\n" }
        if let b = r.body { s += "        .body(\(rustQ(b)))\n" }
        if let f = r.bodyFile { s += "        .body(std::fs::read(\(rustQ(f)))?)\n" }
        if !r.form.isEmpty { s += "        .multipart(form)\n" }
        if let t = r.timeout { s += "        .timeout(std::time::Duration::from_millis(\(number((t * 1000).rounded()))))\n" }
        return s + "        .send()\n        .await?;\n\n    println!(\"{}\", response.status());\n    println!(\"{}\", response.text().await?);\n    Ok(())\n}\n"
    }

    static func php(_ r: inout HTTPRequestModel) -> String {
        var s = "<?php\n\n$ch = curl_init();\n"
        func set(_ option: String, _ value: String) { s += "curl_setopt($ch, CURLOPT_\(option), \(value));\n" }
        set("URL", phpQ(r.url))
        set("RETURNTRANSFER", "true")
        if r.method == "HEAD" { set("NOBODY", "true") } else { set("CUSTOMREQUEST", phpQ(r.method)) }
        var headers = r.headers.map { $0.1.isEmpty ? "\($0.0);" : "\($0.0): \($0.1)" }
        if r.body != nil || r.bodyFile != nil, r.contentType == nil { headers.append("Content-Type:") }
        if !headers.isEmpty { set("HTTPHEADER", "[\n" + headers.map { "    \(phpQ($0)),\n" }.joined() + "]") }
        if let b = r.body { set("POSTFIELDS", phpQ(b)) }
        if let f = r.bodyFile { set("POSTFIELDS", "file_get_contents(\(phpQ(f)))") }
        if !r.form.isEmpty {
            if Set(r.form.map(\.name)).count < r.form.count { r.warn("PHP keeps one field of each name, so only the last of those with the same name is sent") }
            set("POSTFIELDS", "[\n" + r.form.map { f in
                if !f.isFile, f.type != nil { r.warn("Not translated: the type of the field \(f.name)") }
                return "    \(phpQ(f.name)) => \(f.isFile ? "new CURLFile(\(phpQ(f.value)), \(phpQ(f.type ?? "")), \(phpQ(f.filename ?? "")))" : phpQ(f.value)),\n"
            }.joined() + "]")
        }
        if let (u, p) = r.basicAuth { set("USERPWD", phpQ("\(u):\(p)")) }
        if r.followRedirects { set("FOLLOWLOCATION", "true") }
        if r.compressed { set("ENCODING", "''") }
        if r.insecure { set("SSL_VERIFYPEER", "false"); set("SSL_VERIFYHOST", "0") }
        if let t = r.timeout { set("TIMEOUT_MS", number((t * 1000).rounded())) }
        if let p = r.proxy { set("PROXY", phpQ(p)) }
        return s + "\n$response = curl_exec($ch);\n$status = curl_getinfo($ch, CURLINFO_HTTP_CODE);\ncurl_close($ch);\n\necho $status . \"\\n\";\necho $response;\n"
    }

    static func ruby(_ r: inout HTTPRequestModel) -> String {
        if r.followRedirects { r.warn("Not translated: -L. Net::HTTP does not follow redirects") }
        if r.body != nil || r.bodyFile != nil, r.contentType == nil { r.warn("Net::HTTP adds Content-Type: application/x-www-form-urlencoded, as the command gives no type") }
        var s = "require \"net/http\"\nrequire \"uri\"\n" + (r.insecure ? "require \"openssl\"\n" : "") + "\nuri = URI(\(rubyQ(r.url)))\n"
        let name = r.method.capitalized
        s += ["Get", "Post", "Put", "Delete", "Patch", "Head", "Options"].contains(name) && name.uppercased() == r.method ? "request = Net::HTTP::\(name).new(uri)\n" : "request = Net::HTTPGenericRequest.new(\(rubyQ(r.method)), \(r.body != nil || r.bodyFile != nil || !r.form.isEmpty), true, uri)\n"
        for (k, v) in r.headers { s += "request[\(rubyQ(k))] = \(rubyQ(v))\n" }
        if let (u, p) = r.basicAuth { s += "request.basic_auth(\(rubyQ(u)), \(rubyQ(p)))\n" }
        if let b = r.body { s += "request.body = \(b.contains("\"") && !b.contains(where: { "'\\".contains($0) }) ? "'\(b)'" : rubyQ(b))\n" }
        if let f = r.bodyFile { s += "request.body = File.binread(\(rubyQ(f)))\n" }
        if !r.form.isEmpty {
            s += "request.set_form([\n" + r.form.map { f in
                let extra = [f.filename.map { "filename: \(rubyQ($0))" }, f.type.map { "content_type: \(rubyQ($0))" }].compactMap { $0 }
                return "  [\(rubyQ(f.name)), \(f.isFile ? "File.open(\(rubyQ(f.value)), \"rb\")" : rubyQ(f.value))\(extra.isEmpty ? "" : ", { \(extra.joined(separator: ", ")) }")],\n"
            }.joined() + "], \"multipart/form-data\")\n"
        }
        var options = "use_ssl: uri.scheme == \"https\"", host = "uri.hostname, uri.port, "
        if r.insecure { options += ", verify_mode: OpenSSL::SSL::VERIFY_NONE" }
        if let t = r.timeout { options += ", read_timeout: \(number(t))" }
        if let p = r.proxy, let u = URLComponents(string: p), let h = u.host { host += "\(rubyQ(h)), \(u.port ?? 1080), " }
        return s + "\nresponse = Net::HTTP.start(\(host)\(options)) do |http|\n  http.request(request)\nend\n\nputs response.code\nputs response.body\n"
    }

    static func rawHTTP(_ r: inout HTTPRequestModel) -> String {
        let flags = [r.followRedirects ? "-L" : nil, r.insecure ? "-k" : nil, r.timeout.map { "-m \(number($0))" }, r.proxy.map { "-x \($0)" }].compactMap { $0 }
        if !flags.isEmpty { r.warn("A request cannot say \(flags.joined(separator: ", ")), so that is left out") }
        let rest = r.url[(r.url.range(of: "://")?.upperBound ?? r.url.startIndex)...], cut = rest.firstIndex { "/?".contains($0) } ?? rest.endIndex
        var path = String(rest[cut...])
        if !path.hasPrefix("/") { path = "/" + path }
        var s = "\(r.method) \(path.replacingOccurrences(of: " ", with: "%20")) HTTP/1.1\nHost: \(r.header("host") ?? String(rest[..<cut]))\n"
        for (k, v) in r.headers where k.lowercased() != "host" { s += "\(k): \(v)\n" }
        if let auth = r.basicAuth { s += "Authorization: \(basic(auth))\n" }
        if r.compressed, r.header("accept-encoding") == nil { s += "Accept-Encoding: gzip, deflate\n" }
        if let b = r.body { s += "Content-Length: \(b.utf8.count)\n\n\(b)" }
        func file(_ path: String) -> String { r.warn("The contents of \(path) belong where it says < \(path)"); return "< \(path)" }
        if let f = r.bodyFile { s += "\n\(file(f))\n" }
        if !r.form.isEmpty {
            var boundary = "----BitlatheFormBoundary"
            while r.form.contains(where: { $0.value.contains(boundary) }) { boundary += "0" }
            s += "Content-Type: multipart/form-data; boundary=\(boundary)\n"
            var body = ""
            for f in r.form { body += "--\(boundary)\n\(partHeaders(f).replacingOccurrences(of: "\r\n", with: "\n"))\n\n\(f.isFile ? file(f.value) : f.value)\n" }
            body += "--\(boundary)--\n"
            if !r.form.contains(where: \.isFile) { s += "Content-Length: \(body.replacingOccurrences(of: "\n", with: "\r\n").utf8.count)\n" }
            s += "\n" + body
        }
        return s
    }
}
