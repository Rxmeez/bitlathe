import XCTest
@testable import BitlatheCore
@testable import BitlatheTools

/// A title that only says the request again gives its place to the answer, and a fact that another one says is not shown.
final class SmartBoxTitleTests: XCTestCase {
    func testTitlesThatOnlyRepeatTheRequest() {
        for (request, title) in [
            ("15% of 240", "15% of 240"), ("what is 15 percent of 240", "15% of 240"), ("3+4*2", "3 + 4 × 2"), ("10-3", "10 − 3"),
            ("what time is it in tokyo", "Time in Tokyo"), ("255 in hex", "255 in hex"), ("0xff in decimal", "0xff in decimal"),
            ("1.5gb in mb", "1.5 GB in MB"), ("72f in c", "72 °F in °C"), ("10 miles to kilometres", "10 miles in km"),
            ("how many km in 10 miles", "10 miles in km"), ("sha256 of hello", "SHA-256 of “hello”"), ("#3b82f6 to rgb", "#3b82f6 in RGB"),
        ] { XCTAssertTrue(SmartBox.repeats(title: title, request: request), "\(title) for \(request)") }
    }

    func testTitlesThatSayMoreThanTheRequestStay() {
        for (request, title) in [
            ("2 uuids", "2 UUIDs, version 4"), ("tokyo", "Time in Tokyo"), ("roll 2d6", "2 dice"), ("now", "Current time"), ("chmod 755", "File permissions"),
            ("10 km in miles", "10 miles in km"), ("3+4*2", "3 + 4 − 2"), ("15% of 240", "15% of 2400"), ("240", ""), ("", "Text details"),
        ] { XCTAssertFalse(SmartBox.repeats(title: title, request: request), "\(title) for \(request)") }
    }

    private func answer(_ text: String) async throws -> SmartBox.Answer {
        let action = try XCTUnwrap(SmartBox.analyse(text, tools: ToolCatalog.all)?.actions.first)
        let input = action.inputOverride ?? text
        let output = try await action.tool.run(text: input, options: action.options)
        return try XCTUnwrap(SmartBox.answer(output, tool: action.tool, input: input, wants: action.answerFact))
    }

    func testADateThatNamesItsDayHasNoRowForTheDay() async throws {
        for text in ["1700000000", "what time is it in tokyo"] {
            let labels = try await answer(text).rows.map(\.label)
            XCTAssertFalse(labels.contains("Day"), text)
            XCTAssertTrue(labels.contains { $0.hasPrefix("Local (") }, text)
            XCTAssertTrue(labels.contains("Unix seconds"), text)
        }
    }

    func testTheFactThatWasAskedForStaysThoughAnotherSaysIt() async throws {
        let day = try await answer("what day of the week is 13 march 2024")
        XCTAssertEqual(day.headline, "Wednesday")
        XCTAssertEqual(day.rows.first?.value, "Wednesday")
    }

    func testNumbersThatHappenToBeAlikeAllStay() {
        let rows = [MetaRow("Address", "10.0.0.1"), MetaRow("Hosts", "10"), MetaRow("Letters", "4"), MetaRow("Words", "4"), MetaRow("Kind", "v4"), MetaRow("Hex", "face", style: .mono), MetaRow("Say", "a face")]
        XCTAssertEqual(SmartBox.withoutRepeats(rows, keepsFirst: false), rows)
    }

    func testAFactUnderTwoNamesIsShownOnce() {
        let rows = [MetaRow("Extensions", ".png"), MetaRow("Extensions (system)", ".png"), MetaRow("Day", "Friday"), MetaRow("Date", "Friday, 1 May")]
        XCTAssertEqual(SmartBox.withoutRepeats(rows, keepsFirst: true).map(\.label), ["Extensions", "Date"])
    }
}
