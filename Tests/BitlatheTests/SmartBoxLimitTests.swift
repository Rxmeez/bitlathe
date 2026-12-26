import XCTest
@testable import BitlatheCore
@testable import BitlatheTools

/// What the box says it does not do: a part of a request that a tool passes over, and requests for no tool here.
final class SmartBoxLimitTests: XCTestCase {
    typealias Advisor = SmartBox.Advisor
    let tools = ToolCatalog.all

    func screen(_ text: String) async throws -> SmartBox.Analysis {
        await Advisor.withSuggestions(try XCTUnwrap(SmartBox.analyse(text, tools: tools)), for: text, tools: tools)
    }
    /// As if the rules had understood nothing: they learn, and these tests are about what is left to say then.
    func unread(_ text: String) async -> SmartBox.Analysis { await Advisor.withSuggestions(.nothingRead, for: text, tools: tools) }

    // MARK: Parts passed over

    func testThePartAToolPassesOverIsNamed() async throws {
        for (text, tool, part) in [
            ("3 uuids uppercase, comma separated", "id.generate", "comma separated"),
            ("10 random numbers between 1 and 6 and sum them", "random.number", "sum them"),
            ("id,name,age\n1,Ann,34\n2,Bo,19\n3,Cy,41\n\nonly rows where age > 30 as json", "convert.json-csv", "where age > 30"),
            ("sha256 of \"marmalade\" ignoring the vowels", "hash.generate", "ignoring the vowels"),
        ] {
            let found = await unread(text).actions.first { $0.tool.id == tool }
            let row = try XCTUnwrap(found, text)
            XCTAssertTrue(row.unmet?.contains(part) == true, "\(text): \(row.unmet ?? "nothing said")")
        }
    }

    func testAPictureOfAnAddressHoldsOnlyTheAddress() async throws {
        let made = try await screen("qr code for https://example.org/tickets in green with a logo").actions.first, code = try XCTUnwrap(made)
        XCTAssertEqual(code.tool.id, "qr.code")
        XCTAssertEqual(code.inputOverride, "https://example.org/tickets")
        XCTAssertEqual(code.unmet, "in green with a logo")
    }

    func testTheRulesReadARequestWithoutItsCondition() async throws {
        let cron = try await screen("cron for every day at 7 but not on bank holidays")
        // The part that is known is answered, and the condition is named beside it.
        XCTAssertEqual(cron.kind, .command)
        XCTAssertEqual(cron.actions.first?.tool.id, "cron.parse")
        XCTAssertEqual(cron.actions.first?.unmet, "not on bank holidays")
    }

    func testReasonsAndPlacesAreNotParts() async throws {
        for text in [
            "who can read a file with permissions 640", "pull this link apart https://example.org:8443/a/b?x=1&y=2#top", "could use three uuids over here", "I need a primary key for a new row",
            "a uuid that sorts by time", "something my phone camera can open for https://example.com"
        ] {
            let found = await unread(text).actions.first, first = try XCTUnwrap(found)
            XCTAssertNil(first.unmet, text)
        }
    }

    func testANumberThatReadsTwoWaysIsOfferedBothWays() async throws {
        let q = try XCTUnwrap(Advisor.query(for: "hex of 101 in binary", analysis: .nothingRead, tools: tools))
        // Whatever base the model settles on, it is not believed.
        let pick = await Advisor.pick(for: q, in: "hex of 101 in binary", analysis: .nothingRead, tools: tools) { _ in #"{"tool":"number.base","options":{"inputBase":"16"}}"# }
        XCTAssertFalse(try XCTUnwrap(pick).isAnswer)
        XCTAssertNotNil(pick?.action.reading)
        for text in ["hex of 101 in binary", "101 in hex to binary"] {
            let rows = await unread(text).actions.filter { $0.tool.id == "number.base" }
            XCTAssertEqual(rows.map(\.title), ["101 read as hex", "101 read as binary"], text)
            let merged = Advisor.choices(rows, with: try XCTUnwrap(pick).action, request: text)
            XCTAssertEqual(merged.map(\.title), rows.map(\.title), "the model does not know better")
        }
        XCTAssertEqual(Advisor.Given.options(for: try XCTUnwrap(tools.first { $0.id == "number.base" }), in: "101 from hex to binary")["inputBase"], .string("16"))
        XCTAssertNil(Advisor.Given.options(for: try XCTUnwrap(tools.first { $0.id == "number.base" }), in: "255 in hex")["inputBase"])
    }

    func testAPickThatLeavesSomethingUndoneDoesNotOvertake() async throws {
        let request = "only rows where age > 30 as json", rows = await unread("id,name,age\n1,Ann,34\n2,Bo,19\n3,Cy,41\n\n" + request).actions
        XCTAssertEqual(rows.first?.tool.id, "convert.json-csv")
        var table = SmartBox.Action(key: "csv.viewer", tool: try XCTUnwrap(tools.first { $0.id == "csv.viewer" }), options: [:], then: nil, inputOverride: nil, opensTool: false,
                                    title: "Table", detail: nil, reason: "Picked by the on-device model", confidence: 0.5, learned: 0)
        table.unmet = "where age > 30"
        XCTAssertEqual(Advisor.choices(rows, with: table, request: request).first?.tool.id, "convert.json-csv")
    }

    // MARK: Nothing here does that

    func testWhatNoToolCanDoIsSaid() async throws {
        for (text, title) in [
            ("is github down rn", "Bitlathe works offline"), ("whats the weather in leeds", "Bitlathe works offline"), ("deploy this branch to staging", "Bitlathe can’t deploy or run things"),
            ("write unit tests for my whole repo", "Bitlathe can’t write or summarise"), ("send this to the #backend slack channel\nbuild 412 is green", "Bitlathe can’t send anything"),
            ("translate good morning into french", "Bitlathe can’t translate languages"),
        ] {
            let analysis = try await screen(text)
            XCTAssertEqual(analysis.refusal?.title, title, text)
            XCTAssertLessThanOrEqual(analysis.actions.count, 3, text)
            XCTAssertEqual(SmartBox.introduction(to: text, analysis).title, title)
        }
    }

    func testAHashIsNotReversedButCanBeChecked() async throws {
        let hash = "$2b$10$N9qo8uLOickgx2ZMRZoMyeIjZAgcfl7p92ldGxad68LJZdL17lhWy"
        let analysis = try await screen("reverse this bcrypt hash \(hash)")
        XCTAssertEqual(analysis.refusal?.title, "A hash can’t be reversed")
        XCTAssertEqual(analysis.actions.first?.tool.id, "password.hash")
        XCTAssertEqual(analysis.actions.first?.options["hash"], .string(hash))
        XCTAssertEqual(analysis.actions.first?.options["mode"], .string("verify"))
    }

    func testProseNonsenseAndRealRequestsAreNotRefused() async throws {
        for text in [
            "Hey team, the release moved to Thursday. Please finish reviews by Wednesday noon.", "lgtm, ship it", "asdf;lkj", "TODO ask dan about the thing", "ok", "???",
            "The server is down again.", "what does the server mean by 418", "why would a server send 422", "merge these two lists\na\nb", "sha256 of hello", "Deploy finished for the staging branch.",
        ] {
            let analysis = try await screen(text)
            XCTAssertNil(analysis.refusal, text)
            XCTAssertNil(Advisor.withNoTool(analysis, for: text, tools: tools).refusal, text)
        }
    }

    func testNoToolIsOnlySaidWhereNoWordNamesOne() async throws {
        func title(_ text: String) -> String? { Advisor.withNoTool(.nothingRead, for: text, tools: tools).refusal?.title }
        XCTAssertEqual(title("can you water the plants"), "No tool here does that")
        XCTAssertNil(title("can you give me a ulid"), "we have that; it was only misunderstood")
        XCTAssertNil(title("the plants need water"), "nobody asked")
    }

    // MARK: Weak words, and what is handed over

    func testOneEverydayWordNamesNoTool() async throws {
        let ok = try await screen("ok")
        XCTAssertNotEqual(ok.actions.first?.tool.id, "color.convert")
        XCTAssertLessThan(Advisor.strength(of: "convert.units", in: "write unit tests for my repo"), 1)
    }

    func testReplacingIsHandedOver() async throws {
        let text = "replace foo with bar\nfoo is not food, foo!"
        let found = await unread(text).actions.first, row = try XCTUnwrap(found)
        XCTAssertEqual(row.tool.id, "regex.test")
        let output = try await row.tool.run(ToolInput(text: try XCTUnwrap(row.inputOverride)), options: row.options)
        XCTAssertEqual(output.text, "bar is not bard, bar!")
        XCTAssertEqual(Advisor.Given.replacement(in: "swap every tab for a comma")?.from, "\t")
        XCTAssertEqual(Advisor.Given.replacement(in: "replace \"a.b\" with \"$1\"")?.to, "$1")
        XCTAssertNil(Advisor.Given.replacement(in: "switch this to yaml"))
    }

    func testAKeyIsNamedAndNotCounted() async throws {
        let analysis = try await screen("AKIAIOSFODNN7EXAMPLE")
        XCTAssertEqual(SmartBox.introduction(to: "AKIAIOSFODNN7EXAMPLE", analysis).title, "AWS access key ID")
        XCTAssertNotEqual(analysis.actions.first?.tool.id, "string.inspect")
        XCTAssertTrue(analysis.isSensitive)
    }
}

private extension SmartBox.Analysis {
    static let nothingRead = SmartBox.Analysis(kind: .words, formatKey: "words", formatName: "Text", confidence: 0.4, actions: [], isSensitive: false)
}
