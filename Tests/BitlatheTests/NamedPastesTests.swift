import XCTest
@testable import BitlatheCore
@testable import BitlatheTools

/// Pastes that have a name and something to say about them: HTTP messages, half a token, a pattern, a certificate, an emoji.
final class NamedPastesTests: XCTestCase {
    private func answer(_ s: String) async throws -> (a: SmartBox.Analysis, top: SmartBox.Action, out: ToolOutput) {
        let a = try XCTUnwrap(SmartBox.analyse(s, tools: ToolCatalog.all), s), top = try XCTUnwrap(a.actions.first, s)
        return (a, top, try await top.tool.run(text: top.inputOverride ?? s, options: top.options))
    }
    private func value(_ name: String, _ out: ToolOutput) -> String? { out.metadata.first { $0.label == name }?.value }

    func testAResponseShowsItsStatusHeadersAndBody() async throws {
        let moved = try await answer("HTTP/1.1 301 Moved Permanently\r\nLocation: https://example.com/\r\nServer: nginx\r\nX-Powered-By: nginx")
        XCTAssertEqual(moved.top.tool.id, "http.reference"); XCTAssertEqual(moved.a.formatName, "HTTP response"); XCTAssertEqual(moved.top.headline, "HTTP response")
        let shown = try XCTUnwrap(SmartBox.answer(moved.out, tool: moved.top.tool, input: "a\nb"))
        XCTAssertEqual(shown.headline, "301 Moved Permanently")
        XCTAssertEqual(shown.rows.map(\.label), ["Status", "Meaning", "Location", "Server", "X-Powered-By"])
        XCTAssertEqual(value("Meaning", moved.out), "Permanent redirect; method may change to GET.")

        let ok = try await answer("HTTP/2 200\ncontent-type: application/json\ncache-control: no-store\n\n{\"ok\":true,\"items\":[1,2]}")
        XCTAssertEqual(ok.top.headline, "HTTP 200 OK")
        XCTAssertEqual(ok.out.text, "{\n  \"ok\": true,\n  \"items\": [\n    1,\n    2\n  ]\n}"); XCTAssertEqual(ok.out.language, .json)
        XCTAssertEqual(value("cache-control", ok.out), "no-store")
        XCTAssertNil(SmartBox.answer(ok.out, tool: ok.top.tool, input: "a\nb"), "the body is the text")
        XCTAssertEqual(ok.a.actions[1].title, "Only the JSON"); XCTAssertEqual(ok.a.actions[1].inputOverride, "{\"ok\":true,\"items\":[1,2]}")
        XCTAssertEqual(ok.a.actions[1].leftOut?.hasPrefix("Left out: HTTP/2 200"), true)

        let page = try await answer("HTTP/1.1 404 Not Found\nContent-Type: text/html\nContent-Length: 900\n\n<html><body><h1>No</h1></body></html>")
        XCTAssertEqual(page.out.language, .html); XCTAssertEqual(value("Status", page.out), "404 Not Found")
        XCTAssertTrue(value("Body", page.out)?.hasPrefix("37 of 900 bytes") == true)

        let followed = try await answer("HTTP/1.1 301 Moved Permanently\nLocation: https://example.com/\n\nHTTP/2 200\ncontent-type: text/plain\n\nHello there")
        XCTAssertEqual(value("Status", followed.out), "200 OK"); XCTAssertEqual(value("First", followed.out), "301 Moved Permanently, to https://example.com/"); XCTAssertEqual(followed.out.text, "Hello there")

        let verbose = try await answer("*   Trying 1.2.3.4:443...\n* Connected to example.com\n> GET /a HTTP/1.1\n> Host: example.com\n> \n< HTTP/1.1 200 OK\n< Content-Type: application/json\n< \n{\"a\":1}\n* Connection #0 left intact")
        XCTAssertEqual(verbose.top.tool.id, "http.reference"); XCTAssertEqual(verbose.out.text, "{\n  \"a\": 1\n}"); XCTAssertEqual(verbose.out.warnings.count, 1)
    }

    func testHeadersAndRequests() async throws {
        let bare = try await answer("Content-Type: application/json\nCache-Control: no-store\nX-Request-Id: abc-123")
        XCTAssertEqual(bare.top.headline, "HTTP headers"); XCTAssertEqual(bare.out.metadata.map(\.label), ["Content-Type", "Cache-Control", "X-Request-Id"]); XCTAssertEqual(bare.out.text, "")
        let one = try await answer("Set-Cookie: id=abc; Path=/; HttpOnly")
        XCTAssertEqual(one.a.formatName, "HTTP header"); XCTAssertEqual(one.out.metadata.map(\.value), ["id=abc; Path=/; HttpOnly", "Send a cookie to the client."])
        let request = try await answer("POST /v1/items HTTP/1.1\nHost: api.example.com\nContent-Type: application/json\n\n{\"a\":1}")
        XCTAssertEqual(request.top.tool.id, "code.to-curl")
        let read = try XCTUnwrap(request.a.actions.first { $0.tool.id == "http.reference" })
        let out = try await read.tool.run(text: "POST /v1/items HTTP/1.1\nHost: api.example.com\n\n{\"a\":1}", options: read.options)
        XCTAssertEqual(value("Method", out), "POST"); XCTAssertEqual(value("Address", out), "api.example.com/v1/items")
        // A letter, settings and a stylesheet are none of these.
        for s in ["From: a@example.com\nTo: b@example.com\nSubject: Hi\n\nHello", "host: example.com\nport: 80", "name: Ada\nage: 36"] {
            XCTAssertNotEqual(SmartBox.analyse(s, tools: ToolCatalog.all)?.actions.first?.tool.id, "http.reference", s)
        }
    }

    func testAPatternAloneIsExplained() async throws {
        for s in ["^\\d{3}-\\d{4}$", "/(\\w+)@(\\w+)\\.com/gi", "[A-Z]{2}\\d+"] {
            let r = try await answer(s)
            XCTAssertEqual(r.top.tool.id, "regex.test"); XCTAssertEqual(r.top.inputOverride, ""); XCTAssertEqual(r.top.headline, "What this pattern matches")
            XCTAssertFalse(r.out.text.contains("No matches")); XCTAssertNil(value("Matches", r.out)); XCTAssertTrue(r.out.text.contains("times") || r.out.text.contains("digit"), r.out.text)
        }
    }

    func testHalfATokenSaysWhereItStops() async throws {
        let head = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9", body = "eyJzdWIiOiIxMjM0NTY3ODkwIn0"
        for (s, place, sees) in [(head + ".eyJzdWIiOiIxMjM0NTY3", "In the payload, after 57 characters", "{\"sub\":\"1234567…"), (String(head.prefix(30)), "In the header, after 30 characters", "{\"alg\":\"HS256\",\"typ\""),
                                 (head + "." + body, "Before the signature", "\"sub\": \"1234567890\""), (head + ".", "In the payload, after 37 characters", "\"typ\": \"JWT\"")] {
            let r = try await answer(s)
            XCTAssertEqual(r.top.tool.id, "jwt.debug", s); XCTAssertEqual(r.a.formatName, "JSON Web Token, cut off", s)
            XCTAssertEqual(value("Breaks off", r.out), place, s); XCTAssertTrue(r.out.text.contains(sees), r.out.text); XCTAssertEqual(r.out.warnings.count, 1); XCTAssertNil(r.out.isValid)
        }
        let r = try await answer("SGVsbG8sIHdvcmxkISBUaGlzIGlzIGJhc2U2N")
        XCTAssertEqual(r.a.formatName, "Base64, cut off"); XCTAssertEqual(r.out.text, "Hello, world! This is base6"); XCTAssertEqual(r.out.warnings.count, 1)
        // What the payload says is not said again beside it.
        let whole = try await answer(PasteCorpus.jwt)
        XCTAssertFalse(whole.out.metadata.contains { $0.value == "1234567890" }); XCTAssertEqual(value("sub", whole.out), "Subject: whom the token is about")
    }

    func testASelfSignedCertificateIsNotAtFault() async throws {
        for name in ["cert/rsa-selfsigned.pem", "cert/ec-selfsigned.pem"] {
            let out = try await TT.run("cert.x509", TT.fixture(name))
            XCTAssertEqual(value("Signed by", out), "Itself (self-signed)"); XCTAssertEqual(out.isValid, true, name); XCTAssertFalse(out.warnings.contains { $0.contains("elf-signed") || $0.contains("398") })
        }
        // One byte of a name changed: the signature no longer holds.
        let der = try XCTUnwrap(PEM.parse(TT.fixture("cert/rsa-selfsigned.pem")).first).data
        var changed = der
        let at = try XCTUnwrap(changed.range(of: Data("rsa.example.test".utf8)))
        while let r = changed.range(of: Data("rsa.example.test".utf8)) { changed.replaceSubrange(r, with: Data("rsb.example.test".utf8)) }
        XCTAssertFalse(at.isEmpty)
        let bad = try await TT.run("cert.x509", PEM.encode(changed, label: "CERTIFICATE"))
        XCTAssertEqual(bad.isValid, false); XCTAssertEqual(value("Signed by", bad), "Itself, but the signature does not match")
    }

    func testEmojiHaveNames() async throws {
        for (s, name) in [("🎉", "party popper, U+1F389"), ("🇬🇧", "flag of United Kingdom, U+1F1EC U+1F1E7"), ("👍🏽", "thumbs up sign, medium skin, U+1F44D U+1F3FD"), ("👩‍👩‍👧", "woman, woman, girl, U+1F469 U+200D U+1F469 U+200D U+1F467")] {
            let r = try await answer(s)
            XCTAssertEqual(r.a.formatName, "Emoji"); XCTAssertEqual(SmartBox.answer(r.out, tool: r.top.tool, input: s, wants: r.top.answerFact)?.headline, name)
            XCTAssertEqual(value("Issues", r.out), "None", "a joiner inside a picture is not hidden in the text")
        }
        let mixed = "👩‍👩‍👧 café naïve", a = try XCTUnwrap(SmartBox.analyse(mixed, tools: ToolCatalog.all))
        XCTAssertEqual(SmartBox.introduction(to: mixed, a).title, "Text with an emoji")
        XCTAssertTrue(Emoji.all(in: "1 + 2 = 3 © *").isEmpty)
    }

    func testErrorsAreExplained() throws {
        let s = "npm ERR! code ERESOLVE\nnpm ERR! ERESOLVE unable to resolve dependency tree\nnpm ERR! Found: react@18.2.0", a = try XCTUnwrap(SmartBox.analyse(s, tools: ToolCatalog.all))
        XCTAssertEqual(SmartBox.introduction(to: s, a).title, "npm error, 3 lines"); XCTAssertEqual(SmartBox.introduction(to: s, a).detail, "Two packages ask for different versions of the same package.")
        for s in ["Note: no such file or directory exists in my head", "The error: it was me", "fatal attraction", "npm is a package manager"] { XCTAssertNil(Detect.commandError(s), s) }
    }

    func testYearsAndMonths() {
        let now = Date(timeIntervalSince1970: 1_798_300_000), month = 2_629_746.0
        for (months, said) in [(31.0, "2 years 7 months"), (36, "3 years"), (24, "2 years"), (25, "2 years 1 month"), (107, "8 years 11 months"), (300, "25 years")] {
            XCTAssertEqual(UnixTimeTool.relative(now.addingTimeInterval(-months * month), to: now), said + " ago")
        }
    }

    func testAnEnvFileWithRemarksIsValid() async throws {
        let small = try await TT.run("env.inspect", "name=x\nPORT=\nA=1"), broken = try await TT.run("env.inspect", "A=1\nnonsense")
        XCTAssertEqual(small.isValid, true); XCTAssertFalse(small.warnings.isEmpty); XCTAssertEqual(broken.isValid, false)
    }
}
