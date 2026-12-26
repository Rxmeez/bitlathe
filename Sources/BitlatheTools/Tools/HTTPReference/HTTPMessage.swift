import Foundation
import BitlatheCore

/// A response, a request or a bare block of headers, as a browser, curl or a log shows it.
struct HTTPMessage {
    /// "301 Moved Permanently", with the reason filled in where HTTP/2 leaves it out.
    var status: (code: String, reason: String)?
    var request: (method: String, target: String)?
    var headers: [(name: String, value: String)] = []
    var body: String?
    /// The answers before the last one, where redirects were followed.
    var before: [(status: String, location: String?)] = []
    /// Lines that are none of these, such as what curl -v says about the connection.
    var unread = 0

    init?(_ text: String) {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").trimmed().components(separatedBy: "\n")
        guard lines.count > 1 || Self.isHeader(lines[0]) else { return nil }
        if lines.contains(where: { $0.hasPrefix("< HTTP/") }) { readVerbose(lines) } else { read(lines[...]) }
        guard status != nil || request != nil || !headers.isEmpty else { return nil }
    }

    private mutating func read(_ all: ArraySlice<String>) {
        var lines = all
        while let first = lines.first {
            if let m = first.wholeMatch(of: /HTTP\/[\d.]+\s+(\d{3})(?:\s+(.*))?/) {
                if let status { before.append((status.code + " " + status.reason, headers.first { $0.name.lowercased() == "location" }?.value)) }
                let code = String(m.1), given = m.2?.trimmingCharacters(in: .whitespaces) ?? ""
                status = (code, given.isEmpty ? HTTPReferenceTool.statuses.first { $0.name == code }?.title ?? "" : given)
                headers = []
                lines = lines.dropFirst()
            } else if let m = first.wholeMatch(of: /([A-Z]+)\s+(\S+)\s+HTTP\/[\d.]+/) {
                request = (String(m.1), String(m.2))
                lines = lines.dropFirst()
            }
            while let line = lines.first, !line.trimmingCharacters(in: .whitespaces).isEmpty {
                if let m = line.wholeMatch(of: /([\w!#$%&'*+.^`|~-]+):[ \t]*(.*)/) { headers.append((String(m.1), String(m.2).trimmingCharacters(in: .whitespaces))) }
                // A long value used to be folded onto a second line.
                else if line.first?.isWhitespace == true, !headers.isEmpty { headers[headers.count - 1].value += " " + line.trimmingCharacters(in: .whitespaces) }
                // The empty line before the body did not come along.
                else if line.hasPrefix("{") || line.hasPrefix("[") || line.hasPrefix("<") { break }
                else { unread += 1 }
                lines = lines.dropFirst()
            }
            while lines.first?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines = lines.dropFirst() }
            guard status != nil, lines.first?.hasPrefix("HTTP/") == true else { break }
        }
        let rest = lines.joined(separator: "\n").trimmed()
        if !rest.isEmpty { body = rest }
    }

    /// curl -v marks what it sent with ">", what came back with "<", and its own remarks with "*".
    private mutating func readVerbose(_ lines: [String]) {
        var received: [String] = [], rest: [String] = []
        for line in lines {
            if line == "<" || line.hasPrefix("< ") { received.append(String(line.dropFirst(2))); rest = [] }
            else if line == ">" || line.hasPrefix("> ") {
                if request == nil, let m = line.dropFirst(2).wholeMatch(of: /([A-Z]+)\s+(\S+)\s+HTTP\/[\d.]+/) { request = (String(m.1), String(m.2)) } else if line.count > 1 { unread += 1 }
            } else if line.hasPrefix("* ") || line.hasPrefix("{ [") || line.hasPrefix("} [") { unread += 1 }
            else if !received.isEmpty { rest.append(line) }
            else if !line.isEmpty { unread += 1 }
        }
        let sent = request
        request = nil
        read(received[...])
        request = sent
        let text = rest.joined(separator: "\n").trimmed()
        body = text.isEmpty ? nil : text
    }

    /// "Set-Cookie: id=abc", by itself. "Date: tomorrow" could be anything.
    private static func isHeader(_ line: String) -> Bool {
        guard let m = line.prefixMatch(of: /([A-Za-z]+(?:-[A-Za-z]+)+):\s*\S/) else { return false }
        return HTTPReferenceTool.headers.contains { $0.name.lowercased() == m.1.lowercased() }
    }

    // MARK: The answer

    func output() async -> ToolOutput {
        var rows: [MetaRow] = []
        if let status {
            let known = HTTPReferenceTool.statuses.first { $0.name == status.code }
            let isBad = status.code.first == "4" || status.code.first == "5"
            rows.append(MetaRow("Status", status.reason.isEmpty ? status.code : status.code + " " + status.reason, style: isBad ? .danger : .plain))
            if let known { rows.append(MetaRow("Meaning", known.detail)) }
        }
        for (i, b) in before.enumerated() { rows.append(MetaRow(i == 0 ? "First" : "Then", b.status + (b.location.map { ", to \($0)" } ?? ""))) }
        if let request {
            rows.append(MetaRow(status == nil ? "Method" : "Asked with", request.method))
            if status == nil, let known = HTTPReferenceTool.methods.first(where: { $0.name == request.method }) { rows.append(MetaRow("Meaning", known.detail)) }
            let host = headers.first { $0.name.lowercased() == "host" }?.value
            rows.append(MetaRow("Address", (status == nil && request.target.hasPrefix("/") ? host ?? "" : "") + request.target, style: .mono))
        }
        rows += headers.map { MetaRow($0.name, $0.value.isEmpty ? "(empty)" : $0.value, style: .mono, copy: $0.value) }
        if headers.count == 1, status == nil, request == nil, let known = HTTPReferenceTool.headers.first(where: { $0.name.lowercased() == headers[0].name.lowercased() }) { rows.append(MetaRow("Meaning", known.detail)) }
        var text = "", language = CodeLanguage.plain
        if let body {
            (text, language) = await Self.formatted(body, type: headers.first { $0.name.lowercased() == "content-type" }?.value.lowercased() ?? "")
            let promised = headers.first { $0.name.lowercased() == "content-length" }.flatMap { Int($0.value) }
            if let promised, promised > body.utf8.count + 2 { rows.append(MetaRow("Body", "\(body.utf8.count) of \(promised) bytes. The rest was not copied", style: .warning)) }
        }
        let list = headers.map { "\($0.name): \($0.value)" }.joined(separator: "\n")
        let json = JSONValue.object(headers.map { (key: $0.name, value: .string($0.value)) })
        var facets = [OutputFacet("Headers", text: list), OutputFacet("Headers as JSON", text: JSONSerializer.string(json), language: .json)]
        if let body { facets.append(OutputFacet("Body", text: body)) }
        return ToolOutput(text: text, language: language, facets: headers.isEmpty ? [] : facets, metadata: rows,
                          warnings: unread > 0 ? ["Left out: \(Readable.count(unread, "line")) that are not part of the response"] : [])
    }

    /// The body as its own formatter would write it. As it came when it has none, or is broken.
    private static func formatted(_ body: String, type: String) async -> (String, CodeLanguage) {
        if type.contains("json") || type.isEmpty || body.hasPrefix("{") || body.hasPrefix("["), let json = try? JSONParser.parse(body) { return (JSONSerializer.string(json), .json) }
        let input = ToolInput(text: body)
        if type.contains("html") || body.lowercased().hasPrefix("<!doctype html") || body.lowercased().hasPrefix("<html") { return (((try? await HTMLFormatTool().run(input, options: .init()))?.text).flatMap { $0.isEmpty ? nil : $0 } ?? body, .html) }
        if type.contains("xml") || body.hasPrefix("<") { return (((try? await XMLFormatTool().run(input, options: .init()))?.text).flatMap { $0.isEmpty ? nil : $0 } ?? body, .xml) }
        return (body, .plain)
    }

    /// What the box calls it, or nil when it is no such thing.
    static func kind(of s: String) -> String? {
        guard s.contains("\n") else { return isHeader(s) ? "HTTP header" : nil }
        // Only the start of a long response is looked at.
        let isVerbose = s.range(of: "(?m)^< HTTP/[\\d.]+ \\d{3}", options: .regularExpression) != nil && (s.hasPrefix("*") || s.hasPrefix(">") || s.hasPrefix("<"))
        guard isVerbose || Detect.looksLikeHeaders(s), let message = HTTPMessage(s) else { return nil }
        if let status = message.status { return message.body == nil ? "HTTP response" : "HTTP response: \(status.code) \(status.reason)".trimmed() }
        // A letter has a subject, and so has a commit.
        return message.request != nil || message.body != nil || s.range(of: "(?mi)^subject:", options: .regularExpression) != nil ? nil : "HTTP headers"
    }
}
