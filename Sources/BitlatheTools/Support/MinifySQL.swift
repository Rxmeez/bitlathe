import Foundation

extension Minify {
    /// How a database reads quotes and comments. They differ, and a quote read the wrong way turns the rest of the text inside out.
    private struct SQLReading {
        var backslash = false       // 'it\'s'
        var hash = false            // # a comment
        var slashes = false         // a comment after //
        var brackets = false        // [a name]
        var dashesNeedSpace = false // 5--3 is 8
    }
    private enum SQLKind: UInt8 { case code, kept, comment }

    private static func readings(_ dialect: String) -> [SQLReading] {
        switch dialect {
        case "mysql", "mariadb": [SQLReading(backslash: true, hash: true, dashesNeedSpace: true)]
        case "bigquery": [SQLReading(backslash: true, hash: true)]
        case "spark": [SQLReading(backslash: true)]
        case "snowflake": [SQLReading(backslash: true, slashes: true)]
        case "tsql", "sqlite": [SQLReading(brackets: true)]
        case "postgresql", "redshift", "plsql", "trino", "db2": [SQLReading()]
        // Nobody said which database this is for. Only what every one of them reads as space or as a comment may go.
        default: [SQLReading(brackets: true), SQLReading(backslash: true, brackets: true), SQLReading(hash: true, brackets: true), SQLReading(backslash: true, hash: true, brackets: true)]
        }
    }

    private static func has(_ s: [UInt8], _ i: Int, _ word: StaticString) -> Bool { HTMLPiece.has(s, i, word) }
    private static func isSpace(_ b: UInt8) -> Bool { b == 0x20 || (0x09...0x0D).contains(b) }
    private static func isName(_ b: UInt8) -> Bool { HTMLPiece.isLetter(b) || (0x30...0x39).contains(b) || b == 0x5F || b >= 0x80 }

    /// What each byte is, and whether every quote was closed.
    private static func kinds(_ s: [UInt8], _ how: SQLReading) -> (kinds: [SQLKind], closed: Bool) {
        var out = [SQLKind](repeating: .code, count: s.count), closed = true, i = 0
        func mark(_ r: Range<Int>, _ k: SQLKind) { for j in r where j < s.count { out[j] = k } }
        func line(_ from: Int) -> Int { var j = from; while j < s.count, s[j] != 0x0A { j += 1 }; return j }
        while i < s.count {
            let b = s[i], start = i, before = i > 0 ? s[i - 1] : 0x20
            if b == 0x27 || b == 0x22 || b == 0x60 {
                // E'…' takes backslashes in PostgreSQL. q'[…]' is Oracle's.
                let letter = i > 0 && (i < 2 || !isName(s[i - 2])) ? before | 0x20 : 0
                if b == 0x27, letter == 0x71, i + 2 < s.count, let close = [0x5B: 0x5D, 0x28: 0x29, 0x7B: 0x7D, 0x3C: 0x3E][s[i + 1]] ?? (isName(s[i + 1]) || isSpace(s[i + 1]) ? nil : s[i + 1]) as UInt8? {
                    var j = i + 2
                    while j + 1 < s.count, !(s[j] == close && s[j + 1] == 0x27) { j += 1 }
                    if j + 1 < s.count { mark(start..<j + 2, .kept); i = j + 2; continue }
                }
                let backslash = b != 0x60 && (how.backslash || (b == 0x27 && letter == 0x65))
                if has(s, i, "\"\"\"") || has(s, i, "'''"), how.backslash, how.hash, let end = (i + 3..<s.count).first(where: { j in j + 2 < s.count && s[j] == b && s[j + 1] == b && s[j + 2] == b }) {
                    mark(start..<end + 3, .kept); i = end + 3; continue
                }
                i += 1
                while i < s.count {
                    if backslash, s[i] == 0x5C { i += 2; continue }
                    if s[i] == b { if i + 1 < s.count, s[i + 1] == b { i += 2; continue }; break }
                    i += 1
                }
                if i >= s.count { closed = false }
                i = min(i + 1, s.count)
                mark(start..<i, .kept)
            } else if b == 0x5B, how.brackets, let end = (i + 1..<line(i)).first(where: { s[$0] == 0x5D }), !s[i..<end].contains(where: { $0 == 0x27 || $0 == 0x22 }) {
                i = end + 1
                mark(start..<i, .kept)
            } else if b == 0x24, !isName(before) {
                // $$ … $$ and $body$ … $body$
                var j = i + 1
                while j < s.count, isName(s[j]) { j += 1 }
                guard j < s.count, s[j] == 0x24, !(0x30...0x39).contains(s[i + 1]) else { i += 1; continue }
                let tag = Array(s[i...j])
                var k = j + 1
                while k + tag.count <= s.count, Array(s[k..<k + tag.count]) != tag { k += 1 }
                guard k + tag.count <= s.count else { i = j + 1; continue }
                i = k + tag.count
                mark(start..<i, .kept)
            } else if has(s, i, "/*") {
                var depth = 0, first: Int?, j = i
                while j < s.count {
                    if has(s, j, "/*") { depth += 1; j += 2 } else if has(s, j, "*/") {
                        depth -= 1
                        j += 2
                        if first == nil { first = j }
                        if depth == 0 { break }
                    } else { j += 1 }
                }
                // Some databases nest comments and some do not. When it does not come out even, this one was not nested.
                i = depth == 0 ? j : first ?? s.count
                // Hints for the database look like comments and are not.
                mark(start..<i, has(s, start, "/*+") || has(s, start, "/*!") ? .kept : .comment)
            } else if has(s, i, "--"), !how.dashesNeedSpace || i + 2 >= s.count || isSpace(s[i + 2]), how.hash == false || how.dashesNeedSpace || !isName(before) {
                i = line(i)
                if has(s, start, "--+") { mark(start..<i + 1, .kept) } else { mark(start..<i, .comment) }
            } else if b == 0x23 && how.hash || has(s, i, "//") && how.slashes {
                i = line(i)
                mark(start..<i, .comment)
            } else { i += 1 }
        }
        return (out, closed)
    }

    /// SQL on as few lines as it can be: comments go, and space wherever it is not part of a quoted text or name.
    static func sql(_ text: String, dialect: String = "sql") -> (text: String, comments: Int) {
        let s = Array(text.utf8)
        var read = readings(dialect).map { kinds(s, $0) }
        if read.contains(where: \.closed) { read.removeAll { !$0.closed } }
        var kind = read[0].kinds
        for (k, _) in read.dropFirst() {
            for i in s.indices where k[i] != kind[i] { kind[i] = .kept }
        }
        // Where only some see a comment, its line break has to stay, or it would take the next line with it.
        for i in s.indices.dropFirst() where s[i] == 0x0A && kind[i] == .code && kind[i - 1] == .kept && read.contains(where: { $0.kinds[i - 1] == .comment }) { kind[i] = .kept }
        // Lines for the program that runs the SQL, not for the database.
        let ns = text as NSString
        for pattern in ["(?mi)^[ \\t]*(GO([ \\t]+\\d+)?|DELIMITER[ \\t]+\\S+|/|\\\\\\w[^\\n]*)[ \\t]*\\r?$", "(?i)\\bfrom\\s+stdin\\b[^;]*;[\\s\\S]*?\\n\\\\\\.[ \\t]*\\r?(?=\\n|$)"] {
            for m in (try? NSRegularExpression(pattern: pattern))?.matches(in: text, range: NSRange(location: 0, length: ns.length)) ?? [] {
                let from = ns.substring(to: m.range.location).utf8.count, to = from + ns.substring(with: m.range).utf8.count
                guard from < to, kind[from] == .code, kind[to - 1] == .code || pattern.contains("stdin") else { continue }
                for i in max(from - 1, 0)..<min(to + 1, s.count) { kind[i] = .kept }
            }
        }
        var out: [UInt8] = [], comments = 0, i = 0, space = false, line = false, wasQuoted = false
        while i < s.count {
            switch kind[i] {
            case .comment:
                comments += 1
                // Two comments that touch are two.
                let block = has(s, i, "/*")
                var j = i + 1
                while j < s.count, kind[j] == .comment, !(block && j > i + 3 && has(s, j, "/*") && s[j - 1] == 0x2F && s[j - 2] == 0x2A) { j += 1 }
                i = j
                space = true
                continue
            case .kept:
                let glued = out.last.map { "(,;".utf8.contains($0) } ?? true
                if space, !glued || has(s, i, "/*") { out.append(line && wasQuoted && s[i] == 0x27 ? 0x0A : 0x20) }
                while i < s.count, kind[i] == .kept { out.append(s[i]); i += 1 }
                wasQuoted = true
                space = false
                line = false
                continue
            case .code: break
            }
            let b = s[i]
            i += 1
            if isSpace(b) { space = true; if b == 0x0A { line = true }; continue }
            if space, let last = out.last, !isSpace(last), !"(,;".utf8.contains(last), !"),;".utf8.contains(b) { out.append(0x20) }
            out.append(b)
            space = false
            line = false
            wasQuoted = false
        }
        return (String(decoding: out, as: UTF8.self).trimmed(), comments)
    }
}
