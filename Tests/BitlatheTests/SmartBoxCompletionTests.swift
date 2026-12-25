import XCTest
@testable import BitlatheCore
@testable import BitlatheTools

final class SmartBoxCompletionTests: XCTestCase {
    let tools = ToolCatalog.all

    private func completions(_ s: String) -> [String] { SmartBox.completions(for: s, tools: tools).map(\.text) }

    func testAHalfTypedRequestIsFinishedInWaysThatWork() throws {
        let found = completions("give me 2")
        XCTAssertEqual(found.first, "give me 2 uuids")
        XCTAssertTrue(found.contains("give me 2 passwords"), "\(found)")
        XCTAssertGreaterThanOrEqual(found.count, 4)
        XCTAssertEqual(completions("give me 1 ").first, "give me 1 uuid")
        XCTAssertEqual(completions("Give me 2 pas").first, "Give me 2 passwords", "what was typed stays as typed")
        XCTAssertTrue(completions("what time is it in").contains("what time is it in tokyo"))
    }

    func testOneLetterIsEnoughAndEveryOfferIsUnderstood() {
        XCTAssertEqual(completions("g").first, "give me 2 uuids")
        for typed in ["a", "c", "d", "g", "giv", "give me", "give me ", "give me a", "h", "j", "m", "p", "s", "sha", "t", "u", "w", "5 ", "convert", "time"] {
            for c in SmartBox.completions(for: typed, tools: tools) where c.opens == nil {
                XCTAssertEqual(SmartBox.analyse(c.text, tools: tools)?.kind, .command, "\(typed) → \(c.text)")
                XCTAssertFalse(c.gives.isEmpty, c.text)
                XCTAssertTrue(c.typed == 0 || c.text.lowercased().hasPrefix(typed.lowercased()), "\(typed) → \(c.text)")
            }
        }
    }

    func testAToolIsOfferedByItsName() throws {
        let json = SmartBox.completions(for: "json", tools: tools)
        XCTAssertEqual(json.first?.opens, "json.format", "a whole name comes first")
        XCTAssertTrue(json.contains { $0.opens == nil }, "and requests about it follow")
        XCTAssertNotNil(SmartBox.completions(for: "reg", tools: tools).last?.opens)
        XCTAssertFalse(completions("hello").contains("helloWorld to snake case"))
    }

    func testNothingIsOfferedForOtherText() {
        for s in ["", "  ", "zzqx", "{\"id\"", "a line\nanother", "the meeting moved to thursday afternoon"] { XCTAssertEqual(completions(s), [], s) }
        XCTAssertEqual(SmartBox.completions(for: "g", tools: tools, limit: 0), [])
        XCTAssertFalse(completions("2 uuids").contains("2 uuids"), "already typed")
    }

    func testChoicesDiffer() {
        for typed in ["g", "give me 2", "s", "c"] {
            let all = SmartBox.completions(for: typed, tools: tools)
            XCTAssertLessThanOrEqual(all.count, 6)
            XCTAssertEqual(Set(all.map(\.id)).count, all.count)
            for (_, same) in Dictionary(grouping: all, by: \.symbol) { XCTAssertLessThanOrEqual(same.count, 4) }
        }
    }

    // MARK: Unfinished documents

    func testEveryBeginningOfADocumentIsUnfinishedAndNotWrong() {
        for whole in [#"{"id": 7, "ok": true, "tags": ["a", "b\"c"], "n": {"x": null, "y": -1.5e3}}"#, #"[1, [2, "three"], {"a": []}]"#, "{\n  \"a\": \"ü\"\n}"] {
            for i in 1..<whole.count {
                XCTAssertNotNil(SmartBox.stillToClose(String(whole.prefix(i))), String(whole.prefix(i)))
            }
            XCTAssertNil(SmartBox.stillToClose(whole), whole)
        }
        XCTAssertEqual(SmartBox.stillToClose(#"{"a": [1, "b"#), "\"]}")
        XCTAssertEqual(SmartBox.stillToClose("{"), "}")
        XCTAssertNotNil(SmartBox.stillToClose("{name: 'x'"), "bare keys may be meant")
    }

    func testMistakesAreNotCalledUnfinished() {
        for s in [#"{"a" 1"#, #"{"a": 1 "b""#, #"{"a": }"#, "[1, 2}", #"{"a": 1,, "#, #"{"a": 1}}"#, #"{"a": nope, "#, "[draft] notes", "hello", ""] {
            XCTAssertNil(SmartBox.stillToClose(s), s)
        }
    }

    func testMarkup() {
        XCTAssertEqual(SmartBox.stillToClose("<note><to>Ada"), "</to></note>")
        XCTAssertEqual(SmartBox.stillToClose("<note><t"), ">")
        XCTAssertNil(SmartBox.stillToClose("<note><to>Ada</to></note>"))
        XCTAssertNil(SmartBox.stillToClose("<a></b>"), "a mistake")
        XCTAssertNil(SmartBox.stillToClose("<br>"))
    }

    // MARK: Long documents

    func testLongValidJSONIsNoGuess() throws {
        for items in [700, 1500, 9000] {
            let json = "[" + (0..<items).map { #"{"id": \#($0), "name": "User \#($0)", "tags": ["a", "b"], "email": "u\#($0)@example.com"}"# }.joined(separator: ",\n") + "]"
            let a = try XCTUnwrap(SmartBox.analyse(json, tools: tools))
            XCTAssertEqual(a.formatKey, "json.format", "\(json.utf8.count) bytes")
            XCTAssertEqual(a.certainty, .sure, "\(json.utf8.count) bytes")
            XCTAssertTrue(a.actions.contains { $0.title == "Validate" }, "\(json.utf8.count) bytes")
            XCTAssertTrue(a.actions.contains { $0.title == "Minify" }, "\(json.utf8.count) bytes")
        }
    }
}
