import XCTest
@testable import BitlatheCore
import BitlatheTools

/// The screen for text with no one answer: what it calls the text, and what it offers.
final class SmartBoxIntroductionTests: XCTestCase {
    private let tools = ToolCatalog.all

    private func analyse(_ s: String) throws -> SmartBox.Analysis { try XCTUnwrap(SmartBox.analyse(s, tools: tools), s) }
    private func title(_ s: String) throws -> String { SmartBox.introduction(to: s, try analyse(s)).title }

    func testKnownTextIsNamed() throws {
        XCTAssertEqual(try title("ann@example.com"), "Email address")
        XCTAssertEqual(try title("+44 20 7946 0958"), "Phone number")
        XCTAssertEqual(try title("5d41402abc4b2a76b9719d911017c592"), "MD5 or similar digest")
        XCTAssertEqual(try title("docker run -d -p 8080:80 --name web nginx"), "Shell command")
        XCTAssertEqual(try title("Meeting moved to 3pm on Tuesday, see you in room 204"), "Text, 11 words")
        // Code has an answer of its own. Told that it is not right, the screen still knows what it is.
        let code = "def sha256(text):\n    return hashlib.sha256(text.encode()).hexdigest()"
        XCTAssertEqual(try analyse(code).actions.first?.headline, "Python code")
        let refused = try XCTUnwrap(SmartBox.analyse(code, tools: tools, ignoring: ["code.view"]))
        XCTAssertEqual(SmartBox.introduction(to: code, refused).title, "Python code, 2 lines")
    }

    func testOnlyTheUnknownIsNotSure() throws {
        XCTAssertEqual(try title("asdkjh qwe zxmcn"), "Not sure what this is")
        XCTAssertEqual(try title("what should I cook tonight"), "Not sure what you mean")
    }

    func testChoicesFitAndDoNotRepeat() throws {
        let texts = ["ann@example.com", "+44 20 7946 0958", "5d41402abc4b2a76b9719d911017c592", "docker run -d -p 8080:80 --name web nginx", "asdkjh qwe zxmcn",
                     "The password must be at least 12 characters long and contain a number.", "Hi Sam,\n\nPlease find the invoice attached. Total is 1,250.00 due in 30 days.\n\nBest,\nAnn"]
        for text in texts {
            let titles = try analyse(text).actions.map(\.title)
            XCTAssertGreaterThanOrEqual(titles.count, 3, text)
            XCTAssertEqual(titles.count, Set(titles).count, text)
        }
        // A digest is not hashed again, and a number to call has no words to count or case to change.
        XCTAssertFalse(try analyse("5d41402abc4b2a76b9719d911017c592").actions.contains { $0.tool.id == "hash.generate" })
        XCTAssertFalse(try analyse("+44 20 7946 0958").actions.contains { $0.tool.id == "text.case" })
    }

    func testNotRightLeavesTheToolOut() throws {
        for text in ["17 May 1990", "3.14", "255", "name: web\nports:\n  - 80", "{\"a\":1}", "someone sent me 1700000000, when's that", "2 uuids"] {
            let analysis = try analyse(text), rejected = try XCTUnwrap(analysis.actions.first)
            let others = SmartBox.otherChoices(for: text, in: analysis, rejecting: rejected, tools: tools)
            XCTAssertFalse(others.isEmpty, text)
            XCTAssertFalse(others.contains { $0.key == rejected.key }, text)
            XCTAssertEqual(others.count, Set(others.map { $0.headline ?? $0.title }).count, text)
        }
        // On words, the tool is gone altogether and not only one row of it.
        let words = try analyse("asdkjh qwe zxmcn"), rejected = try XCTUnwrap(words.actions.first)
        XCTAssertFalse(SmartBox.otherChoices(for: "asdkjh qwe zxmcn", in: words, rejecting: rejected, tools: tools).contains { $0.tool.id == rejected.tool.id })
    }

    func testAnEmailIsNotAList() throws {
        XCTAssertNotEqual(try analyse("Hi Sam,\n\nPlease find the invoice attached. Total is 1,250.00 due in 30 days.\n\nBest,\nAnn").formatKey, "lines")
    }
}
