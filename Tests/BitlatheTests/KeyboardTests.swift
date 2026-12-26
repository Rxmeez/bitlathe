import AppKit
import SwiftUI
import XCTest
@testable import BitlatheCore
@testable import BitlatheUI

/// The keys that mean the same everywhere: Tab, and the find bar's.
@MainActor
final class KeyboardTests: XCTestCase {
    private func editor(_ text: String, isEditable: Bool = true) -> (EditorTextView, NSWindow) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        var held = text
        let host = NSHostingView(rootView: CodeEditor(text: Binding(get: { held }, set: { held = $0 }), isEditable: isEditable, config: .current))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func find(_ v: NSView) -> EditorTextView? { (v as? EditorTextView) ?? v.subviews.lazy.compactMap(find).first }
        return (find(host)!, window)   // swiftlint:disable:this force_unwrapping
    }

    /// Without a screen there is no input method to turn keys into commands, so those are given directly.
    private func type(_ text: String, _ code: UInt16, in view: EditorTextView, _ window: NSWindow) {
        guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                       characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) else { return XCTFail("no event") }
        let before = view.string
        view.keyDown(with: e)
        if view.string == before { view.insertText(text, replacementRange: view.selectedRange()) }
    }

    private func leave(_ view: EditorTextView, _ window: NSWindow) {
        guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .control, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                       characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48) else { return XCTFail("no event") }
        view.keyDown(with: e)
    }

    func testTabIsTextOnlyWhereSomeoneIsWriting() {
        let (view, window) = editor("a\nb")
        view.insertTab(nil)
        XCTAssertEqual(view.string, "a\nb", "nobody has typed here yet")
        view.setSelectedRange(NSRange(location: 3, length: 0))
        type("c", 8, in: view, window)
        view.insertTab(nil)
        XCTAssertEqual(view.string, "a\nbc    ")
        leave(view, window)
        view.insertTab(nil)
        XCTAssertEqual(view.string, "a\nbc    ", "⌃Tab moved on, and coming back is not writing")
    }

    func testTabNeverChangesALineOrAnAnswer() {
        let (line, window) = editor("a")
        line.setSelectedRange(NSRange(location: 1, length: 0))
        type("b", 11, in: line, window)
        line.insertTab(nil)
        XCTAssertEqual(line.string, "ab")
        let (answer, _) = editor("a\nb", isEditable: false)
        answer.insertTab(nil)
        XCTAssertEqual(answer.string, "a\nb")
    }

    func testSelectedLinesMoveInAndOutTogether() {
        let (view, _) = editor("one\n\n  two\nthree")
        view.isBeingWritten = true
        view.setSelectedRange(NSRange(location: 1, length: 8))
        view.insertTab(nil)
        XCTAssertEqual(view.string, "    one\n\n      two\nthree")
        view.insertBacktab(nil)
        view.insertBacktab(nil)
        XCTAssertEqual(view.string, "one\n\ntwo\nthree")
    }

    // MARK: Undo

    /// Accents typed with a dead key, Japanese and emoji: what an input method is still composing is no step, and nothing
    /// is ever cut through the middle of a character.
    func testUndoKeepsWholeCharacters() {
        let (view, _) = editor("")
        func end() -> NSRange { NSRange(location: view.length, length: 0) }
        view.insertText("caf", replacementRange: end())
        view.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: end())
        view.insertText("é", replacementRange: view.markedRange())
        XCTAssertEqual(view.string, "café")
        view.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: end())
        view.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0), replacementRange: view.markedRange())
        view.insertText("日本", replacementRange: view.markedRange())
        view.insertText("👩‍👩‍👧", replacementRange: end())
        view.insertText("e\u{301}", replacementRange: end())
        let whole = view.string
        XCTAssertEqual(whole, "café日本👩‍👩‍👧e\u{301}")
        var seen: [String] = []
        while view.undoManager?.canUndo == true, seen.count < 20 { view.undoManager?.undo(); seen.append(view.string) }
        XCTAssertEqual(seen.last, "")
        for s in seen { XCTAssertTrue(whole.hasPrefix(s), s); XCTAssertFalse(s.contains("´") || s.contains("に"), s) }
        while view.undoManager?.canRedo == true { view.undoManager?.redo() }
        XCTAssertEqual(view.string, whole)
    }

    /// Steps used to go to the window, which outlives its editors: ⌘Z after one had left the screen crashed the app.
    func testEachEditorHasStepsOfItsOwn() {
        let (one, window) = editor("a"), (two, _) = editor("b")
        type("c", 8, in: one, window)
        XCTAssertTrue(one.undoManager?.canUndo == true)
        XCTAssertFalse(two.undoManager?.canUndo == true)
        XCTAssertFalse(window.undoManager?.canUndo == true, "nothing is left behind in the window")
    }

    /// A text replaced from outside (Clear, a sample) can be had back, and the steps before it still fit.
    func testATextReplacedFromOutsideComesBack() {
        final class Held: ObservableObject { @Published var text = "one" }
        struct Screen: View { @ObservedObject var held: Held; var body: some View { CodeEditor(text: $held.text, config: .current) } }
        let held = Held(), window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: Screen(held: held))
        window.contentView = host
        func settle() { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)); host.layoutSubtreeIfNeeded() }
        func find(_ v: NSView) -> EditorTextView? { (v as? EditorTextView) ?? v.subviews.lazy.compactMap(find).first }
        settle()
        guard let view = find(host) else { return XCTFail("no editor") }
        view.setSelectedRange(NSRange(location: 3, length: 0))
        view.insertText(" two", replacementRange: view.selectedRange())
        settle()
        XCTAssertEqual(held.text, "one two")
        held.text = ""
        settle()
        XCTAssertEqual(view.string, "")
        view.undoManager?.undo(); settle()
        XCTAssertEqual(held.text, "one two")
        view.undoManager?.undo(); settle()
        XCTAssertEqual(held.text, "one")
        view.undoManager?.redo(); settle()
        view.undoManager?.redo(); settle()
        XCTAssertEqual(held.text, "")
    }

    // MARK: Find

    func testFindLooksInTheTextThatIsOnScreen() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let root = try XCTUnwrap(window.contentView)
        func add(_ text: String, _ frame: NSRect) -> EditorTextView {
            let (view, _) = editor(text)
            guard let scroll = view.enclosingScrollView else { return view }
            scroll.removeFromSuperview()
            scroll.translatesAutoresizingMaskIntoConstraints = true
            scroll.frame = frame
            view.frame = NSRect(origin: .zero, size: frame.size)
            root.addSubview(scroll)
            return view
        }
        let line = add("a source folded to one line", NSRect(x: 0, y: 560, width: 600, height: 40))
        let result = add("the result, which is long enough", NSRect(x: 0, y: 200, width: 600, height: 300))
        let small = add("another text", NSRect(x: 0, y: 0, width: 600, height: 150))
        XCTAssertIdentical(TextFinding.place(in: root, responder: line), result, "one line has no room for a find bar")
        XCTAssertIdentical(TextFinding.place(in: root, responder: small), small)
        result.enclosingScrollView?.alphaValue = 0
        XCTAssertIdentical(TextFinding.place(in: root, responder: result), small, "a text that is not shown is not searched")
    }

    func testFindReadsTheTextAsItIsNow() {
        let (view, _) = editor("one two one")
        let client = EditorSearchClient(view)
        XCTAssertEqual(client.string, "one two one")
        client.textWillChange()
        view.string = "three"
        XCTAssertEqual(client.string, "three")
        XCTAssertEqual(client.rects(forCharacterRange: NSRange(location: 0, length: 5))?.count, 1)
    }
}
