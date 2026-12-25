import AppKit
import BitlatheUI

/// Where the keyboard goes when the screen changes: always to the editor of the screen that is arriving.
extension AppModel {
    /// Notes the editors on screen now, before the screen changes: they fade out for a moment and must not be picked.
    func rememberOutgoingEditors() {
        outgoingEditors.removeAllObjects()
        guard NSApp != nil, let root = Self.windowInFront?.contentView else { return }
        Self.editors(in: root).forEach(outgoingEditors.add)
    }

    /// Moves the keyboard to the first editable editor of the screen in front, as soon as it exists.
    func focusEditor() {
        focusTask?.cancel()
        focusTask = Task { @MainActor in
            // The new screen appears a frame or two after the change. Polling briefly beats one long wait: people type at once.
            for attempt in 0..<25 {
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled else { return }
                guard let window = Self.windowInFront, let root = window.contentView else { continue }
                let found = Self.workEditors(in: root)
                // Going there and straight back can reuse an editor that was on its way out: take it in the end.
                guard let editor = found.first(where: { !outgoingEditors.contains($0) }) ?? (attempt == 24 ? found.first : nil) else { continue }
                if window.firstResponder !== editor { window.makeFirstResponder(editor) }
                return
            }
        }
    }

    private static func editors(in view: NSView) -> [EditorTextView] {
        if let editor = view as? EditorTextView { return [editor] }
        return view.subviews.flatMap(editors(in:))
    }

    /// Without a key window (the app is in the background, or still launching) the one that will be.
    private static var windowInFront: NSWindow? {
        NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.orderedWindows.first { $0.isVisible && $0.canBecomeMain && !($0 is NSPanel) }
    }

    /// Editors to type in, leftmost and then topmost first: the text to work on, before any field in the options column.
    private static func workEditors(in root: NSView) -> [EditorTextView] {
        func isBefore(_ a: EditorTextView, _ b: EditorTextView) -> Bool {
            let p = a.convert(a.visibleRect, to: nil), q = b.convert(b.visibleRect, to: nil)
            return abs(p.minX - q.minX) > 1 ? p.minX < q.minX : p.maxY > q.maxY
        }
        return editors(in: root).filter { $0.isEditable && !$0.isHiddenOrHasHiddenAncestor }.sorted(by: isBefore)
    }

    /// Esc in a tool: finish what the keyboard is in the middle of, one level at a time, and then go back.
    func stepBack() {
        guard let window = NSApp.keyWindow else { return goBack() }
        if let text = window.firstResponder as? NSTextView {
            if text.hasMarkedText(), let event = NSApp.currentEvent { text.interpretKeyEvents([event]); return }
            // The find bar, or a field in the options: back to the text.
            if let finding = Self.editors(in: window.contentView ?? NSView()).first(where: { $0.enclosingScrollView?.isFindBarVisible == true }) {
                finding.enclosingScrollView?.isFindBarVisible = false
                window.makeFirstResponder(finding)
                return
            }
            if text.isFieldEditor { focusEditor(); return }
        }
        // A source opened to look at is folded again before the tool is left.
        if currentSession?.foldSource() == true { return }
        goBack()
    }
}
