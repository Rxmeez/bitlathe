import XCTest
@testable import BitlatheCore
@testable import BitlatheTools

/// Numbers are compared and sorted to the last digit. Ids of 19 digits lie closer together than a Double can tell.
final class ExactComparisonTests: XCTestCase {
    private let ids = "id,n\n1234567890123456788,a\n1234567890123456790,b\n1234567890123456789,c"

    func testRowsByALongID() async throws {
        for (rows, expected) in [("id = 1234567890123456789", "c"), ("id != 1234567890123456789", "a\nb"), ("id > 1234567890123456788", "b\nc"), ("id >= 1234567890123456790", "b"), ("id < 1234567890123456789", "a"), ("id = 1234567890123456789.0", "c")] {
            let out = try await TT.run("data.pick", ids, ["rows": .string(rows), "columns": .string("n"), "show": .string("values")]).text
            XCTAssertEqual(out, expected, rows)
        }
        let json = #"[{"id":1234567890123456788},{"id":1234567890123456789}]"#
        let out = try await TT.run("data.pick", json, ["rows": .string("id = 1234567890123456789"), "show": .string("values")]).text
        XCTAssertEqual(out, "1234567890123456789")
    }

    func testSorting() async throws {
        for (sort, expected) in [("id", "a\nc\nb"), ("-id", "b\nc\na")] {
            let out = try await TT.run("data.pick", ids, ["sort": .string(sort), "columns": .string("n"), "show": .string("values")]).text
            XCTAssertEqual(out, expected)
            let table = try await TT.run("csv.viewer", ids, ["sort": .string(sort)]).whole?.text ?? ""
            XCTAssertEqual(table.split(separator: "\n").dropFirst().map { String($0.last!) }.joined(separator: "\n"), expected)
        }
        let lines = "1234567890123456790\n1234567890123456788\nnone\n1234567890123456789\n1,234\n999\n-5"
        let up = try await TT.run("text.lines", lines, ["operation": .string("sort"), "sortMode": .string("numeric")]).text
        XCTAssertEqual(up, "-5\n999\n1,234\n1234567890123456788\n1234567890123456789\n1234567890123456790\nnone")
        let down = try await TT.run("text.lines", lines, ["operation": .string("sort"), "sortMode": .string("numericDesc")]).text
        XCTAssertEqual(down, "1234567890123456790\n1234567890123456789\n1234567890123456788\n1,234\n999\n-5\nnone")
        let over = try await TT.run("text.lines", lines, ["operation": .string("keep"), "how": .string("over"), "match": .string("1234567890123456789")]).text
        XCTAssertEqual(over, "1234567890123456790")
    }

    func testOrderAgreesWithEquality() {
        let rising = ["-1e3", "-12.5", "-12.4", "-0.001", "0", "0.0010", "0.002", "1", "9.99", "10", "123e1", "1e20", "1e400"].map { ExactNumber($0)! }
        for (i, a) in rising.enumerated() { for (j, b) in rising.enumerated() { XCTAssertEqual(a < b, i < j, "\(i) \(j)"); XCTAssertEqual(a == b, i == j) } }
        XCTAssertEqual(ExactNumber("-0"), ExactNumber("0.00")); XCTAssertEqual(ExactNumber("1e2"), ExactNumber("100.0"))
    }
}
