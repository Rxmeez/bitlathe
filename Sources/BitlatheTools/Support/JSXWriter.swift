import Foundation
import JavaScriptCore
import BitlatheCore

/// Markup as a tree, from HTML or from an SVG, and written as JSX that draws the same.
indirect enum JSXNode {
    case text(String)
    case comment(String)
    case element(name: String, attributes: [(name: String, value: String?)], children: [JSXNode])

    var element: (name: String, attributes: [(name: String, value: String?)], children: [JSXNode])? { if case .element(let n, let a, let c) = self { return (n, a, c) }; return nil }

    // MARK: Reading

    /// Reads HTML as a browser does, as far as JSX can say it. Template code is text: JSX has nothing to run it with.
    static func html(_ text: String) -> [JSXNode] {
        let s = Array(text.replacingOccurrences(of: "\r\n", with: "\n").utf8)
        var stack: [(name: String, attributes: [(name: String, value: String?)], children: [JSXNode])] = [("", [], [])]
        func close() { let e = stack.removeLast(); stack[stack.count - 1].children.append(.element(name: e.name, attributes: e.attributes, children: e.children)) }
        func add(_ t: String) {
            guard !t.isEmpty else { return }
            if case .text(let before)? = stack.last?.children.last { stack[stack.count - 1].children[stack[stack.count - 1].children.count - 1] = .text(before + t) } else { stack[stack.count - 1].children.append(.text(t)) }
        }
        var isAfterPre = false
        for piece in HTMLPiece.all(s) {
            let source = HTMLPiece.text(s, piece.range), isForeign = stack.contains { $0.name == "svg" || $0.name == "math" } && !stack.contains { $0.name == "foreignObject" }
            defer { isAfterPre = piece.kind == .open && ["pre", "textarea", "listing"].contains(piece.name) }
            switch piece.kind {
            case .text, .raw:
                // The line end right after <pre> is not part of it.
                let t = isAfterPre && source.hasPrefix("\n") ? String(source.dropFirst()) : source
                add(piece.kind == .raw && !["textarea", "title"].contains(piece.name) ? t : HTMLEntityTable.decode(t).0)
            case .code: add(source)
            case .comment: stack[stack.count - 1].children.append(.comment(source.removingPrefix("<!--").removingSuffix("-->")))
            case .declaration: if source.hasPrefix("<![CDATA["), isForeign { add(String(source.dropFirst(9).dropLast(3))) }
            case .open:
                var (name, attributes, closesItself) = tag(s, piece.range)
                name = isForeign || piece.name == "svg" ? JSXWriter.svgName(name) : name.lowercased()
                if let closed = endedBy[name] {
                    // <li> ends the <li> before it, but not one outside the list it is in.
                    let limit = stack.lastIndex { ["ul", "ol", "menu", "table", "dl", "select", "datalist", "button", "td", "th", "div", "section", "article", "ruby", "template"].contains($0.name) && !closed.contains($0.name) } ?? 0
                    while let at = stack.lastIndex(where: { closed.contains($0.name) }), at > limit { while stack.count > at { close() } }
                }
                stack.append((name, attributes, []))
                if HTMLToJSXTool.voidTags.contains(name) || closesItself && (isForeign || name == "svg") { close() }
            case .close:
                let name = piece.name
                guard let at = stack.lastIndex(where: { $0.name.lowercased() == name }), at > 0 else {
                    // A browser makes an element of these two even when nothing was open.
                    if name == "br" || name == "p" { stack[stack.count - 1].children.append(.element(name: name, attributes: [], children: [])) }
                    continue
                }
                while stack.count > at { close() }
            }
        }
        while stack.count > 1 { close() }
        return stack[0].children
    }

    private static let endedBy: [String: Set<String>] = {
        var m: [String: Set<String>] = ["li": ["li"], "dt": ["dt", "dd"], "dd": ["dt", "dd"], "option": ["option"], "optgroup": ["option", "optgroup"], "tr": ["tr", "td", "th", "caption", "colgroup"], "td": ["td", "th"], "th": ["td", "th"],
                                        "tbody": ["thead", "tbody", "tr", "td", "th", "caption", "colgroup"], "tfoot": ["thead", "tbody", "tr", "td", "th"], "rp": ["rp", "rt"], "rt": ["rp", "rt"], "body": ["head"], "a": ["a"], "button": ["button"]]
        for name in ["address", "article", "aside", "blockquote", "details", "div", "dl", "fieldset", "figure", "footer", "form", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hr", "main", "menu", "nav", "ol", "p", "pre", "section", "table", "ul"] { m[name] = ["p"] }
        return m
    }()

    /// The name and attributes of a tag. The first of two attributes with one name counts.
    static func tag(_ s: [UInt8], _ range: Range<Int>) -> (String, [(name: String, value: String?)], Bool) {
        var i = range.lowerBound + 1
        let end = range.upperBound - (s[range.upperBound - 1] == 0x3E ? 1 : 0)
        func skip(while test: (UInt8) -> Bool) -> Range<Int> { let start = i; while i < end, test(s[i]) { i = HTMLPiece.codeEnd(s, i).map { min($0, end) } ?? i + 1 }; return start..<i }
        let name = HTMLPiece.text(s, skip { !HTMLPiece.isSpace($0) && $0 != 0x2F })
        var out: [(name: String, value: String?)] = [], closes = false
        while i < end {
            if HTMLPiece.isSpace(s[i]) { i += 1; continue }
            if s[i] == 0x2F { closes = i == end - 1; i += 1; continue }
            let start = i
            i = HTMLPiece.codeEnd(s, i).map { min($0, end) } ?? i + 1 // even = can start a name
            _ = skip { !HTMLPiece.isSpace($0) && $0 != 0x2F && $0 != 0x3D }
            let key = HTMLPiece.text(s, start..<i)
            _ = skip(while: HTMLPiece.isSpace)
            var value: String?
            if i < end, s[i] == 0x3D {
                i += 1
                _ = skip(while: HTMLPiece.isSpace)
                if i < end, s[i] == 0x22 || s[i] == 0x27 {
                    let quote = s[i]
                    i += 1
                    value = HTMLPiece.text(s, skip { $0 != quote })
                    i += 1
                } else { value = HTMLPiece.text(s, skip { !HTMLPiece.isSpace($0) }) }
                value = HTMLEntityTable.decode(value!).0
            }
            if !out.contains(where: { $0.name.lowercased() == key.lowercased() }) { out.append((key, value)) }
        }
        return (name, out, closes)
    }

    /// An SVG that has been read as XML. What drawing programs keep for themselves is left out.
    init?(_ node: XMLNode) {
        switch node.kind {
        case .text: self = .text(node.stringValue ?? "")
        case .comment: self = .comment(node.stringValue ?? "")
        case .element:
            guard let el = node as? XMLElement, let name = el.name else { return nil }
            func isKept(_ n: String) -> Bool { !n.contains(":") || ["xlink", "xml"].contains(String(n.prefix { $0 != ":" })) }
            let bare = name.removingPrefix("svg:")
            guard isKept(bare) else { return nil }
            var attributes = (el.attributes ?? []).compactMap { a in a.name.flatMap { isKept($0) ? (name: $0, value: a.stringValue) : nil } }
            for n in el.namespaces ?? [] where n.name == "" || n.name == "xlink" { attributes.insert((n.name == "" ? "xmlns" : "xmlns:xlink", n.stringValue), at: 0) }
            self = .element(name: bare, attributes: attributes, children: (el.children ?? []).compactMap(JSXNode.init))
        default: return nil
        }
    }
}

struct JSXWriter {
    private(set) var warnings: [String] = []
    private var keepsSpace = false
    private mutating func warn(_ s: String) { if !warnings.contains(s) { warnings.append(s) } }

    // MARK: Names

    /// How React spells what HTML and SVG write otherwise.
    static let attributes: [String: String] = {
        var m = ["class": "className", "for": "htmlFor", "http-equiv": "httpEquiv", "accept-charset": "acceptCharset", "xlink:href": "xlinkHref", "xlink:title": "xlinkTitle", "xlink:show": "xlinkShow", "xlink:role": "xlinkRole", "xlink:type": "xlinkType", "xlink:arcrole": "xlinkArcrole", "xlink:actuate": "xlinkActuate",
                 "xml:lang": "xmlLang", "xml:space": "xmlSpace", "xml:base": "xmlBase", "xmlns:xlink": "xmlnsXlink", "panose-1": "panose1"]
        for name in """
        accessKey allowFullScreen autoCapitalize autoComplete autoCorrect autoFocus autoPlay autoSave cellPadding cellSpacing charSet classID colSpan contentEditable contextMenu controlsList crossOrigin dateTime disablePictureInPicture disableRemotePlayback encType enterKeyHint fetchPriority formAction formEncType formMethod formNoValidate formTarget frameBorder hrefLang imageSizes imageSrcSet inputMode itemID itemProp itemRef itemScope itemType keyParams keyType marginHeight marginWidth maxLength mediaGroup minLength noModule noValidate playsInline popoverTarget popoverTargetAction radioGroup readOnly referrerPolicy rowSpan spellCheck srcDoc srcLang srcSet tabIndex useMap
        attributeName attributeType baseFrequency baseProfile calcMode clipPathUnits diffuseConstant edgeMode filterUnits glyphRef gradientTransform gradientUnits kernelMatrix kernelUnitLength keyPoints keySplines keyTimes lengthAdjust limitingConeAngle markerHeight markerUnits markerWidth maskContentUnits maskUnits numOctaves pathLength patternContentUnits patternTransform patternUnits pointsAtX pointsAtY pointsAtZ preserveAlpha preserveAspectRatio primitiveUnits refX refY repeatCount repeatDur requiredExtensions requiredFeatures specularConstant specularExponent spreadMethod startOffset stdDeviation stitchTiles surfaceScale systemLanguage tableValues targetX targetY textLength viewBox viewTarget xChannelSelector yChannelSelector zoomAndPan
        """.split(whereSeparator: \.isWhitespace) { m[name.lowercased()] = String(name) }
        for name in "accent-height alignment-baseline arabic-form baseline-shift cap-height clip-path clip-rule color-interpolation color-interpolation-filters color-profile color-rendering dominant-baseline enable-background fill-opacity fill-rule flood-color flood-opacity font-family font-size font-size-adjust font-stretch font-style font-variant font-weight glyph-name glyph-orientation-horizontal glyph-orientation-vertical horiz-adv-x horiz-origin-x image-rendering letter-spacing lighting-color marker-end marker-mid marker-start mask-type overline-position overline-thickness paint-order pointer-events rendering-intent shape-rendering stop-color stop-opacity strikethrough-position strikethrough-thickness stroke-dasharray stroke-dashoffset stroke-linecap stroke-linejoin stroke-miterlimit stroke-opacity stroke-width text-anchor text-decoration text-rendering transform-origin underline-position underline-thickness unicode-bidi unicode-range units-per-em vector-effect vert-adv-y vert-origin-x vert-origin-y word-spacing writing-mode x-height".split(separator: " ") {
            let words = name.split(separator: "-")
            m[String(name)] = words[0] + words.dropFirst().map { String($0).capitalizedFirst() }.joined()
        }
        return m
    }()
    private static let events: [String: String] = {
        var m = ["ondblclick": "onDoubleClick"]
        for name in "onAbort onAnimationEnd onAnimationIteration onAnimationStart onAuxClick onBeforeInput onBeforeToggle onBlur onCanPlay onCanPlayThrough onCancel onChange onClick onClose onCompositionEnd onCompositionStart onCompositionUpdate onContextMenu onCopy onCut onDrag onDragEnd onDragEnter onDragExit onDragLeave onDragOver onDragStart onDrop onDurationChange onEmptied onEncrypted onEnded onError onFocus onGotPointerCapture onInput onInvalid onKeyDown onKeyPress onKeyUp onLoad onLoadedData onLoadedMetadata onLoadStart onLostPointerCapture onMouseDown onMouseEnter onMouseLeave onMouseMove onMouseOut onMouseOver onMouseUp onPaste onPause onPlay onPlaying onPointerCancel onPointerDown onPointerEnter onPointerLeave onPointerMove onPointerOut onPointerOver onPointerUp onProgress onRateChange onReset onResize onScroll onScrollEnd onSeeked onSeeking onSelect onStalled onSubmit onSuspend onTimeUpdate onToggle onTouchCancel onTouchEnd onTouchMove onTouchStart onTransitionEnd onVolumeChange onWaiting onWheel".split(separator: " ") { m[name.lowercased()] = String(name) }
        return m
    }()
    private static let svgNames: [String: String] = {
        var m: [String: String] = [:]
        for name in "animateMotion animateTransform clipPath feBlend feColorMatrix feComponentTransfer feComposite feConvolveMatrix feDiffuseLighting feDisplacementMap feDistantLight feDropShadow feFlood feFuncA feFuncB feFuncG feFuncR feGaussianBlur feImage feMerge feMergeNode feMorphology feOffset fePointLight feSpecularLighting feSpotLight feTile feTurbulence foreignObject linearGradient radialGradient textPath".split(separator: " ") { m[name.lowercased()] = String(name) }
        return m
    }()
    static func svgName(_ name: String) -> String { svgNames[name.lowercased()] ?? name.lowercased() }
    private static let switches: Set<String> = ["allowfullscreen", "async", "autofocus", "autoplay", "controls", "default", "defer", "disabled", "formnovalidate", "hidden", "inert", "ismap", "itemscope", "loop", "multiple", "muted", "nomodule", "novalidate", "open", "playsinline", "readonly", "required", "reversed", "selected", "download"]
    private static let numbers: Set<String> = ["tabindex", "maxlength", "minlength", "colspan", "rowspan", "rows", "cols", "size", "span", "start"]
    /// Style properties whose numbers have no unit. React adds px to any other.
    private static let unitless = Set("animationIterationCount aspectRatio borderImageOutset borderImageSlice borderImageWidth boxFlex boxFlexGroup boxOrdinalGroup columnCount columns flex flexGrow flexPositive flexShrink flexNegative flexOrder gridArea gridRow gridRowEnd gridRowSpan gridRowStart gridColumn gridColumnEnd gridColumnSpan gridColumnStart fontWeight lineClamp lineHeight opacity order orphans scale tabSize widows zIndex zoom fillOpacity floodOpacity stopOpacity strokeDasharray strokeDashoffset strokeMiterlimit strokeOpacity strokeWidth WebkitLineClamp WebkitBoxFlex".split(separator: " ").map(String.init))

    // MARK: Strings

    private static func quoted(_ s: String) -> String { CodeGen.q(s).replacingOccurrences(of: "\u{A0}", with: "\\u00a0") }
    /// Text with line breaks is easier to read between backquotes.
    private static func literal(_ s: String) -> String {
        guard s.contains("\n") else { return quoted(s) }
        return "`" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "`", with: "\\`").replacingOccurrences(of: "${", with: "\\${").replacingOccurrences(of: "\r", with: "\\r").replacingOccurrences(of: "\u{A0}", with: "\\u00a0") + "`"
    }
    /// JSX reads &amp; and &#38; in text and in attributes.
    private static func hasEntity(_ s: String) -> Bool { s.contains("&") && s.firstMatch(of: /&(?:#\d+|#[xX][0-9a-fA-F]+|\w+);/) != nil }
    /// Text between tags. A brace or an angle bracket there would be code, so such text becomes a string.
    static func text(_ s: String) -> String {
        guard s.contains(where: { "{}<>".contains($0) }) || hasEntity(s) else { return s.replacingOccurrences(of: "\u{A0}", with: "&nbsp;") }
        let lead = s.hasPrefix(" ") ? " " : "", trail = s.count > 1 && s.hasSuffix(" ") ? " " : ""
        return lead + "{\(quoted(String(s.dropFirst(lead.count).dropLast(trail.count))))}" + trail
    }
    private static func attribute(_ s: String) -> String { s.contains(where: { "\"\n\r\t\\".contains($0) }) || hasEntity(s) ? "{\(quoted(s))}" : "\"\(s.replacingOccurrences(of: "\u{A0}", with: "&nbsp;"))\"" }

    /// CSS declarations, cut at the ; and : that are not in quotes or brackets.
    mutating func style(_ css: String) -> String {
        var parts: [String] = [], now = "", quote: Character?, depth = 0
        for c in css.replacing(/\/\*[\s\S]*?\*\//, with: "") {
            if let q = quote { if c == q { quote = nil } } else if c == "\"" || c == "'" { quote = c } else if c == "(" { depth += 1 } else if c == ")" { depth = max(0, depth - 1) } else if c == ";", depth == 0 { parts.append(now); now = ""; continue }
            now.append(c)
        }
        parts.append(now)
        var out: [(String, String)] = []
        for p in parts {
            guard let colon = p.firstIndex(of: ":") else { continue }
            let name = p[..<colon].trimmed()
            var value = p[p.index(after: colon)...].trimmed(), key = name
            guard !name.isEmpty, !value.isEmpty else { continue }
            if let m = value.firstMatch(of: /\s*!\s*important$/.ignoresCase()) { value.removeSubrange(m.range); warn("React ignores !important in a style object: \(name) has lost it") }
            if !name.hasPrefix("--") {
                key = name.lowercased().split(separator: "-").enumerated().map { $0.offset == 0 && !name.hasPrefix("-") ? String($0.element) : String($0.element).capitalizedFirst() }.joined()
                if name.lowercased().hasPrefix("-ms-") { key = "m" + key.dropFirst() }
            }
            let isNumber = value.wholeMatch(of: /-?(?:0|[1-9]\d*)(?:\.\d+)?/) != nil && (value == "0" || Self.unitless.contains(key))
            let inner = Self.quoted(value).dropFirst().dropLast().replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "'", with: "\\'")
            if key.wholeMatch(of: /[A-Za-z_$][\w$]*/) == nil { key = "'\(key.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'"))'" }
            out.removeAll { $0.0 == key } // the last one counts
            out.append((key, isNumber ? value : "'\(inner)'"))
        }
        return out.map { "\($0.0): \($0.1)" }.joined(separator: ", ")
    }

    // MARK: Writing

    /// Where space between tags is never drawn.
    private static let spaceless: Set<String> = ["html", "head", "table", "thead", "tbody", "tfoot", "tr", "colgroup", "ul", "ol", "menu", "dl", "select", "optgroup", "datalist", "picture", "video", "audio", "object", "map",
                                                 "svg", "g", "defs", "symbol", "clipPath", "mask", "pattern", "marker", "linearGradient", "radialGradient", "filter", "switch"]
    private static let blocks = HTMLPiece.blocks.union(["br", "script", "style", "link", "meta", "title", "base", "template", "source", "track", "param", "noscript", "address"])

    /// Writes the nodes on lines of their own.
    mutating func write(_ nodes: [JSXNode], level: Int = 0) -> String { lines(Self.tidied(nodes, in: ""), level: level).joined(separator: "\n") }

    /// Runs of space become one, and go where a browser draws none.
    private static func tidied(_ nodes: [JSXNode], in parent: String) -> [JSXNode] {
        var out = nodes.map { n -> JSXNode in if case .text(let t) = n { return .text(t.replacing(/[ \t\n\r\f]+/, with: " ")) }; return n }
        func isEdge(_ i: Int) -> Bool {
            var i = i
            while out.indices.contains(i), case .comment = out[i] { i += i < 0 ? 0 : 1 }
            guard out.indices.contains(i) else { return parent.isEmpty || blocks.contains(parent) || spaceless.contains(parent) }
            return out[i].element.map { blocks.contains($0.name) } ?? false
        }
        func isEdgeBefore(_ i: Int) -> Bool {
            var i = i - 1
            while i >= 0, case .comment = out[i] { i -= 1 }
            return i < 0 ? parent.isEmpty || blocks.contains(parent) || spaceless.contains(parent) : out[i].element.map { blocks.contains($0.name) } ?? false
        }
        for i in out.indices {
            guard case .text(var t) = out[i] else { continue }
            if t.hasPrefix(" "), isEdgeBefore(i) { t.removeFirst() }
            if t.hasSuffix(" "), isEdge(i + 1) { t.removeLast() }
            if t == " ", spaceless.contains(parent) { t = "" }
            out[i] = .text(t)
        }
        out.removeAll { if case .text("") = $0 { return true }; return false }
        return out
    }

    private mutating func lines(_ nodes: [JSXNode], level: Int) -> [String] {
        let pad = String(repeating: "  ", count: level)
        var out: [String] = []
        for n in nodes {
            switch n {
            case .text(let t):
                // JSX leaves out space at the end of a line, so a space that is drawn is said.
                let lead = t.hasPrefix(" "), trail = t.count > 1 && t.hasSuffix(" "), inner = String(t.dropFirst(lead ? 1 : 0).dropLast(trail ? 1 : 0))
                if inner.isEmpty { if out.isEmpty { out.append(pad + "{\" \"}") } else { out[out.count - 1] += "{\" \"}" }; continue }
                if lead, !out.isEmpty { out[out.count - 1] += "{\" \"}" }
                out.append(pad + (lead && out.isEmpty ? "{\" \"}" : "") + Self.text(inner) + (trail ? "{\" \"}" : ""))
            case .comment(let c): out.append(pad + Self.comment(c))
            case .element(let name, let attributes, let children): out += element(name, attributes, children, level: level)
            }
        }
        return out
    }
    private static func comment(_ c: String) -> String { "{/* " + c.trimmed().replacingOccurrences(of: "*/", with: "* /") + " */}" }

    private mutating func element(_ name: String, _ attributes: [(name: String, value: String?)], _ children: [JSXNode], level: Int) -> [String] {
        let pad = String(repeating: "  ", count: level)
        var attributes = attributes, children = children, extra = ""
        let contents = children.map { if case .text(let t) = $0 { return t }; return "" }.joined()
        switch name {
        case "script", "style":
            if name == "script" { warn("React does not run a <script> that it draws. Load it, or put its code in an effect") }
            // React would escape what is between the tags.
            if !contents.trimmed().isEmpty { extra = " dangerouslySetInnerHTML={{ __html: \(Self.literal(contents)) }}" }
            children = []
        case "textarea":
            if !contents.isEmpty { extra = " defaultValue={\(Self.literal(contents))}" }
            children = []
        case "select":
            // React keeps the choice on the <select>.
            var chosen: [String] = []
            func unselected(_ n: JSXNode) -> JSXNode {
                guard case .element(let name, var a, let c) = n else { return n }
                if name == "option", let i = a.firstIndex(where: { $0.name.lowercased() == "selected" }) {
                    a.remove(at: i)
                    chosen.append((a.first { $0.name.lowercased() == "value" }?.value ?? c.map { if case .text(let t) = $0 { return t }; return "" }.joined().split(whereSeparator: \.isWhitespace).joined(separator: " ")))
                }
                return .element(name: name, attributes: a, children: c.map(unselected))
            }
            children = children.map(unselected)
            if !chosen.isEmpty { extra = attributes.contains { $0.name.lowercased() == "multiple" } ? " defaultValue={[\(chosen.map(Self.quoted).joined(separator: ", "))]}" : " defaultValue=\(Self.attribute(chosen.last!))" }
        default: break
        }
        if name == "input", let i = attributes.firstIndex(where: { $0.name.lowercased() == "value" }) {
            let type = attributes.first { $0.name.lowercased() == "type" }?.value?.lowercased() ?? "text"
            // `value` would make a field that nobody can type in.
            if !["checkbox", "radio", "submit", "button", "reset", "image", "hidden"].contains(type) { attributes[i].name = "defaultValue" }
        }
        let open = "<\(name)" + attributes.map { attribute($0.name, $0.value, on: name) }.joined() + extra
        // Drawing programs put xml:space on the whole drawing, where it is about the words in it.
        let preserved = keepsSpace
        defer { keepsSpace = preserved }
        if let space = attributes.first(where: { $0.name == "xml:space" })?.value { keepsSpace = space == "preserve" }
        let isPre = name == "pre" || name == "listing" || keepsSpace && !Self.spaceless.contains(name) || attributes.contains { $0.name.lowercased() == "style" && ($0.value ?? "").contains(/white-space:\s*(?:pre|break)/) }
        if isPre { return [pad + tight(name, open, children)] }
        children = Self.tidied(children, in: name)
        guard !children.isEmpty else { return [pad + open + " />"] }
        if let line = inline(children) { return [pad + open + ">" + line + "</\(name)>"] }
        return [pad + open + ">"] + lines(children, level: level + 1) + [pad + "</\(name)>"]
    }

    /// Words and the tags among them on one line, so that the space between them is the space that is drawn. Nil where lines are better.
    private mutating func inline(_ nodes: [JSXNode]) -> String? {
        guard nodes.contains(where: { if case .text(let t) = $0 { return t != " " }; return false }), nodes.allSatisfy({ $0.element.map { !Self.blocks.contains($0.name) || $0.name == "br" } ?? true }) else { return nil }
        let before = warnings
        var out = ""
        for n in nodes {
            switch n {
            case .text(let t): out += Self.text(t)
            case .comment(let c): out += Self.comment(c)
            case .element(let name, let attributes, let children):
                let inner = element(name, attributes, children, level: 0)
                guard inner.count == 1, nodes.count == 1 || out.count + inner[0].count < 160 else { warnings = before; return nil }
                out += inner[0]
            }
        }
        return out
    }

    /// Everything as it is, for <pre>.
    private mutating func tight(_ name: String, _ open: String, _ children: [JSXNode]) -> String {
        guard !children.isEmpty else { return open + " />" }
        var out = open + ">"
        for c in children {
            switch c {
            case .text(let t): out += t.contains(where: { "\n\t".contains($0) }) || t.contains("  ") || t.hasPrefix(" ") || t.hasSuffix(" ") ? "{\(Self.literal(t))}" : Self.text(t)
            case .comment(let t): out += Self.comment(t)
            case .element(let n, let a, let inner): out += tight(n, "<\(n)" + a.map { attribute($0.name, $0.value, on: n) }.joined(), inner)
            }
        }
        return out + "</\(name)>"
    }

    private mutating func attribute(_ name: String, _ value: String?, on element: String) -> String {
        if name == "{...props}" { return " " + name }
        let low = name.lowercased(), isCustom = element.contains("-")
        if low == "style" { return " style={{\(style(value ?? ""))}}" }
        if low.hasPrefix("on"), let event = Self.events[low], !isCustom {
            let code = value ?? ""
            guard let context = JSContext(), context.evaluateScript("(function (event) {\n\(code)\n})")?.isUndefined == false, context.exception == nil else { warn("\(name) is left out, as its code cannot be read: \(code)"); return "" }
            if code.contains(/\bthis\b/) { warn("In React, “this” in \(event) is not the element. Use event.currentTarget") }
            if code.contains(/\breturn\s+false\b/) { warn("In React, “return false” in \(event) stops nothing. Use event.preventDefault()") }
            return " \(event)={(event) => { \(code.trimmed())\(code.contains("//") ? "\n" : " ")}}"
        }
        var key = low.hasPrefix("data-") || low.hasPrefix("aria-") || isCustom ? low : Self.attributes[low] ?? (["defaultValue"].contains(name) ? name : low)
        if low == "checked", element == "input" { return " defaultChecked" }
        if low.hasPrefix("xmlns:"), low != "xmlns:xlink" { return "" }
        guard key.wholeMatch(of: /[A-Za-z_$][\w$-]*(?::[A-Za-z_$][\w$-]*)?/) != nil else {
            warn("\(name) is left out: JSX has no attribute of that name")
            return ""
        }
        if key == "defaultchecked" { key = "defaultChecked" }
        if Self.switches.contains(low), !isCustom, value == nil || value == "" || value?.lowercased() == low || low != "hidden" && low != "download" { return " \(key)" }
        if Self.numbers.contains(low), let n = value.flatMap({ Int($0) }), String(n) == value { return " \(key)={\(n)}" }
        return " \(key)=\(Self.attribute(value ?? ""))"
    }
}
