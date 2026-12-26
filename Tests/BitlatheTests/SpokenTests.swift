import AppKit
import SwiftUI
import XCTest
@testable import BitlatheCore
@testable import BitlatheTools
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
        let tool = try XCTUnwrap(ToolCatalog.all.first { $0.id == "json.format" })
        let session = ToolSession(tool: tool, input: #"{"a":1}"#, options: [:])
        session.recordsHistory = false
        session.run()
        for _ in 0..<200 where session.output == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(Spoken.answer("Formatted JSON", session), #"Formatted JSON. { "a": 1 }"#)
        XCTAssertEqual(Spoken.answer("Not valid", session, error: ToolError("Something is missing")), "Not valid. Something is missing")
    }

    func testASecretIsNotReadOut() async throws {
        let tool = try XCTUnwrap(ToolCatalog.all.first { $0.id == "json.format" })
        let session = ToolSession(tool: tool, input: #"{"key":"AKIAIOSFODNN7EXAMPLE"}"#, options: [:])
        session.recordsHistory = false
        session.run()
        for _ in 0..<200 where session.output == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(Spoken.answer("Formatted JSON", session), "Formatted JSON. Contains a secret")
    }

    /// The history is a plain file, so what the app marks as a secret is not written to it.
    func testSecretsAreNotKeptInTheHistory() {
        let json = AnyTool(JSONFormatTool.self), jwt = AnyTool(JWTTool.self)
        XCTAssertTrue(ToolSession.mayKeep(#"{"a":1}"#, options: [:], of: json))
        XCTAssertFalse(ToolSession.mayKeep("APP=1\nDB_PASSWORD=hunter2hunter2", options: [:], of: json))
        XCTAssertFalse(ToolSession.mayKeep(#"{"password":"hunter2hunter2"}"#, options: [:], of: json))
        XCTAssertFalse(ToolSession.mayKeep(String(repeating: "a line\n", count: 5_000) + "API_KEY=abcdef123456", options: [:], of: json), "far down in a long text")
        XCTAssertFalse(ToolSession.mayKeep("one", options: ["secondText": .string("API_KEY=abcdef123456")], of: json), "the other side of a comparison")
        XCTAssertTrue(ToolSession.mayKeep("API_KEY=abcdef123456", options: [:], of: jwt), "switched on by hand")
        // In the background, after the typing: it may take a moment, but twice the text must not take four times as long.
        func time(_ n: Int) -> Duration {
            let text = String(repeating: "\n", count: n) + String(repeating: "A_", count: n)
            return WorkClock.best(under: .zero) { _ = ToolSession.mayKeep(text, options: [:], of: json) }
        }
        let half = time(50_000), whole = time(100_000)
        XCTAssertLessThan(whole, half * 3, "\(half), then \(whole)")
        XCTAssertLessThan(whole, .seconds(3))
    }
}
