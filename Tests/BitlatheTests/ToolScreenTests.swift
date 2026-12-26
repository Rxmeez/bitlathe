import AppKit
import XCTest
import BitlatheCore
@testable import BitlatheTools
@testable import BitlatheUI

/// What a tool screen does with what it is given: which way it turns, what it asks for, what Copy hands over.
@MainActor
final class ToolScreenTests: XCTestCase {
    private func session(_ id: String) -> ToolSession { ToolSession(tool: TT.tool(id)) }
    private func settle(_ s: ToolSession) async throws {
        let runs = s.runCount
        for _ in 0..<200 where s.runCount == runs { try await Task.sleep(for: .milliseconds(10)) }
    }

    // MARK: From the home page to a tool

    func testAnAnswerIsCarriedOverAsItIs() async throws {
        let box = session("id.generate")
        box.setOption("count", .int(2))
        box.run(); try await settle(box)
        XCTAssertFalse(box.outputText.isEmpty)
        let tool = session("id.generate")
        XCTAssertTrue(tool.adopt(box))
        XCTAssertEqual(tool.outputText, box.outputText, "random values are the same ones")
        XCTAssertEqual(tool.options, box.options)
        XCTAssertFalse(tool.isRunning)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(tool.outputText, box.outputText, "and nothing runs again behind them")
    }

    func testAMistakeOrAnotherToolIsNotCarriedOver() async throws {
        let wrong = session("json.format")
        wrong.inputText = "{\"a\":"
        try await settle(wrong)
        XCTAssertFalse(session("json.format").adopt(wrong))
        XCTAssertFalse(session("json.format").adopt(session("json.format")), "nothing has run")
        let ids = session("id.generate")
        ids.run(); try await settle(ids)
        XCTAssertFalse(session("json.format").adopt(ids))
    }

    func testTheAnswerInTheTitlesPlaceIsAsLargeAsFits() {
        XCTAssertEqual(Typography.leadSize(of: "36", width: 590, inWords: false), 34)
        XCTAssertEqual(Typography.leadSize(of: String(repeating: "0", count: 32), width: 590, inWords: false), 28)
        XCTAssertNil(Typography.leadSize(of: String(repeating: "0", count: 64), width: 590, inWords: false))
        XCTAssertNil(Typography.leadSize(of: "a\nb", width: 590, inWords: false))
    }

    // MARK: Two-way tools

    func testEncodedTextTurnsEveryTwoWayToolRound() throws {
        let given: [(id: String, text: String, mode: String)] = [
            ("base64.text", "SGVsbG8sIHdvcmxkIQ==", "decode"), ("url.encode", "hello%20world%21", "decode"), ("html.entities", "&lt;b&gt; &amp; &eacute;", "decode"),
            ("base32.text", "JBSWY3DPEBLW64TMMQQQ====", "decode"), ("base85.text", "<~87cURD]i,\"Ebo80~>", "decode"), ("text.backslash", "a\\nb\\tc", "unescape"),
            ("unicode.escape", "\\u00e9\\u00e8", "decode"), ("punycode.idn", "xn--mnchen-3ya.de", "decode"), ("quoted.printable", "caf=C3=A9 =3D ok", "decode"),
            ("hex.text", "48 65 6c 6c 6f 20 77 6f", "decode"), ("compress.text", "H4sIAAAAAAAAE8tIzcnJBwCGphA2BQAAAA==", "decompress"),
            ("aes.gcm", "QkwxAAAA", "decrypt"), ("string.escape", "\"a\\nb\"", "unescape"), ("binary.decode", "{\"a\":1}", "encode"),
        ]
        for g in given {
            let s = session(g.id)
            let before = s.options
            s.inputText = g.text
            XCTAssertEqual(s.option("mode").stringValue, g.mode, g.id)
            XCTAssertNotNil(s.turned, g.id)
            s.turnBack()
            XCTAssertEqual(s.options, before, "\(g.id) goes back")
            XCTAssertNil(s.turned)
        }
    }

    func testPlainTextDoesNotTurnAnything() {
        for (id, text) in [("base64.text", "Hello, world!"), ("base64.text", "internationalisation"), ("url.encode", "100% of a b"), ("html.entities", "Tom & Jerry <b>"), ("text.backslash", "C:\\Users\\me"), ("hex.text", "deadline tomorrow")] {
            let s = session(id)
            let mode = s.option("mode")
            s.inputText = text
            XCTAssertEqual(s.option("mode"), mode, "\(id): \(text)")
            XCTAssertNil(s.turned)
        }
    }

    func testTheDirectionFollowsTheTextUntilThePersonChooses() {
        let s = session("base64.text"), encoded = "SGVsbG8sIHdvcmxkIQ=="
        s.inputText = encoded
        XCTAssertEqual(s.option("mode").stringValue, "decode")
        s.inputText = "plain words, pasted over it"
        XCTAssertEqual(s.option("mode").stringValue, "encode", "back for text that is not encoded")
        s.inputText = encoded
        s.turnBack()
        s.inputText = "U29tZXRoaW5nIGVsc2U="
        XCTAssertEqual(s.option("mode").stringValue, "encode", "the person said so")
        s.inputText = ""
        s.inputText = encoded
        XCTAssertEqual(s.option("mode").stringValue, "decode", "an empty tool starts afresh")
        s.clear()
        XCTAssertEqual(s.option("mode").stringValue, "encode")
        XCTAssertNil(s.turned)
    }

    func testTypingNeverTurnsTheTool() {
        let s = session("base64.text")
        var text = ""
        for c in "SGVsbG8sIHdvcmxkIQ==" { text.append(c); s.inputText = text }
        XCTAssertEqual(s.option("mode").stringValue, "encode")
    }

    // MARK: Asking and copying

    func testNothingMissingIsAnError() async throws {
        for (id, options) in [("regex.test", [:]), ("aes.gcm", [:])] as [(String, OptionValues)] {
            do { _ = try await TT.run(id, "some text", options); XCTFail(id) } catch let e as ToolError {
                XCTAssertTrue(e.isRequest, id)
                XCTAssertFalse(e.message.contains("options"), e.message)
            }
        }
    }

    func testThePassphraseIsInView() {
        let fields = TT.tool("aes.gcm").optionFields.filter { !$0.advanced }.prefix(OptionBar.inView)
        XCTAssertTrue(fields.contains { $0.key == "passphrase" })
    }

    func testCopyingAnEnvFileGivesTheRealValues() async throws {
        for form in ["json", "shell", "docker", "compose", "dotenv", "k8s"] {
            let out = try await TT.run("env.inspect", "HOST=example.com\nAPI_KEY=sk_live_abcdef123456", ["output": .string(form)])
            let real = form == "k8s" ? Data("sk_live_abcdef123456".utf8).base64EncodedString() : "sk_live_abcdef123456"
            XCTAssertFalse(out.text.contains(real), form)
            XCTAssertTrue(out.whole?.text?.contains(real) == true, form)
            XCTAssertEqual(out.metadata.first { $0.label == "API_KEY" }?.copyText, "sk_live_abcdef123456")
        }
        let s = session("env.inspect")
        s.inputText = "API_KEY=sk_live_abcdef123456"
        try await settle(s)
        XCTAssertTrue(s.copyPayload?.text?.contains("sk_live_abcdef123456") == true)
        XCTAssertFalse(s.outputText.contains("sk_live_abcdef123456"))
        let open = try await TT.run("env.inspect", "HOST=example.com")
        XCTAssertNil(open.whole)
    }

    // MARK: One answer each

    func testAnAddressHasToLookLikeOne() async throws {
        for text in ["not a url", "hello", "a b.com", "just.some words", "12"] {
            do { _ = try await TT.run("url.parse", text); XCTFail(text) } catch let e as ToolError { XCTAssertEqual(e.message, "This is not a web address") }
        }
        for text in ["example.com", "localhost:3000/x", "www.example.com/a?b=1", "192.168.1.1", "[::1]:8080", "/path?x=1", "mailto:ada@example.com", "münchen.de", "s3://bucket/key", "user@host.com:22", "urn:isbn:0451450523"] {
            do { _ = try await TT.run("url.parse", text) } catch { XCTFail("\(text): \(error)") }
        }
    }

    func testAStatusCodeGivesItselfOnly() async throws {
        let out = try await TT.run("http.reference", "404")
        XCTAssertEqual(out.text, "404 Not Found")
        XCTAssertEqual(out.metadata.map(\.label), ["Meaning", "Kind", "Defined in"])
        XCTAssertTrue(out.metadata.allSatisfy { $0.style == .plain })
        let all = try await TT.run("http.reference", "4xx")
        XCTAssertTrue(all.metadata.count > 10 && all.metadata.allSatisfy { $0.style == .plain })
    }

    func testOptimisedDrawingsCanBeDrawn() async throws {
        for sample in TT.tool("svg.optimize").samples.map(\.input) + [
            #"<svg xmlns="http://www.w3.org/2000/svg" xmlns:inkscape="http://www.inkscape.org/namespaces/inkscape" viewBox="0 0 24.00001 24"><g inkscape:label="x"><path fill="none" stroke="black" d="M4.0001 12a8 8 0 01.5.5L1.04.5"/></g></svg>"#,
        ] {
            let out = try await TT.run("svg.optimize", sample)
            guard case .image(let data, .svg) = out.payload else { return XCTFail("not an image") }
            XCTAssertNotNil(NSImage(data: data), String(decoding: data, as: UTF8.self))
            XCTAssertNoThrow(try XMLDocument(data: data))
        }
    }

    func testRoundingKeepsNumbersApart() async throws {
        let svg = ##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9"><g stroke-width="3"><path stroke-width="1" d="M1.04.5a8 8 0 01.5.5"/></g></svg>"##
        let out = try await TT.run("svg.optimize", svg, ["precision": .int(1)])
        let text = out.facets.first?.payload.text ?? ""
        XCTAssertTrue(text.contains("M1 .5") || text.contains("M1 0.5"), text)
        XCTAssertTrue(text.contains("0 01.5"), text)
        XCTAssertTrue(text.contains("stroke-width=\"1\""), "it undoes the group's: \(text)")
    }

    /// What stands large answers the question, and Copy takes it.
    func testALargeValueIsNotTheQuestionAgain() async throws {
        for (id, text, lead) in [("chmod.calc", "755", "rwxr-xr-x"), ("chmod.calc", "rwxr-xr-x", "755"), ("color.convert", "#3b82f6", "rgb(59, 130, 246)"), ("color.convert", "rgb(59, 130, 246)", "#3B82F6"),
                                 ("cidr.calc", "10.0.0.0/24", "10.0.0.0 – 10.0.0.255")] {
            let s = session(id)
            s.inputText = text
            try await settle(s)
            let output = try XCTUnwrap(s.output)
            XCTAssertEqual(ResultForm.of(output, payload: output.payload, session: s), .facts(headline: lead), "\(id): \(text)")
            XCTAssertEqual(s.copyPayload?.text, lead.replacingOccurrences(of: "–", with: "-"), "\(id): \(text)")
        }
    }

    func testDrawingsStaySmallAndPhotosTheirOwnSize() {
        let room = CGSize(width: 860, height: 600)
        XCTAssertEqual(PictureSize.fitted(CGSize(width: 68, height: 68), in: room, isDrawing: true).width, 280)
        XCTAssertEqual(PictureSize.fitted(CGSize(width: 1024, height: 1024), in: room, isDrawing: true).height, 280)
        XCTAssertEqual(PictureSize.fitted(CGSize(width: 1000, height: 200), in: room, isDrawing: true).height, 56, accuracy: 0.01)
        XCTAssertEqual(PictureSize.fitted(CGSize(width: 64, height: 32), in: room, isDrawing: false), CGSize(width: 64, height: 32))
        XCTAssertEqual(PictureSize.fitted(CGSize(width: 1720, height: 100), in: room, isDrawing: false), CGSize(width: 860, height: 50))
    }

    func testAnIDIsNotRepeatedInItsAnswer() async throws {
        let id = "017F22E2-79B0-7CC3-98C4-DC0C0C07398F"
        let out = try await TT.run("id.generate", id, ["mode": .string("decode")])
        XCTAssertFalse(out.text.contains(id))
        XCTAssertFalse(out.metadata.contains { $0.label.contains(id) })
    }

    func testCitiesAreInTheirCountry() async throws {
        for locale in ["en", "de", "fr", "es", "jp"] {
            let out = try await TT.run("fake.data", "", ["fields": .string("city, country, countryCode"), "count": .int(200), "seed": .int(4), "locale": .string(locale), "format": .string("csv")])
            var countries: [String: Set<String>] = [:]
            for line in out.text.split(separator: "\n").dropFirst() {
                let cells = line.split(separator: ",").map(String.init)
                countries[cells[0], default: []].insert(cells[1])
            }
            XCTAssertTrue(countries.allSatisfy { $0.value.count == 1 }, "\(countries)")
            if locale == "en" { XCTAssertEqual(countries["Vancouver"], ["Canada"]) }
        }
    }

    func testLinesAreCountedAsTheEditorShowsThem() {
        for (text, n) in [("a", 1), ("a\nb", 2), ("a\r\nb\r\nc", 3), ("a\nb\r\nc", 3), ("a\n", 2)] { XCTAssertEqual(text.lineCount, n, text.debugDescription) }
    }

    // MARK: Words

    func testNothingIsCalledInputOrOutput() {
        for tool in ToolCatalog.all {
            for field in tool.optionFields { XCTAssertFalse(["Input", "Output", "Input unit"].contains(field.label), "\(tool.id): \(field.label)") }
            // The unit tools' words are being rewritten elsewhere.
            if tool.id == "convert.bytesize" { continue }
            XCTAssertFalse(tool.summary.contains("—") || tool.summary.contains("Beautify"), "\(tool.id): \(tool.summary)")
            let labels = PaneLabels(tool: tool, options: tool.optionFields.defaults)
            XCTAssertFalse(labels.invitation.contains("Source"), tool.id)
        }
    }

    func testAPasswordThatStartsWithAHashIsStillAPassword() {
        XCTAssertEqual(AnswerRows.rows(for: ToolOutput(.text("#a;B1\n-----x")), tool: TT.tool("random.string"))?.count, 2)
    }

    func testTheInvitationReadsAsASentence() {
        for (source, said) in [("Text", "Paste or type text"), ("Markdown", "Paste or type Markdown"), ("TOML or JSON", "Paste or type TOML or JSON"), (".env", "Paste or type .env")] {
            XCTAssertEqual(PaneLabels(source: source, result: "").invitation, said)
        }
    }

    func testFactsReadAsPeopleSayThem() {
        XCTAssertEqual(MetadataSummary.text([MetaRow("Size", "1200 × 630"), MetaRow("Format", "PNG")]), "1200 × 630  ·  PNG")
        XCTAssertEqual(MetadataSummary.text([MetaRow("Top-level keys", "2")]), "2 top-level keys")
        XCTAssertEqual(MetadataSummary.text([MetaRow("Rows", "1")]), "1 row")
        XCTAssertEqual(MetadataSummary.text([MetaRow("Matches", "1")]), "1 match")
    }

    // MARK: The source folds once there is something better to look at

    private static let yaml = "a: 1\nb: 2\nc: 3\nd: 4\ne: 5\nf: 6\n"

    private func shape(_ s: ToolSession) -> SourceShape { SourceShape(s, style: ToolPageStyle()) }

    private func filled(_ id: String, _ text: String, typed: Bool = false) async throws -> ToolSession {
        let s = session(id)
        s.type(text, whole: !typed)
        for _ in 0..<300 where s.output == nil && s.settledError == nil { try await Task.sleep(for: .milliseconds(20)) }
        return s
    }

    func testAPastedTextFoldsAndATypedOneStays() async throws {
        let pasted = try await filled("convert.yaml-json", Self.yaml)
        XCTAssertEqual(shape(pasted), .folded)
        pasted.toggleSource()
        XCTAssertEqual(shape(pasted), .open)
        XCTAssertTrue(pasted.foldSource(), "Esc folds it")
        XCTAssertEqual(shape(pasted), .folded)
        XCTAssertFalse(pasted.foldSource(), "and then goes back")
        let typed = try await filled("convert.yaml-json", Self.yaml, typed: true)
        XCTAssertEqual(shape(typed), .open)
        XCTAssertFalse(typed.foldSource(), "Esc does not take away what is being typed")
    }

    func testAnEditKeepsTheSourceOpenAndAFreshPasteFoldsIt() async throws {
        let s = try await filled("convert.yaml-json", Self.yaml)
        s.toggleSource()
        s.type(Self.yaml + "g: 7")
        XCTAssertEqual(shape(s), .open)
        s.type("z: 1\n" + Self.yaml, whole: true)
        XCTAssertFalse(s.sourceIsOpen)
    }

    func testAMistakeOpensTheSource() async throws {
        let s = try await filled("json.format", "{\"a\": 1,\n \"b\" 2}")
        XCTAssertNotNil(s.settledError)
        XCTAssertTrue(s.sourceIsOpen)
    }

    func testShortTextsStayInView() async throws {
        let line = try await filled("url.encode", "a b&c")
        XCTAssertEqual(shape(line), .line)
        let twoWay = try await filled("convert.yaml-json", "a: 1\nb: 2\n")
        XCTAssertEqual(shape(twoWay), .open, "both sides of a two-way tool are for going back and forth")
        let oneWay = try await filled("json.to-code", "{\"a\": 1,\n\"b\": 2}")
        XCTAssertEqual(shape(oneWay), .folded)
    }

    func testAnEmptyToolIsItsSourceField() {
        XCTAssertEqual(shape(session("jwt.debug")), .empty)
        XCTAssertEqual(shape(session("base64.text")), .line)
    }

    func testTheFilterIsNotAnOptionAsWell() {
        XCTAssertFalse(session("json.format").visibleOptions.contains { $0.key == "query" })
        XCTAssertTrue(OptionBar.applies(to: session("json.format")))
    }
}
