import XCTest
@testable import BitlatheCore
@testable import BitlatheTools
@testable import BitlatheUI

/// A few characters can ask for work without an end. It is stopped, says so, and leaves nothing running.
final class TimeLimitTests: XCTestCase {
    private let endless = String(repeating: "a", count: 44) + "b"

    func testAPatternThatNeverEndsIsStopped() async throws {
        for engine in ["icu", "js"] {
            let start = Date()
            do {
                let out = try await TT.run("regex.test", endless, ["pattern": .string("(a+)+$"), "engine": .string(engine)])
                XCTFail("\(engine): \(out.text)")
            } catch let e as ToolError { XCTAssertTrue(e.message.contains("without an answer"), e.message) }
            XCTAssertLessThan(Date().timeIntervalSince(start), 12)
        }
        // The same pattern has an answer here.
        for engine in ["icu", "js"] {
            let out = try await TT.run("regex.test", "xaaa", ["pattern": .string("(a+)+$"), "engine": .string(engine)])
            XCTAssertEqual(TT.meta(out, "Matches"), "1")
        }
    }

    func testAPatternIsDroppedWhenNobodyWaits() async throws {
        let text = endless
        let work = Task { try await TT.run("regex.test", text, ["pattern": .string("(a+)+$")]) }
        try await Task.sleep(for: .milliseconds(200))
        let start = Date()
        work.cancel()
        _ = await work.result
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }

    func testPatternsOfASchemaAndAQuery() async throws {
        let schema = #"{"type":"string","pattern":"(a+)+$"}"#
        XCTAssertThrowsError(try JSONSchemaValidator.validate(.string(endless), against: try JSONParser.parse(schema)))
        do { _ = try await TT.run("json.format", "[{\"n\":\"\(endless)\"}]", ["query": .string("$[?(@.n =~ /(a+)+$/)]")]); XCTFail("no error") }
        catch let e as ToolError { XCTAssertTrue(e.message.contains("without an answer"), e.message) }
    }

    func testAScriptThatNeverEndsLetsGoOfTheProcessor() async throws {
        let script = try XCTUnwrap(UserScript(url: URL(fileURLWithPath: "/tmp/loop.js"), source: "function main(input) { while (true) {} }"))
        XCTAssertThrowsError(try script.run(ToolInput(text: "x")))
        func used() -> Double { var u = rusage(); getrusage(RUSAGE_SELF, &u); return Double(u.ru_utime.tv_sec) + Double(u.ru_utime.tv_usec) / 1e6 }
        try await Task.sleep(for: .seconds(2))
        let before = used()
        try await Task.sleep(for: .seconds(1))
        XCTAssertLessThan(used() - before, 0.5)
    }

    func testTheRuntimeGoesOnAfterAStop() async throws {
        let bundle = JSRuntime.Bundle(name: "timeLimitTest", scripts: [])
        let work = Task { try await JSRuntime.shared.evaluate("while (true) {}", in: bundle) }
        try await Task.sleep(for: .milliseconds(100))
        work.cancel()
        do { _ = try await work.value; XCTFail("no error") } catch is CancellationError {}
        let next = try await JSRuntime.shared.evaluate("return String(1 + 1)", in: bundle)
        XCTAssertEqual(next, "2")
    }

    func testMatchesAreAllCountedAndReplaced() async throws {
        let text = String(repeating: "a ", count: 12_000)
        for engine in ["icu", "js"] {
            let out = try await TT.run("regex.test", text, ["pattern": .string("(?<x>a)"), "engine": .string(engine), "replacement": .string("[$1]")])
            XCTAssertEqual(TT.meta(out, "Matches"), "12000"); XCTAssertEqual(TT.facet(out, "Replaced"), String(repeating: "[a] ", count: 12_000))
        }
        let first = try await TT.run("regex.test", "aa", ["pattern": .string("a"), "flags": .string(""), "replacement": .string("b")])
        XCTAssertEqual(TT.facet(first, "Replaced"), "ba"); XCTAssertEqual(TT.meta(first, "Matches"), "1")
    }

    /// The answer to the text before never stands beside the new text for longer than a moment.
    @MainActor func testAnOldAnswerGoes() async throws {
        let s = ToolSession(tool: TT.tool("regex.test"), input: "xaaa", options: ["pattern": .string("(a+)+$")])
        while s.runCount == 0 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNotNil(s.output)
        s.inputText = endless
        let end = Date().addingTimeInterval(4)
        while !s.isSlow, Date() < end { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(s.isSlow); XCTAssertNil(s.output)
        s.pause()
        XCTAssertFalse(s.isSlow); XCTAssertFalse(s.isRunning)
        s.inputText = "aaa"
        s.resume()
        let later = Date().addingTimeInterval(4)
        while s.output == nil, Date() < later { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(s.output?.metadata.first?.value, "1")
    }

    func testSumsAreExact() async throws {
        let sum = try await TT.run("json.format", "[0.1, 0.2, 1234567890123456789]", ["query": .string(". | add")]).text
        XCTAssertEqual(sum, "1234567890123456789.3")
        let sorted = try await TT.run("json.format", "[1234567890123456790, 1234567890123456789]", ["query": .string(". | sort")]).text
        XCTAssertLessThan(try XCTUnwrap(sorted.range(of: "789")).lowerBound, try XCTUnwrap(sorted.range(of: "790")).lowerBound)
    }
}
