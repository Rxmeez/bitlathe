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
}
