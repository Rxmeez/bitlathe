import AppKit
import XCTest
@testable import BitlatheCore
@testable import BitlatheUI

/// A file of minified JSON is one line of megabytes, and must not hold up the window.
@MainActor
final class LongLineTests: XCTestCase {
    private func layout(_ text: String) -> (NSTextStorage, NSLayoutManager, NSTextContainer) {
        let storage = NSTextStorage(), manager = NSLayoutManager(), container = NSTextContainer(size: CGSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        manager.allowsNonContiguousLayout = true
        manager.typesetter = LongLineTypesetter()
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        storage.setAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)]))
        return (storage, manager, container)
    }

    func testOnlyTheFirstPieceIsLaidOutToShowTheFirstScreen() {
        let (storage, manager, container) = layout(String(repeating: #"{"id":12345,"ok":true},"#, count: 100_000))
        defer { withExtendedLifetime(storage) {} }
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 600), textContainer: container)
        manager.ensureLayout(forBoundingRect: view.bounds, in: container)
        XCTAssertGreaterThan(manager.lineFragmentRect(forGlyphAt: 500, effectiveRange: nil, withoutAdditionalLayout: true).height, 0)
        XCTAssertEqual(manager.lineFragmentRect(forGlyphAt: LongLineTypesetter.piece * 4, effectiveRange: nil, withoutAdditionalLayout: true).height, 0)
    }

    func testEveryCharacterOfALongLineIsShownOnce() {
        // Emoji sit on the edge between two pieces.
        let text = String(repeating: "ab👩‍👩‍👧é", count: 50_000) + "\nend"
        let (storage, manager, container) = layout(text)
        manager.ensureLayout(for: container)
        var next = 0
        manager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: manager.numberOfGlyphs)) { _, _, _, glyphs, _ in
            let part = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            XCTAssertEqual(part.location, next)
            next = NSMaxRange(part)
        }
        XCTAssertEqual(next, storage.length)
    }

    func testCharactersAreFoundInAnyPart() {
        let text = String(repeating: "x", count: 65_535) + "\n\u{0A0A}\n" + String(repeating: "ĊA", count: 100) + "\n" as NSString
        var found: [Int] = []
        UnitScan.positions(of: 10, in: text) { found.append($0); return true }
        XCTAssertEqual(found, (0..<text.length).filter { text.character(at: $0) == 10 })
        XCTAssertEqual("a\r\nb\n".lineCount, 3)
        XCTAssertEqual("".lineCount, 0)
        XCTAssertEqual("a\nb\nc".newlines(upTo: 1), 1)
        XCTAssertFalse("abc".hasNewline)
    }

    func testColoursInTheMiddleOfALongLineStartOutsideAString() {
        let item = #"{"name":"a \"quoted\" one, two","n":1},"#
        let text = String(repeating: item, count: 5_000) as NSString
        for at in stride(from: 60_000, to: 60_040, by: 1) {
            let start = Highlighter.whole(NSRange(location: at, length: 500), in: text, language: .json).location
            var inString = false, escaped = false
            for k in 0..<start {
                let c = text.character(at: k)
                if escaped { escaped = false } else if c == 0x5C { escaped = inString } else if c == 0x22 { inString.toggle() }
            }
            XCTAssertFalse(inString, "\(at)")
            XCTAssertLessThanOrEqual(start, at)
        }
    }
}
