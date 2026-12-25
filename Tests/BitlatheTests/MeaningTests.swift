import Foundation
import XCTest
import BitlatheCore
@testable import BitlatheTools

/// A formatter or minifier must never change what the text means. The right values come from the programs that read these
/// languages (Ruby's ERB, Node, a browser's rules for space, SQLite, xmllint), run by hand against the same inputs.
final class MeaningTests: XCTestCase {
    private func code(_ s: String) -> [String] {
        s.matches(of: /<%[\s\S]*?%>|<\?[\s\S]*?\?>|\{\{[\s\S]*?\}\}|\{%[\s\S]*?%\}/).map { String($0.output) }
    }

    // MARK: Templates

    func testERBKeepsItsLastTag() async throws {
        let out = try await T.text(ERBFormatTool.self, "<% if x %><p><%= a %></p><% end %><%= footer %>")
        XCTAssertEqual(out.trimmed(), "<% if x %>\n<p><%= a %></p>\n<% end %><%= footer %>")
    }

    func testEveryTagOfATemplateComesBackInOrder() async throws {
        let parts = [
            "<%= a %>", "<%= footer %>", "<% if x > 1 %>", "<% else %>", "<% end %>", "<%# a \"note' %>", "<%- if y -%>\n", "<%= b -%>\n  c", "word ", " ", "\n", "<%% x %>",
            "<p class=\"a <%= b %>\"><%= c %></p>", "<a href='<%= url(\"x\") %>' <%= attrs %>>go</a>", "<option<%= ' selected' if s %>>o</option>", "<h<%= n %>>t</h<%= n %>>",
            "<div <% if x %>class=\"a\"<% end %>><b><%= x %></b></div>", "<script>var a = '<%= raw j %>', b = (<%= c %>) * 2; <% if d %>go()<% end %></script>",
            "<style>.a { width: <%= w %>px }</style>", "<textarea>\n <%= t %>\n</textarea>", "<pre> <%= t %>\n  x</pre>", "<!-- <%= z %> -->", "<%= items.map { |i|\n  i * 2\n}.join %>",
            "<%= form_for @a do |f| %><%= f.label :x %>", "<input value=<%= v %>>", "code1xz erb2",
        ]
        var state: UInt64 = 7
        func next(_ n: Int) -> Int { state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return Int((state >> 33) % UInt64(n)) }
        for _ in 0..<150 {
            let source = (0...next(9)).map { _ in parts[next(parts.count)] }.joined()
            guard !source.trimmed().isEmpty else { continue }
            let out = try await T.text(ERBFormatTool.self, source)
            XCTAssertEqual(code(out), code(source), source)
        }
    }

    func testTemplatesThatOpenMoreThanTheyClose() async throws {
        // Closing the first <div> at the end would put a second </div> on the page.
        let branches = "<% if a %>\n<div class=\"x\">\n<% else %>\n<div class=\"y\">\n<% end %>\nhi</div>"
        let out = try await T.text(ERBFormatTool.self, branches)
        XCTAssertEqual(out.components(separatedBy: "</div>").count, 2, out)
        let header = try await T.text(HTMLFormatTool.self, "<?php $t = 1 ?><html><body class=\"<?= $t ?>\"><div id=\"wrap\"><p>a</p>")
        XCTAssertFalse(header.contains("</div>") || header.contains("</body>"), header)
        let wrong = await T.error(ERBFormatTool.self, "<div>\n<p>\n<%= a %></b></div>")
        XCTAssertEqual(wrong?.line, 3)
        XCTAssertTrue(wrong?.message.contains("</b>") == true, wrong?.message ?? "")
        let open = await T.error(ERBFormatTool.self, "<div>\n<% if x </div>")
        XCTAssertEqual(open?.line, 2)
    }

    func testOtherTemplateLanguagesInHTML() async throws {
        for source in [
            "<?php $a=1; // it's ?>\n<div class=\"<?= $a ?>\"><?php if ($a > 1): ?>x<?php echo '</p> ?>'; ?><?php endif; ?></div>",
            "{% if user %}<p class=\"{{ user.cls|default(\"a b\") }}\">{{ user.name }}</p>{% endif %}<script>var a = {{ data|tojson }};</script>",
            "{{#if x}}<p {{#if y}}class=\"a\"{{/if}}>{{{raw}}} {{  y  }}</p>{{else}}<b>1</b>{{/if}}{{!-- <b> --}}",
        ] {
            let out = try await T.text(HTMLFormatTool.self, source)
            XCTAssertEqual(code(out), code(source), out)
        }
        // The line break ends PHP's comment.
        let blade = try await T.text(HTMLFormatTool.self, "@if ($a > 1)\n<p>{{ $a }}</p>\n@endif\n@php\n// note\n$a = 1;\n@endphp")
        XCTAssertEqual(blade.trimmed(), "@if ($a > 1)\n<p>{{ $a }}</p>\n@endif\n@php\n// note\n$a = 1;\n@endphp")
        let list = try await T.text(HTMLFormatTool.self, "<ul><li>{{ a }}<li>b</ul>")
        XCTAssertEqual(list.trimmed(), "<ul>\n  <li>{{ a }}</li>\n  <li>b</li>\n</ul>")
    }
}
