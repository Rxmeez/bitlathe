import Foundation
import BitlatheCore

public struct SVGOptimizeTool: DevTool {
    public static let id = "svg.optimize"
    public static let name = "SVG Optimiser"
    public static let summary = "Make an SVG smaller: drop what the editor left behind and round the numbers"
    public static let category = ToolCategory.media
    public static let symbol = "square.3.layers.3d.down.right"
    public static let keywords = ["svg", "optimise", "optimize", "minify", "svgo", "clean", "inkscape", "sketch", "figma"]
    public static let io = ToolIO.text(.xml, .xml)
    public static let samples = [ToolSample("Exported SVG", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"no\"?>\n<!-- Created with Inkscape -->\n<svg xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:inkscape=\"http://www.inkscape.org/namespaces/inkscape\" xmlns=\"http://www.w3.org/2000/svg\" width=\"24.000000mm\" height=\"24mm\" viewBox=\"0 0 24.00000 24\" version=\"1.1\" inkscape:version=\"1.3\">\n  <metadata><rdf:RDF xmlns:rdf=\"x\"><dc:title>icon</dc:title></rdf:RDF></metadata>\n  <g id=\"layer1\" inkscape:label=\"Layer 1\" transform=\"translate(0,0)\">\n    <g></g>\n    <path style=\"fill:#000000;stroke:none;opacity:1\" d=\"M 4.0000,12.000001 L 9.00001,17.0 L 20.000,6.0000\" id=\"path1\" fill=\"black\" stroke-width=\"1.000\" />\n  </g>\n</svg>")]
    public static let optionFields: [OptionField] = [
        .stepper("precision", "Decimals", min: 0, max: 6, default: 2),
        .toggle("removeIDs", "Remove unused ids", default: true),
        .toggle("removeDimensions", "Remove width/height (keep viewBox)"),
        .toggle("pretty", "Pretty print"),
        .toggle("keepTitle", "Keep <title>/<desc>", default: true),
    ]
    public struct Options: ToolOptions {
        public var precision = 2
        public var removeIDs = true
        public var removeDimensions = false
        public var pretty = false
        public var keepTitle = true
        public init() {}
    }
    public init() {}

    static let editorNamespaces = ["inkscape", "sodipodi", "sketch", "figma", "illustrator", "xlink", "rdf", "dc", "cc", "i", "x", "serif", "adobe"]
    /// What may be written as an attribute instead of in a style. `mix-blend-mode` and the like may not.
    static let presentation = Set("""
        alignment-baseline baseline-shift clip-path clip-rule color color-interpolation color-interpolation-filters cursor direction display dominant-baseline fill fill-opacity fill-rule filter \
        flood-color flood-opacity font-family font-size font-size-adjust font-stretch font-style font-variant font-weight image-rendering letter-spacing lighting-color marker-end marker-mid \
        marker-start mask opacity overflow pointer-events shape-rendering stop-color stop-opacity stroke stroke-dasharray stroke-dashoffset stroke-linecap stroke-linejoin stroke-miterlimit \
        stroke-opacity stroke-width text-anchor text-decoration text-rendering unicode-bidi vector-effect visibility word-spacing writing-mode
        """.split(separator: " ").map(String.init))
    static let defaultAttrs: [String: String] = ["fill-opacity": "1", "stroke-opacity": "1", "opacity": "1", "stroke-width": "1", "stroke-linecap": "butt", "stroke-linejoin": "miter", "stroke-miterlimit": "4", "fill-rule": "nonzero", "stroke-dasharray": "none", "stroke": "none", "display": "inline", "font-weight": "normal", "font-style": "normal", "stop-opacity": "1", "clip-rule": "nonzero"]

    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text
        guard text.contains("<svg") else { throw ToolError("This is not an SVG", hint: "Paste markup that has an <svg> element") }
        let before = text.utf8.count
        let doc: XMLDocument
        do { doc = try XMLDocument(xmlString: text, options: [.nodePreserveCDATA, .nodePreserveWhitespace]) } catch { throw XMLFormatTool.translate(error, text: text) }
        guard let root = doc.rootElement() else { throw ToolError("This has no <svg> element at its top") }
        var removedNodes = 0, removedAttrs = 0
        /// An id is in use when it is anywhere else: in url(#…), an href, a style sheet, an animation's begin, aria-labelledby.
        func isUsed(_ id: String) -> Bool { !id.isEmpty && text.components(separatedBy: id).count > 2 }
        // A style sheet may give an element what its own attribute would undo, and a <use> what the drawing it repeats leaves open.
        // Then no default is without effect, and a style is stronger than the attribute it would become.
        let hasStyles = text.contains("<style") || text.contains(":style"), keepsDefaults = hasStyles || text.contains("<use") || text.contains(":use")
        /// A group that says nothing about what is in it only takes up room.
        func unwrapGroups(_ el: XMLElement) {
            for case let child as XMLElement in el.children ?? [] {
                unwrapGroups(child)
                guard child.name == "g", el.name != "switch", el.name != "clipPath", (child.attributes ?? []).isEmpty, (child.namespaces ?? []).isEmpty else { continue }
                let at = child.index, inner = child.children ?? []
                inner.forEach { $0.detach() }
                child.detach()
                el.insertChildren(inner, at: at)
                removedNodes += 1
            }
        }
        // Two decimals are plenty in a drawing of 24 by 24, and far too few in one of 1 by 1, or in one that is then drawn 100 times larger.
        func value(_ n: String) -> String { root.attribute(forName: n)?.stringValue ?? "" }
        let seen = SVGPath.numbers(value("viewBox")) ?? []
        let sides: [Double] = seen.count == 4 ? [abs(seen[2]), abs(seen[3])] : ["width", "height"].compactMap { Double(value($0).prefix { $0.isNumber || $0 == "." }) }
        let box = min(max(sides.max() ?? 100, 1e-9), 1e15)
        let forSize = max(0, Int(ceil(log10(9 / box))))
        func decimals(_ zoom: Double) -> Int {
            let forZoom = max(0, Int(ceil(log10(min(max(zoom, 1e-9), 1e15)) - 0.01)))
            return min(options.precision + forSize + forZoom, 12)
        }
        /// Numbers and perhaps a unit. Anything else, such as calc(100% - 2px), is not for rounding.
        func round(_ v: String, _ decimals: Int, significant: Int = 0) -> String {
            if let n = SVGPath.numbers(v) { return SVGPath.join(n.map { SVGPath.text($0, decimals: decimals, significant: significant) }) }
            guard let m = v.trimmed().wholeMatch(of: /([-+]?[\d.]+(?:[eE][-+]?\d+)?)(px|%|em|ex|rem|mm|cm|in|pt|pc)/), let n = Double(m.1) else { return v }
            return SVGPath.text(n, decimals: decimals, significant: significant) + m.2
        }
        /// `set` holds the properties an ancestor gives a value, which a default further in then undoes on purpose.
        func clean(_ el: XMLElement, set outer: Set<String> = [], zoom outerZoom: Double = 1, inText: Bool = false) {
            let steps = SVGTransform.steps(el.attribute(forName: "transform")?.stringValue ?? ""), zoom = outerZoom * (steps.map { SVGTransform($0).zoom } ?? 1)
            let isText = inText || ["text", "style", "script", "title", "desc", "foreignObject"].contains(el.name ?? "")
            var set = outer
            for a in el.attributes ?? [] { set.insert(a.name ?? "") }
            for d in (el.attribute(forName: "style")?.stringValue ?? "").split(separator: ";") { set.insert(String(d.prefix { $0 != ":" }).trimmed()) }
            for ns in el.namespaces ?? [] {
                guard let name = ns.name, Self.editorNamespaces.contains(name), name != "xlink" || !text.contains("xlink:href") else { continue }
                el.removeNamespace(forPrefix: name)
                removedAttrs += 1
            }
            for child in el.children ?? [] {
                if child.kind == .comment || child.kind == .processingInstruction { child.detach(); removedNodes += 1; continue }
                if child.kind == .text, (child.stringValue ?? "").trimmed().isEmpty, !isText { child.detach(); continue }
                guard let ce = child as? XMLElement else { continue }
                let name = ce.name ?? ""
                let prefix = name.split(separator: ":").first.map(String.init) ?? ""
                if name == "metadata" || Self.editorNamespaces.contains(prefix) && name.contains(":") || (!options.keepTitle && (name == "title" || name == "desc")) { ce.detach(); removedNodes += 1; continue }
                clean(ce, set: set, zoom: zoom, inText: isText)
                if name == "g" || name == "defs", (ce.children ?? []).isEmpty, (ce.attributes ?? []).allSatisfy({ ($0.name ?? "") == "id" && !isUsed($0.stringValue ?? "") }) { ce.detach(); removedNodes += 1; continue }
            }
            for attr in el.attributes ?? [] {
                let n = attr.name ?? ""
                let v = attr.stringValue ?? ""
                let prefix = n.split(separator: ":").first.map(String.init) ?? ""
                if n.hasPrefix("xmlns:"), Self.editorNamespaces.contains(String(n.dropFirst(6))) { el.removeAttribute(forName: n); removedAttrs += 1; continue }
                if n.contains(":"), Self.editorNamespaces.contains(prefix), prefix != "xlink" { el.removeAttribute(forName: n); removedAttrs += 1; continue }
                if n == "id", options.removeIDs, !isUsed(v) { el.removeAttribute(forName: n); removedAttrs += 1; continue }
                if !keepsDefaults, let d = Self.defaultAttrs[n], d == v || Double(d) != nil && Double(d) == Double(v), !outer.contains(n) { el.removeAttribute(forName: n); removedAttrs += 1; continue }
                if n == "version" || n == "baseProfile" || n == "enable-background" || n == "xml:space" && !isText && !text.contains("<text") { el.removeAttribute(forName: n); removedAttrs += 1; continue }
                if n == "transform", let steps, SVGTransform(steps).isIdentity { el.removeAttribute(forName: n); removedAttrs += 1; continue }
                if options.removeDimensions, el === root, n == "width" || n == "height", root.attribute(forName: "viewBox") != nil { el.removeAttribute(forName: n); removedAttrs += 1; continue }
                if n == "style" {
                    // "url(data:…;base64,…)" has the sign in it that ends a declaration.
                    guard !hasStyles, !v.contains("data:"), !v.contains("!important"), !v.contains("/*") else { continue }
                    // Expand style into attributes, dropping defaults.
                    var kept: [String] = []
                    for decl in v.split(separator: ";") {
                        let kv = decl.split(separator: ":", maxSplits: 1).map { $0.trimmed() }
                        guard kv.count == 2 else { continue }
                        if !keepsDefaults, let d = Self.defaultAttrs[kv[0]], d == kv[1], !outer.contains(kv[0]), el.attribute(forName: kv[0]) == nil { removedAttrs += 1; continue }
                        if el.attribute(forName: kv[0]) == nil, Self.presentation.contains(kv[0]) {
                            let a = XMLNode.attribute(withName: kv[0], stringValue: kv[1]) as! XMLNode   // swiftlint:disable:this force_cast
                            el.addAttribute(a)
                        } else { kept.append("\(kv[0]):\(kv[1])") }
                    }
                    if kept.isEmpty { el.removeAttribute(forName: "style") } else { attr.stringValue = kept.joined(separator: ";") }
                    continue
                }
                // Gradients and patterns are measured from 0 to 1.
                let fine = (el.name ?? "").hasSuffix("Gradient") || ["pattern", "mask", "filter", "marker", "stop"].contains(el.name ?? "") || (el.name ?? "").hasPrefix("fe") ? 3 : 0
                let places = decimals(zoom) + fine
                switch n {
                case "d":
                    let path = SVGPath(v)
                    if path.isWhole { attr.stringValue = path.rounded(decimals: places) }
                case "transform": if let steps { attr.stringValue = SVGTransform.text(steps, decimals: decimals(outerZoom)) }
                case "viewBox": attr.stringValue = round(v, places + 1)
                case "points", "x", "y", "cx", "cy", "x1", "y1", "x2", "y2", "dx", "dy": attr.stringValue = round(v, places)
                case "width", "height", "r", "rx", "ry", "stroke-width":
                    let nv = round(v, places, significant: 2)
                    attr.stringValue = nv.hasSuffix("px") ? String(nv.dropLast(2)) : nv
                case "opacity", "offset": attr.stringValue = round(v, max(options.precision, 3), significant: 2)
                default: break
                }
                if n == "fill" || n == "stroke" || n == "stop-color", v.hasPrefix("#") || v.hasPrefix("rgb"), let parsed = ColorParser.parse(v), parsed.0.a >= 1 {
                    attr.stringValue = Self.shortHex(parsed.0.hex.lowercased())
                }
            }
        }
        clean(root)
        unwrapGroups(root)
        // The namespace is no attribute to XMLDocument: adding it as one wrote it twice, which no browser reads.
        if !(root.namespaces ?? []).contains(where: { ($0.name ?? "").isEmpty }) {
            root.addNamespace(XMLNode.namespace(withName: "", stringValue: "http://www.w3.org/2000/svg") as! XMLNode)   // swiftlint:disable:this force_cast
        }
        var out = root.xmlString(options: [.nodeCompactEmptyElement, .nodePreserveCDATA])
        if options.pretty { out = XMLLayout.write(out, indent: "  ", declaration: false) }
        guard (try? XMLDocument(xmlString: out)) != nil else { throw ToolError("Could not shrink this SVG without breaking it", hint: "The original is unchanged") }
        let after = out.utf8.count
        let rows = [MetaRow("Size", "\(ByteFormatter.string(before)) → \(ByteFormatter.string(after))"), MetaRow("Saved", String(format: "%.1f%%", Double(before - after) / Double(before) * 100), style: .success),
                    MetaRow("Removed", "\(removedNodes) nodes, \(removedAttrs) attributes")]
        return ToolOutput(.image(Data(out.utf8), .svg), facets: [OutputFacet("SVG source", text: out, language: .xml)], metadata: rows, suggestedFileName: ((input.fileName ?? "icon") as NSString).deletingPathExtension + ".min.svg")
    }

    static func shortHex(_ hex: String) -> String {
        let c = Array(hex)
        guard c.count == 7, c[1] == c[2], c[3] == c[4], c[5] == c[6] else { return hex }
        return "#\(c[1])\(c[3])\(c[5])"
    }

    public static func detect(_ s: String) -> DetectionScore? {
        guard s.contains("<svg") else { return nil }
        if s.contains("inkscape") || s.contains("sodipodi") || s.contains("<metadata") || s.contains("sketch:") || s.contains("Generator: Adobe") { return DetectionScore(0.85, "SVG with editor metadata") }
        return DetectionScore(0.55, "SVG")
    }
}
