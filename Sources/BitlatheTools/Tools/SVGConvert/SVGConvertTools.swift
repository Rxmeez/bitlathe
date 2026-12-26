import Foundation
import BitlatheCore

public struct SVGToCSSTool: DevTool {
    public static let id = "svg.to-css"
    public static let name = "SVG → CSS"
    public static let summary = "Turn SVG into a CSS data URI, background-image or Base64"
    public static let category = ToolCategory.convert
    public static let symbol = "square.on.circle"
    public static let keywords = ["svg", "css", "data uri", "background", "base64", "icon", "convert"]
    public static let io = ToolIO.text(.xml, .css)
    public static let samples = [ToolSample("Icon", "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"#333\" stroke-width=\"2\"><circle cx=\"12\" cy=\"12\" r=\"9\"/><path d=\"M8 12l3 3 5-6\"/></svg>")]
    public static let optionFields: [OptionField] = [
        .segmented("encoding", "Encoding", [.init("url", "URL-encoded"), .init("base64", "Base64")], default: "url"),
        .segmented("output", "Convert to", [.init("background", "background-image"), .init("uri", "Data URI only"), .init("mask", "mask-image")], default: "background"),
        .text("selector", "Selector", placeholder: ".icon", default: ".icon", visibleWhen: ("output", ["background", "mask"])),
    ]
    public struct Options: ToolOptions {
        public var encoding = "url"
        public var output = "background"
        public var selector = ".icon"
        public init() {}
    }
    public init() {}
    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        var svg = input.text.trimmed()
        guard svg.contains("<svg") else { throw ToolError("This is not an SVG", hint: "Paste markup that starts with <svg") }
        if !svg.contains("xmlns=") { svg = svg.replacingOccurrences(of: "<svg", with: "<svg xmlns=\"http://www.w3.org/2000/svg\"") }
        svg = svg.replacingOccurrences(of: "<!--[\\s\\S]*?-->", with: "", options: .regularExpression)
        // Space in a <text> is drawn, and a style sheet may need the end of its lines.
        svg = XMLLayout.write(svg, indent: nil, declaration: false)
        let uri: String
        if options.encoding == "base64" {
            uri = "data:image/svg+xml;base64," + Data(svg.utf8).base64EncodedString()
        } else {
            // 'Single' quotes are shorter in a URL, but not where the drawing has some of its own: font-family="'Inter'".
            var s = svg.contains("'") ? svg : svg.replacingOccurrences(of: "\"", with: "'")
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: " -_.~!*'();:@&=+$,/?[]")
            s = s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
            s = s.replacingOccurrences(of: " ", with: "%20")
            uri = "data:image/svg+xml," + s
        }
        let selector = options.selector.isEmpty ? ".icon" : options.selector
        let meta = [MetaRow("SVG size", ByteFormatter.string(svg.utf8.count)), MetaRow("URI size", ByteFormatter.string(uri.utf8.count))]
        switch options.output {
        case "uri": return ToolOutput(text: uri, language: .plain, metadata: meta)
        case "mask":
            return ToolOutput(text: "\(selector) {\n  -webkit-mask-image: url(\"\(uri)\");\n  mask-image: url(\"\(uri)\");\n  mask-size: contain;\n  mask-repeat: no-repeat;\n  background-color: currentColor;\n}", language: .css, metadata: meta)
        default:
            return ToolOutput(text: "\(selector) {\n  background-image: url(\"\(uri)\");\n  background-repeat: no-repeat;\n  background-size: contain;\n}", language: .css, metadata: meta)
        }
    }
    public static func detect(_ s: String) -> DetectionScore? {
        s.hasPrefix("<svg") || (s.hasPrefix("<?xml") && s.contains("<svg")) ? DetectionScore(0.88, "SVG markup") : nil
    }
}

public struct SVGToCodeTool: DevTool {
    public static let id = "svg.to-code"
    public static let name = "SVG → SwiftUI / React"
    public static let summary = "Convert SVG paths to a SwiftUI Shape or a React component"
    public static let category = ToolCategory.convert
    public static let symbol = "scribble.variable"
    public static let keywords = ["svg", "swiftui", "path", "shape", "react", "component", "convert"]
    public static let io = ToolIO.text(.xml, .swift)
    public static let samples = [ToolSample("Check icon", "<svg viewBox=\"0 0 24 24\"><path d=\"M4 12 L9 17 L20 6\" stroke=\"black\" fill=\"none\"/><rect x=\"2\" y=\"2\" width=\"20\" height=\"20\" rx=\"4\"/><circle cx=\"12\" cy=\"12\" r=\"3\"/></svg>")]
    public static let optionFields: [OptionField] = [
        .segmented("target", "Target", [.init("swiftui", "SwiftUI Shape"), .init("react", "React")], default: "swiftui"),
        .text("name", "Name", placeholder: "IconShape", default: "IconShape"),
        .toggle("typescript", "TypeScript", visibleWhen: ("target", ["react"])),
    ]
    public struct Options: ToolOptions {
        public var target = "swiftui"
        public var name = "IconShape"
        public var typescript = false
        public init() {}
    }
    public init() {}

    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text.trimmed()
        guard text.contains("<svg") else { throw ToolError("This is not an SVG") }
        let doc: XMLDocument
        do { doc = try XMLDocument(xmlString: text, options: []) } catch { throw XMLFormatTool.translate(error, text: text) }
        guard let root = doc.rootElement() else { throw ToolError("No <svg> root") }
        let name = options.name.isEmpty ? "IconShape" : options.name
        if options.target == "react" {
            var out = ""
            Self.renderReact(root, into: &out, level: 2)
            let sig = options.typescript ? "export function \(name)(props: React.SVGProps<SVGSVGElement>) {" : "export function \(name)(props) {"
            let body = out.trimmingCharacters(in: .newlines)
            let code = "\(sig)\n  return (\n\(body.replacingOccurrences(of: "<svg", with: "<svg {...props}"))\n  );\n}"
            return ToolOutput(text: code, language: options.typescript ? .typescript : .javascript)
        }
        // SwiftUI
        var pen = SwiftPen(root)
        pen.draw(root, SVGTransform(e: -pen.box.minX, f: -pen.box.minY))
        let body = pen.lines.isEmpty ? "        // No drawable elements found" : pen.lines.joined(separator: "\n")
        let vw = Self.num(pen.box.width), vh = Self.num(pen.box.height)
        let code = """
        import SwiftUI

        /// Generated from SVG (viewBox \(vw) × \(vh)). Scales to the proposed rect.
        struct \(name): Shape {
            func path(in rect: CGRect) -> Path {
                let sx = rect.width / \(vw)
                let sy = rect.height / \(vh)
                var p = Path()
        \(body)
                return p.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: sx, y: sy))
            }
        }

        #Preview {
            \(name)()
                .\(pen.isFilled ? pen.usesEvenOdd ? "fill(.primary, style: FillStyle(eoFill: true))" : "fill(.primary)" : "stroke(.primary, lineWidth: 2)")
                .frame(width: 96, height: 96)
                .padding()
        }
        """
        return ToolOutput(text: code, language: .swift, metadata: [MetaRow("Elements", "\(pen.count)")], warnings: pen.warnings)
    }

    static func num(_ d: Double) -> String { SVGPath.text(d, decimals: 3, significant: 4) }

    /// Writes what an SVG draws as calls on a SwiftUI `Path`.
    private struct SwiftPen {
        let root: XMLElement
        let box: CGRect
        var lines: [String] = []
        var count = 0
        var isFilled = false
        var usesEvenOdd = false
        var warnings: [String] = []
        private var depth = 0
        private var fillSeen: String?

        init(_ root: XMLElement) {
            self.root = root
            let n = SVGPath.numbers(root.attribute(forName: "viewBox")?.stringValue ?? "") ?? []
            func side(_ name: String) -> Double? { root.attribute(forName: name)?.stringValue.flatMap { $0.hasSuffix("%") ? nil : Double($0.prefix { $0.isNumber || $0 == "." }) } }
            box = n.count == 4 && n[2] > 0 && n[3] > 0 ? CGRect(x: n[0], y: n[1], width: n[2], height: n[3]) : CGRect(x: 0, y: 0, width: side("width") ?? 24, height: side("height") ?? 24)
        }

        private mutating func warn(_ s: String) { if !warnings.contains(s) { warnings.append(s) } }

        /// A length, with the unit it may have. A percentage is of the drawing's width, height or diagonal.
        private func length(_ el: XMLElement, _ name: String) -> Double? {
            guard let v = el.attribute(forName: name)?.stringValue?.trimmed(), let m = v.wholeMatch(of: /([-+]?[\d.]+(?:[eE][-+]?\d+)?)\s*(px|%|in|cm|mm|pt|pc)?/), let n = Double(m.1) else { return nil }
            switch m.2 {
            case "%": return n / 100 * (["x", "cx", "width", "rx", "x1", "x2"].contains(name) ? box.width : ["y", "cy", "height", "ry", "y1", "y2"].contains(name) ? box.height : hypot(box.width, box.height) / 2.squareRoot())
            case "in": return n * 96
            case "cm": return n * 96 / 2.54
            case "mm": return n * 96 / 25.4
            case "pt": return n * 96 / 72
            case "pc": return n * 16
            default: return n
            }
        }

        /// `fill` and the like, from the element's style or attribute, or from what it is in.
        private func property(_ el: XMLElement, _ name: String) -> String? {
            var at: XMLNode? = el
            while let e = at as? XMLElement {
                for d in (e.attribute(forName: "style")?.stringValue ?? "").split(separator: ";") {
                    let kv = d.split(separator: ":", maxSplits: 1).map { $0.trimmed() }
                    if kv.count == 2, kv[0] == name { return kv[1] }
                }
                if let v = e.attribute(forName: name)?.stringValue { return v }
                at = e.parent
            }
            return nil
        }

        mutating func draw(_ el: XMLElement, _ outer: SVGTransform) {
            let tag = el.localName ?? el.name ?? ""
            func num(_ d: Double) -> String { SVGToCodeTool.num(d) }
            switch tag {
            // Drawn only where something refers to them.
            case "defs", "symbol", "clipPath", "mask", "pattern", "marker", "linearGradient", "radialGradient", "filter", "title", "desc", "metadata", "style", "script", "namedview": return
            case "text", "image", "foreignObject": return warn("<\(tag)> is left out: a Shape holds only outlines")
            default: break
            }
            let own = el.attribute(forName: "display")?.stringValue ?? (el.attribute(forName: "style")?.stringValue ?? "").firstMatch(of: /display:\s*(\w+)/).map { String($0.1) }
            if own == "none" { return }
            for name in ["clip-path", "mask"] where (el.attribute(forName: name)?.stringValue ?? "none") != "none" { warn("\(name) is left out") }
            var here = outer
            if let t = el.attribute(forName: "transform")?.stringValue, !t.trimmed().isEmpty {
                if let steps = SVGTransform.steps(t) { here = outer.after(SVGTransform(steps)) } else { warn("transform=\"\(t)\" could not be read and is left out") }
            }
            var calls: [String] = []
            func value(_ n: String) -> Double { length(el, n) ?? 0 }
            func point(_ x: Double, _ y: Double) -> String { "CGPoint(x: \(num(x)), y: \(num(y)))" }
            func frame(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> String { "CGRect(x: \(num(x)), y: \(num(y)), width: \(num(w)), height: \(num(h)))" }
            switch tag {
            case "path":
                let path = SVGPath(el.attribute(forName: "d")?.stringValue ?? "")
                if !path.isWhole { warn("A path has something in it that is not path data. It stops there, as in a browser") }
                calls = path.swiftUI()
            case "rect":
                let w = value("width"), h = value("height"), rx = length(el, "rx"), ry = length(el, "ry")
                let cx = min(rx ?? ry ?? 0, w / 2), cy = min(ry ?? rx ?? 0, h / 2)
                guard w > 0, h > 0 else { return }
                calls = [cx > 0 && cy > 0 ? "p.addRoundedRect(in: \(frame(value("x"), value("y"), w, h)), cornerSize: CGSize(width: \(num(cx)), height: \(num(cy))), style: .circular)" : "p.addRect(\(frame(value("x"), value("y"), w, h)))"]
            case "circle", "ellipse":
                let rx = tag == "circle" ? value("r") : length(el, "rx") ?? value("ry"), ry = tag == "circle" ? rx : length(el, "ry") ?? rx
                guard rx > 0, ry > 0 else { return }
                calls = ["p.addEllipse(in: \(frame(value("cx") - rx, value("cy") - ry, rx * 2, ry * 2)))"]
            case "line": calls = ["p.move(to: \(point(value("x1"), value("y1"))))", "p.addLine(to: \(point(value("x2"), value("y2"))))"]
            case "polyline", "polygon":
                let n = SVGPath.numbers(el.attribute(forName: "points")?.stringValue ?? "") ?? []
                for i in stride(from: 0, to: n.count - 1, by: 2) { calls.append((i == 0 ? "p.move" : "p.addLine") + "(to: \(point(n[i], n[i + 1])))") }
                if tag == "polygon", !calls.isEmpty { calls.append("p.closeSubpath()") }
            case "use":
                let id = (el.attribute(forName: "href") ?? el.attribute(forName: "xlink:href"))?.stringValue?.removingPrefix("#") ?? ""
                guard depth < 8, let target = Self.find(id, in: root) else { return warn("<use> refers to “\(id)”, which is not here") }
                let moved = here.after(SVGTransform(e: value("x"), f: value("y")))
                depth += 1
                if ["symbol", "svg"].contains(target.localName) {
                    if target.attribute(forName: "viewBox") != nil { warn("A symbol is drawn at its own size, whatever <use> says") }
                    for case let c as XMLElement in target.children ?? [] { draw(c, moved) }
                } else { draw(target, moved) }
                depth -= 1
                return
            default:
                for case let c as XMLElement in el.children ?? [] { draw(c, here) }
                return
            }
            guard !calls.isEmpty else { return }
            count += 1
            let fill = property(el, "fill"), rule = property(el, "fill-rule")
            if fill != "none", tag != "line" {
                if let known = fillSeen, known != fill ?? "black" { warn("Its parts have different colours, and a Shape has one") }
                fillSeen = fill ?? "black"
                isFilled = true
                if rule == "evenodd" { usesEvenOdd = true; warn("Fill it with FillStyle(eoFill: true), as fill-rule=\"evenodd\" says") }
            }
            lines.append("        // \(tag)")
            if here.isIdentity { lines += calls.map { "        " + $0 }; return }
            let t = here
            func factor(_ v: Double) -> String { SVGPath.text(abs(v) < t.zoom * 1e-9 ? 0 : v, decimals: 0, significant: 7) }
            lines.append("        p.addPath(Path { p in")
            lines += calls.map { "            " + $0 }
            lines.append("        }, transform: CGAffineTransform(a: \(factor(t.a)), b: \(factor(t.b)), c: \(factor(t.c)), d: \(factor(t.d)), tx: \(num(t.e)), ty: \(num(t.f))))")
        }

        private static func find(_ id: String, in el: XMLElement) -> XMLElement? {
            if el.attribute(forName: "id")?.stringValue == id { return el }
            for case let c as XMLElement in el.children ?? [] { if let found = find(id, in: c) { return found } }
            return nil
        }
    }

    static func renderReact(_ el: XMLElement, into out: inout String, level: Int) {
        let pad = String(repeating: "  ", count: level)
        var attrs = ""
        for a in el.attributes ?? [] {
            let raw = a.name ?? ""
            if raw.hasPrefix("xmlns:") { continue }
            let name = HTMLToJSXTool.attributeMap[raw.lowercased()] ?? (raw.contains("-") ? TypeModel.camel(raw) : raw)
            if raw == "style" { attrs += " style={{\(HTMLToJSXTool.styleObject(a.stringValue ?? ""))}}"; continue }
            attrs += " \(name)=\"\(a.stringValue ?? "")\""
        }
        let children = (el.children ?? []).compactMap { $0 as? XMLElement }
        if children.isEmpty {
            if let t = el.stringValue?.trimmed(), !t.isEmpty { out += "\(pad)<\(el.name ?? "g")\(attrs)>\(t)</\(el.name ?? "g")>\n" }
            else { out += "\(pad)<\(el.name ?? "g")\(attrs) />\n" }
            return
        }
        out += "\(pad)<\(el.name ?? "g")\(attrs)>\n"
        for c in children { renderReact(c, into: &out, level: level + 1) }
        out += "\(pad)</\(el.name ?? "g")>\n"
    }

    public static func detect(_ s: String) -> DetectionScore? {
        s.hasPrefix("<svg") && s.contains("<path") ? DetectionScore(0.6, "SVG with paths") : nil
    }
}

extension SVGPath {
    /// The path as calls on a SwiftUI `Path`: absolute coordinates, arcs as Bézier curves.
    func swiftUI() -> [String] {
        var out: [String] = []
        var x = 0.0, y = 0.0, startX = 0.0, startY = 0.0, controlX = 0.0, controlY = 0.0
        var before: Character = " "
        func pt(_ px: Double, _ py: Double) -> String { "CGPoint(x: \(SVGToCodeTool.num(px)), y: \(SVGToCodeTool.num(py)))" }
        for c in commands {
            let n = c.numbers, dx = c.isRelative ? x : 0, dy = c.isRelative ? y : 0
            // The mirror image of the last control point, for S and T after a curve of their kind.
            let smooth = c.kind == "S" ? "CS".contains(before) : "QT".contains(before)
            let mirrorX = smooth ? 2 * x - controlX : x, mirrorY = smooth ? 2 * y - controlY : y
            switch c.kind {
            case "M":
                (x, y) = (dx + n[0], dy + n[1])
                (startX, startY) = (x, y)
                out.append("p.move(to: \(pt(x, y)))")
            case "L", "H", "V":
                (x, y) = c.kind == "H" ? (dx + n[0], y) : c.kind == "V" ? (x, dy + n[0]) : (dx + n[0], dy + n[1])
                out.append("p.addLine(to: \(pt(x, y)))")
            case "C", "S":
                let first = c.kind == "C" ? (dx + n[0], dy + n[1]) : (mirrorX, mirrorY), at = c.kind == "C" ? 2 : 0
                (controlX, controlY) = (dx + n[at], dy + n[at + 1])
                (x, y) = (dx + n[at + 2], dy + n[at + 3])
                out.append("p.addCurve(to: \(pt(x, y)), control1: \(pt(first.0, first.1)), control2: \(pt(controlX, controlY)))")
            case "Q", "T":
                (controlX, controlY) = c.kind == "Q" ? (dx + n[0], dy + n[1]) : (mirrorX, mirrorY)
                (x, y) = (dx + n[n.count - 2], dy + n[n.count - 1])
                out.append("p.addQuadCurve(to: \(pt(x, y)), control: \(pt(controlX, controlY)))")
            case "A":
                let end = (dx + n[5], dy + n[6])
                if n[0] == 0 || n[1] == 0 { out.append("p.addLine(to: \(pt(end.0, end.1)))") } else if end != (x, y) {
                    for s in Self.arcToBeziers(x0: x, y0: y, rx: n[0], ry: n[1], rotation: n[2], largeArc: n[3] != 0, sweep: n[4] != 0, x: end.0, y: end.1) {
                        out.append("p.addCurve(to: \(pt(s.4, s.5)), control1: \(pt(s.0, s.1)), control2: \(pt(s.2, s.3)))")
                    }
                }
                (x, y) = end
            default:
                out.append("p.closeSubpath()")
                (x, y) = (startX, startY)
            }
            before = c.kind
        }
        return out
    }

    /// Standard SVG arc → cubic Bézier conversion (W3C implementation notes F.6.5).
    static func arcToBeziers(x0: Double, y0: Double, rx: Double, ry: Double, rotation: Double, largeArc: Bool, sweep: Bool, x: Double, y: Double) -> [(Double, Double, Double, Double, Double, Double)] {
        var rx = abs(rx), ry = abs(ry)
        let phi = rotation * .pi / 180
        let cosPhi = cos(phi), sinPhi = sin(phi)
        let dx = (x0 - x) / 2, dy = (y0 - y) / 2
        let x1p = cosPhi * dx + sinPhi * dy
        let y1p = -sinPhi * dx + cosPhi * dy
        let lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry)
        if lambda > 1 { rx *= sqrt(lambda); ry *= sqrt(lambda) }
        let sign: Double = largeArc == sweep ? -1 : 1
        var num = rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p
        if num < 0 { num = 0 }
        let coef = sign * sqrt(num / (rx * rx * y1p * y1p + ry * ry * x1p * x1p))
        let cxp = coef * (rx * y1p / ry)
        let cyp = coef * -(ry * x1p / rx)
        let cx = cosPhi * cxp - sinPhi * cyp + (x0 + x) / 2
        let cy = sinPhi * cxp + cosPhi * cyp + (y0 + y) / 2
        func angle(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            let dot = ux * vx + uy * vy
            let len = sqrt(ux * ux + uy * uy) * sqrt(vx * vx + vy * vy)
            var a = acos(max(-1, min(1, dot / len)))
            if ux * vy - uy * vx < 0 { a = -a }
            return a
        }
        let theta1 = angle(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry)
        var delta = angle((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry)
        if !sweep && delta > 0 { delta -= 2 * .pi }
        if sweep && delta < 0 { delta += 2 * .pi }
        let segments = Int(ceil(abs(delta) / (.pi / 2)))
        let step = delta / Double(segments)
        var result: [(Double, Double, Double, Double, Double, Double)] = []
        var t = theta1
        for _ in 0..<segments {
            let t2 = t + step
            let alpha = sin(step) * (sqrt(4 + 3 * pow(tan(step / 2), 2)) - 1) / 3
            func point(_ a: Double) -> (Double, Double) {
                let ex = cosPhi * rx * cos(a) - sinPhi * ry * sin(a) + cx
                let ey = sinPhi * rx * cos(a) + cosPhi * ry * sin(a) + cy
                return (ex, ey)
            }
            func deriv(_ a: Double) -> (Double, Double) {
                (-cosPhi * rx * sin(a) - sinPhi * ry * cos(a), -sinPhi * rx * sin(a) + cosPhi * ry * cos(a))
            }
            let p1 = point(t), p2 = point(t2), d1 = deriv(t), d2 = deriv(t2)
            result.append((p1.0 + alpha * d1.0, p1.1 + alpha * d1.1, p2.0 - alpha * d2.0, p2.1 - alpha * d2.1, p2.0, p2.1))
            t = t2
        }
        return result
    }
}
