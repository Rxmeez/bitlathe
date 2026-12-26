import XCTest
@testable import BitlatheCore
@testable import BitlatheTools

final class NothingToCopyTests: XCTestCase {
    func testAnAnswerThatOnlySaysThereIsNoneCannotBeCopied() async throws {
        let none = try await TT.run("regex.test", "abc", ["pattern": .string("x")])
        XCTAssertTrue(none.isNotice)
        let some = try await TT.run("regex.test", "abc", ["pattern": .string("b")])
        XCTAssertFalse(some.isNotice)
    }

    func testOneFieldIsAPlainList() async throws {
        let tools = ToolCatalog.all
        let action = try XCTUnwrap(SmartBox.analyse("a test credit card number", tools: tools)?.actions.first)
        let out = try await action.tool.run(text: "", options: action.options)
        XCTAssertTrue(out.text.allSatisfy { $0.isNumber }, out.text)
        XCTAssertEqual(out.metadata.map(\.label), ["Note"])
    }

    func testAFileIsReadAsTextOrNotAtAll() {
        XCTAssertEqual(TextFile.text(of: Data("é".utf8)), "é")
        XCTAssertEqual(TextFile.text(of: Data([0xFF, 0xFE, 0x61, 0])), "a")
        XCTAssertEqual(TextFile.text(of: Data([0x63, 0xE9])), "cé")
        XCTAssertNil(TextFile.text(of: Data([0x89, 0x50, 0, 0])))
    }
}
