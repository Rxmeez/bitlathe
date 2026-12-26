import SwiftUI
import AppKit
import WebKit
import BitlatheCore
import BitlatheUI

/// Every key the Smart Box answers to, decided in one place.
///
/// These used to be hidden buttons with keyboard shortcuts. SwiftUI may match ⌘↩ to the ⇧⌘↩ button (the harness caught
/// Copy replacing the box instead), and which one wins is not defined. One handler that compares the exact modifiers
/// has nothing to be ambiguous about.
@MainActor
struct SmartBoxKeys {
    let model: SmartBoxModel
    let app: AppModel
    let editor: EditorController

    /// True when the key was used up here.
    func handle(_ event: NSEvent) -> Bool {
        guard app.isHome, !app.showPalette, let window = event.window else { return false }
        let responder = window.firstResponder as? NSTextView
        if responder?.hasMarkedText() == true { return false }      // an input method is composing
        // A field editor is the filter (or another small field): it keeps its own typing keys.
        let inField = responder?.isFieldEditor == true
        let inDocument = model.document.owns(responder)
        let inSource = !inField && !inDocument && responder?.isEditable == true
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let isReturn = event.keyCode == 36 || event.keyCode == 76

        if let isUsed = tab(event, flags: flags, in: window, inField: inField, isWriting: inSource && editor.isWriting) { return isUsed }
        if isReturn {
            switch flags {
            case .command:
                switch model.screen {
                case .unsure: model.choose(model.highlighted)
                case .completing: model.complete()
                default: model.copy()
                }
            case [.command, .shift]: model.replace()
            case .option: model.openTool()
            case []:
                if inField { return false }
                return plainReturn() || isRefused(event)
            default: return false
            }
            return true
        }
        // The first arrow takes the caret into the formatted document, at the top, where reading starts.
        let isMove = [123, 124, 125, 126, 115, 116, 119, 121].contains(event.keyCode)      // arrows, home, end, page up and down
        if isMove, !inField, !inDocument, standsIn, model.canEditInPlace {
            model.document.setSelectedRanges([NSRange(location: 0, length: 0)])
            model.document.focus()
            return false
        }
        if flags == .command, let key = event.charactersIgnoringModifiers?.lowercased() {
            switch key {
            case "c":
                // Rows picked in a table, or text in a page, are copied by the table and the page.
                if (window.firstResponder as? NSTableView)?.selectedRowIndexes.isEmpty == false || window.firstResponder is WKWebView { return false }
                // Text picked in a comparison: the menu's own Copy takes it from there.
                if (window.firstResponder as? DrawnTextSelection)?.selectedText != nil { return false }
                return copy(from: responder)
            case "z" where !inField:
                undo()
                return true
            case "v": return !inField && paste(inSource: inSource, inDocument: inDocument)
            case "a" where !inField && !inDocument && standsIn:
                model.document.focus()
                return false
            case "e" where model.screen != .home:
                model.toggleSource()
                editor.focus()
                return true
            case "/": model.showsFilter = true; return false       // the filter's own shortcut then puts the caret in it
            default:
                guard let digit = Int(key), (1...SmartMetrics.maxActionsWithShortcuts).contains(digit), model.screen != .home else { return false }
                if model.screen == .completing { model.complete(digit - 1) } else { model.choose(digit - 1) }
                return true
            }
        }
        if flags == [.command, .shift], !inField, event.charactersIgnoringModifiers?.lowercased() == "z" {
            undo(redoing: true)
            return true
        }
        if model.screen == .completing, flags.isEmpty, !inField {
            switch event.keyCode {
            case 48: model.complete(); return true
            case 125: model.moveCompletion(1); return true
            case 126: model.moveCompletion(-1); return true
            default: break
            }
        }
        // Blank space in an empty box is nothing: it would only push the caret into the example shown there.
        if model.text.isEmpty, !inField, flags.subtracting(.shift).isEmpty, event.keyCode == 49 || event.keyCode == 48 { return true }
        if event.keyCode == 53, flags.isEmpty {
            if TextFinding.close(in: window) { return true }
            if inField { closeFilterIfEmpty(); return false }
            guard !model.text.isEmpty else { return false }
            model.clear()
            editor.focus()
            return true
        }
        if event.keyCode == 125 || event.keyCode == 126, flags.isEmpty, !inField, choicesHaveArrows {
            model.moveHighlight(event.keyCode == 125 ? 1 : -1)
            return true
        }
        if !inField, standsIn { return isRefused(event) }
        // Typing while the answer has the focus (someone selected part of it) means the source.
        if !inField, !inSource, flags.subtracting(.shift).isEmpty, let c = event.characters?.unicodeScalars.first,
           c.value >= 32, c.value != 127, c.value < 0xF700 { editor.focus() }
        return false
    }

    /// Tab moves the focus: from an answer to Copy, then along what can be done with it, and back to the text. Only where
    /// someone is writing, in a source of several lines, is it a character of the text; ⌃Tab moves on from there too.
    /// Nil when the key is not about that.
    private func tab(_ event: NSEvent, flags: NSEvent.ModifierFlags, in window: NSWindow, inField: Bool, isWriting: Bool) -> Bool? {
        // One of the controls is marked, and has its keys taken care of.
        if model.tabStops.current != nil { return false }
        if event.keyCode == 48, flags.subtracting([.shift, .control]).isEmpty {
            // ⌃Tab goes through the tabs of a window that has any.
            if flags.contains(.control), window.tabbedWindows?.isEmpty == false { return nil }
            let step = flags.contains(.shift) ? -1 : 1
            switch model.screen {
            case .answer:
                if inField || isWriting && !flags.contains(.control) { return nil }
                model.tabStops.move(step, in: window)
            case .unsure where !isWriting || flags.contains(.control): model.moveHighlight(step)
            default: return nil
            }
            return true
        }
        return nil
    }

    /// The formatted document is on screen, and the text it was made from behind it.
    private var standsIn: Bool { model.screen == .answer && model.showsInPlace && !model.showsText }

    /// Writing changes the document where it stands: it becomes the text in the editor, and the key goes on to that. True
    /// when there is nothing the key could change, such as a filtered part of a document.
    private func isRefused(_ event: NSEvent) -> Bool {
        guard standsIn else { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard flags.subtracting([.shift, .option]).isEmpty else { return false }
        let isDelete = event.keyCode == 51 || event.keyCode == 117, isReturn = event.keyCode == 36 || event.keyCode == 76
        // ⌥ with a letter may be the first half of an accent, which has no character of its own yet.
        let c = (event.characters?.unicodeScalars.first ?? event.charactersIgnoringModifiers?.unicodeScalars.first)?.value ?? 0
        guard isDelete || isReturn || (c >= 32 && c != 127 && !(0xF700...0xF8FF).contains(c)) else { return false }
        if model.editInPlace() { return false }
        NSSound.beep()
        return true
    }

    /// A click on the folded source opens it.
    func clicked(_ event: NSEvent) {
        guard app.isHome, !app.showPalette, let content = event.window?.contentView else { return }
        let hit = content.hitTest(content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow)
        if let text = hit as? NSTextView, text.isEditable, !text.isFieldEditor, !model.document.owns(text), !model.isEditingSource { model.editSource() }
    }

    /// Return picks the highlighted choice, or copies the answer to a one-line request. In data it is a new line,
    /// as is ⇧↩ anywhere.
    private func plainReturn() -> Bool {
        let oneLine = !model.text.hasNewline
        switch model.screen {
        case .completing:
            // Return takes what the arrows are on. Before they are used it only points at the first.
            if model.completionAt == nil { model.moveCompletion(1) } else { model.complete() }
            return true
        case .unsure where oneLine || !model.isEditingSource:
            model.choose(model.highlighted)
            return true
        case .answer where oneLine && (model.analysis?.kind == .command || model.current?.opensTool == true):
            if model.current?.opensTool == true { model.openTool() } else { model.copy() }
            return true
        default: return false
        }
    }

    private var choicesHaveArrows: Bool {
        model.screen == .unsure && (!model.isEditingSource || !model.text.hasNewline)
    }

    /// A selection wins; without one, ⌘C is the answer.
    private func copy(from responder: NSTextView?) -> Bool {
        // While a formatted document stands in for the source, a selection left in the source is not one anyone can see.
        let isUnseen = editor.owns(responder) && !SourceLayout(model: model).isVisible
        if !isUnseen, let responder, responder.selectedRange().length > 0 {
            Clipboard.copy((responder.string as NSString).substring(with: responder.selectedRange()), toast: nil)
            return true
        }
        guard model.screen == .answer else { return false }
        model.copy()
        return true
    }

    /// The text view undoes, and leaves what came back selected. After a clear or a replace that is everything, so the
    /// next key would wipe it again: put the caret at the end instead.
    private func undo(redoing: Bool = false) {
        if !redoing, model.isEmpty, app.returnToEmptied() { return }
        let before = model.text.utf8.count
        if redoing { editor.redo() } else { editor.undo() }
        let selected = editor.selectedRanges
        let isEverything = selected.first?.length ?? 0 >= (editor.string as NSString).length
        if isEverything || abs(model.text.utf8.count - before) > 4, let last = selected.last {
            editor.setSelectedRanges([NSRange(location: NSMaxRange(last), length: 0)])
        }
        // The document that comes back takes the keyboard itself, where its caret was.
        if model.document.startsAt == nil { editor.focus() }
    }

    /// With an answer showing, a paste is new material: it takes the place of the old text. It goes in at the caret
    /// only where someone is clearly building the text up: part of it is selected, a request ends with a space
    /// ("sha256 "), or data has been opened for editing.
    private func paste(inSource: Bool, inDocument: Bool) -> Bool {
        guard let new = Clipboard.string else { return false }
        if new.contains(where: { !$0.isWhitespace }), model.pasteToCompare(new) { return true }
        // Into the formatted document: over what is selected there, or a word or a value at the caret. A whole document is
        // new material there too.
        let isWhole = model.document.selectedRanges.contains { $0.length > 0 && $0.length == (model.document.string as NSString).length }
        if inDocument, !isWhole, model.document.hasSelection || (!new.hasNewline && !(new.first.map { "{[<".contains($0) } ?? true)), model.editInPlace() {
            self.insert(new)
            return true
        }
        let selection = editor.selectedRanges
        let isComposing = model.text.last.map { $0.isWhitespace || $0 == ":" } ?? false
        let isOpen = model.isEditingSource && !SourceLayout(model: model).isOneLine
        let isEverything = selection.contains { $0.length == (editor.string as NSString).length }
        let insert = inSource && !model.isEmpty && !isEverything && (selection.contains { $0.length > 0 } || isComposing || isOpen || model.screen != .answer)
        if insert {
            self.insert(new)
        } else {
            model.paste(new)
        }
        editor.focus()
        return true
    }

    private func insert(_ new: String) {
        let selection = editor.selectedRanges
        editor.replace(ranges: selection, with: selection.map { _ in new })
        if let last = editor.selectedRanges.last { editor.setSelectedRanges([NSRange(location: NSMaxRange(last), length: 0)]) }
    }

    private func closeFilterIfEmpty() {
        if model.resultSession?.option("query").stringValue.isEmpty != false { model.showsFilter = false; editor.focus() }
    }
}

/// Passes the box's window's key presses and clicks to `SmartBoxKeys`, for as long as the view is in that window.
struct SmartBoxEvents: NSViewRepresentable {
    let handler: SmartBoxKeys

    func makeNSView(context: Context) -> MonitorView { MonitorView() }
    func updateNSView(_ view: MonitorView, context: Context) { view.handler = handler }

    final class MonitorView: NSView {
        var handler: SmartBoxKeys?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
                // Local monitors run on the main thread; events of other windows (settings, a popover) are not ours.
                nonisolated(unsafe) let event = event
                let isUsed = MainActor.assumeIsolated {
                    guard let self, let window = self.window, event.window === window, window.attachedSheet == nil, let handler = self.handler else { return false }
                    if event.type == .leftMouseDown { handler.clicked(event); return false }
                    return handler.handle(event)
                }
                return isUsed ? nil : event
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
