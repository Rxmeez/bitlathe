import XCTest
@testable import BitlatheCore
@testable import BitlatheTools

/// Requests in more than one part, and words beside data: each part is done or named.
final class SmartBoxClauseTests: XCTestCase {
    private static let json = #"{"b":1,"a":[1,2]}"#

    private static let tools = ToolCatalog.all
    private func first(_ text: String) -> SmartBox.Action? { SmartBox.analyse(text, tools: Self.tools)?.actions.first }
    private func screen(_ text: String) async throws -> SmartBox.Analysis {
        let analysis = try XCTUnwrap(SmartBox.analyse(text, tools: Self.tools), text)
        return await SmartBox.Advisor.withSuggestions(analysis, for: text, tools: Self.tools)
    }
    private func run(_ a: SmartBox.Action) async throws -> ToolOutput {
        try await a.tool.run(ToolInput(.text(a.inputOverride ?? "")), options: a.options)
    }

    func testAClauseIsDoneOrNamed() async throws {
        let done: [(String, String)] = [
            ("format this json but sort the keys", "sortKeys"), ("format this json, keys sorted", "sortKeys"), ("format this json and sort the keys", "sortKeys"), ("prettify this json with the keys in order", "sortKeys"),
            ("format this json with tabs", "indent"), ("format this json using tabs", "indent"),
        ]
        for (text, option) in done {
            let a = try await screen(text + " " + Self.json).actions[0]
            XCTAssertEqual(a.tool.id, "json.format", text); XCTAssertNotNil(a.options[option], text); XCTAssertNil(a.unmet, text)
        }
        let named: [(String, String, String)] = [
            ("format this json and email it to bob \(Self.json)", "json.format", "email it to bob"), ("format this json with 2 spaces but translate the values \(Self.json)", "json.format", "translate the values"),
            ("uuid v7, and tell bob about it", "id.generate", "tell bob about it"),
            ("time in tokyo, and is that a holiday there?", "time.unix", "is that a holiday there"), ("convert 5 km to miles but round it to the metre", "convert.units", "round it to the metre"),
            ("\(Self.json) but for a java dev", "json.format", "but for a java dev"), ("\(Self.json) explain it to my boss", "json.format", "explain it to my boss"),
            ("format this json with 3 spaces \(Self.json)", "json.format", "3 spaces"), ("a password with at least 5 letters", "random.string", "at least 5 letters"),
        ]
        for (text, tool, left) in named {
            let s = try await screen(text), a = s.actions[0]
            XCTAssertEqual(a.tool.id, tool, text); XCTAssertNotEqual(s.kind, .words, text); XCTAssertTrue(a.unmet?.contains(left) == true, "\(text): \(a.unmet ?? "nothing")")
        }
    }

    func testAnOrderThatIsKeptAnywayIsNotLeftOver() async throws {
        let a = try await screen("minify this but keep the key order " + Self.json).actions[0]
        XCTAssertEqual(a.options["mode"], .string("minify")); XCTAssertNil(a.unmet)
        for text in ["3 march, room 12", "cron every 7 hours and 10 minutes", "3 uuids and email them"] { XCTAssertNotEqual(SmartBox.analyse(text, tools: Self.tools)?.kind, .command, text) }
    }

    func testContrastSaysWhetherItPasses() async throws {
        for (text, answer) in [("contrast of #777 on white, does it pass AA?", "4.48:1, fails AA"), ("contrast between #333 and #eee, is it AAA?", "10.89:1, passes AAA"), ("is #767676 on white accessible?", "4.54:1, passes AA"),
                               ("does #555 on #ddd pass wcag", "5.49:1, passes AA"), ("contrast of white on black", "21.00:1, passes AAA"), ("what is the contrast ratio of white on #0a7 and does that pass AA", "2.99:1, fails AA")] {
            let a = try XCTUnwrap(first(text), text), out = try await run(a)
            XCTAssertEqual(a.unmet, nil, text)
            let shown = SmartBox.answer(out, tool: a.tool, input: a.inputOverride ?? "", wants: a.answerFact)
            XCTAssertTrue(shown?.headline?.hasPrefix(answer) == true, "\(text): \(shown?.headline ?? "nothing")")
        }
    }

    func testTwoWishesAreTwoAnswers() async throws {
        let wishes: [(String, [String])] = [
            ("i need a uuid and also a 16 char password", ["UUID", "Password"]), ("2 uuids and 3 passwords", ["UUID 1", "UUID 2", "Password 1", "Password 2", "Password 3"]),
            ("five ulids and a uuid", ["ULID 1", "ULID 2", "ULID 3", "ULID 4", "ULID 5", "UUID"]), ("md5 of cat and a uuid", ["MD5 of “cat”", "UUID"]), ("a password, a uuid and a pin", ["Password", "UUID", "PIN"]),
            ("sha256 of hello and base64 of hello", ["SHA-256 of “hello”", "“hello” in Base64"]), ("what is 5 km in miles and 10 kg in pounds", ["5 km in miles", "10 kg in lb"]), ("time in tokyo and a random pin", ["Time in Tokyo", "PIN"]),
            ("a uuid plus a password", ["UUID", "Password"]), ("a ulid as well as two pins", ["ULID", "PIN 1", "PIN 2"]),
        ]
        for (text, labels) in wishes {
            let a = try XCTUnwrap(first(text), text)
            XCTAssertEqual(a.tool.id, SmartBox.wishesID, text)
            let out = try await run(a), answer = SmartBox.answer(out, tool: a.tool, input: "", wants: a.answerFact)
            XCTAssertEqual(answer?.rows.map(\.label), labels, text)
        }
        let many = try XCTUnwrap(first("20 uuids and a password")), text = try await run(many).payload.text ?? ""
        XCTAssertEqual(text.split(separator: "\n").count, 23)
        for text in ["a password with 3 digits and 2 symbols", "random number between 1 and 10", "md5 and sha1 of hello", "5 people with a name and an email", "username and password", "between a rock and a hard place", "hash the user and a password",
                     "a password with a symbol and a digit", "sort these and remove the duplicates: b, a, b", "days between 1 may and 3 june", "255 in binary and hex", "time in tokyo and london"] {
            XCTAssertNotEqual(first(text)?.tool.id, SmartBox.wishesID, text)
        }
    }

    func testEveryFormatInEveryOrderOfWords() throws {
        let object = #"{"name":"api"}"#
        let formats = [("yaml", "convert.yaml-json"), ("toml", "convert.json-toml"), ("xml", "convert.json-xml"), ("typescript", "json.to-code")]
        for (format, tool) in formats {
            for text in ["as \(format) pls \(object)", "\(format) \(object)", "\(format) pls \(object)", "\(object) as \(format) pls", "make this \(format) \(object)", "can i get this as \(format) \(object)", "\(object) now in \(format) please", "to \(format) \(object)",
                         "\(object)\n\(format) please", "can this be \(format)? \(object)"] {
                XCTAssertEqual(first(text)?.tool.id, tool, text)
                XCTAssertEqual(first(text)?.inputOverride, object, text)
            }
        }
        for text in ["is this yaml? \(object)", "here is my json \(object)", "my json file \(object)", "why is this not yaml \(object)", "what is yaml \(object)", "json\nyaml\ntoml", "format: json\nname: a", "name,yaml\n1,2", "swift\nkotlin", "code \(object)"] {
            XCTAssertFalse(["convert.", "json.to-code"].contains { first(text)?.tool.id.hasPrefix($0) == true }, text)
        }
    }

    func testTheTextIsStillToCome() {
        for text in ["sha256 of", "md5 of", "sha512 of:", "base64 encode", "md5 for", "sha1 of the", "url encode", "hash of", "crc32 of", "base64 of"] {
            XCTAssertNotEqual(SmartBox.analyse(text, tools: Self.tools)?.kind, .command, text)
        }
        XCTAssertEqual(first("sha256 of office")?.inputOverride, "office")
    }

    func testOtherColoursOutOfOne() async throws {
        for (text, hex) in [("lighten #333 by 20%", "#666666"), ("20% lighter than #333", "#666666"), ("make #666 20% darker", "#333333"), ("darken #666 by 20 percent please", "#333333"), ("#000 at 50% opacity", "#00000080"), ("#000 with 50% alpha", "#00000080"),
                            ("lighten #333", "#666666"), ("desaturate #ff0000 by 100%", "#808080"), ("mix #fff with #fff", "#FFFFFF"), ("#333 20% lighter", "#666666")] {
            let a = try XCTUnwrap(first(text), text), out = try await run(a)
            XCTAssertEqual(SmartBox.fact("HEX", in: out)?.value, hex, text)
        }
        for text in ["lighten the mood by 20%", "mix flour and water", "darken the room", "make it lighter", "saturate the market", "tomato soup 20% lighter", "blend coffee with milk", "20% lighter than air", "transparent pricing", "mix it up"] {
            XCTAssertNotEqual(first(text)?.tool.id, "color.convert", text)
        }
    }

    func testNoQuotesNobodyWrote() async throws {
        for (text, result) in [("escape this for html: <a href=\"x\">Tom & Jerry</a>", "&lt;a href=&quot;x&quot;&gt;Tom &amp; Jerry&lt;/a&gt;"), ("url encode a \"b\" c", "a%20%22b%22%20c"), ("escape this for sql: it's", "it''s"), ("escape for json: a\tb", "a\\tb"),
                               ("slugify Héllo Wörld: the Sequel!", "hello-world-the-sequel"), ("slug of Straße & Co. (2024)", "strasse-co-2024")] {
            let a = try XCTUnwrap(first(text), text), out = try await run(a)
            XCTAssertEqual(out.payload.text, result, text)
        }
        let kept = try await TT.run("text.case", "Ärger im Büro", ["target": .string("slug"), "accents": .bool(true)])
        XCTAssertEqual(kept.payload.text, "ärger-im-büro")
    }

    func testNumbersWithConditionsAndLimits() async throws {
        let checks: [(String, @Sendable (Int) -> Bool)] = [
            ("5 random even numbers between 10 and 50", { $0 % 2 == 0 && 10...50 ~= $0 }), ("30 random odd numbers", { $0 % 2 == 1 }), ("40 random primes under 30", { [2, 3, 5, 7, 11, 13, 17, 19, 23, 29].contains($0) }),
            ("10 random multiples of 5 between 0 and 200", { $0 % 5 == 0 }), ("50 random numbers from 1 to 6 that are not 3", { $0 != 3 && 1...6 ~= $0 }), ("50 random numbers between 1 and 10 but not 7", { $0 != 7 }), ("20 random numbers divisible by 7 between 1 and 100", { $0 % 7 == 0 }),
        ]
        for (text, holds) in checks {
            let a = try XCTUnwrap(first(text), text), out = try await run(a)
            let numbers = (out.payload.text ?? "").split(separator: "\n").compactMap { Int($0) }
            XCTAssertEqual(numbers.count, a.options["count"]?.intValue, text); XCTAssertTrue(numbers.allSatisfy(holds), "\(text): \(numbers)"); XCTAssertNil(a.unmet, text)
        }
        let ids = try await run(XCTUnwrap(first("5000 uuids")))
        XCTAssertEqual(ids.payload.text?.split(separator: "\n").count, 5000); XCTAssertEqual(ids.warnings, [])
        let more = try await run(XCTUnwrap(first("5000000 uuids")))
        XCTAssertEqual(more.payload.text?.split(separator: "\n").count, 100_000); XCTAssertEqual(more.warnings.count, 1)
    }

    func testAtLeastIsNotExactly() async throws {
        for (text, set, n, length) in [("a password with at least 3 digits", CharacterSet.decimalDigits, 3, 20), ("i need a password thats at least 20 chars, no ambiguous characters and at least 2 digits", .decimalDigits, 2, 20), ("a 16 character password with at least 4 capitals", .uppercaseLetters, 4, 16),
                                       ("password with 3 digits and 2 symbols, 14 long", .decimalDigits, 3, 14), ("random string of 12 characters with at least 4 digits", .decimalDigits, 4, 12), ("4 passwords, 10 long, min 2 digits", .decimalDigits, 2, 10)] {
            let a = try XCTUnwrap(first(text), text), out = try await run(a)
            for password in (out.payload.text ?? "").split(separator: "\n") {
                XCTAssertEqual(password.count, length, text); XCTAssertGreaterThanOrEqual(password.unicodeScalars.count(where: set.contains), n, text)
            }
            XCTAssertNil(a.unmet, text)
        }
        XCTAssertEqual(first("12 digit password")?.options["length"], .int(12))
    }
}
