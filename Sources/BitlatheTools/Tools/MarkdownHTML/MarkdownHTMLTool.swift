import Foundation
import BitlatheCore

public struct MarkdownHTMLTool: DevTool {
    public static let id = "convert.markdown-html"
    public static let name = "Markdown ⇄ HTML"
    public static let summary = "Render GitHub-flavoured Markdown to HTML, or turn HTML back into Markdown"
    public static let category = ToolCategory.convert
    public static let symbol = "text.badge.checkmark"
    public static let keywords = ["markdown", "md", "html", "gfm", "convert", "render"]
    public static let io = ToolIO.text(.markdown, .html)
    public static let samples = [ToolSample("Markdown", "# Bitlathe\n\nA **native** toolbox.\n\n- [x] Fast\n- [ ] Cloud\n\n| Tool | Status |\n|------|--------|\n| JSON | ✅ |\n\n```swift\nlet x = 1\n```"),
                                 ToolSample("HTML", "<h2>Title</h2><p>Some <em>emphasis</em> and a <a href=\"https://example.com\">link</a>.</p><ul><li>one</li><li>two</li></ul><pre><code>let x = 1</code></pre>", options: ["direction": .string("html2md")])]
    public static let optionFields: [OptionField] = [
        .segmented("direction", "Direction", [.init("auto", "Auto"), .init("md2html", "Markdown → HTML"), .init("html2md", "HTML → Markdown")], default: "auto"),
        .toggle("fullDocument", "Full document", help: "Wrap in <html> with basic styles", visibleWhen: ("direction", ["auto", "md2html"])),
    ]
    public struct Options: ToolOptions {
        public var direction = "auto"
        public var fullDocument = false
        public init() {}
    }
    public init() {}

    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text
        guard !text.trimmed().isEmpty else { throw ToolError.emptyInput }
        let toHTML: Bool = switch options.direction {
        case "md2html": true
        case "html2md": false
        default: !(text.trimmed().hasPrefix("<") && text.contains("</"))
        }
        if toHTML {
            var html = try await Markdown.render(text)
            if options.fullDocument { html = Markdown.wrapDocument(html) }
            return ToolOutput(text: html, language: .html)
        }
        return ToolOutput(text: HTMLToMarkdown.convert(text), language: .markdown)
    }

    public static func detect(_ s: String) -> DetectionScore? {
        guard s.contains("\n"), !s.hasPrefix("<"), !s.hasPrefix("{") else { return nil }
        func has(_ p: String) -> Bool { s.range(of: p, options: .regularExpression) != nil }
        let fenced = s.contains("```"), language = Detect.otherLanguage(s)
        // "# note" is a comment in Python, shell and YAML; a heading has a blank line after it or company.
        if language != nil, !fenced, !has("(?m)^#{2,6} \\S") { return nil }
        var hits = 0
        let headings = s.prefix(64 * 1024).matches(of: /(?m)^#{1,6} \S/).count
        if headings >= 2 || has("(?m)^#{2,6} \\S|^# [^\\n]+\\n[ \\t]*\\n") { hits += 2 } else if headings == 1 { hits += 1 }
        if has("(?m)^[ \\t]*[-*+] \\[[ xX]\\] ") { hits += 2 } else if has("(?m)^[ \\t]*[-*+] ") { hits += 1 }
        if has("\\*\\*[^*\\n]+\\*\\*|`[^`\\n]+`") { hits += 1 }
        if has("\\[[^\\]\\n]+\\]\\([^)\\n]+\\)") { hits += 1 }
        if fenced { hits += 2 }
        if has("(?m)^[ \\t]*\\|?[ \\t]*:?-{3,}:?[ \\t]*\\|[ \\t|:-]*$") { hits += s.hasPrefix("|") ? 3 : 2 }
        if s.hasPrefix("---\n"), has("(?m)\\A---\\n[^\\n]*:[\\s\\S]*?\\n---\\n\\s*[^\\s]"), headings > 0 { hits += 3 }           // front matter, then a page
        return hits >= 2 ? DetectionScore([2: 0.65, 3: 0.75][hits] ?? 0.82, "Markdown") : nil
    }
}

public enum Markdown {
    /// GitHub-flavoured Markdown → HTML via the bundled `marked`.
    public static func render(_ md: String) async throws -> String {
        try await JSRuntime.shared.evaluate("""
        marked.use({ gfm: true, breaks: false });
        return marked.parse(__source);
        """, in: JSBundles.marked, arguments: ["__source": md])
    }

    public static func wrapDocument(_ body: String, title: String = "Document") -> String {
        """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(title)</title>
        <style>
          body { font: 16px/1.6 -apple-system, BlinkMacSystemFont, "Segoe UI", Helvetica, Arial, sans-serif; max-width: 760px; margin: 2rem auto; padding: 0 1rem; color: #1d1d1f; }
          pre { background: #f5f5f7; padding: 1rem; border-radius: 8px; overflow-x: auto; }
          code { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 0.9em; }
          table { border-collapse: collapse; } th, td { border: 1px solid #ddd; padding: 0.4rem 0.8rem; }
          blockquote { border-left: 4px solid #ddd; margin: 0; padding-left: 1rem; color: #555; }
          @media (prefers-color-scheme: dark) { body { background: #1e1e1e; color: #e6e6e6; } pre { background: #2a2a2a; } th, td { border-color: #444; } }
        </style>
        </head>
        <body>
        \(body)
        </body>
        </html>
        """
    }
}
