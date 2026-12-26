import Foundation
import BitlatheCore

/// JSON ⇄ XML conversion with the conventional `@attr` / `#text` mapping.
enum XMLJSON {
    static func toJSON(_ text: String, attributesPrefix: String = "@", textKey: String = "#text") throws -> JSONValue {
        let doc: XMLDocument
        do { doc = try XMLDocument(xmlString: asUTF8(text), options: [.nodePreserveCDATA]) } catch { throw XMLFormatTool.translate(error, text: text) }
        guard let root = doc.rootElement() else { throw ToolError("XML has no root element") }
        return .object([(key: root.name ?? "root", value: convert(root, attributesPrefix: attributesPrefix, textKey: textKey))])
    }

    /// The text is characters by now, whatever bytes it once was; an encoding named at its top would be applied a second time
    /// and make Ã© of é. The label keeps its place and its length in lines.
    static func asUTF8(_ text: String) -> String {
        guard let r = text.range(of: "^\\s*<\\?xml[^>]*?\\sencoding\\s*=\\s*([\"'])[^\"']*\\1", options: .regularExpression),
              let label = text.range(of: "encoding\\s*=\\s*([\"'])[^\"']*\\1", options: .regularExpression, range: r) else { return text }
        return text.replacingCharacters(in: label, with: "encoding=\"UTF-8\"")
    }

    static func convert(_ el: XMLElement, attributesPrefix: String, textKey: String) -> JSONValue {
        var pairs: [(key: String, value: JSONValue)] = []
        for n in el.namespaces ?? [] { pairs.append((key: attributesPrefix + (n.name.flatMap { $0.isEmpty ? nil : "xmlns:" + $0 } ?? "xmlns"), value: .string(n.stringValue ?? ""))) }
        for a in el.attributes ?? [] { pairs.append((key: attributesPrefix + (a.name ?? ""), value: typed(a.stringValue ?? ""))) }
        var text = ""
        var childGroups: [(key: String, value: JSONValue)] = []
        for child in el.children ?? [] {
            if let ce = child as? XMLElement {
                let v = convert(ce, attributesPrefix: attributesPrefix, textKey: textKey)
                let name = ce.name ?? "item"
                if let idx = childGroups.firstIndex(where: { $0.key == name }) {
                    if case .array(var arr) = childGroups[idx].value { arr.append(v); childGroups[idx].value = .array(arr) }
                    else { childGroups[idx].value = .array([childGroups[idx].value, v]) }
                } else {
                    childGroups.append((key: name, value: v))
                }
            } else if child.kind == .text || child.kind == .comment {
                if child.kind == .text { text += child.stringValue ?? "" }
            }
        }
        let trimmed = text.trimmed()
        if pairs.isEmpty && childGroups.isEmpty { return typed(trimmed) }
        pairs += childGroups
        if !trimmed.isEmpty { pairs.append((key: textKey, value: typed(trimmed))) }
        return .object(pairs)
    }

    static func typed(_ s: String) -> JSONValue {
        if s.isEmpty { return .string("") }
        if s == "true" { return .bool(true) }
        if s == "false" { return .bool(false) }
        if s.range(of: "^-?(0|[1-9]\\d*)(\\.\\d+)?$", options: .regularExpression) != nil, s.count < 16 { return .number(s) }
        return .string(s)
    }

    static func toXML(_ v: JSONValue, rootName: String = "root", attributesPrefix: String = "@", textKey: String = "#text", indent: Int = 2, declaration: Bool = true) -> (text: String, warnings: [String]) {
        var w = Writer(attributesPrefix: attributesPrefix, textKey: textKey, indent: indent, out: declaration ? "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" : "")
        if case .object(let o) = v, o.count == 1, case .object = o[0].value, o[0].key != textKey, attributesPrefix.isEmpty || !o[0].key.hasPrefix(attributesPrefix) {
            w.write(o[0].value, name: o[0].key, level: 0)
        } else if case .array(let a) = v {
            w.list(a, name: rootName, level: 0)      // a document has one root, so the items go inside it
        } else {
            w.write(v, name: rootName, level: 0)
        }
        if w.out.hasSuffix("\n") { w.out.removeLast() }
        var warnings: [String] = []
        if let first = w.renamed.first {
            warnings.append("“\(first.0)” is written as \(first.1)\(w.renamed.count > 1 ? ", and \(w.renamed.count - 1) more \(w.renamed.count == 2 ? "key is" : "keys are") changed" : ""): XML names have no spaces and few signs.")
        }
        if let first = w.empty.first {
            warnings.append("The empty list “\(first)”\(w.empty.count > 1 ? " and \(w.empty.count - 1) more are written as empty elements" : " is written as an empty element"): XML has no empty list.")
        }
        if w.dropped > 0 { warnings.append("\(w.dropped) control character\(w.dropped == 1 ? " was" : "s were") left out: XML cannot hold \(w.dropped == 1 ? "it" : "them").") }
        return (w.out, warnings)
    }

    /// The names of XML 1.0: letters of any script, digits, and a few signs.
    static func safeName(_ s: String) -> String {
        func starts(_ c: Unicode.Scalar) -> Bool {
            switch c.value {
            case 0x3A, 0x5F, 0x41...0x5A, 0x61...0x7A, 0xC0...0xD6, 0xD8...0xF6, 0xF8...0x2FF, 0x370...0x37D, 0x37F...0x1FFF, 0x200C...0x200D,
                 0x2070...0x218F, 0x2C00...0x2FEF, 0x3001...0xD7FF, 0xF900...0xFDCF, 0xFDF0...0xFFFD, 0x10000...0xEFFFF: true
            default: false
            }
        }
        func goesOn(_ c: Unicode.Scalar) -> Bool {
            switch c.value {
            case 0x2D, 0x2E, 0x30...0x39, 0xB7, 0x300...0x36F, 0x203F...0x2040: true
            default: starts(c)
            }
        }
        var n = String.UnicodeScalarView(s.unicodeScalars.map { goesOn($0) ? $0 : "_" })
        if n.first.map({ !starts($0) || $0 == ":" }) ?? true { n.insert("_", at: n.startIndex) }
        return String(n)
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private struct Writer {
        let attributesPrefix: String, textKey: String, indent: Int
        var out: String
        var renamed: [(String, String)] = [], empty: [String] = [], dropped = 0
        /// Prefixes that were declared; a name with any other is not well formed.
        private var prefixes: Set<String> = ["xml", "xmlns"]

        init(attributesPrefix: String, textKey: String, indent: Int, out: String) {
            self.attributesPrefix = attributesPrefix
            self.textKey = textKey
            self.indent = indent
            self.out = out
        }

        private mutating func name(_ s: String) -> String {
            var n = XMLJSON.safeName(s)
            let parts = n.split(separator: ":", omittingEmptySubsequences: false)
            if parts.count > 1, parts.count > 2 || parts[1].isEmpty || !prefixes.contains(String(parts[0])) || XMLJSON.safeName(String(parts[1])) != parts[1] { n = n.replacingOccurrences(of: ":", with: "_") }
            if n != s, !renamed.contains(where: { $0.0 == s }) { renamed.append((s, n)) }
            return n
        }

        private mutating func escape(_ s: String, isAttribute: Bool = false) -> String {
            var t = ""
            for c in s.unicodeScalars {
                switch c {
                case "&": t += "&amp;"
                case "<": t += "&lt;"
                case ">": t += "&gt;"
                case "\"": t += "&quot;"
                case "\r": t += "&#13;"      // a reader makes a line feed of a bare one
                case "\n": t += isAttribute ? "&#10;" : "\n"
                case "\t": t += isAttribute ? "&#9;" : "\t"
                case "\u{0}"..."\u{1F}", "\u{FFFE}", "\u{FFFF}": dropped += 1
                default: t.unicodeScalars.append(c)
                }
            }
            return t
        }

        /// One element holding an <item> for each: for a list with no name of its own.
        mutating func list(_ a: [JSONValue], name: String, level: Int) {
            let pad = String(repeating: " ", count: level * indent), tag = self.name(name)
            if a.isEmpty { empty.append(name); out += "\(pad)<\(tag)/>\n"; return }
            out += "\(pad)<\(tag)>\n"
            for v in a { item(v, name: "item", level: level + 1) }
            out += "\(pad)</\(tag)>\n"
        }

        private mutating func item(_ v: JSONValue, name: String, level: Int) {
            if case .array(let a) = v { list(a, name: name, level: level) } else { write(v, name: name, level: level) }
        }

        mutating func write(_ v: JSONValue, name: String, level: Int) {
            let pad = String(repeating: " ", count: level * indent)
            switch v {
            case .array(let a):
                if a.isEmpty { list(a, name: name, level: level) }
                for v in a { item(v, name: name, level: level) }
            case .object(let o):
                let outer = prefixes
                defer { prefixes = outer }
                func isAttribute(_ k: String) -> Bool { !attributesPrefix.isEmpty && k.hasPrefix(attributesPrefix) && k.count > attributesPrefix.count }
                for (k, _) in o where isAttribute(k) && k.dropFirst(attributesPrefix.count).hasPrefix("xmlns:") { prefixes.insert(String(k.dropFirst(attributesPrefix.count + 6))) }
                let tag = self.name(name)
                var attrs = "", text: String?
                var children: [(key: String, value: JSONValue)] = []
                for (k, val) in o {
                    if isAttribute(k) { attrs += " \(self.name(String(k.dropFirst(attributesPrefix.count))))=\"\(escape(scalar(val), isAttribute: true))\"" }
                    else if k == textKey { text = escape(scalar(val)) }
                    else { children.append((key: k, value: val)) }
                }
                if children.isEmpty {
                    out += text.map { "\(pad)<\(tag)\(attrs)>\($0)</\(tag)>\n" } ?? "\(pad)<\(tag)\(attrs)/>\n"
                } else {
                    out += "\(pad)<\(tag)\(attrs)>\n"
                    if let text { out += "\(pad)\(String(repeating: " ", count: indent))\(text)\n" }
                    for (k, val) in children { write(val, name: k, level: level + 1) }
                    out += "\(pad)</\(tag)>\n"
                }
            default:
                let tag = self.name(name)
                out += "\(pad)<\(tag)>\(escape(scalar(v)))</\(tag)>\n"
            }
        }
    }

    static func scalar(_ v: JSONValue) -> String {
        switch v {
        case .null: ""
        case .bool(let b): b ? "true" : "false"
        case .number(let s): s
        case .string(let s): s
        default: JSONSerializer.string(v, options: .minified)
        }
    }
}
