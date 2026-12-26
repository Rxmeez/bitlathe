import XCTest
import SwiftUI
@testable import BitlatheCore
@testable import BitlatheTools
@testable import BitlatheUI

@MainActor
final class TextHistoryTests: XCTestCase {
    func testLettersAreOneStepAndPastesAreTheirOwn() {
        let h = TextHistory()
        var text = ""
        h.write = { text = $0 }
        func set(_ new: String) { h.changed(from: text, to: new); text = new }
        for s in ["h", "hé", "hé ", "hé y"] { set(s) }
        set("{\"a\":1}")
        set("")
        h.steps.undo(); XCTAssertEqual(text, "{\"a\":1}")
        h.steps.undo(); XCTAssertEqual(text, "hé y")
        h.steps.undo(); XCTAssertEqual(text, "")
        XCTAssertFalse(h.steps.canUndo)
        for expected in ["hé y", "{\"a\":1}", ""] { h.steps.redo(); XCTAssertEqual(text, expected) }
        h.steps.undo()
        set("{\"a\":12}")
        XCTAssertFalse(h.steps.canRedo)
        h.steps.undo(); XCTAssertEqual(text, "{\"a\":1}")
    }

    func testAnyChangeGoesBackExactly() {
        var random = SystemRandomNumberGenerator()
        let h = TextHistory(), letters = ["a", "b", "é", "ê", "👩‍👩‍👧", "🇬🇧", "\r\n", "\n", " "]
        var text = "", states = [String]()
        h.write = { text = $0 }
        for _ in 0..<150 {
            var new = Array(text)
            let at = Int.random(in: 0...new.count, using: &random), end = Int.random(in: at...min(new.count, at + 5), using: &random)
            new.replaceSubrange(at..<end, with: (0..<Int.random(in: 0...6)).flatMap { _ in Array(letters.randomElement()!) })
            guard String(new) != text else { continue }
            states.append(text)
            h.close()
            h.changed(from: text, to: String(new))
            text = String(new)
        }
        for s in states.reversed() { h.steps.undo(); XCTAssertEqual(Array(text.utf8), Array(s.utf8)) }
    }

    /// ⌘⌫ in a tool goes home; ⌘Z there has to bring the text back, with no editor on screen.
    func testAToolThatWasClearedGetsItsTextBack() {
        let s = ToolSession(tool: TT.tool("json.format"))
        s.inputText = "{\"typed\":1}"
        s.clear()
        XCTAssertEqual(s.inputText, "")
        XCTAssertTrue(s.undo())
        XCTAssertEqual(s.inputText, "{\"typed\":1}")
        XCTAssertTrue(s.redo())
        XCTAssertEqual(s.inputText, "")
        XCTAssertTrue(s.undo())
        // Another text put in its place, from the box say, does not lose it either.
        s.inputText = "[1]"
        XCTAssertTrue(s.undo())
        XCTAssertEqual(s.inputText, "{\"typed\":1}")
    }

    /// The box's steps survive a visit to a tool, which takes its editor off the screen.
    func testStepsOutliveTheEditor() {
        final class Held: ObservableObject { @Published var text = "" }
        struct Screen: View {
            @ObservedObject var held: Held
            let history: TextHistory
            var body: some View { CodeEditor(text: $held.text, config: .current, history: history) }
        }
        let held = Held(), history = TextHistory()
        history.write = { held.text = $0 }
        func show(_ body: (EditorTextView, () -> Void) -> Void) {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: Screen(held: held, history: history))
            window.contentView = host
            func settle() { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)); host.layoutSubtreeIfNeeded() }
            func find(_ v: NSView) -> EditorTextView? { (v as? EditorTextView) ?? v.subviews.lazy.compactMap(find).first }
            settle()
            guard let view = find(host) else { return XCTFail("no editor") }
            body(view, settle)
            window.contentView = nil
        }
        func replace(_ view: EditorTextView, _ s: String) { view.insertText(s, replacementRange: NSRange(location: 0, length: view.length)) }
        show { view, settle in
            replace(view, "first"); settle()
            replace(view, "second"); settle()
        }
        history.steps.undo()
        XCTAssertEqual(held.text, "first", "with no editor on screen")
        history.steps.redo()
        show { view, settle in
            view.undoManager?.undo(); settle()
            XCTAssertEqual(view.string, "first")
            XCTAssertEqual(held.text, "first")
            view.undoManager?.redo(); settle()
            XCTAssertEqual(held.text, "second")
        }
    }

    func testTheComparisonGoesBackAndForward() {
        let s = DiffState(session: ToolSession(tool: TT.tool("text.diff")))
        s.set(.original, "one", name: "one.txt")
        s.set(.changed, "two")
        XCTAssertTrue(s.undo())
        XCTAssertEqual([s.text(.original), s.text(.changed)], ["one", ""])
        XCTAssertTrue(s.undo())
        XCTAssertNil(s.name(.original))
        XCTAssertTrue(s.redo())
        XCTAssertEqual(s.name(.original), "one.txt")
        XCTAssertTrue(s.redo())
        XCTAssertEqual([s.text(.original), s.text(.changed)], ["one", "two"])
        XCTAssertEqual(s.mode, .comparing)
        XCTAssertFalse(s.redo())
        s.typed(.changed, "two!")
        XCTAssertTrue(s.undo())
        XCTAssertEqual(s.text(.changed), "two")
    }
}
