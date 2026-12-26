import Foundation

/// One file of a patch, as `git diff`, `diff -u` and `svn diff` write it.
struct PatchFile: Sendable, Equatable {
    enum Kind: Sendable, Equatable { case edited, new, deleted, renamed, copied }
    struct Line: Sendable, Equatable { var op: DiffEngine.Op; var text: String }
    struct Hunk: Sendable, Equatable {
        var old: Int, new: Int
        /// What git writes after the second @@: the function it is in.
        var heading = ""
        var lines: [Line] = []
        /// The last line of a side has no new line after it.
        var oldIsOpen = false, newIsOpen = false
    }
    var kind = Kind.edited
    var oldName = "", newName = ""
    var isBinary = false
    /// "100644 → 100755"
    var mode: String?
    var hunks: [Hunk] = []

    var name: String { kind == .deleted || newName.isEmpty ? oldName : newName }
    var added: Int { hunks.reduce(0) { $0 + $1.lines.count { $0.op == .insert } } }
    var removed: Int { hunks.reduce(0) { $0 + $1.lines.count { $0.op == .delete } } }

    /// nil when there is no patch in it, or one of a merge, which compares with two parents at once.
    static func read(_ text: String) -> [PatchFile]? {
        // By bytes: to Swift "\r\n" is one character and no "\n".
        let lines = text.utf8.split(separator: 0x0A, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        func bare(_ s: String) -> String { s.utf8.last == 0x0D ? String(decoding: s.utf8.dropLast(), as: UTF8.self) : s }
        var files: [PatchFile] = [], i = 0, isGit = false, modes: (String?, String?) = (nil, nil)
        func settle() {
            defer { modes = (nil, nil) }
            guard let k = files.indices.last, let a = modes.0, let b = modes.1, a != b else { return }
            files[k].mode = "\(a) → \(b)"
        }
        while i < lines.count {
            let line = bare(lines[i])
            func rest(_ prefix: String) -> String? { line.hasPrefix(prefix) ? String(line.dropFirst(prefix.count)) : nil }
            if line.hasPrefix("@@@ ") || line.hasPrefix("diff --cc ") || line.hasPrefix("diff --combined ") { return nil }
            if let names = rest("diff --git ") {
                settle()
                isGit = true
                let (a, b) = gitNames(names)
                files.append(PatchFile(oldName: a, newName: b))
            } else if line.hasPrefix("--- "), i + 1 < lines.count, lines[i + 1].hasPrefix("+++ ") {
                let a = name(String(line.dropFirst(4))), b = name(String(bare(lines[i + 1]).dropFirst(4)))
                // Without git's own line above it, every pair of names is a file.
                if !isGit || files.last?.hunks.isEmpty != true { settle(); files.append(PatchFile()) }
                let k = files.count - 1, isPlain = !(a.hasPrefix("a/") || a == none) || !(b.hasPrefix("b/") || b == none)
                func own(_ s: String) -> String { isPlain ? s : String(s.dropFirst(2)) }
                if a == none { files[k].kind = .new } else { files[k].oldName = own(a) }
                if b == none { files[k].kind = .deleted } else { files[k].newName = own(b) }
                i += 1
            } else if let m = line.prefixMatch(of: /@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@ ?(.*)/), !files.isEmpty {
                var hunk = Hunk(old: Int(m.1) ?? 1, new: Int(m.3) ?? 1, heading: String(m.5).trimmed())
                var old = m.2.flatMap { Int($0) } ?? 1, new = m.4.flatMap { Int($0) } ?? 1
                i += 1
                while i < lines.count {
                    let l = lines[i], sign = l.utf8.first
                    if sign == 0x5C { // \ No newline at end of file
                        let last = hunk.lines.last?.op
                        if last != .insert { hunk.oldIsOpen = true }
                        if last != .delete { hunk.newIsOpen = true }
                        i += 1
                        continue
                    }
                    guard old > 0 || new > 0 else { break }
                    let body = l.isEmpty ? "" : bare(String(decoding: l.utf8.dropFirst(), as: UTF8.self))
                    switch sign {
                    case 0x2B: hunk.lines.append(Line(op: .insert, text: body)); new -= 1
                    case 0x2D: hunk.lines.append(Line(op: .delete, text: body)); old -= 1
                    // An empty line of context often loses its only space on the way through a mail or a chat.
                    case 0x20, 0x0D, nil:
                        if sign != 0x20, i == lines.count - 1 { old = 0; new = 0; continue }
                        hunk.lines.append(Line(op: .equal, text: body)); old -= 1; new -= 1
                    default: old = 0; new = 0; continue
                    }
                    i += 1
                }
                files[files.count - 1].hunks.append(hunk)
                continue
            } else if let k = files.indices.last, files[k].hunks.isEmpty {
                if line.hasPrefix("new file mode") { files[k].kind = .new } else if line.hasPrefix("deleted file mode") { files[k].kind = .deleted }
                else if let s = rest("rename from ") { files[k].kind = .renamed; files[k].oldName = unquoted(s) } else if let s = rest("rename to ") { files[k].newName = unquoted(s) }
                else if let s = rest("copy from ") { files[k].kind = .copied; files[k].oldName = unquoted(s) } else if let s = rest("copy to ") { files[k].newName = unquoted(s) }
                else if let s = rest("old mode ") { modes.0 = s } else if let s = rest("new mode ") { modes.1 = s }
                else if line.hasPrefix("Binary files ") || line == "GIT binary patch" { files[k].isBinary = true }
            }
            i += 1
        }
        settle()
        return files.isEmpty || files.allSatisfy({ $0.hunks.isEmpty && $0.kind == .edited && !$0.isBinary && $0.mode == nil }) ? nil : files
    }

    private static let none = "/dev/null"

    /// The name in "--- a/x.txt⇥2024-05-01 10:00": quoted by git when it has odd letters, and a time after a tab.
    private static func name(_ s: String) -> String { unquoted(s.hasPrefix("\"") ? s : String(s.prefix { $0 != "\t" })) }

    /// "a/x y.txt b/x y.txt": the same name twice, unless git says otherwise further down.
    private static func gitNames(_ s: String) -> (String, String) {
        if s.hasPrefix("\""), let m = s.wholeMatch(of: /("(?:[^"\\]|\\.)*") (.+)/) { return (String(unquoted(String(m.1)).dropFirst(2)), String(unquoted(String(m.2)).dropFirst(2))) }
        let half = s.count / 2
        if s.count % 2 == 1, s.dropFirst(half).first == " " { return (String(s.prefix(half).dropFirst(2)), String(s.dropFirst(half + 3))) }
        guard let r = s.range(of: " b/") else { return (s, s) }
        return (String(s[..<r.lowerBound].dropFirst(2)), String(s[r.upperBound...]))
    }

    /// "caf\303\251.txt" as git writes café.txt.
    private static func unquoted(_ s: String) -> String {
        guard s.count > 1, s.hasPrefix("\""), s.hasSuffix("\"") else { return s }
        let b = Array(s.utf8.dropFirst().dropLast())
        var out: [UInt8] = [], i = 0
        while i < b.count {
            guard b[i] == 0x5C, i + 1 < b.count else { out.append(b[i]); i += 1; continue }
            if i + 3 < b.count, let n = UInt8(String(decoding: b[i + 1...i + 3], as: UTF8.self), radix: 8) { out.append(n); i += 4; continue }
            out.append(["n": 0x0A, "t": 0x09, "r": 0x0D, "a": 7, "b": 8, "f": 12, "v": 11][Character(UnicodeScalar(b[i + 1]))] ?? b[i + 1])
            i += 2
        }
        return String(decoding: out, as: UTF8.self)
    }

    // MARK: In words

    /// "New", "Deleted", "Renamed from old.py", and what else there is to know.
    var note: String? {
        var said: [String] = []
        switch kind {
        case .edited: break
        case .new: said.append("New file")
        case .deleted: said.append("Deleted")
        case .renamed: said.append("Renamed from \(oldName)")
        case .copied: said.append("Copied from \(oldName)")
        }
        if let mode { said.append("Mode \(mode)") }
        if isBinary { said.append("Not text") } else if hunks.isEmpty, kind != .edited { said.append(kind == .new || kind == .deleted ? "Empty" : "Nothing else changed") }
        if let last = hunks.last, last.oldIsOpen != last.newIsOpen, kind != .new, kind != .deleted { said.append(last.newIsOpen ? "No longer ends with a new line" : "Now ends with a new line") }
        return said.isEmpty ? nil : said.joined(separator: ". ")
    }
}
