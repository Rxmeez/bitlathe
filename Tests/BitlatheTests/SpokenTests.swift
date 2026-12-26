import AppKit
import SwiftUI
import XCTest
@testable import BitlatheCore
@testable import BitlatheUI

@MainActor
final class SpokenTests: XCTestCase {
    func testOneLineStandsForAText() {
        XCTAssertEqual("{\n  \"a\": 1\n}".tellingLine, "{ \"a\": 1 }")
        XCTAssertEqual("\n  name,age\nAda,36".tellingLine, "name,age")
        XCTAssertEqual("[\n]".tellingLine, "[ ]")
        XCTAssertEqual("".tellingLine, "")
    }

    func testAnAnswerIsSaidWithItsBeginning() async throws {
        let tool = try XCTUnwrap(ToolRegistry.shared.tool("json.format"))
        let session = ToolSession(tool: tool, input: #"{"a":1}"#, options: [:])
        session.recordsHistory = false
        session.run()
        for _ in 0..<200 where session.output == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(Spoken.answer("Formatted JSON", session), #"Formatted JSON. { "a": 1 }"#)
        XCTAssertEqual(Spoken.answer("Not valid", session, error: ToolError("Something is missing")), "Not valid. Something is missing")
    }

    func testIncreaseContrastIsReadFromTheAppearance() throws {
        XCTAssertTrue(try XCTUnwrap(NSAppearance(named: .accessibilityHighContrastDarkAqua)).hasIncreasedContrast)
        XCTAssertTrue(try XCTUnwrap(NSAppearance(named: .accessibilityHighContrastDarkAqua)).isDark)
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
        XCTAssertFalse(try XCTUnwrap(NSAppearance(named: .aqua)).hasIncreasedContrast)
    }
}
