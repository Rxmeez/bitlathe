import XCTest
@testable import BitlatheCore
@testable import BitlatheTools

/// The same key twice is allowed, and most programs drop the first one. That has to be said.
final class JSONRepeatsTests: XCTestCase {
    private func run(_ s: String, _ change: (inout JSONFormatTool.Options) -> Void = { _ in }) async throws -> ToolOutput {
        var options = JSONFormatTool.Options()
        change(&options)
        return try await JSONFormatTool().run(ToolInput(.text(s)), options: options)
    }

    func testARepeatedKeyIsNamedAndKept() async throws {
        let out = try await run(#"{"id": 1, "name": "a", "id": 2}"#)
        XCTAssertEqual(out.text, "{\n  \"id\": 1,\n  \"name\": \"a\",\n  \"id\": 2\n}")
        XCTAssertEqual(out.warnings, ["“id” is there twice. Both are kept here, but most programs read only the last one: 2."])
        XCTAssertEqual(out.isValid, true)
        for target in [Annotation.Target.input, .output] { XCTAssertEqual(out.annotations.filter { $0.target == target }.count, 2) }
        let text = out.text as NSString
        XCTAssertEqual(out.annotations.filter { $0.target == .output }.map { text.substring(with: NSRange($0.range)) }, ["\"id\"", "\"id\""])
        for mode in ["minify", "validate"] {
            let other = try await run(#"{"id": 1, "id": 2}"#) { $0.mode = mode }
            XCTAssertEqual(other.warnings.count, 1, mode)
            XCTAssertTrue(other.text.contains("1") && other.text.contains("2"), mode)
        }
    }

    func testWhereItIsAndHowOften() async throws {
        let out = try await run(#"{"users": [{"a": 1}, {"a": 1, "a": {"x": 1}, "\u0061": [2]}], "b": {"c": 1, "c": null}}"#)
        XCTAssertEqual(out.warnings, ["“a” is there 3 times in users[1]. All are kept here, but most programs read only the last one.",
                                      "“c” is there twice in b. Both are kept here, but most programs read only the last one: null."])
        XCTAssertEqual(out.annotations.filter { $0.target == .input }.count, 5)
        let many = try await run("{" + (0..<5).map { #""k\#($0)": 1, "k\#($0)": 2"# }.joined(separator: ",") + "}")
        XCTAssertEqual(many.warnings.count, 4)
        XCTAssertEqual(many.warnings.last, "2 more keys are repeated in the same way.")
    }

    func testTheSameKeyInDifferentObjectsIsNoRepeat() async throws {
        let out = try await run(#"[{"id": 1, "in": {"id": 2}}, {"id": "id"}]"#)
        XCTAssertEqual(out.warnings, [])
        XCTAssertEqual(out.annotations.count, 0)
    }

    func testRepairedAndFilteredJSON() async throws {
        let mended = try await run(#"{"a": 1 "a": 2}"#) { $0.inputMode = "repair" }
        XCTAssertEqual(mended.warnings.count, 2)
        XCTAssertTrue(mended.warnings[0].hasPrefix(ToolOutput.repairPrefix))
        let filtered = try await run(#"{"a": 1, "a": 2, "b": 3}"#) { $0.query = ".b" }
        XCTAssertEqual(filtered.text, "3")
        XCTAssertEqual(filtered.annotations.filter { $0.target == .output }.count, 0)
    }
}
