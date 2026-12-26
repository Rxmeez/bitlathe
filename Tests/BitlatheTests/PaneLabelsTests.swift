import XCTest
@testable import BitlatheCore
@testable import BitlatheTools
@testable import BitlatheUI

final class PaneLabelsTests: XCTestCase {
    private func labels(_ id: String, _ options: OptionValues = [:], output: ToolOutput? = nil) throws -> PaneLabels {
        let tool = try XCTUnwrap(ToolCatalog.all.first { $0.id == id }, id)
        return PaneLabels(tool: tool, options: tool.optionFields.defaults.merging(options) { _, new in new }, output: output)
    }

    private func assert(_ id: String, _ source: String, _ result: String, _ options: OptionValues = [:], output: ToolOutput? = nil, line: UInt = #line) throws {
        let l = try labels(id, options, output: output)
        XCTAssertEqual(l.source, source, id, line: line)
        XCTAssertEqual(l.result, result, id, line: line)
    }

    func testNames() throws {
        try assert("json.format", "JSON", "Formatted JSON")
        try assert("json.format", "JSON", "Minified JSON", ["mode": .string("minify")])
        try assert("scss.format", "SCSS", "Formatted SCSS")
        try assert("text.lines", "Lines", "Unique lines", ["operation": .string("dedupe")])
        try assert("base64.text", "Text", "Base64")
        try assert("base64.text", "Base64", "Text", ["mode": .string("decode")])
        try assert("hash.generate", "Text", "SHA-256", ["algorithm": .string("sha256")])
        try assert("jwt.debug", "Token", "Decoded token")
        try assert("jwt.debug", "Claims", "Signed token", ["mode": .string("sign")])
        try assert("curl.to-code", "cURL", "Swift URLSession")
        try assert("compress.text", "Text", "Gzip")
    }

    func testDirectionComesFromTheChoiceOrTheResult() throws {
        try assert("convert.yaml-json", "YAML or JSON", "Result")
        try assert("convert.yaml-json", "YAML", "JSON", output: ToolOutput(text: "{}", language: .json))
        try assert("convert.yaml-json", "JSON", "YAML", output: ToolOutput(text: "a: 1", language: .yaml))
        try assert("convert.yaml-json", "JSON", "YAML", ["direction": .string("json2yaml")])
        try assert("convert.json-query", "JSON", "Query string", output: ToolOutput(text: "a=1"))
    }

    func testEveryToolSaysWhatItsSidesAre() {
        for tool in ToolCatalog.all {
            let l = PaneLabels(tool: tool, options: tool.optionFields.defaults)
            XCTAssertFalse(l.source.isEmpty || l.result.isEmpty, tool.id)
            XCTAssertNotEqual(l.source, l.result, tool.id)
            XCTAssertFalse(["Input", "Output", "Source", "Plain text"].contains(l.source), "\(tool.id) has no name for its source")
            // Two-way tools do not know which way they are going until there is something to go on.
            if l.reversal == nil { XCTAssertFalse(["Input", "Output", "Result", "Plain text"].contains(l.result), "\(tool.id) has no name for its result") }
        }
    }

    /// The page over a tool's result says what the home page says over the same one.
    func testTitlesAreThoseOfTheHomePage() throws {
        let yaml = ToolOutput(text: "a: 1", language: .yaml)
        for (id, options, output, title) in [
            ("time.unix", [:], nil, "Date and time"), ("cert.x509", [:], nil, "Certificate"), ("string.inspect", [:], nil, "Text details"), ("chmod.calc", [:], nil, "Permissions"),
            ("url.parse", [:], nil, "Parts of the URL"), ("color.convert", [:], nil, "Colour"), ("cidr.calc", [:], nil, "Network details"), ("jwt.debug", [:], nil, "Decoded token"),
            ("base64.text", [:], nil, "Encoded as Base64"), ("base64.text", ["mode": .string("decode")], nil, "Decoded Base64"), ("text.lines", ["operation": .string("dedupe")], nil, "Without duplicates"),
            ("convert.yaml-json", [:], yaml, "Converted to YAML"), ("convert.json-plist", ["direction": .string("json2plist")], nil, "Converted to a property list"),
            ("aes.gcm", [:], nil, "Encrypted text"), ("semver.compare", [:], nil, "Sorted versions"), ("string.inspect", ["view": .string("chars")], nil, "Characters"), ("hash.generate", ["algorithm": .string("md5")], nil, "MD5"),
        ] as [(String, OptionValues, ToolOutput?, String)] { XCTAssertEqual(try labels(id, options, output: output).title, title, id) }
        for tool in ToolCatalog.all {
            let title = PaneLabels(tool: tool, options: tool.optionFields.defaults).title
            XCTAssertFalse(["Decoded", "Parts", "Every format", "Details", "Mode"].contains(title), "\(tool.id): \(title)")
        }
    }

    func testUnknownToolsFallBack() {
        let script = AnyTool(id: "script.x", name: "Mine", summary: "", category: .scripting, symbol: "terminal", kind: .script) { i, _ in ToolOutput(text: i.text) }
        XCTAssertEqual(PaneLabels(tool: script, options: [:]), PaneLabels(source: "Source", result: "Result"))
    }

    /// Turning a conversion round has to work, and come back to what it started from.
    func testEveryReversalRuns() async throws {
        var turned = 0
        for tool in ToolCatalog.all where tool.io.input == .text && tool.io.output == .text {
            for sample in tool.samples {
                var options = tool.optionFields.defaults.merging(sample.options) { _, new in new }
                if tool.id == "aes.gcm" { options["passphrase"] = .string("open sesame") }
                // Some samples are broken on purpose, to show what an error looks like.
                guard let out = try? await tool.run(ToolInput(text: sample.input), options: options) else { continue }
                let before = PaneLabels(tool: tool, options: options, input: sample.input, output: out)
                guard let reversal = before.reversal else { continue }
                let back = options.merging(reversal) { _, new in new }
                do {
                    let again = try await tool.run(ToolInput(text: out.text), options: back)
                    let after = PaneLabels(tool: tool, options: back, input: out.text, output: again)
                    XCTAssertEqual(after.result, before.source, "\(tool.id) / \(sample.title)")
                    turned += 1
                } catch { XCTFail("\(tool.id) / \(sample.title) does not turn round: \(error)") }
            }
        }
        XCTAssertGreaterThan(turned, 30)
    }
}

@MainActor
final class ToolLayoutTests: XCTestCase {
    private func tool(_ id: String) throws -> AnyTool { try XCTUnwrap(ToolCatalog.all.first { $0.id == id }, id) }

    func testLayouts() throws {
        for id in ["json.format", "sql.format", "js.format", "text.lines"] { XCTAssertEqual(ToolLayout.of(try tool(id)), .document, id) }
        for id in ["time.unix", "color.convert", "cidr.calc", "url.parse", "text.case", "base64.text", "qr.code"] { XCTAssertEqual(ToolLayout.of(try tool(id)), .convert, id) }
        for id in ["convert.yaml-json", "jwt.debug", "cert.x509", "image.convert"] { XCTAssertEqual(ToolLayout.of(try tool(id)), .convert, id) }
        for id in ["random.string", "key.generate", "fake.data", "id.generate"] { XCTAssertEqual(ToolLayout.of(try tool(id)), .generator, id) }
        XCTAssertEqual(ToolLayout.of(try tool("id.generate"), options: ["mode": .string("decode")]), .convert)
    }

    func testToolsThatSayTheyNeedNoInputRunWithoutAny() async throws {
        for tool in ToolCatalog.all where ToolLayout.runsWithoutInput(tool) {
            let out = try await tool.run(ToolInput(.none), options: tool.optionFields.defaults)
            XCTAssertFalse(out.payload.isEmpty, tool.id)
        }
    }

    func testShortAnswersBecomeRows() async throws {
        let ids = try await tool("id.generate").run(ToolInput(.none), options: ["count": .int(3)])
        XCTAssertEqual(AnswerRows.rows(for: ids, tool: try tool("id.generate"))?.count, 3)
        let cases = try await tool("text.case").run(ToolInput(text: "user id"), options: [:])
        let rows = try XCTUnwrap(AnswerRows.rows(for: cases, tool: try tool("text.case")))
        XCTAssertEqual(rows.first, MetaRow("camelCase", "userId", style: .mono))
        let hashes = try await tool("hash.generate").run(ToolInput(text: "a"), options: [:])
        XCTAssertEqual(AnswerRows.rows(for: hashes, tool: try tool("hash.generate"))?.first?.label, "MD5")
        let runs = try await tool("cron.parse").run(ToolInput(text: "*/15 * * * *"), options: ["count": .int(12)])
        XCTAssertEqual(AnswerRows.rows(for: runs, tool: try tool("cron.parse"))?.map(\.label), (1...12).map { "\($0)" })
        // Documents stay documents.
        let key = try await tool("key.generate").run(ToolInput(.none), options: [:])
        XCTAssertNil(AnswerRows.rows(for: key, tool: try tool("key.generate")))
        let ignore = try await tool("gitignore.build").run(ToolInput(text: "node"), options: [:])
        XCTAssertNil(AnswerRows.rows(for: ignore, tool: try tool("gitignore.build")))
    }
}

/// Text that is not readable is not a style choice: every colour of the default editor theme reaches 4.5:1 on both
/// cards, and the result is always the brighter one.
final class SurfaceTests: XCTestCase {
    private func luminance(_ c: UInt32) -> Double {
        let v = [16, 8, 0].map { shift -> Double in
            let x = Double((c >> UInt32(shift)) & 0xFF) / 255
            return x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * v[0] + 0.7152 * v[1] + 0.0722 * v[2]
    }
    private func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let l = [luminance(a), luminance(b)].sorted()
        return (l[1] + 0.05) / (l[0] + 0.05)
    }

    func testCodeIsReadableOnThePageAndInTheSourceField() {
        let theme = EditorTheme.named("bitlathe")
        for dark in [false, true] {
            let c = dark ? theme.dark : theme.light
            // The source field is a tint of the page (`Palette.field`): 2.5% black, or 7.5% white when dark.
            let page = Surface.plain.background(theme, dark: dark)
            for (surface, back) in [("the page", page), ("the source field", mix(page, dark ? 255 : 0, dark ? 0.075 : 0.025))] {
                for (name, colour) in [("text", c.text), ("keyword", c.keyword), ("string", c.string), ("number", c.number), ("comment", c.comment),
                                       ("key", c.key), ("punctuation", c.punctuation), ("tag", c.tag), ("attribute", c.attribute)] {
                    XCTAssertGreaterThanOrEqual(contrast(colour, back), 4.5, "\(name) on \(surface), dark: \(dark)")
                }
            }
        }
    }

    private func mix(_ c: UInt32, _ other: Double, _ share: Double) -> UInt32 {
        func channel(_ shift: UInt32) -> UInt32 {
            let own = Double((c >> shift) & 0xFF)
            return UInt32((own * (1 - share) + other * share).rounded()) << shift
        }
        return channel(16) | channel(8) | channel(0)
    }
}

final class SyntaxColourTests: XCTestCase {
    /// The colour of the first character of `needle` in `text`.
    private func colour(_ needle: String, in text: String, _ language: CodeLanguage) -> UInt32? {
        let s = NSMutableAttributedString(string: text)
        Highlighter.highlight(s, language: language, colors: EditorTheme.named("bitlathe").light)
        let at = (text as NSString).range(of: needle).location
        let c = (s.attribute(.foregroundColor, at: at, effectiveRange: nil) as? NSColor)?.usingColorSpace(.sRGB)
        return c.map { UInt32(($0.redComponent * 255).rounded()) << 16 | UInt32(($0.greenComponent * 255).rounded()) << 8 | UInt32(($0.blueComponent * 255).rounded()) }
    }

    func testStringsKeepTheirColourWhateverIsInThem() {
        let c = EditorTheme.named("bitlathe").light
        let json = #"{"name": "User 7 is true, //x", "n": 42, "ok": true}"#
        XCTAssertEqual(colour("name", in: json, .json), c.key)
        XCTAssertEqual(colour("User", in: json, .json), c.string)
        XCTAssertEqual(colour("7", in: json, .json), c.string)
        XCTAssertEqual(colour("//x", in: json, .json), c.string)
        XCTAssertEqual(colour("42", in: json, .json), c.number)
        XCTAssertEqual(colour("true}", in: json, .json), c.keyword)
        let yaml = "cron: \"0 3 * * *\"\nname: User 7\nport: 80\nlist: [18, 20]\n"
        XCTAssertEqual(colour("0 3", in: yaml, .yaml), c.string)
        XCTAssertEqual(colour("7", in: yaml, .yaml), c.text)
        for n in ["80", "18", "20"] { XCTAssertEqual(colour(n, in: yaml, .yaml), c.number, n) }
    }

    func testTypesALanguageComesWithLookLikeAnyOtherType() {
        let c = EditorTheme.named("bitlathe").light
        let ts = "interface User { a: string; b: number; c: boolean; d: unknown; e: Record<any, never>; f?: Date }\nconst object = row.symbol"
        for type in ["string", "number", "boolean", "unknown", "any", "never", "Date", "User"] { XCTAssertEqual(colour(type, in: ts, .typescript), c.tag, type) }
        for name in ["object", "symbol"] { XCTAssertEqual(colour(name, in: ts, .typescript), c.text, name) }
        XCTAssertEqual(colour("number", in: "x = { number: 1 }", .typescript), c.text)
        for (type, text, language) in [("Int", "let a: Int = 1", CodeLanguage.swift), ("String", "let a: String", .swift), ("Bool", "let a: Bool", .swift), ("float64", "A float64", .go), ("string", "A string", .go),
                                       ("u8", "a: u8", .rust), ("str", "a: &str", .rust), ("str", "def f() -> str:", .python), ("int", "public int A;", .csharp), ("boolean", "boolean a;", .java),
                                       ("void", "void f(void)", .c), ("size_t", "size_t n;", .c), ("string", "public ?string $a;", .php)] {
            XCTAssertEqual(colour(type, in: text, language), c.tag, "\(type) in \(language)")
        }
        XCTAssertEqual(colour("return", in: "return nil", .swift), c.keyword)
        XCTAssertEqual(colour("void", in: "void 0", .javascript), c.keyword)
    }

    func testAStringIsOnePieceHoweverItIsWritten() {
        let c = EditorTheme.named("bitlathe").light
        let json = #"{"id": 7, // "true"}"#
        let written: [(CodeLanguage, String, String)] = [
            (.swift, "let a = #\"\(json)\"#", " + 1"), (.swift, "let a = ##\"\"\"\n\(json)\n\"#\n\"\"\"##", " + 1"), (.swift, "let a = \"\"\"\n\(json)\n\"\"\"", " + 1"),
            (.rust, "let a = r#\"\(json)\n\"#", "; 1"), (.python, "a = r'''\(json)\n'''", " + 1"), (.python, "a = f\"\"\"\n\(json)\"\"\"", " + 1"),
            (.csharp, "var a = @\"\(json.replacingOccurrences(of: "\"", with: "\"\""))\n\"", " + 1"), (.csharp, "var a = \"\"\"\n\(json)\n\"\"\"", " + 1"),
            (.kotlin, "val a = \"\"\"\n\(json)\n\"\"\"", " + 1"), (.go, "a := `\(json)\n\\`", " + 1"), (.typescript, "const a = `\(json)\n`", " + 1"),
            (.c, "auto a = R\"x(\(json)\n)\")x\"", " + 1"), (.php, "$a = <<<EOT\n\(json)\nEOT", "; 1"), (.ruby, "a = <<~EOT\n\(json)\nEOT", "\n1"),
        ]
        for (language, text, rest) in written {
            for part in ["id", "7", "//", "true", "}"] { XCTAssertEqual(colour(part, in: text + rest, language), c.string, "\(part) in \(language): \(text)") }
            let last = Highlighter.runs(in: text + rest, language: language).last
            XCTAssertEqual(last?.token, .number, "what follows in \(language): \(text)")
        }
    }
}

@MainActor
final class ToolSessionBehaviourTests: XCTestCase {
    private func session(_ id: String, input: String = "", options: OptionValues = [:]) throws -> ToolSession {
        let s = ToolSession(tool: try XCTUnwrap(ToolCatalog.all.first { $0.id == id }), input: input, options: options)
        s.recordsHistory = false
        return s
    }
    private func wait(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<200 { if done() { return }; try await Task.sleep(for: .milliseconds(20)) }
        XCTFail("Timed out waiting for \(what)")
    }

    func testTurningRoundGivesBackTheSource() async throws {
        let s = try session("base64.text", input: "Hello")
        try await wait("the result") { s.output != nil }
        XCTAssertEqual(s.outputText, "SGVsbG8=")
        s.swapInputOutput()
        XCTAssertEqual(s.inputText, "SGVsbG8=")
        XCTAssertEqual(s.option("mode").stringValue, "decode")
        try await wait("the text again") { s.outputText == "Hello" }
        XCTAssertNil(s.error)
    }

    func testAnIDThatIsGivenIsReadUnderItsOwnName() async throws {
        let s = try session("id.generate", input: "0192f3a4-9b2c-7d3e-8f10-1a2b3c4d5e6f")
        try await wait("the details") { s.output != nil }
        XCTAssertEqual(s.layout, .convert)
        XCTAssertEqual(s.labels.source, "ID")
        s.setOption("mode", .string("generate"))
        XCTAssertEqual(s.inputText, "")
        try await wait("new IDs") { s.outputText.split(separator: "\n").count == 5 }
        XCTAssertEqual(s.layout, .generator)
    }

    func testAnErrorSettlesBeforeItShowsAndNothingStaleIsCopied() async throws {
        let s = try session("json.format", input: #"{"a":1}"#)
        try await wait("the result") { s.output != nil }
        XCTAssertNotNil(s.copyPayload)
        s.inputText = #"{"a":"#
        try await wait("the error") { s.error != nil }
        XCTAssertNil(s.settledError, "not between keystrokes")
        XCTAssertNil(s.copyPayload, "the last good result is not the answer to this text")
        try await wait("the error to settle") { s.settledError != nil }
        s.inputText = #"{"a":2}"#
        try await wait("the fix") { s.error == nil }
        XCTAssertNil(s.settledError)
    }

    func testFactsHaveSomethingToCopy() async throws {
        let s = try session("time.unix", input: "1700000000")
        try await wait("the result") { s.output != nil }
        // The same fact as on the home page.
        XCTAssertTrue(s.copyPayload?.text?.contains("14 November 2023") == true, s.copyPayload?.text ?? "nothing")
    }

    func testAgainMovesAFixedSeedOn() async throws {
        let s = try session("fake.data")
        try await wait("the data") { s.output != nil }
        let first = s.outputText
        s.again()
        try await wait("other data") { s.outputText != first }
    }

    func testSwatchesAreForHexColoursOnly() {
        for colour in ["#3D7BFF", "#3d7bff80", "#fff"] { XCTAssertNotNil(SwatchDot.color(in: colour), colour) }
        XCTAssertEqual(SwatchDot.color(in: "#fff"), SwatchDot.color(in: "#FFFFFFFF"))
        for text in ["3D7BFF", "#3D7BF", "#+D7BFF", "#section", "", "colour #fff"] { XCTAssertNil(SwatchDot.color(in: text), text) }
    }

    /// A step of a chain is named the same way as an answer of its own.
    func testStepsHaveTitles() throws {
        XCTAssertEqual(SmartBox.headline(try XCTUnwrap(ToolCatalog.all.first { $0.id == "base64.text" }), options: ["mode": .string("decode")]), "Decoded Base64")
        XCTAssertEqual(SmartBox.headline(try XCTUnwrap(ToolCatalog.all.first { $0.id == "json.format" }), options: [:]), "Formatted JSON")
    }
}
