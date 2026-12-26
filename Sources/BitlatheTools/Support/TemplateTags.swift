import Foundation
import BitlatheCore

/// Lays out HTML that has code in it. The code is taken out before Prettier sees the markup and put back afterwards, exactly as it was.
///
/// What stands in for it is a single word, which no layout can break, take apart or quote differently.
enum TemplateTags {
    static func format(_ text: String, options: [String: Any]) async throws -> String {
        let source = Array(text.utf8), all = HTMLPiece.all(source)
        var held = Held(source, all)
        let markup = try held.markup()
        guard !held.pieces.isEmpty else { return try await Prettier.format(text, parser: "html", options: options) }
        // Without conditions the file is all there is, and HTML itself closes an <li> or a <p>.
        let ignored: Set<String> = held.hasConditions ? [] : ["/li", "/p", "/dt", "/dd", "/option", "/optgroup", "/tr", "/td", "/th", "/thead", "/tbody", "/tfoot", "/colgroup", "/html", "/head", "/body"]
        func tags(_ s: [UInt8], _ all: [HTMLPiece]) -> [String] {
            all.compactMap { $0.kind == .open ? $0.name : $0.kind == .close ? "/" + $0.name : nil }.filter { !ignored.contains($0) }
        }
        let shape = tags(source, all)
        func attempt(_ held: Held, _ markup: String) async throws -> String {
            let out = try await Prettier.format(markup, parser: "html", options: options)
            let back = held.restored(out, whole: true)
            // Prettier closes what is open at the end, but in a template the end may be in another file or another branch.
            if let back, case let new = Array(back.utf8), tags(new, HTMLPiece.all(new)) == shape { return back }
            throw ToolError("This template cannot be laid out without changing it", hint: "A tag in it is opened and not closed, or closed twice")
        }
        do {
            return try await attempt(held, markup)
        } catch var e as ToolError {
            // `<% if a %><div class="a"><% else %><div><% end %>` opens two and closes one. Those without a partner are held like code.
            if held.hasConditions {
                var second = Held(source, all, alone: true)
                if let markup = try? second.markup(), let out = try? await attempt(second, markup) { return out }
            }
            // Prettier speaks of what it saw.
            e.message = held.restored(e.message) ?? e.message
            if let line = e.line {
                let before = markup.split(omittingEmptySubsequences: false, whereSeparator: \.isLineBreak).prefix(line)
                e.line = (held.restored(before.joined(separator: "\n")) ?? "").split(omittingEmptySubsequences: false, whereSeparator: \.isLineBreak).count
            }
            throw e
        }
    }

    /// The code taken out of a template.
    private struct Held {
        let s: [UInt8]
        let all: [HTMLPiece]
        let mark: String
        /// Tags with no partner, by their place in `all`.
        var alone: Set<Int> = []
        var hasConditions = false
        var pieces: [String] = []
        /// Tags whose name is code open and close with the same word.
        var names: [String: Int] = [:]
        var repeated: Set<Int> = []

        init(_ source: [UInt8], _ all: [HTMLPiece], alone holdsAlone: Bool = false) {
            s = source
            self.all = all
            let text = String(decoding: source, as: UTF8.self)
            var mark = "code"
            while text.contains(mark) { mark += "q" }
            self.mark = mark
            guard holdsAlone else { return }
            let void: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"]
            var open: [Int] = []
            for (i, p) in all.enumerated() {
                if p.kind == .open, !void.contains(p.name), source[max(p.range.upperBound - 2, 0)] != 0x2F { open.append(i) }
                guard p.kind == .close else { continue }
                if let j = open.lastIndex(where: { all[$0].name == p.name }) { alone.formUnion(open[(j + 1)...]); open.removeSubrange(j...) } else { alone.insert(i) }
            }
            alone.formUnion(open)
        }

        /// As wide as what it stands for, so that lines are broken where they will need it.
        private func word(_ i: Int, width: Int) -> String {
            let core = "\(mark)\(i)"
            return core + String(repeating: "x", count: max(0, min(width, 200) - core.count - 1)) + "z"
        }
        private func width(_ t: String) -> Int { t.split(whereSeparator: \.isLineBreak).map(\.count).max() ?? 0 }

        private mutating func hold(_ r: Range<Int>, less: Int = 0) -> String {
            pieces.append(HTMLPiece.text(s, r))
            return word(pieces.count - 1, width: width(pieces[pieces.count - 1]) - less)
        }

        private func hasCode(_ r: Range<Int>) -> Bool { r.contains { HTMLPiece.codeEnd(s, $0) != nil } }

        /// Code that writes nothing where it stands (conditions, loops, notes) is laid out like a comment, on a line of its own if it had one.
        private func writes(_ code: String) -> Bool {
            if code.hasPrefix("<%") { return (code.hasPrefix("<%=") || code.hasPrefix("<%%")) && code.range(of: "(\\bdo|\\{)\\s*(\\|[^|]*\\|)?\\s*-?%>$", options: .regularExpression) == nil }
            if code.hasPrefix("<?") { return code.hasPrefix("<?=") || code.range(of: "^<\\?php\\s+(echo|print)\\b", options: .regularExpression) != nil }
            if code.hasPrefix("{{") { return code.range(of: "^\\{\\{(--|~?\\s*[#/!^]|~?\\s*else\\b)", options: .regularExpression) == nil }
            return code.hasPrefix("{!!")
        }

        mutating func markup() throws -> String {
            let closing = Set(all.filter { $0.kind == .close }.map { HTMLPiece.text(s, $0.range).dropFirst(2).trimmingCharacters(in: ["<", ">", " ", "\n", "\t"]) })
            var out = "", i = 0, skipped = 0
            while i < all.count {
                var p = all[i]
                p.range = p.range.lowerBound + skipped..<p.range.upperBound
                skipped = 0
                i += 1
                if alone.contains(i - 1) { out += "<!--" + hold(p.range, less: 7) + "-->"; continue }
                switch p.kind {
                case .code:
                    // `-%>` swallows the line break after it, so what follows touches it and has to go on doing so.
                    var r = p.range
                    let writes = writes(HTMLPiece.text(s, r))
                    if !writes { hasConditions = true }
                    let touches = out.utf8.last.map { !HTMLPiece.isSpace($0) } ?? false
                    if writes || touches, HTMLPiece.has(s, r.upperBound - 3, "-%>"), r.upperBound + 1 < s.count, s[r.upperBound] == 0x0A {
                        var j = r.upperBound + 1
                        while j < s.count, s[j] == 0x20 || s[j] == 0x09 { j += 1 }
                        let beforeBlock = i < all.count && (all[i].kind == .text && all[i].range.upperBound == j && i + 1 < all.count ? HTMLPiece.blocks.contains(all[i + 1].name) : false)
                        if j < s.count, s[j] != 0x0A, !beforeBlock { r = r.lowerBound..<j }
                    }
                    out += writes ? hold(r) : "<!--" + hold(r, less: 7) + "-->"
                    // The text after it starts where this ends.
                    if r.upperBound > p.range.upperBound, i < all.count { skipped = r.upperBound - p.range.upperBound }
                case .text:
                    if let open = HTMLPiece.find(s, "<%", from: p.range.lowerBound), open < p.range.upperBound, !HTMLPiece.has(s, open, "<%%") {
                        let (line, column) = HTMLPiece.text(s, 0..<s.count).lineAndColumn(utf16Offset: HTMLPiece.text(s, 0..<open).utf16.count)
                        throw ToolError("This <% is not closed with %>", line: line, column: column)
                    }
                    out += HTMLPiece.text(s, p.range)
                case .declaration: out += HTMLPiece.text(s, p.range)
                case .comment: out += hasCode(p.range) ? "<!--" + hold(p.range, less: 7) + "-->" : HTMLPiece.text(s, p.range)
                case .raw:
                    // The text of a box or a title: only the code in it needs holding.
                    var from = p.range.lowerBound, j = from
                    while j < p.range.upperBound {
                        guard let end = HTMLPiece.codeEnd(s, j), end <= p.range.upperBound else { j += 1; continue }
                        out += HTMLPiece.text(s, from..<j) + hold(j..<end)
                        j = end
                        from = end
                    }
                    out += HTMLPiece.text(s, from..<p.range.upperBound)
                case .close: out += tag(p.range, closing: closing)
                case .open:
                    // Script and style with code in them are neither one language nor the other. They stay as they are.
                    if ["script", "style"].contains(p.name), i + 1 < all.count, all[i].kind == .raw, all[i + 1].kind == .close, hasCode(all[i].range) {
                        out += "<\(p.name) media=\"" + hold(p.range.lowerBound..<all[i + 1].range.upperBound, less: 200) + "\"></\(p.name)>"
                        i += 2
                    } else { out += hasCode(p.range) ? tag(p.range, closing: closing) : HTMLPiece.text(s, p.range) }
                }
            }
            return out
        }

        /// A tag, with each attribute that has code in it held whole: its quotes are part of what the code writes into.
        private mutating func tag(_ r: Range<Int>, closing: Set<String>) -> String {
            var i = r.lowerBound + 1
            if s[i] == 0x2F { i += 1 }
            let nameStart = i
            func skip(_ stop: (UInt8) -> Bool, stopAtCode: Bool = false) {
                while i < r.upperBound, !stop(s[i]) {
                    if let end = HTMLPiece.codeEnd(s, i) { if stopAtCode { return }; i = end } else { i += 1 }
                }
            }
            let ends: (UInt8) -> Bool = { HTMLPiece.isSpace($0) || $0 == 0x3E || $0 == 0x2F }
            skip(ends)
            var out: String
            let name = HTMLPiece.text(s, nameStart..<i)
            if hasCode(nameStart..<i), closing.contains(name.trimmingCharacters(in: ["<", ">", " ", "\n", "\t"])) || s[r.lowerBound + 1] == 0x2F {
                // <h<%= level %>>: the code is the name.
                let index: Int
                if let known = names[name] { index = known } else {
                    pieces.append(name)
                    index = pieces.count - 1
                    names[name] = index
                    repeated.insert(index)
                }
                out = HTMLPiece.text(s, r.lowerBound..<nameStart) + word(index, width: name.count)
            } else {
                // <option<%= " selected" if x %>>: the code writes an attribute.
                i = nameStart
                skip(ends, stopAtCode: true)
                out = HTMLPiece.text(s, r.lowerBound..<i)
            }
            while i < r.upperBound {
                let start = i
                if HTMLPiece.codeEnd(s, i) == nil, ends(s[i]) { i += 1; out += HTMLPiece.text(s, start..<i); continue }
                skip { ends($0) || $0 == 0x3D }
                var j = i
                while j < r.upperBound, HTMLPiece.isSpace(s[j]) { j += 1 }
                if j < r.upperBound, s[j] == 0x3D {
                    j += 1
                    while j < r.upperBound, HTMLPiece.isSpace(s[j]) { j += 1 }
                    i = j
                    if j < r.upperBound, s[j] == 0x22 || s[j] == 0x27 {
                        let quote = s[j]
                        i = j + 1
                        skip { $0 == quote }
                        i = min(i + 1, r.upperBound)
                    } else { skip { HTMLPiece.isSpace($0) || $0 == 0x3E } }
                }
                if hasCode(start..<i) {
                    if let l = out.utf8.last, !HTMLPiece.isSpace(l) { out += " " }
                    out += hold(start..<i)
                    if i < r.upperBound, !ends(s[i]) { out += " " }
                } else { out += HTMLPiece.text(s, start..<i) }
            }
            return out
        }

        /// The text with its code back. nil when `whole` and something is missing, doubled or out of order.
        func restored(_ text: String, whole: Bool = false) -> String? {
            let word = "\(mark)(\\d+)x*z"
            guard let re = try? NSRegularExpression(pattern: "<!--\(word)-->|<(?:script|style)\\s+media=\"\(word)\"\\s*>\\s*</(?:script|style)\\s*>|\(word)") else { return nil }
            let ns = text as NSString
            var out = "", cursor = 0, next = 0
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                guard let digits = (1...3).map({ m.range(at: $0) }).first(where: { $0.location != NSNotFound }), let i = Int(ns.substring(with: digits)), i < pieces.count else { return nil }
                if whole {
                    if i == next { next += 1 } else if !(repeated.contains(i) && i < next) { return nil }
                }
                out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor)) + pieces[i]
                cursor = NSMaxRange(m.range)
                // A line break the layout put after `-%>` would be swallowed, and two words would be one.
                if whole, pieces[i].hasSuffix("-%>"), cursor + 1 < ns.length, ns.character(at: cursor) == 0x0A, ![0x0A, 0x20, 0x09].contains(ns.character(at: cursor + 1)) { out += " " }
            }
            return whole && next != pieces.count ? nil : out + ns.substring(from: cursor)
        }
    }
}
