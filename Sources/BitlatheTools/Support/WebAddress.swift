import Foundation

/// %C3%A9 as é, piece by piece: one broken code does not keep the rest from being read.
struct PercentDecoded: Sendable {
    private(set) var text = ""
    /// What stays as it was, each once: a % with no two digits after it, and bytes that are not UTF-8.
    private(set) var broken: [String] = []

    init(_ s: some StringProtocol) {
        let b = Array(s.utf8)
        var out: [UInt8] = [], i = 0
        out.reserveCapacity(b.count)
        func digit(_ k: Int) -> UInt8? { k < b.count ? Character(UnicodeScalar(b[k])).hexDigitValue.flatMap { b[k] < 0x80 ? UInt8($0) : nil } : nil }
        func keep(_ r: Range<Int>, _ found: inout [String]) {
            let piece = String(decoding: b[r], as: UTF8.self)
            out += b[r]
            if !found.contains(piece) { found.append(piece) }
        }
        while i < b.count {
            guard b[i] == 0x25 else { out.append(b[i]); i += 1; continue }
            guard digit(i + 1) != nil, digit(i + 2) != nil else {
                // Up to two characters show which % is meant, and never half of a letter.
                var end = i + 1
                while end < min(i + 3, b.count), b[end] > 0x20, b[end] < 0x7F, b[end] != 0x25, b[end] != 0x26 { end += 1 }
                out.append(b[i])
                let piece = String(decoding: b[i..<end], as: UTF8.self)
                if !broken.contains(piece) { broken.append(piece) }
                i += 1
                continue
            }
            var run: [UInt8] = []
            while i + run.count * 3 < b.count, b[i + run.count * 3] == 0x25, let h = digit(i + run.count * 3 + 1), let l = digit(i + run.count * 3 + 2) { run.append(h << 4 | l) }
            var k = 0
            while k < run.count {
                let n = Self.length(run[k...])
                if n > 0 { out += run[k..<k + n]; k += n } else { keep(i + k * 3..<i + k * 3 + 3, &broken); k += 1 }
            }
            i += run.count * 3
        }
        text = String(decoding: out, as: UTF8.self)
    }

    /// Bytes of the letter at the start, 0 when there is none.
    private static func length(_ b: ArraySlice<UInt8>) -> Int {
        guard let first = b.first else { return 0 }
        let n = first < 0x80 ? 1 : first >= 0xC2 && first < 0xE0 ? 2 : first >= 0xE0 && first < 0xF0 ? 3 : first >= 0xF0 && first < 0xF5 ? 4 : 0
        guard n > 0, b.count >= n else { return 0 }
        // Anything else that looks right and is not (surrogates, forms that are too long) comes back as U+FFFD.
        let s = String(decoding: b.prefix(n), as: UTF8.self)
        return s.utf8.elementsEqual(b.prefix(n)) ? n : 0
    }

    static func warning(_ broken: [String]) -> [String] {
        guard !broken.isEmpty else { return [] }
        let isBytes = broken.allSatisfy { $0.wholeMatch(of: /%[0-9a-fA-F]{2}/) != nil }
        let more = broken.count > 3 ? " and \(broken.count - 3) more" : "", list = broken.prefix(3).joined(separator: ", ") + more
        return [broken.count == 1 ? "\(list) is \(isBytes ? "not UTF-8 text" : "not a percent code"), so it stays as it is" : "\(list) are \(isBytes ? "not UTF-8 text" : "not percent codes"), so they stay as they are"]
    }
}

/// An address taken apart the way browsers do (url.spec.whatwg.org). Foundation refuses or encodes anew the many addresses in use that
/// hold a character the standard of 2005 does not allow, such as `tags[]=a`: one of those, and every %C3 in the query becomes %25C3.
struct WebAddress: Sendable, Equatable {
    var scheme: String
    /// These are as they stand in the address: encoded, and with whatever does not belong there encoded too.
    var user = "", password: String?
    /// nil when there is no place for one, as in `mailto:`.
    var host: String?
    var port: Int?
    var path = ""
    var query: String?
    var fragment: String?

    private static let defaultPorts = ["http": 80, "https": 443, "ws": 80, "wss": 443, "ftp": 21]
    /// `mailto:ada@example.com`, `data:text/plain,hello`: one text and no folders.
    var isOpaque: Bool { host == nil && !path.hasPrefix("/") }

    // MARK: Reading

    /// nil when a browser would not take it either.
    init?(_ text: String) {
        var u = text.unicodeScalars.filter { !["\t", "\n", "\r"].contains($0) }
        while let c = u.first, c.value <= 0x20 { u.removeFirst() }
        while let c = u.last, c.value <= 0x20 { u.removeLast() }
        let s = String(u)
        guard let m = s.prefixMatch(of: /([A-Za-z][A-Za-z0-9+.\-]*):/) else { return nil }
        scheme = m.1.lowercased()
        let isWeb = Self.defaultPorts[scheme] != nil, isFile = scheme == "file"
        var rest = s[m.range.upperBound...]
        if let i = rest.firstIndex(of: "#") { fragment = Self.encoded(rest[rest.index(after: i)...], " \"<>`"); rest = rest[..<i] }
        if let i = rest.firstIndex(of: "?") { query = Self.encoded(rest[rest.index(after: i)...], isWeb || isFile ? " \"#<>'" : " \"#<>"); rest = rest[..<i] }
        if isWeb || isFile { rest = rest.replacing("\\", with: "/")[...] }
        if isWeb || rest.hasPrefix("//") {
            // A browser takes "https:/a.com" and "https:///a.com" for the same place.
            rest = isWeb ? rest.drop { $0 == "/" } : rest.dropFirst(2)
            let end = rest.firstIndex(of: "/") ?? rest.endIndex
            guard readPlace(rest[..<end], isWeb: isWeb, isFile: isFile) else { return nil }
            rest = rest[end...]
        } else if isFile { host = "" } else if !rest.hasPrefix("/") {
            path = Self.encoded(rest, "")
            return
        }
        path = Self.tidy(Self.encoded(rest, " \"#<>?^`{}"), hasRoot: isWeb || isFile)
    }

    /// user:password@host:port
    private mutating func readPlace(_ place: Substring, isWeb: Bool, isFile: Bool) -> Bool {
        var at = place
        if let i = place.lastIndex(of: "@") {
            let who = place[..<i].split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false), more = " \"#<>?^`{}/:;=@[\\]|"
            user = who.first.map { Self.encoded($0, more) } ?? ""
            password = who.count > 1 ? Self.encoded(who[1], more) : nil
            at = place[place.index(after: i)...]
            if at.isEmpty { return false }
        }
        if let colon = at.lastIndex(of: ":"), !at[colon...].contains("]") {
            let digits = at[at.index(after: colon)...]
            guard digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
            if !digits.isEmpty { guard let n = Int(digits), n <= 65_535 else { return false }; port = n }
            at = at[..<colon]
        }
        if port == Self.defaultPorts[scheme] { port = nil }
        guard let host = Self.host(at, isWeb: isWeb || isFile), !host.isEmpty || !isWeb else { return false }
        self.host = isFile && host == "localhost" ? "" : host
        return true
    }

    private static func host(_ s: Substring, isWeb: Bool) -> String? {
        if s.isEmpty { return "" }
        if s.hasPrefix("[") { return s.hasSuffix("]") ? v6(s.dropFirst().dropLast()) : nil }
        guard isWeb else { return s.unicodeScalars.contains { $0.value == 0 || " #<>?@[\\]^|".unicodeScalars.contains($0) } ? nil : encoded(s, "") }
        // The full stops of Chinese and Japanese, and full-width letters, are the ordinary ones in a name.
        let plain = PercentDecoded(s).text.replacing("。", with: ".").precomposedStringWithCompatibilityMapping.lowercased().precomposedStringWithCompatibilityMapping.replacing("\u{AD}", with: "")
        guard let name = try? Punycode.encodeDomain(plain), !name.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value == 0x7F || "#/:<>?@[\\]^|%".unicodeScalars.contains($0) }) else { return nil }
        return v4(name)
    }

    /// 0x7f.1 and 2130706433 are 127.0.0.1. nil when it ends in a number and is no address.
    private static func v4(_ name: String) -> String? {
        var parts = name.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count > 1, parts.last?.isEmpty == true { parts.removeLast() }
        func isDigits(_ p: Substring) -> Bool { !p.isEmpty && p.allSatisfy { $0.isASCII && $0.isNumber } }
        func number(_ p: Substring) -> UInt64? {
            if p.hasPrefix("0x") { return p.count == 2 ? 0 : UInt64(p.dropFirst(2), radix: 16) }
            return isDigits(p) ? (p.count > 1 && p.hasPrefix("0") ? UInt64(p, radix: 8) : UInt64(p)) : nil
        }
        guard let last = parts.last, number(last) != nil || isDigits(last) else { return name }
        let numbers = parts.compactMap(number)
        guard numbers.count == parts.count, parts.count <= 4, numbers.dropLast().allSatisfy({ $0 < 256 }), let end = numbers.last, end < UInt64(1) << UInt64(8 * (5 - parts.count)) else { return nil }
        var all = end
        for (i, n) in numbers.dropLast().enumerated() { all += n << UInt64(8 * (3 - i)) }
        return [24, 16, 8, 0].map { (shift: UInt64) in String(all >> shift & 0xFF) }.joined(separator: ".")
    }

    private static func v6(_ s: Substring) -> String? {
        // fe80::1%25en0: the card of this computer that leads there. Browsers do not take it; curl and ping do.
        let parts = s.split(separator: "%", maxSplits: 1)
        var raw = in6_addr()
        guard let first = parts.first, inet_pton(AF_INET6, String(first), &raw) == 1 else { return nil }
        let b = withUnsafeBytes(of: raw) { Array($0) }, g = (0..<8).map { Int(b[$0 * 2]) << 8 | Int(b[$0 * 2 + 1]) }
        var best = 0..<0, i = 0
        while i < 8 {
            var j = i
            while j < 8, g[j] == 0 { j += 1 }
            if j - i > max(1, best.count) { best = i..<j }
            i = max(j, i + 1)
        }
        func hex(_ r: Range<Int>) -> String { g[r].map { String($0, radix: 16) }.joined(separator: ":") }
        return "[" + (best.isEmpty ? hex(0..<8) : hex(0..<best.lowerBound) + "::" + hex(best.upperBound..<8)) + (parts.count > 1 ? "%" + parts[1] : "") + "]"
    }

    /// Without `.` and `..`
    private static func tidy(_ path: String, hasRoot: Bool) -> String {
        guard !path.isEmpty else { return hasRoot ? "/" : "" }
        var out: [Substring] = []
        let parts = path.dropFirst(path.hasPrefix("/") ? 1 : 0).split(separator: "/", omittingEmptySubsequences: false)
        for (i, p) in parts.enumerated() {
            let dots = p.lowercased().replacing("%2e", with: ".")
            if dots == ".." { _ = out.popLast() } else if dots != "." { out.append(p); continue }
            if i == parts.count - 1 { out.append("") }
        }
        return "/" + out.joined(separator: "/")
    }

    /// Letters outside ASCII, control characters and those in `more` as %XX. What is encoded already stays.
    static func encoded(_ s: some StringProtocol, _ more: String) -> String {
        let more = Set(more.utf8)
        var out = ""
        for b in s.utf8 { if b < 0x20 || b > 0x7E || more.contains(b) { out += String(format: "%%%02X", b) } else { out.unicodeScalars.append(UnicodeScalar(b)) } }
        return out
    }

    // MARK: Writing

    /// The address as a browser has it.
    var href: String {
        var out = scheme + ":"
        if let host {
            out += "//"
            let secret = password.map { $0.isEmpty ? "" : ":" + $0 } ?? ""
            if !(user + secret).isEmpty { out += user + secret + "@" }
            out += host + (port.map { ":\($0)" } ?? "")
        } else if path.hasPrefix("//") { out += "/." }
        return out + path + (query.map { "?" + $0 } ?? "") + (fragment.map { "#" + $0 } ?? "")
    }

    /// The names and values of the query, in order.
    var parameters: [(key: String, value: String)] {
        (query ?? "").split(separator: "&").map { pair in
            let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            // A plus is a space in a form, and a plus in a mail address.
            func plain(_ s: Substring) -> String { PercentDecoded(scheme == "mailto" ? String(s) : String(s.replacing("+", with: " "))).text }
            return (plain(kv[0]), kv.count > 1 ? plain(kv[1]) : "")
        }
    }

    /// The path to read. A %2F is no border between folders, so a part with one stays as it is.
    var shownPath: String { path.split(separator: "/", omittingEmptySubsequences: false).map { p in let d = PercentDecoded(p).text; return d.contains("/") ? String(p) : d }.joined(separator: "/") }

    /// Codes in it that say nothing.
    var broken: [String] { PercentDecoded([user, password, isOpaque ? nil : path, query, fragment].compactMap { $0 }.joined(separator: " ")).broken }

    /// The address with what Foundation would trip over encoded, for code that hands it to `URL(string:)`.
    static func strict(_ url: String) -> String {
        guard let i = url.firstIndex(where: { $0 == "?" || $0 == "#" }) else { return url }
        let parts = url[i...].split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).map { encoded($0, " \"#<>[\\]^`{|}").replacing(/%(?![0-9A-Fa-f]{2})/, with: "%25") }
        return url[..<i] + parts.joined(separator: "#")
    }
}
