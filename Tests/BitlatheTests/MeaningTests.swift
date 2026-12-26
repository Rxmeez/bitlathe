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

    // MARK: Minifiers

    private func minified<X: DevTool>(_ tool: X.Type, _ cases: [(String, String)], file: StaticString = #filePath, line: UInt = #line) async throws {
        for (source, right) in cases {
            let out = try await T.text(tool, source, ["mode": .string("minify")])
            XCTAssertEqual(out, right, source, file: file, line: line)
        }
    }

    func testCSSKeepsSpaceThatMeansSomething() async throws {
        try await minified(CSSFormatTool.self, [
            (".card :hover { color : red ; }", ".card :hover{color:red}"),
            (".a > .b + .c ~ .d , e { width: calc( 1px + 2px ) ; margin : 0  auto }", ".a>.b+.c~.d,e{width:calc(1px + 2px);margin:0 auto}"),
            ("@media screen and (min-width: 1px) { .a { margin: calc(100% - (2 * 1em)) } }", "@media screen and (min-width:1px){.a{margin:calc(100% - (2 * 1em))}}"),
            ("a { content: \"a  /* x */ ;}\"; color: red; }", "a{content:\"a  /* x */ ;}\";color:red}"),
            (".\\31 0 a{color:red}.\\26 {color:blue}", ".\\31 0 a{color:red}.\\26 {color:blue}"),
            ("a { margin: 1px/**/2px }", "a{margin:1px/**/2px}"),
            ("a{background:url(data:image/png;base64,AA==) , url(\"a b.png\")}", "a{background:url(data:image/png;base64,AA==),url(\"a b.png\")}"),
            (":root { --x: ; --z: a , b }", ":root{--x: ;--z:a,b}"),
            // A stray ; outside the blocks spoils the rule after it, for the browser too.
            ("a{color:red}; b{color:blue}", "a{color:red};b{color:blue}"),
            (".a { & :hover { color: red } &:hover { color: blue } }", ".a{& :hover{color:red}&:hover{color:blue}}"),
            ("$a: 1px; // it's { a note\n.b { width: $a + 2px; #{$k} :focus { c: d } @include m( $a , 1 ) }", "$a:1px;// it's { a note\n.b{width:$a + 2px;#{$k} :focus{c:d}@include m($a,1)}"),
            ("$a: 1px; // a note\n.b { width: $a + 2px; }", "$a:1px;.b{width:$a + 2px}"),
        ])
    }

    func testHTMLKeepsTheSpaceBetweenWords() async throws {
        try await minified(HTMLFormatTool.self, [
            ("<b>Hello</b> <i>world</i>", "<b>Hello</b> <i>world</i>"),
            ("<p>\n  a  <b> b </b>\n  <!-- c --> d\n</p>\n<p>x</p>", "<p>a <b> b </b> d</p><p>x</p>"),
            ("<a\nhref=\"x\"\n title=\"a  b\n c\" >y</a>", "<a href=\"x\" title=\"a  b\n c\">y</a>"),
            ("<p>a\u{A0} \u{A0}b</p>", "<p>a\u{A0} \u{A0}b</p>"),
            ("<div> <pre>  a\n  b </pre> <textarea>  x\n </textarea> </div>", "<div><pre>  a\n  b </pre><textarea>  x\n </textarea></div>"),
            ("<span style=\"white-space: pre\">a   b</span>  x", "<span style=\"white-space: pre\">a   b</span> x"),
            ("<!--[if !IE]><!--> <p>x</p> <!--<![endif]-->", "<!--[if !IE]><!--><p>x</p><!--<![endif]-->"),
            ("<button>a</button>\n<button>b</button>", "<button>a</button> <button>b</button>"),
            ("<p>x <script>var a = \"  \"</script> y</p>", "<p>x <script>var a = \"  \"</script> y</p>"),
            ("<p><?php echo 1 ?>\nb  <% if a > b %>  c</p>", "<p><?php echo 1 ?>\nb <% if a > b %> c</p>"),
            ("<img src=a>\n<img src=b>", "<img src=a> <img src=b>"),
        ])
    }

    func testJavaScriptMinifiesToTheSameProgram() async throws {
        // Node prints the same for each pair: 'a  /* x */ /[/*]  "/ // y', then 2 2.
        try await minified(JavaScriptFormatTool.self, [
            ("console.log('a  /* x */', /[/*]  \"/, `// y`)", "console.log(\"a  /* x */\",/[/*]  \"/,\"// y\");"),
            ("console.log(1 - -1, 1 + +1)", "console.log(2,2);"),
            ("/*! lic */ // c\nvar x = y\n++x", "/*! lic */\nvar x=y;++x;"),
        ])
    }

    func testSQLKeepsWhatIsQuotedAsEachDatabaseReadsIt() async throws {
        let cases: [(dialect: String, source: String, right: String)] = [
            // SQLite reads all of these alike before and after.
            ("sql", "select b from t where b = 'C:\\' or b = 'x  y'", "select b from t where b = 'C:\\' or b = 'x  y'"),
            ("sql", "select a -- it's\n, b from t where a in ( 1 , 2 )", "select a,b from t where a in (1,2)"),
            ("sql", "select 1 /* a /* b */ + 2", "select 1 + 2"),
            ("sqlite", "select [c  d], `c  d`  from t", "select [c  d],`c  d` from t"),
            ("mysql", "select 'it\\'s   a', 5--3 # why  '\nfrom t", "select 'it\\'s   a',5--3 from t"),
            // Is # a comment here? Its line break stays, so either way it reads the same.
            ("sql", "select 'x' # why\nfrom  t", "select 'x' # why\nfrom t"),
            ("sql", "select 'x' # it's\nfrom  t", "select 'x' from t"),
            ("postgresql", "create function f() returns int as $$\n  -- note\n  select 1\n$$ language sql;\nselect 'foo'\n'bar'", "create function f() returns int as $$\n  -- note\n  select 1\n$$ language sql;select 'foo'\n'bar'"),
            ("tsql", "select  1\nGO\nselect  2", "select 1\nGO\nselect 2"),
            ("plsql", "select q'[it's   -- ok]'  from dual", "select q'[it's   -- ok]' from dual"),
        ]
        for (dialect, source, right) in cases {
            try await AEq(try await T.text(SQLFormatTool.self, source, ["minify": .bool(true), "dialect": .string(dialect)]), right, "\(dialect): \(source)")
        }
    }

    func testXMLKeepsItsText() async throws {
        try await minified(XMLFormatTool.self, [
            ("<a>\n  <b>x</b>\n  <c />\n</a>", "<a><b>x</b><c/></a>"),
            ("<p><b>Hello</b> <i>world</i></p>", "<p><b>Hello</b> <i>world</i></p>"),
            ("<a>\n<b>t</b><![CDATA[ > \n < ]]>\n</a>", "<a>\n<b>t</b><![CDATA[ > \n < ]]>\n</a>"),
            ("<a b=\"1  2&#10;3\">\n<b> </b>\n<c>&#13;</c></a>", "<a b=\"1  2&#10;3\"><b> </b><c>&#13;</c></a>"),
            ("<a xml:space=\"preserve\">\n <b/>\n</a>", "<a xml:space=\"preserve\">\n <b/>\n</a>"),
        ])
        let out = try await T.text(XMLFormatTool.self, "<a b='1&#10;2'><t>  two  <i>words</i> </t><!-- a\n b --><u>&#160;</u></a>", ["declaration": .bool(false)])
        XCTAssertEqual(out, "<a b=\"1&#10;2\">\n  <t>  two  <i>words</i> </t>\n  <!-- a\n b -->\n  <u>&#160;</u>\n</a>")
    }
}
