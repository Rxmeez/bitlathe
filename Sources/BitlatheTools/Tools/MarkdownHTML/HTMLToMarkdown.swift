import Foundation
import BitlatheCore

/// HTML → GitHub-flavoured Markdown that renders to the same page. What Markdown has no sign for, such as <sup>, stays as the tag it is:
/// Markdown lets HTML through.
public struct HTMLToMarkdown {
    public static func convert(_ html: String) -> String {
        var me = HTMLToMarkdown()
        return me.blocks(JSXNode.html(html)).joined(separator: "\n\n")
    }

    private static let blockTags = HTMLPiece.blocks.union(["noscript"]).subtracting(["option", "optgroup", "legend"])
    private static let dropped: Set<String> = ["script", "style", "head", "meta", "link", "title", "template", "svg", "iframe", "object", "base"]
    private static let keptTags: Set<String> = ["sup", "sub", "kbd", "mark", "ins", "u"]

    private var isInTable = false

    private static func isBlock(_ n: JSXNode) -> Bool { n.element.map { e in blockTags.contains(e.name) || e.children.contains(where: isBlock) } ?? false }
    private static func text(of n: JSXNode) -> String { switch n { case .text(let t): t; case .comment: ""; case .element(_, _, let c): c.map(text(of:)).joined() } }
    private static func value(_ n: JSXNode, _ name: String) -> String? { n.element?.attributes.first { $0.name.lowercased() == name }.map { $0.value ?? "" } }

    private static func isLink(_ n: JSXNode) -> Bool { n.element?.name == "a" && !(value(n, "href") ?? "").isEmpty }

    /// <a><h3>…</h3></a> as <h3><a>…</a></h3>, as a link in Markdown holds words only.
    private static func inward(_ link: JSXNode, _ nodes: [JSXNode]) -> [JSXNode] {
        nodes.map { n in
            guard case .element(let name, let a, let c) = n, isBlock(n) else { return .element(name: "a", attributes: link.element?.attributes ?? [], children: [n]) }
            return .element(name: name, attributes: a, children: inward(link, c))
        }
    }

    // MARK: Blocks

    /// Paragraphs, lists and so on, each to be set apart by an empty line.
    private mutating func blocks(_ nodes: [JSXNode]) -> [String] {
        var out: [String] = [], words: [JSXNode] = []
        func flush(_ me: inout HTMLToMarkdown) {
            let p = me.paragraph(words)
            words = []
            if !p.isEmpty { out.append(p) }
        }
        for n in nodes {
            if case .comment = n { continue }
            if let name = n.element?.name, Self.dropped.contains(name) { continue }
            guard Self.isBlock(n), let e = n.element else { words.append(n); continue }
            flush(&self)
            let made = Self.isLink(n) ? blocks(Self.inward(n, e.children)) : block(e.name, n, e.children)
            // Two lists in a row would become one.
            func kind(_ s: String?) -> String? {
                guard let s else { return nil }
                return s.hasPrefix("- ") ? "-" : s.prefixMatch(of: /\d+\.\ /) != nil ? "1" : nil
            }
            if let k = kind(made.first), k == kind(out.last), !isInTable { out.append("<!-- -->") }
            out += made
        }
        flush(&self)
        return out
    }

    private mutating func paragraph(_ nodes: [JSXNode]) -> String {
        let lines = inline(nodes).trimmingCharacters(in: CharacterSet(charactersIn: " \n")).components(separatedBy: "\n")
        return lines.map { Self.guarded($0) }.joined(separator: "\n").replacing(/(?: {2}\n)+$/, with: "")
    }

    /// Signs that mean something at the start of a line only.
    private static func guarded(_ line: String) -> String {
        if line.contains(/^(?:#{1,6}(?:\s|$)|>|[-+](?:\s|$)|=+\s*$|-{2,}\s*$|(?:-\s*){3,}$)/) { return "\\" + line }
        if let m = line.prefixMatch(of: /(\d{1,9})([.)])(?=\s|$)/) { return m.1 + "\\" + m.2 + line[m.range.upperBound...] }
        return line
    }

    private mutating func block(_ name: String, _ n: JSXNode, _ children: [JSXNode]) -> [String] {
        // A cell has one line, where only tags make a heading or a list.
        if isInTable {
            switch name {
            case "h1", "h2", "h3", "h4", "h5", "h6", "blockquote":
                let inner = blocks(children).joined(separator: "<br>")
                return inner.isEmpty ? [] : ["<\(name)>\(inner)</\(name)>"]
            case "hr": return ["<hr>"]
            case "pre":
                let lines = children.map(Self.text).joined().trimmingCharacters(in: .newlines).components(separatedBy: "\n")
                return ["<pre>" + lines.map { escaped($0, before: nil, after: nil).replacingOccurrences(of: "  ", with: " &nbsp;") }.joined(separator: "<br>") + "</pre>"]
            case "ul", "ol": return ["<\(name)>" + children.filter { $0.element != nil }.map { "<li>" + blocks($0.element!.children).joined(separator: "<br>") + "</li>" }.joined() + "</\(name)>"]
            default: break
            }
        }
        switch name {
        case "h1", "h2", "h3", "h4", "h5", "h6":
            let t = inline(children).replacing(/\s*\n\s*/, with: " ").trimmed()
            return t.isEmpty ? [] : [String(repeating: "#", count: Int(name.suffix(1)) ?? 1) + " " + t.replacing(/(#+)$/) { "\\" + $0.1 }]
        case "hr": return ["---"]
        case "br": return []
        case "blockquote":
            let inner = blocks(children).joined(separator: "\n\n")
            return inner.isEmpty ? [] : [inner.components(separatedBy: "\n").map { $0.isEmpty ? ">" : "> " + $0 }.joined(separator: "\n")]
        case "pre":
            var code = children.map(Self.text).joined()
            if code.hasSuffix("\n") { code.removeLast() }
            let named = [n] + children.filter { $0.element?.name == "code" }
            let language = named.compactMap { Self.value($0, "class")?.firstMatch(of: /(?:^|\s)(?:language|lang|highlight-source)-([\w+#.-]+)/).map { String($0.1) } }.first ?? ""
            let fence = String(repeating: "`", count: max(3, (code.matches(of: /`+/).map { $0.output.count }.max() ?? 0) + 1))
            return ["\(fence)\(language)\n\(code)\n\(fence)"]
        case "ul", "ol", "menu", "dir":
            return [list(isOrdered: name == "ol", n, children)].filter { !$0.isEmpty }
        case "table": return table(children)
        case "summary", "details":
            guard name == "details" else { return ["<summary>\(inline(children).trimmed())</summary>"] }
            return [Self.value(n, "open") != nil ? "<details open>" : "<details>"] + blocks(children) + ["</details>"]
        default: return blocks(children)
        }
    }

    private mutating func list(isOrdered: Bool, _ n: JSXNode, _ children: [JSXNode]) -> String {
        var number = Self.value(n, "start").flatMap { Int($0) } ?? 1
        // A list with paragraphs in it has space between its items.
        let isLoose = children.contains { $0.element?.children.contains { $0.element?.name == "p" } ?? false }
        var items: [String] = []
        for c in children {
            guard case .element(let name, _, var inner) = c else {
                if case .text(let t) = c, !t.trimmed().isEmpty { items.append("- " + paragraph([c])) }
                continue
            }
            // <ul><li>a</li><ul>…: the inner list is shown under the item before it.
            if name == "ul" || name == "ol", !items.isEmpty {
                let pad = String(repeating: " ", count: isOrdered ? "\(number - 1). ".count : 2)
                items[items.count - 1] += "\n" + blocks([c]).joined(separator: "\n\n").components(separatedBy: "\n").map { $0.isEmpty ? $0 : pad + $0 }.joined(separator: "\n")
                continue
            }
            if name != "li" { inner = [c] }
            let marker = isOrdered ? "\(number). " : "- "
            var box = ""
            do {
                // <li><p><input type="checkbox">, or without the <p>, or with a <label>.
                func take(_ nodes: [JSXNode], depth: Int) -> [JSXNode]? {
                    guard depth < 3, let i = nodes.firstIndex(where: { if case .text(let t) = $0 { return !t.trimmed().isEmpty }; return true }), case .element(let name, let a, let c) = nodes[i] else { return nil }
                    var nodes = nodes
                    if name == "input", Self.value(nodes[i], "type") == "checkbox" { box = Self.value(nodes[i], "checked") != nil ? "[x] " : "[ ] "; nodes.remove(at: i); return nodes }
                    guard name == "p" || name == "label", let rest = take(c, depth: depth + 1) else { return nil }
                    nodes[i] = .element(name: name, attributes: a, children: rest)
                    return nodes
                }
                inner = take(inner, depth: 0) ?? inner
            }
            var body = blocks(inner).joined(separator: isLoose ? "\n\n" : "\n")
            if box.isEmpty, body.contains(/^\[[ xX]\]\s/) { body = "\\" + body }
            let pad = String(repeating: " ", count: marker.count)
            items.append((marker + box + body.components(separatedBy: "\n").enumerated().map { $0.offset == 0 || $0.element.isEmpty ? $0.element : pad + $0.element }.joined(separator: "\n")).replacing(/\ +$/, with: ""))
            number += 1
        }
        return items.joined(separator: isLoose ? "\n\n" : "\n")
    }

    private mutating func table(_ children: [JSXNode]) -> [String] {
        var rows: [(cells: [JSXNode], isHead: Bool)] = [], captions: [JSXNode] = []
        func collect(_ nodes: [JSXNode], inHead: Bool) {
            for n in nodes {
                guard let e = n.element else { continue }
                if e.name == "tr" {
                    let cells = e.children.filter { ["td", "th"].contains($0.element?.name) }
                    if !cells.isEmpty { rows.append((cells, inHead || cells.allSatisfy { $0.element?.name == "th" })) }
                } else if e.name == "caption" { captions.append(n) } else { collect(e.children, inHead: e.name == "thead") }
            }
        }
        collect(children, inHead: false)
        // A table of one column in one row, or with tables in it, is there for the layout.
        let isLayout = rows.allSatisfy { $0.cells.count == 1 } || rows.contains { $0.cells.contains { c in func has(_ n: JSXNode) -> Bool { n.element.map { $0.name == "table" || $0.children.contains(where: has) } ?? false }; return has(c) } }
        if isLayout, !rows.contains(where: \.isHead) { return captions.flatMap { blocks($0.element!.children) } + rows.flatMap { $0.cells.flatMap { blocks($0.element!.children) } } }
        let wasInTable = isInTable
        isInTable = true
        defer { isInTable = wasInTable }
        var text: [[String]] = rows.map { row in
            row.cells.flatMap { c -> [String] in
                let t = blocks(c.element!.children).joined(separator: "<br>").replacingOccurrences(of: "<br><ul>", with: "<ul>").replacingOccurrences(of: "<br><ol>", with: "<ol>").replacing(/\ *\\?\n/, with: "<br>")
                return [t] + Array(repeating: "", count: max(0, min(Self.value(c, "colspan").flatMap { Int($0) } ?? 1, 50) - 1))
            }
        }
        let width = text.map(\.count).max() ?? 0
        for i in text.indices { text[i] += Array(repeating: "", count: width - text[i].count) }
        let hasHead = rows.first?.isHead ?? false, head = hasHead ? text.removeFirst() : Array(repeating: "", count: width)
        let rules = (0..<width).map { i -> String in
            let c = (rows.first { $0.cells.count == width } ?? rows[0]).cells
            let how = i < c.count ? (Self.value(c[i], "align") ?? Self.value(c[i], "style")?.firstMatch(of: /text-align:\s*(\w+)/).map { String($0.1) })?.lowercased() : nil
            return how == "center" ? ":---:" : how == "right" ? "---:" : how == "left" ? ":---" : "---"
        }
        func line(_ cells: [String]) -> String { "| " + cells.joined(separator: " | ") + " |" }
        return captions.flatMap { blocks($0.element!.children) } + [([line(head), line(rules)] + text.map(line)).joined(separator: "\n")]
    }

    // MARK: Words

    private static func isWord(_ c: Character?) -> Bool { c.map { $0.isLetter || $0.isNumber } ?? false }
    private static func isSpace(_ c: Character?) -> Bool { c.map(\.isWhitespace) ?? true }

    private mutating func inline(_ nodes: [JSXNode], before: Character? = nil, after: Character? = nil) -> String {
        var out = ""
        for (i, n) in nodes.enumerated() {
            let last = out.last ?? before
            var next = after
            for m in nodes[(i + 1)...] { if let c = Self.text(of: m).first { next = c; break } }
            switch n {
            case .comment: continue
            case .text(let t):
                var t = t.replacing(/[ \t\n\r\f]+/, with: " ")
                if out.last == " " || out.last == "\n" || out.isEmpty && before == nil, t.hasPrefix(" ") { t.removeFirst() }
                out += escaped(t, before: out.last ?? before, after: next)
            case .element(let name, _, let children):
                if Self.dropped.contains(name) { continue }
                switch name {
                case "br":
                    while out.last == " " { out.removeLast() }
                    if !out.isEmpty { out += "  \n" }
                case "strong", "b": out += wrapped("**", "strong", children, last, next)
                case "em", "i", "cite", "dfn", "var": out += wrapped("*", "em", children, last, next)
                case "del", "s", "strike": out += wrapped("~~", "del", children, last, next)
                case "code", "tt", "samp":
                    // The signs would show a link in the code as text, and `a``b` is one piece of code.
                    out += children.contains(where: Self.isLink) || last == "`" ? "<code>" + inline(children, before: ">", after: "<") + "</code>" : code(Self.text(of: n))
                case "img":
                    let source = Self.value(n, "src") ?? ""
                    out += source.isEmpty ? "" : "![\(label(Self.value(n, "alt") ?? ""))](\(target(source, Self.value(n, "title"))))"
                case "a":
                    let href = Self.value(n, "href") ?? "", inner = inline(children, before: "[", after: "]")
                    let t = inner.trimmed()
                    if href.isEmpty || t.isEmpty { out += inner; continue }
                    if inner.hasPrefix(" "), !Self.isSpace(last) { out += " " }
                    if out.last == "!" { out.removeLast(); out += "\\!" } // or it would be a picture
                    let plain = Self.text(of: n).trimmed()
                    out += plain == href && href.contains(/^https?:\/\/[^\s<>]+$/) ? "<\(href)>" : "[\(t.replacing(/\ *\n/, with: " "))](\(target(href, Self.value(n, "title"))))"
                    if inner.hasSuffix(" ") { out += " " }
                case "q": out += "“" + inline(children, before: "“", after: "”") + "”"
                case "input", "select", "textarea": break
                case let tag where Self.keptTags.contains(tag): let inner = inline(children, before: ">", after: "<"); out += inner.isEmpty ? "" : "<\(tag)>\(inner)</\(tag)>"
                default: out += Self.isBlock(n) ? " " + inline(children, before: " ", after: " ") + " " : inline(children, before: last, after: next)
                }
            }
        }
        return out
    }

    /// Bold and the like. The signs work only against a word, so space goes outside them, and where they would stand against the wrong
    /// thing, as in **a:**b, the tag does.
    private mutating func wrapped(_ sign: String, _ tag: String, _ children: [JSXNode], _ last: Character?, _ next: Character?) -> String {
        let inner = inline(children, before: "*", after: "*"), t = inner.trimmed()
        guard !t.isEmpty else { return inner }
        // A space that does not break stays what it is.
        let start = String(inner.prefix(while: \.isWhitespace)), lead = start == " " && Self.isSpace(last) ? "" : start, trail = String(inner.reversed().prefix(while: \.isWhitespace).reversed())
        let left = lead.last ?? last, right = trail.first ?? next
        let plain = Self.text(of: .element(name: tag, attributes: [], children: children)).trimmed()
        let opens = Self.isWord(plain.first) && Self.isWord(t.first) || !Self.isWord(left), closes = Self.isWord(plain.last) && Self.isWord(t.last) || !Self.isWord(right)
        let isClear = left != "*" && right != "*" && left != "~" && right != "~" && !t.hasPrefix(sign.prefix(1)) && !t.hasSuffix(sign.prefix(1))
        return lead + (opens && closes && isClear && !t.contains("\n\n") ? sign + t + sign : "<\(tag)>\(t)</\(tag)>") + trail
    }

    private func code(_ s: String) -> String {
        var t = s.replacing(/[ \t\n\r\f]+/, with: " ")
        guard !t.isEmpty else { return "" }
        if t == " " { return " " }
        let fence = String(repeating: "`", count: Set(1...20).subtracting(t.matches(of: /`+/).map { $0.output.count }).min() ?? 21)
        if t.hasPrefix("`") || t.hasSuffix("`") || t.hasPrefix(" ") && t.hasSuffix(" ") { t = " " + t + " " }
        return fence + (isInTable ? t.replacingOccurrences(of: "|", with: "\\|") : t) + fence
    }

    private func label(_ s: String) -> String { s.replacing(/\s+/, with: " ").replacing(/[\\\[\]]/) { "\\" + $0.0 }.replacingOccurrences(of: "|", with: isInTable ? "\\|" : "|") }
    private func target(_ s: String, _ title: String?) -> String {
        var t = s.trimmed().replacing(/[\n\r\t]/, with: "").replacing(/&(?=#?\w+;)/, with: "&amp;")
        if isInTable { t = t.replacingOccurrences(of: "|", with: "%7C") }
        if t.contains(/[\s<>()\\*_]/) { t = t.contains(/[\s()<>\\]/) ? "<" + t.replacing(/[<>\\]/) { "\\" + $0.0 } + ">" : t }
        return t + (title.map { " \"" + $0.replacing(/["\\]/) { "\\" + $0.0 } + "\"" } ?? "")
    }

    /// Text that Markdown would otherwise take for a sign of its own.
    private func escaped(_ s: String, before: Character?, after: Character?) -> String {
        let c = Array(s)
        var out = "", address = false
        for i in c.indices {
            // An address in the text is a link in Markdown, and takes a \ as part of it.
            if Self.isSpace(c[i]) || c[i] == "<" { address = false } else if !address, c[i] == "h" || c[i] == "w", !Self.isWord(i > 0 ? c[i - 1] : before) { address = String(c[i...].prefix(9)).contains(/^(?:https?:\/\/|www\.)\w/) }
            if address, c[i] == ">" { out += "&gt;"; address = false; continue } // or it would be part of the address
            if address, c[i] == "_" || c[i] == "~" || c[i] == "*" { out.append(c[i]); continue }
            let last = i > 0 ? c[i - 1] : before, next = i + 1 < c.count ? c[i + 1] : after
            switch c[i] {
            case "\\": out += next.map { $0.isASCII && ($0.isPunctuation || $0.isSymbol) || $0.isNewline } ?? false ? "\\\\" : "\\"
            case "*": out += Self.isSpace(last) && Self.isSpace(next) && i > 0 ? "*" : "\\*"
            case "_": out += Self.isWord(last) && Self.isWord(next) || Self.isSpace(last) && Self.isSpace(next) ? "_" : "\\_"
            case "`": out += "\\`"
            case "~": out += last == "~" || next == "~" || c.lazy.filter { $0 == "~" }.count > 1 ? "\\~" : "~"
            case "[": out += before == "[" || c[i...].contains("]") && (c[i...].firstIndex(of: "]").map { $0 + 1 < c.count ? "([:".contains(c[$0 + 1]) : after == "(" || after == "[" } ?? false) || i == 0 && next == "^" ? "\\[" : "["
            case "]": out += before == "[" ? "\\]" : "]"
            case "!": out += next == "[" ? "\\!" : "!"
            case "<": out += next.map { $0.isLetter || "/!?".contains($0) } ?? false ? "\\<" : "<"
            case "&": out += String(c[i...].prefix(34)).contains(/^&(?:#\d+|#[xX][0-9a-fA-F]+|\w+);/) ? "\\&" : "&"
            case "|" where isInTable: out += "\\|"
            default: out.append(c[i])
            }
        }
        return out
    }
}
