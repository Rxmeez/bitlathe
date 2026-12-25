import SwiftUI
import AppKit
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
        let inSource = !inField && responder?.isEditable == true
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let isReturn = event.keyCode == 36 || event.keyCode == 76

        if isReturn {
            switch flags {
            case .command: model.screen == .unsure ? model.choose(model.highlighted) : model.copy()
            case [.command, .shift]: model.replace()
            case .option: model.openTool()
            case []: return !inField && plainReturn()
            default: return false
            }
            return true
        }
        if flags == .command, let key = event.charactersIgnoringModifiers?.lowercased() {
            switch key {
            case "c":
                // Text picked in a comparison: the menu's own Copy takes it from there.
                if (window.firstResponder as? DrawnTextSelection)?.selectedText != nil { return false }
                return copy(from: responder)
            case "z" where !inField:
                undo()
                return true
            case "v": return !inField && paste(inSource: inSource)
            case "e" where model.screen != .home:
                model.toggleSource()
                editor.focus()
                return true
            case "/": model.showsFilter = true; return false       // the filter's own shortcut then puts the caret in it
            default:
                guard let digit = Int(key), (1...SmartMetrics.maxActionsWithShortcuts).contains(digit), model.screen != .home else { return false }
                model.choose(digit - 1)
                return true
            }
        }
        if event.keyCode == 53, flags.isEmpty {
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
        // Typing while the answer has the focus (someone selected part of it) means the source.
        if !inField, !inSource, flags.subtracting(.shift).isEmpty, let c = event.characters?.unicodeScalars.first,
           c.value >= 32, c.value != 127, c.value < 0xF700 { editor.focus() }
        return false
    }

    /// A click on the folded source opens it.
    func clicked(_ event: NSEvent) {
        guard app.isHome, !app.showPalette, let content = event.window?.contentView else { return }
        let hit = content.hitTest(content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow)
        if let text = hit as? NSTextView, text.isEditable, !text.isFieldEditor, !model.isEditingSource { model.editSource() }
    }

    /// Return picks the highlighted choice, or copies the answer to a one-line request. In data it is a new line,
    /// as is ⇧↩ anywhere.
    private func plainReturn() -> Bool {
        let oneLine = !model.text.utf8.contains(10)
        switch model.screen {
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
        model.screen == .unsure && (!model.isEditingSource || !model.text.utf8.contains(10))
    }

    /// A selection wins; without one, ⌘C is the answer.
    private func copy(from responder: NSTextView?) -> Bool {
        // While a formatted document stands in for the source, a selection left in the source is not one anyone can see.
        let isUnseen = responder?.isEditable == true && responder?.isFieldEditor == false && !SourceLayout(model: model).isVisible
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
    private func undo() {
        if model.isEmpty, app.returnToEmptied() { return }
        let before = model.text.utf8.count
        editor.undo()
        if abs(model.text.utf8.count - before) > 4, let last = editor.selectedRanges.last {
            editor.setSelectedRanges([NSRange(location: NSMaxRange(last), length: 0)])
        }
        editor.focus()
    }

    /// With an answer showing, a paste is new material: it takes the place of the old text. It goes in at the caret
    /// only where someone is clearly building the text up: part of it is selected, a request ends with a space
    /// ("sha256 "), or data has been opened for editing.
    private func paste(inSource: Bool) -> Bool {
        guard let new = Clipboard.string else { return false }
        let selection = editor.selectedRanges
        let isComposing = model.text.last.map { $0.isWhitespace || $0 == ":" } ?? false
        let isOpen = model.isEditingSource && !SourceLayout(model: model).isOneLine
        let insert = inSource && !model.isEmpty && (selection.contains { $0.length > 0 } || isComposing || isOpen || model.screen != .answer)
        if insert {
            editor.replace(ranges: selection, with: selection.map { _ in new })
            if let last = editor.selectedRanges.last { editor.setSelectedRanges([NSRange(location: NSMaxRange(last), length: 0)]) }
        } else {
            model.paste(new)
        }
        editor.focus()
        return true
    }

    private func closeFilterIfEmpty() {
        if model.resultSession?.option("query").stringValue.isEmpty != false { model.showsFilter = false; editor.focus() }
    }
}

/// Passes the box's window's key presses and clicks to `SmartBoxKeys`, for as long as the view is in that window.
struct SmartBoxEvents: NSViewRepresentable {
    let handler: SmartBoxKeys
    let source: SourceTextView

    func makeNSView(context: Context) -> MonitorView { MonitorView() }
    func updateNSView(_ view: MonitorView, context: Context) { view.handler = handler; view.source = source }

    final class MonitorView: NSView {
        var handler: SmartBoxKeys?
        var source: SourceTextView?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self, let content = self.window?.contentView, let text = Self.editor(in: content) else { return }
                self.source?.attach(text)
            }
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

        private static func editor(in view: NSView) -> EditorTextView? {
            if let text = view as? EditorTextView, text.isEditable { return text }
            for child in view.subviews { if let found = editor(in: child) { return found } }
            return nil
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// The box's text view, for the two things `CodeEditor` has no setting for.
@MainActor
final class SourceTextView {
    /// Folded, the strip shows the first line and nothing else, wherever the caret is.
    var staysAtTop = false { didSet { if staysAtTop { scrollToTop() } } }
    /// Off for a field: the bar would flash by as the field moves and its height changes.
    var hasScroller = false { didSet { text?.enclosingScrollView?.hasVerticalScroller = hasScroller } }
    private weak var text: EditorTextView?
    private var observer: (any NSObjectProtocol)?

    func attach(_ view: EditorTextView) {
        guard text !== view, let clip = view.enclosingScrollView?.contentView else { return }
        text = view
        // The editor lies on a field that is drawn around it, so its own background would show as a patch.
        view.drawsBackground = false
        view.enclosingScrollView?.drawsBackground = false
        view.enclosingScrollView?.hasVerticalScroller = hasScroller
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scrollToTop() }
        }
        scrollToTop()
    }

    private func scrollToTop() {
        guard staysAtTop, let scroll = text?.enclosingScrollView, scroll.contentView.bounds.origin.y != 0 else { return }
        scroll.contentView.scroll(to: NSPoint(x: scroll.contentView.bounds.origin.x, y: 0))
        scroll.reflectScrolledClipView(scroll.contentView)
    }
}
