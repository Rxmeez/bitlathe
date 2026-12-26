import XCTest
@testable import BitlatheCore

final class TrailTests: XCTestCase {
    private let anywhere: (Trail.Place) -> Bool = { _ in true }

    func testASecondPasteLeadsBackToTheFirst() {
        var t = Trail()
        t.left(.text("first"))
        XCTAssertEqual(t.goBack(from: .text("second"), where: anywhere), .text("first"))
        XCTAssertEqual(t.goForward(from: .text("first"), where: anywhere), .text("second"))
        XCTAssertNil(t.goForward(from: .text("second"), where: anywhere))
    }

    func testStepsThatWouldDoNothingArePassedOver() {
        var t = Trail()
        t.left(.screen("a")); t.left(.screen("gone")); t.left(.text("x"))
        XCTAssertEqual(t.goBack(from: .text("x")) { $0 != .screen("gone") }, .screen("a"))
        t.left(.text("y")); t.undid(to: "y")
        XCTAssertFalse(t.back.contains(.text("y")))
    }

    func testOnlySomeTextsAreKept() {
        var t = Trail()
        t.left(.screen("a"))
        for i in 0..<30 { t.left(.text("\(i)")) }
        XCTAssertEqual(t.back.count, 11)
        XCTAssertEqual(t.back.first, .screen("a"))
        XCTAssertEqual(t.back.last, .text("29"))
    }
}
