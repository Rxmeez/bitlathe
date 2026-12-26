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

    // MARK: Drawings

    private func optimised(_ inner: String, box: String = "0 0 24 24", _ options: OptionValues = [:]) async throws -> String {
        let out = try await T.run(SVGOptimizeTool.self, "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"\(box)\">\(inner)</svg>", options)
        let text = out.facets.first?.payload.text ?? ""
        let body = text.firstMatch(of: /<svg[^>]*>([\s\S]*)<\/svg>/).map { String($0.1) } ?? text
        return body
    }

    func testOptimisingKeepsTheDigitsThatCount() async throws {
        // What potrace and font tools write: tiny factors and large numbers.
        try await AEq(try await optimised("<g transform=\"translate(0,64) scale(0.00234,-0.00234)\"><path d=\"M1000 2000L30.004 5z\"/></g>"),
                      "<g transform=\"translate(0,64)scale(0.00234,-0.00234)\"><path d=\"M1000 2000L30 5z\"/></g>")
        try await AEq(try await optimised("<path d=\"M.1234.5678L.9.1z\"/>", box: "0 0 1 1"), "<path d=\"M.123.568L.9.1z\"/>")
        try await AEq(try await optimised("<g transform=\"scale(100)\"><path d=\"M.0123.05L.2.1z\"/></g>"), "<g transform=\"scale(100)\"><path d=\"M.0123.05L.2.1z\"/></g>")
        try await AEq(try await optimised("<circle r=\"0.0042\"/>"), "<circle r=\".0042\"/>")
        try await AEq(try await optimised("<g transform=\"matrix(1 0 0 1 0 0)\"><rect width=\"calc(100% - 2px)\" height=\"2.004px\"/></g>"), "<rect width=\"calc(100% - 2px)\" height=\"2\"/>")
        // A hundred steps of 0.004 are 0.4, not nothing.
        let steps = try await optimised("<path d=\"M0 0" + String(repeating: "l.004 0", count: 100) + "\"/>")
        let path = SVGPath(String(steps.dropFirst(9).dropLast(3)))
        XCTAssertEqual(path.commands.dropFirst().reduce(0) { $0 + $1.numbers[0] }, 0.4, accuracy: 0.0051)
    }

    func testOptimisingKeepsWhatIsDrawn() async throws {
        // A style sheet, a <use> and an inherited value each make a "default" mean something.
        let sheet = "<style>.a{stroke:red}#b{fill:blue}</style><g class=\"a\"><path id=\"b\" stroke=\"none\" d=\"M0 0h9\"/></g>"
        try await AEq(try await optimised(sheet), sheet)
        try await AEq(try await optimised("<path style=\"mix-blend-mode:multiply;fill:red\" d=\"M0 0h9\"/>"), "<path style=\"mix-blend-mode:multiply\" d=\"M0 0h9\" fill=\"red\"/>")
        try await AEq(try await optimised("<path fill=\"rgba(255,0,0,.5)\" d=\"M0 0h9\"/>"), "<path fill=\"rgba(255,0,0,.5)\" d=\"M0 0h9\"/>")
        try await AEq(try await optimised("<text xml:space=\"preserve\">a  <tspan>b</tspan> <tspan>c</tspan></text>"), "<text xml:space=\"preserve\">a  <tspan>b</tspan> <tspan>c</tspan></text>")
    }

    func testSwiftUIShapeFollowsTransforms() async throws {
        func shape(_ inner: String, box: String = "0 0 24 24") async throws -> ToolOutput {
            try await T.run(SVGToCodeTool.self, "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"\(box)\">\(inner)</svg>")
        }
        let turned = try await shape("<g transform=\"translate(12 6)\"><rect x=\"1\" width=\"4\" height=\"2\" transform=\"rotate(90)\"/></g>")
        XCTAssertTrue(turned.text.contains("transform: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 12, ty: 6))"), turned.text)
        let moved = try await shape("<circle cx=\"30\" cy=\"40\" r=\"10.00001\"/>", box: "10 20 40 40")
        XCTAssertTrue(moved.text.contains("CGRect(x: 20, y: 30, width: 20, height: 20)") && moved.text.contains("tx: -10, ty: -20"), moved.text)
        XCTAssertFalse(moved.text.contains(". ") && moved.text.contains("10.,") || moved.text.contains("20.,"), "10. is not Swift")
        let flags = try await shape("<path d=\"M0 0a2 2 0 013.5.5Z5 5\"/><text>x</text>")
        XCTAssertTrue(flags.text.contains("p.addCurve(to: CGPoint(x: 3.5, y: 0.5)"), flags.text)
        XCTAssertEqual(flags.warnings.count, 2, "\(flags.warnings)")
        let used = try await shape("<defs><path id=\"a\" d=\"M0 0h4v4z\"/></defs><use href=\"#a\" x=\"3\" y=\"5\"/>")
        XCTAssertTrue(used.text.contains("tx: 3, ty: 5"), used.text)
        XCTAssertEqual(used.metadata.first?.value, "1", "what is in <defs> is drawn only where it is used")
    }

    func testPathDataIsReadAsTheSpecificationSays() {
        XCTAssertEqual(SVGPath("M1.04.5a8 8 0 01.5.5-1e-1+3 0 1 1 2,2").commands.map(\.numbers), [[1.04, 0.5], [8, 8, 0, 0, 1, 0.5, 0.5], [-0.1, 3, 0, 1, 1, 2, 2]])
        XCTAssertEqual(String(SVGPath("m1 1 2 2 3 3z").commands.map(\.letter)), "mllz")
        XCTAssertFalse(SVGPath("M0 0L5").isWhole)
        XCTAssertFalse(SVGPath("L5 5").isWhole)
    }

    // MARK: Requests
    // The values were taken from what curl 8.7, requests 2.34, axios 1.4 and Node's fetch sent to a local server.

    private func code(_ curl: String, _ target: String) async throws -> ToolOutput { try await T.run(CurlToCodeTool.self, curl, ["target": .string(target)]) }

    func testShellWordsAreReadAsTheShellReadsThem() {
        func words(_ s: String) -> [String] { CurlParser.read(s).words }
        XCTAssertEqual(words(#"a $'x\ny\x41\101\u00e9\'q\'' "\$n \"q\" \n" 'it'\''s' b\ c"#), ["a", "x\nyAAé'q'", #"$n "q" \n"#, "it's", "b c"])
        XCTAssertEqual(words(#"$'\xC3\xA9' $'\ud83d\ude00' ''"#), ["é", "😀", ""])
        XCTAssertEqual(words("curl \\\r\n  https://x.y?a=1&b=2 # note\n  -k"), ["curl", "https://x.y?a=1&b=2", "-k"])
        XCTAssertEqual(CurlParser.read("curl https://x.y 2>/dev/null | jq .").rest, "2>/dev/null | jq .")
        XCTAssertEqual(CurlParser.read(#"curl -H "A: $TOKEN" -d '$no' "https://x/$(id -u)""#).variables, ["$TOKEN", "$(id -u)"])
        XCTAssertEqual(words("curl ^\"https://x.y/^\" ^\n  -d ^\"^{^\\^\"a^\\^\":1^}^\""), ["curl", "https://x.y/", "-d", "{\"a\":1}"])
    }

    func testFilesInAFormAreSentInEveryLanguage() async throws {
        let curl = "curl -F file=@img/photo.png -F 'n=1' https://x.y/up"
        for (target, want) in [("python", #"("file", ("photo.png", open("img/photo.png", "rb"), "image/png"))"#), ("fetch", #"new Blob([await readFile("img/photo.png")], { type: "image/png" }), "photo.png""#), ("axios", "data: form"), ("swift", #"try Data(contentsOf: URL(fileURLWithPath: "img/photo.png"))"#),
                               ("php", "'file' => new CURLFile('img/photo.png', 'image/png', 'photo.png')"), ("http", "< img/photo.png"), ("go", #"os.ReadFile("img/photo.png")"#), ("rust", #"std::fs::read("img/photo.png")?).file_name("photo.png")"#), ("ruby", #"File.open("img/photo.png", "rb"), { filename: "photo.png", content_type: "image/png" }"#)] {
            let out = try await code(curl, target)
            XCTAssertTrue(out.text.contains(want), "\(target): \(out.text)")
            XCTAssertFalse(out.text.contains("@img"), target)
        }
    }

    func testAPasswordIsSentInEveryLanguage() async throws {
        for target in ["swift", "python", "fetch", "axios", "go", "rust", "php", "ruby", "http"] {
            let out = try await code("curl -u user:pa:ss https://x.y", target).text
            XCTAssertTrue(out.contains("pa:ss") || out.contains("dXNlcjpwYTpzcw=="), "\(target): \(out)")
        }
    }

    func testWhatCurlSendsIsWhatTheCodeSends() async throws {
        let get = try CurlParser.parse("curl -G 'https://x.y/q?z=0' -d q=1 --data-urlencode 'a=b c&d'")
        XCTAssertEqual([get.method, get.url, get.body ?? "none"], ["GET", "https://x.y/q?z=0&q=1&a=b+c%26d", "none"])
        XCTAssertEqual(try CurlParser.parse("curl localhost:3000/a").url, "http://localhost:3000/a")
        let joined = try CurlParser.parse("curl -sSLkXPATCH -HA:b -d'x=1' https://x.y")
        XCTAssertEqual([joined.method, joined.header("a") ?? "", joined.body ?? ""], ["PATCH", "b", "x=1"])
        XCTAssertTrue(joined.insecure && joined.followRedirects)
        let form = try CurlParser.parse(#"curl https://x.y -d '{"a":1}'"#)
        XCTAssertEqual(form.contentType, "application/x-www-form-urlencoded", "curl does not look at the text")
        XCTAssertEqual(form.warnings.count, 1)
        let python = try await code(#"curl https://x.y --json '{"a":true,"b":[null,": true"]}'"#, "python").text
        XCTAssertTrue(python.contains("True") && python.contains("None") && python.contains("\": true\""), python)
        let big = try await code("curl https://x.y --json '{\"id\":12345678901234567890}'", "fetch").text
        XCTAssertTrue(big.contains(#"body: "{\"id\":12345678901234567890}""#), "JavaScript would round it: \(big)")
    }

    func testOptionsThatAreNotTranslatedAreNamed() async throws {
        let out = try await code("curl -s --retry 3 --cacert ca.pem -o out.json -k \"https://x.y/$ID\" | jq .", "swift")
        let all = out.warnings.joined(separator: "\n")
        for want in ["--retry 3", "--cacert ca.pem", "-o out.json", "-k", "$ID", "| jq ."] { XCTAssertTrue(all.contains(want), "\(want) in \(all)") }
        let quiet = try await code("curl -sS --compressed https://x.y -H 'A: b'", "swift")
        XCTAssertEqual(quiet.warnings, [])
    }

    func testRequestsInCodeBecomeTheSameRequest() async throws {
        func curl(_ s: String) async throws -> String { try await T.text(CodeToCurlTool.self, s, ["multiline": .bool(false)]) }
        try await AEq(try await curl(#"requests.post("https://x.y", json={"a": True, "b": None, "c": (1, 2)}, params={"q": "a b"}, auth=("u", "p"), timeout=5)"#),
                      #"curl -X POST -m 5 -H 'Content-Type: application/json' -u u:p -d '{"a":true,"b":null,"c":[1,2]}' 'https://x.y?q=a+b'"#)
        try await AEq(try await curl(#"requests.post("https://x.y", data={"a": "b c"}, files={"f": open("a.txt", "rb")})"#), "curl -X POST -F 'a=b c' -F f=@a.txt https://x.y")
        try await AEq(try await curl(#"axios.get("https://x.y", { params: { q: 1, n: null }, headers: { A: "b" } })"#), "curl -H 'A: b' 'https://x.y?q=1'")
        try await AEq(try await curl(#"const data = { a: { b: [1, "}"] } }; await axios.post("https://x.y", data)"#), #"curl -X POST -H 'Content-Type: application/json' -d '{"a":{"b":[1,"}"]}}' https://x.y"#)
        try await AEq(try await curl(#"fetch("https://x.y", { method: "POST", body: "it's" })"#), #"curl -X POST -H 'Content-Type: text/plain;charset=UTF-8' -d 'it'\''s' https://x.y"#)
        try await AEq(try await curl("POST /a HTTP/1.1\r\nHost: localhost:80\r\nX: y\r\n\r\n@a\r\n\r\nb\r\n"), "curl -X POST -H 'X: y' -H 'Content-Type:' --data-raw '@a\r\n\r\nb' http://localhost:80/a")
        let unknown = try await T.run(CodeToCurlTool.self, #"fetch("https://x.y", { headers: { Authorization: `Bearer ${token}` } })"#)
        XCTAssertTrue(unknown.text.contains("Bearer ${token}") && unknown.warnings.first?.contains("${token}") == true, "\(unknown.warnings)")
    }

    // MARK: JSX
    // Checked by drawing with React 19 and comparing the elements, text and form values with the original in WebKit.

    func testJSXDrawsWhatTheHTMLDraws() async throws {
        func jsx(_ html: String) async throws -> String { try await T.text(HTMLToJSXTool.self, html, ["component": .bool(false)]) }
        for (html, want) in [
            ("<p>{x} &lt; &amp;lt; y</p>", #"<p>{"{x} < &lt; y"}</p>"#),
            ("<p>Hi &amp; bye&nbsp;now</p>", "<p>Hi & bye&nbsp;now</p>"),
            ("<p>one <b>two</b> <i>three</i>,\n four<em> five</em></p>", "<p>one <b>two</b> <i>three</i>, four<em> five</em></p>"),
            ("<div><a>x</a> <a>y</a></div>", "<div>\n  <a>x</a>{\" \"}\n  <a>y</a>\n</div>"),
            ("<pre>\na  {b}\n c</pre>", "<pre>{`a  {b}\n c`}</pre>"),
            ("<svg viewbox=\"0 0 1 1\"><lineargradient id=a><stop stop-color=red /></lineargradient></svg>", "<svg viewBox=\"0 0 1 1\">\n  <linearGradient id=\"a\">\n    <stop stopColor=\"red\" />\n  </linearGradient>\n</svg>"),
            ("<style>a > b { c: \"\\201C\" }</style>", #"<style dangerouslySetInnerHTML={{ __html: "a > b { c: \"\\201C\" }" }} />"#),
            ("<textarea>a\n {b}</textarea>", "<textarea defaultValue={`a\n {b}`} />"),
            ("<select><option>a<option selected value=2>b</select>", "<select defaultValue=\"2\">\n  <option>a</option>\n  <option value=\"2\">b</option>\n</select>"),
            ("<input value='a \"b\"' checked type=checkbox>", #"<input value={"a \"b\""} defaultChecked type="checkbox" />"#),
            ("<p style=\"background:url(data:a;b);width:5;line-height:1.5;-ms-flex:1\">x</p>", "<p style={{background: 'url(data:a;b)', width: '5', lineHeight: 1.5, msFlex: '1'}}>x</p>"),
            ("<a onkeydown=\"go('x')\" ondblclick=\"b()\">x</a>", "<a onKeyDown={(event) => { go('x') }} onDoubleClick={(event) => { b() }}>x</a>"),
            ("just {text}", "<>\n  {\"just {text}\"}\n</>"),
            ("<ul><li>a<li>b</ul><!-- */ -->", "<>\n  <ul>\n    <li>a</li>\n    <li>b</li>\n  </ul>\n  {/* * / */}\n</>"),
        ] { try await AEq(try await jsx(html), want) }
        let named = try await T.run(HTMLToJSXTool.self, "<p @click=\"x\" style=\"color:red !important\" onclick=\"return false\">y</p><script>z()</script>")
        XCTAssertEqual(named.warnings.count, 4, "\(named.warnings)")
    }

    func testAnIconInReactKeepsItsWords() async throws {
        let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\"><text>a &lt; {b} <tspan>c</tspan> d</text><svg x=\"1\"/><title>&quot;q&quot;</title></svg>"
        let out = try await T.text(SVGToCodeTool.self, svg, ["target": .string("react")])
        XCTAssertTrue(out.contains(#"<text>{"a < {b}"} <tspan>c</tspan> d</text>"#), out)
        XCTAssertEqual(out.components(separatedBy: "{...props}").count, 2, "only the outer <svg> takes them: \(out)")
    }

    // MARK: SQL

    func testFormattingSQLKeepsNames() async throws {
        func line(_ s: String, _ dialect: String) async throws -> String { try await T.text(SQLFormatTool.self, s, ["dialect": .string(dialect)]).split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        for dialect in ["sql", "mysql", "bigquery", "sqlite"] {
            // GROUPS is another table on MySQL, and a column asked for as `value` has to come back as `value`.
            try await AEq(try await line("select a.name as value, date from groups a where language = 'x' order by date", dialect), "SELECT a.name AS value, date FROM groups a WHERE language = 'x' ORDER BY date", dialect)
        }
        try await AEq(try await line("insert into data (key, value) values (1, null)", "mysql"), "INSERT INTO data (key, value) VALUES (1, NULL)")
    }

    func testStandardSQLIsReadWithTheDatabaseItIsFor() async throws {
        let escaped = try await T.text(SQLFormatTool.self, #"select E'a\nb'"#)
        XCTAssertTrue(escaped.contains(#"E'a\nb'"#), "apart, E would be a column: \(escaped)")
        let body = "$$\n  begin  return 1;\n end; $$"
        let function = try await T.text(SQLFormatTool.self, "create function f() returns int as \(body) language plpgsql")
        XCTAssertTrue(function.contains(body), function)
        for sql in ["select * from t where id = $1", "select a::text, b[1] from t", "select [a b] from [t]", "select `a` from `t`", "select * from {{ ref('x') }} where a = ${A}"] {
            let out = try await T.text(SQLFormatTool.self, sql)
            XCTAssertTrue(out.hasPrefix("SELECT"), out)
        }
    }

    // MARK: PHP
    // The values are what PHP 8 makes of the same text with json_encode, var_export and unserialize.

    func testPHPArraysAreReadAsPHPReadsThem() async throws {
        func json(_ php: String) async throws -> String { try await T.text(PHPArrayJSONTool.self, php, ["direction": .string("php2json")]).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.joined() }
        for (php, want) in [
            ("array (\n  0 => 'a',\n  1 => \n  array (\n  ),\n)", #"["a",[]]"#), // var_export
            ("return [\n  'a' => 0x1F, 'b' => 017, 'c' => .5, 'd' => 1_000, 'e' => -5,\n];", #"{"a": 31,"b": 15,"c": 0.5,"d": 1000,"e": -5}"#),
            (#"["\x41\u{e9}\$x\e" => 'it\'s \n', 5 => 'five', 'six']"#, #"{"AÃ©$x\u001b": "it's \\n","5": "five","6": "six"}"#.replacingOccurrences(of: "Ã©", with: "é")),
            ("['a' => 1, 'a' => 2, '1' => 'x', 1 => 'y', true => 'z']", #"{"a": 2,"1": "z"}"#),
            ("['a' => 'b' . 'c' . 1]", #"{"a": "bc1"}"#),
            ("[1 => 'a', 0 => 'b']", #"{"1": "a","0": "b"}"#),
        ] { try await AEq(try await json(php), want) }
        let env = try await T.run(PHPArrayJSONTool.self, "<?php return ['key' => env('APP_KEY', 'x'), 'c' => User::class];")
        XCTAssertEqual(env.warnings.count, 2, "\(env.warnings)")
        try await AEq(try await T.text(PHPArrayJSONTool.self, #"{"a\\":"\\n"}"#), #"["# + "\n    'a\\\\' => '\\\\n',\n];")
    }

    func testPHPSerializeKeepsKeysAndKinds() async throws {
        try await AEq(try await T.text(PHPSerializeTool.self, #"{"5":1,"05":2,"-0":3,"é":1.5}"#, ["mode": .string("serialize")]), #"a:4:{i:5;i:1;s:2:"05";i:2;s:2:"-0";i:3;s:2:"é";d:1.5;}"#)
        let out = try await T.run(PHPSerializeTool.self, #"a:3:{i:0;a:1:{i:0;d:1;}i:1;R:2;i:2;E:11:"Suit:Hearts";}"#)
        XCTAssertEqual(out.text.filter { !$0.isWhitespace }, #"[[1.0],[1.0],"Suit::Hearts"]"#)
        let more = try await T.run(PHPSerializeTool.self, "i:5;i:6;")
        XCTAssertEqual(more.warnings.count, 1, "what follows the value is not dropped without a word")
    }

    // MARK: Queries and Markdown

    /// The lists and maps are those of PHP's parse_str.
    func testQueriesKeepEmptyTextsAndNestedLists() async throws {
        func json(_ q: String) async throws -> String { try await T.text(JSONQueryStringTool.self, q, ["direction": .string("query2json")]).filter { $0 != "\n" }.replacingOccurrences(of: "  ", with: "") }
        for (q, want) in [("a=&b", #"{"a": "","b": null}"#), ("a[][x]=1&a[][x]=2", #"{"a": [{"x": 1},{"x": 2}]}"#), ("a[0]=x&a[1]=y", #"{"a": ["x","y"]}"#), ("a=100%&b=50%+x%20y", #"{"a": "100%","b": "50% x y"}"#), ("a[b=1", #"{"a[b": 1}"#)] {
            try await AEq(try await json(q), want)
        }
        try await AEq(try await T.text(JSONQueryStringTool.self, #"{"a":[{"x":1,"y":2},{"x":3}]}"#), "a%5B0%5D%5Bx%5D=1&a%5B0%5D%5By%5D=2&a%5B1%5D%5Bx%5D=3")
        let empty = try await T.run(JSONQueryStringTool.self, #"{"a":[],"b":1}"#)
        XCTAssertEqual(empty.warnings.count, 1)
    }

    /// Each was rendered again by marked and compared with the page it came from.
    func testHTMLToMarkdownRendersToTheSamePage() async throws {
        for (html, want) in [
            ("<p>a*b* snake_case 2 * 3 &lt;b&gt; http://x.y/a_b_</p><p># no head</p><p>1. no list</p>", "a\\*b\\* snake_case 2 * 3 \\<b> http://x.y/a_b_\n\n\\# no head\n\n1\\. no list"),
            ("<p><b>a:</b>b <b>x </b>y H<sub>2</sub>O</p>", "<strong>a:</strong>b **x** y H<sub>2</sub>O"),
            ("<ol start=3><li>a<ul><li>b</ul><li><p>c</p><pre>d\n e</pre></ol>", "3. a\n\n   - b\n\n4. c\n\n   ```\n   d\n    e\n   ```"),
            ("<ul><li>a</ul><div><ul><li>b</ul></div>", "- a\n\n<!-- -->\n\n- b"),
            ("<table><tr><th align=right>a|b<th>c<tr><td><code>x|y</code><td>1<br>2</table>", "| a\\|b | c |\n| ---: | --- |\n| `x\\|y` | 1<br>2 |"),
            ("<pre><code class='hljs language-js'>a ``` b</code></pre>", "````js\na ``` b\n````"),
            ("<p><code>a`b</code><code>c</code> <a href='x (y)' title='t'>[l]</a></p>", "``a`b``<code>c</code> [\\[l\\]](<x (y)> \"t\")"),
            ("<a href=u><h3>T</h3></a>", "### [T](u)"),
        ] { try await AEq(try await T.text(MarkdownHTMLTool.self, html, ["direction": .string("html2md")]), want) }
    }

    // MARK: Addresses

    /// What `new URL(…).href` gives in node.
    func testAddressesAreReadAsBrowsersReadThem() {
        for (url, want) in [
            ("https://example.com/search?q=caf%C3%A9+au+lait&tags[]=a&tags[]=b#results", "https://example.com/search?q=caf%C3%A9+au+lait&tags[]=a&tags[]=b#results"),
            ("HTTPS://us er:p@ss@EXAMPLE.com:443/a/../b c/%2e/d?x y=é#f g", "https://us%20er:p%40ss@example.com/b%20c/d?x%20y=%C3%A9#f%20g"),
            ("http://[2001:DB8:0:0:1:0:0:1]:8080/", "http://[2001:db8::1:0:0:1]:8080/"), ("http://[::ffff:1.2.3.4]/", "http://[::ffff:102:304]/"),
            ("http://0x7f.1/", "http://127.0.0.1/"), ("https://例え。テスト/?a=100%", "https://xn--r8jz45g.xn--zckzah/?a=100%"), ("https:/a.com\\b", "https://a.com/b"),
            ("mailto:ada@example.com?subject=1+1", "mailto:ada@example.com?subject=1+1"), ("data:,Hi%20there", "data:,Hi%20there"), ("file://localhost/etc", "file:///etc"),
            ("postgres://u:p%23@DB.x:5432/app?a[b]=c", "postgres://u:p%23@DB.x:5432/app?a[b]=c"),
        ] { XCTAssertEqual(WebAddress(url)?.href, want, url) }
        for bad in ["https://a b.com/", "https://a.com:99999/", "https://[1:2]/", "http://1.2.3.256/", "https://", "http://user@/x"] { XCTAssertNil(WebAddress(bad), bad) }
    }

    func testOneBrokenCodeDoesNotStopTheRest() async throws {
        let query = "phone=%2B441234&name=caf%C3%A9&bad=%zz&old=%E9&t[]=50%"
        let parts = try await T.run(URLParseTool.self, "https://a.com/?" + query)
        for (name, want) in [("phone", "+441234"), ("name", "café"), ("bad", "%zz"), ("old", "%E9"), ("t[]", "50%")] { XCTAssertEqual(parts.metadata.first { $0.label == "  " + name }?.value, want) }
        let decoded = try await T.run(URLEncodeTool.self, query, ["mode": .string("decode")])
        XCTAssertEqual(decoded.text, "phone=+441234&name=café&bad=%zz&old=%E9&t[]=50%")
        let json = try await T.run(JSONQueryStringTool.self, query, ["direction": .string("query2json")])
        XCTAssertTrue(json.text.contains("\"phone\": 441234") || json.text.contains("+441234"), json.text)
        XCTAssertTrue(json.text.contains("café") && json.text.contains("%zz"), json.text)
        for out in [parts, decoded, json] { XCTAssertEqual(out.warnings.count, 1); XCTAssertTrue(out.warnings.first?.hasPrefix("%zz, %E9") == true, "\(out.warnings)") }
        XCTAssertEqual(PercentDecoded("%ED%A0%80%C3%A9%F0%9F%98%80%C0%80").text, "%ED%A0%80é😀%C0%80")
    }

    func testANameThatComesTwiceKeepsBothValues() async throws {
        let out = try await T.text(URLParseTool.self, "https://www.example.co.uk/?a=1&a=2&b=")
        XCTAssertTrue(out.filter { !$0.isWhitespace }.contains(#""query":{"a":["1","2"],"b":""}"#), out)
        // Foundation would make %25C3 of it.
        XCTAssertEqual(URL(string: WebAddress.strict("https://a.com/x?t[]=caf%C3%A9&b=ü|#a[1]"))?.absoluteString, "https://a.com/x?t%5B%5D=caf%C3%A9&b=%C3%BC%7C#a%5B1%5D")
    }
}
