import XCTest
@testable import BitlatheTools
@testable import BitlatheCore

final class CommandLineIOTests: XCTestCase {
    private func payload(_ bytes: [UInt8], _ tool: String, isPiped: Bool = true) -> ToolPayload { CommandLineIO.payload(Data(bytes), for: tool, isPiped: isPiped) }

    /// The value is what `printf '\xEF\xBB\xBFhi\n' | shasum -a 256` prints.
    func testAHashIsOfEveryByte() async throws {
        let bytes: [UInt8] = [0xEF, 0xBB, 0xBF, 0x68, 0x69, 0x0A]
        for isPiped in [true, false] {
            XCTAssertEqual(payload(bytes, "hash.generate", isPiped: isPiped).data, Data(bytes))
        }
        let out = try await HashGeneratorTool().run(ToolInput(payload(bytes, "hash.generate")), options: .init())
        XCTAssertTrue((out.text + out.metadata.map(\.copyText).joined()).contains("6f6dd753736cf20980444f88ca28e2539375957c93f3bb357fc897e12b20e39f"))
    }

    func testOtherToolsDoWithoutTheLastNewline() {
        XCTAssertEqual(payload(Array("1700000000\n".utf8), "time.unix"), .text("1700000000"))
        XCTAssertEqual(payload(Array("a\r\n".utf8), "url.encode"), .text("a"))
        XCTAssertEqual(payload(Array("a\n\n".utf8), "url.encode"), .text("a\n\n"))
        XCTAssertEqual(payload(Array("a\n".utf8), "url.encode", isPiped: false), .text("a\n"))
        XCTAssertEqual(payload([0xEF, 0xBB, 0xBF] + Array("{}\n".utf8), "json.format"), .text("{}"))
        XCTAssertEqual(payload([0xFF, 0x00], "binary.decode"), .data(Data([0xFF, 0x00])))
    }

    func testTextThatNamesItsEncoding() {
        XCTAssertEqual(payload(Array("<?xml version=\"1.0\" encoding=\"ISO-8859-1\"?><a>".utf8) + [0xE9] + Array("</a>".utf8), "convert.json-xml"), .text("<?xml version=\"1.0\" encoding=\"ISO-8859-1\"?><a>é</a>"))
        XCTAssertEqual(payload([0xFF, 0xFE, 0x61, 0x00, 0xE9, 0x00], "csv.viewer").text?.hasSuffix("aé"), true)
    }

    func testAReportIsWrittenAndNotAnEmptyFile() async throws {
        let rows = try await T.run(NumberBaseTool.self, "255")
        XCTAssertEqual(CommandLineIO.report(rows)?.contains("Hex: 0xFF\n"), true)
        XCTAssertNil(CommandLineIO.report(ToolOutput(text: "x", metadata: [MetaRow("a", "b")])))
        XCTAssertNil(CommandLineIO.report(ToolOutput(text: "")))
    }

    func testAnOptionThatIsNoNumberIsRefused() throws {
        let count = try XCTUnwrap(CronTool.optionFields.first { $0.key == "count" }), sort = try XCTUnwrap(JSONFormatTool.optionFields.first { $0.key == "sortKeys" })
        XCTAssertEqual(CommandLineIO.complaint(about: "abc", for: count), "--count takes a whole number, not \"abc\"")
        XCTAssertNil(CommandLineIO.complaint(about: "5", for: count))
        XCTAssertNotNil(CommandLineIO.complaint(about: "maybe", for: sort))
        XCTAssertNil(CommandLineIO.complaint(about: "Yes", for: sort))
    }
}
