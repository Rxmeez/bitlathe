import AppKit
import SwiftUI
import BitlatheCore
import BitlatheUI

/// State and actions of the comparison screen. The texts and options live in the session; this holds what is only on screen.
@MainActor
@Observable
final class DiffState {
    /// A text that arrived while both sides were full: the person says where it goes, nothing is overwritten by guessing.
    struct Pending: Equatable { var text: String; var name: String? }
    enum Layout: Equatable { case sideBySide, unified, paths }
    enum Mode { case collecting, editing, comparing }
    private struct Snapshot { var a: String; var b: String; var nameA: String?; var nameB: String? }

    let session: ToolSession
    var report: DiffReport?
    var expanded: Set<Int> = []
    var currentBlock: Int?
    var showsAllLines = false
    /// Identical texts show a message; this shows the text instead.
    var showsIdenticalText = false
    var pending: Pending?
    var notice: [DiffSide: String] = [:]
    var width: CGFloat = 0
    /// Which layout the person asked for. nil follows the width.
    var chosenLayout: Layout? = UserDefaults.standard.bool(forKey: DiffState.unifiedKey) ? .unified : nil
    /// True from the first typed character or Edit until Done: typing must never be interrupted by the panes changing.
    var isEditing = false

    let canvas = DiffCanvasController()
    let editors: [DiffSide: EditorController] = [.original: EditorController(), .changed: EditorController()]
    /// The view that has the focus while a side is empty, set by that side.
    @ObservationIgnored var emptyFocus: [DiffSide: () -> Void] = [:]
    private var undoStack: [(before: Snapshot, after: Snapshot)] = []

    static let unifiedKey = "diff.prefersUnified"
    /// Below this, two columns leave too few characters each to read code.
    static let narrow: CGFloat = 700

    init(session: ToolSession) {
        self.session = session
        #if DEBUG
        // Screenshot harness: `-BLDiffLayout paths|unified` opens on that layout.
        switch UserDefaults.standard.string(forKey: "BLDiffLayout") { case "paths": chosenLayout = .paths; case "unified": chosenLayout = .unified; default: break }
        #endif
    }

    // MARK: What is where

    func text(_ s: DiffSide) -> String { s == .original ? session.inputText : session.secondaryText }
    func name(_ s: DiffSide) -> String? {
        if s == .original { return session.inputFileName }
        let n = session.option("secondName").stringValue
        return n.isEmpty ? nil : n
    }
    func title(_ s: DiffSide) -> String { name(s) ?? s.title }

    /// The side the next paste goes to: the empty one, the original first.
    var nextSide: DiffSide? { DiffSide.allCases.first { text($0).isEmpty } }
    var mode: Mode { nextSide != nil ? .collecting : (isEditing ? .editing : .comparing) }

    var isJSON: Bool { report?.basis == .json }
    var layout: Layout {
        switch chosenLayout {
        case .paths?: isJSON ? .paths : automaticLayout
        case let l?: l
        case nil: automaticLayout
        }
    }
    private var automaticLayout: Layout { width > 0 && width < Self.narrow ? .unified : .sideBySide }

    func choose(_ l: Layout) {
        // "Side by side" in a wide window just means the normal, automatic behaviour; in a narrow one it is a real choice.
        chosenLayout = l == .sideBySide && automaticLayout == .sideBySide ? nil : l
        if l != .paths { UserDefaults.standard.set(l == .unified, forKey: Self.unifiedKey) }
    }

    var settings: DiffSettings {
        DiffSettings(a: session.inputText, b: session.secondaryText, granularity: session.option("granularity").stringValue,
                     ignoreWhitespace: session.option("ignoreWhitespace").boolValue, ignoreCase: session.option("ignoreCase").boolValue,
                     ignoreOrder: session.option("ignoreOrder").boolValue)
    }

    var contextLines: Int? {
        if showsAllLines { return nil }
        return session.options["context"] == nil ? 3 : max(0, session.option("context").intValue)
    }

    /// Tells the tool it is on this screen, so what Copy gives is the patch for what is shown. "auto" only replaces the
    /// default, once, so a choice made in the inspector or restored from history stays.
    func adoptSession() {
        guard !session.option("surface").boolValue else { return }
        var o = session.options
        o["surface"] = .bool(true)
        if session.option("granularity").stringValue == "line" { o["granularity"] = .string("auto") }
        session.options = o
    }

    // MARK: Changing the texts

    private var snapshot: Snapshot { Snapshot(a: text(.original), b: text(.changed), nameA: name(.original), nameB: name(.changed)) }

    private func write(_ s: Snapshot) {
        session.inputText = s.a
        session.inputFileName = s.nameA
        session.secondaryText = s.b
        if (name(.changed) ?? "") != (s.nameB ?? "") { session.setOption("secondName", .string(s.nameB ?? "")) }
    }

    /// Everything that replaces a whole text goes through here, so ⌘Z always brings it back.
    private func change(toast: String? = nil, _ edit: (inout Snapshot) -> Void) {
        let before = snapshot
        var after = before
        edit(&after)
        pending = nil
        guard after.a != before.a || after.b != before.b else { return }
        write(after)
        undoStack.append((before, after))
        if undoStack.count > 20 { undoStack.removeFirst() }
        notice = [:]
        currentBlock = nil
        if after.a.isEmpty || after.b.isEmpty { report = nil; isEditing = false }
        if let toast { ToastCenter.shared.show("\(toast). ⌘Z brings it back", symbol: "arrow.uturn.backward.circle.fill") }
    }

    /// Only undoes while the texts are still what the last whole-text change left; typing has its own undo in the editor.
    func undo() -> Bool {
        guard let last = undoStack.last, last.after.a == text(.original), last.after.b == text(.changed) else { return false }
        undoStack.removeLast()
        write(last.before)
        currentBlock = nil
        if nextSide != nil { report = nil }
        return true
    }

    func set(_ s: DiffSide, _ text: String, name: String? = nil) {
        guard !text.isEmpty else { return }
        let replaces = !self.text(s).isEmpty
        isEditing = false
        change(toast: replaces ? "Replaced \(s.title.lowercased())" : nil) {
            if s == .original { $0.a = text; $0.nameA = name } else { $0.b = text; $0.nameB = name }
        }
    }

    func setBoth(_ a: String, _ b: String, nameA: String? = nil, nameB: String? = nil) {
        isEditing = false
        change { $0 = Snapshot(a: a, b: b, nameA: nameA, nameB: nameB) }
    }

    func swap() { change { ($0.a, $0.b, $0.nameA, $0.nameB) = ($0.b, $0.a, $0.nameB, $0.nameA) } }
    func clear(_ s: DiffSide) {
        change(toast: "Cleared \(s.title.lowercased())") { if s == .original { $0.a = ""; $0.nameA = nil } else { $0.b = ""; $0.nameB = nil } }
    }
    func clearBoth() { change(toast: "Cleared both") { $0 = Snapshot(a: "", b: "") } }

    /// Text typed in one of the editors.
    func typed(_ s: DiffSide, _ text: String) {
        guard text != self.text(s) else { return }
        isEditing = true
        notice[s] = nil
        if s == .original { session.inputText = text } else {
            session.secondaryText = text
            if text.isEmpty, name(.changed) != nil { session.setOption("secondName", .string("")) }
        }
    }

    // MARK: Pasting, opening, dropping

    /// ⌘V: the empty side, whatever has the focus. With both full, ask.
    func paste(into side: DiffSide? = nil) {
        let files = Clipboard.fileURLs
        if !files.isEmpty { return load(files, into: side) }
        guard let s = Clipboard.string, !s.isEmpty else {
            return ToastCenter.shared.show("No text on the clipboard", symbol: "doc.on.clipboard")
        }
        place(s, name: nil, into: side)
    }

    private func place(_ text: String, name: String?, into side: DiffSide?) {
        if let side = side ?? nextSide { set(side, text, name: name) } else { pending = Pending(text: text, name: name) }
    }

    func resolvePending(_ side: DiffSide?) {
        guard let p = pending else { return }
        if let side { set(side, p.text, name: p.name) }
        else { change(toast: "Started a new comparison") { $0 = Snapshot(a: p.text, b: "", nameA: p.name) } }
    }

    func open(into side: DiffSide? = nil) {
        let urls = FilePanels.open(multiple: side == nil)
        if !urls.isEmpty { load(urls, into: side) }
    }

    func load(_ urls: [URL], into side: DiffSide?) {
        let target = side ?? nextSide ?? .original
        guard let first = urls.first else { return }
        guard let a = Self.read(first) else { return refuse(first, target) }
        if urls.count > 1 {
            guard let b = Self.read(urls[1]) else { return refuse(urls[1], .changed) }
            return setBoth(a, b, nameA: first.lastPathComponent, nameB: urls[1].lastPathComponent)
        }
        if a.isEmpty { return refuse(first, target, "\(first.lastPathComponent) is empty") }
        place(a, name: first.lastPathComponent, into: side)
    }

    private func refuse(_ url: URL, _ side: DiffSide, _ why: String? = nil) {
        let message = why ?? "\(url.lastPathComponent) is not a text file"
        if text(side).isEmpty { notice[side] = message } else { ToastCenter.shared.show(message, symbol: "exclamationmark.triangle.fill") }
    }

    /// UTF-8, or UTF-16 with its mark. Anything else with a zero byte in it is not text.
    static func read(_ url: URL) -> String? {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return nil }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        if let s = String(data: data, encoding: .utf8) { return s.contains("\0") ? nil : s }
        return data.contains(0) ? nil : String(data: data, encoding: .windowsCP1252)
    }

    // MARK: Editing

    func edit(_ s: DiffSide, line: Int? = nil) {
        // Formatted JSON has other line numbers than the text the person pasted, unless it was formatted already.
        let shown = s == .original ? report?.left : report?.right
        let start = shown == text(s) || isJSON == false ? (line ?? canvas.topLine(s)) : 1
        isEditing = true
        focus(s, line: start)
    }

    func finishEditing() {
        isEditing = false
        DispatchQueue.main.async { [canvas] in canvas.focus() }
    }

    /// Puts the caret in a side once its editor is on screen.
    func focus(_ s: DiffSide, line: Int = 1) {
        let text = text(s)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(30))
            if text.isEmpty, let empty = emptyFocus[s] { return empty() }
            guard let e = editors[s] else { return }
            e.focus()
            guard line > 1 else { return }
            e.setSelectedRanges([NSRange(location: min(text.utf16Offset(line: line), text.utf16.count), length: 0)])
            guard let tv = NSApp.keyWindow?.firstResponder as? NSTextView, let lm = tv.layoutManager, let clip = tv.enclosingScrollView?.contentView else { return }
            // In the upper part of the window, where the line was in the comparison.
            lm.ensureLayout(forCharacterRange: NSRange(location: 0, length: tv.selectedRange().location))
            let y = lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: tv.selectedRange(), actualCharacterRange: nil), in: tv.textContainer ?? NSTextContainer()).minY
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: max(0, min(y - clip.bounds.height / 3, tv.frame.height - clip.bounds.height))))
            tv.enclosingScrollView?.reflectScrolledClipView(clip)
        }
    }

    // MARK: Moving between changes

    func step(_ d: Int) {
        guard let n = report?.model.blockCount, n > 0, mode == .comparing, layout != .paths else { return }
        let next = currentBlock.map { ($0 + d + n) % n } ?? (d > 0 ? 0 : n - 1)
        currentBlock = next
        canvas.reveal(next)
    }

    // MARK: Copying

    func copy(_ s: DiffSide) { Clipboard.copy(text(s), toast: "Copied \(s.title.lowercased())") }
    func copyPatch() {
        guard let p = session.output?.payload, !p.isEmpty else { return }
        Clipboard.copy(p, toast: report?.model.isIdentical == true ? "Copied" : "Copied as a patch")
    }

    // MARK: Keys that work whatever has the focus

    /// Returns true when the key was for the comparison. Text fields elsewhere in the window (the palette, an option) keep theirs.
    func handle(_ e: NSEvent, in window: NSWindow?) -> Bool {
        let responder = window?.firstResponder as? NSText
        if responder?.isFieldEditor == true { return false }
        let flags = e.modifierFlags.intersection([.command, .option, .shift, .control])
        let key = e.charactersIgnoringModifiers?.lowercased()
        switch (flags, key) {
        case (.command, "v"):
            // In an editor with both sides filled, paste is ordinary editing.
            if mode == .editing, responder != nil { return false }
            paste(); return true
        case (.command, "o"): open(); return true
        case (.command, "z"): return mode == .editing || (responder != nil && isEditing) ? false : undo()
        case (.command, "\u{7f}") where responder == nil:   // the menu's Clear, but with a way back
            guard nextSide == nil || !text(.original).isEmpty || !text(.changed).isEmpty else { return false }
            clearBoth(); return true
        case (.option, _) where e.specialKey == .upArrow && mode == .comparing: step(-1); return true
        case (.option, _) where e.specialKey == .downArrow && mode == .comparing: step(1); return true
        case ([], "\u{1b}"):
            if pending != nil { pending = nil; return true }
            if mode == .editing { finishEditing(); return true }
            return false
        default: return false
        }
    }
}

/// Sees key presses before the menus and the focused view do: ⌘V has to reach the empty side even when the focus is in the other.
struct DiffKeys: NSViewRepresentable {
    let state: DiffState
    func makeNSView(context: Context) -> KeyView { KeyView(state) }
    func updateNSView(_ v: KeyView, context: Context) { v.state = state }

    final class KeyView: NSView {
        var state: DiffState
        private var monitor: Any?
        init(_ state: DiffState) { self.state = state; super.init(frame: .zero) }
        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                // Local monitors run on the main thread; the event never leaves it.
                nonisolated(unsafe) let event = e
                let used = MainActor.assumeIsolated {
                    guard let self, let w = self.window, event.window === w, w.attachedSheet == nil else { return false }
                    return self.state.handle(event, in: w)
                }
                return used ? nil : e
            }
        }
    }
}

/// Moves marks along with typing until the next comparison is ready, so they do not flicker or sit on the wrong words.
enum DiffMarks {
    static func moved(_ marks: [Annotation], from old: String, to new: String) -> [Annotation] {
        guard old != new, !marks.isEmpty else { return marks }
        let a = Array(old.utf16), b = Array(new.utf16)
        let shortest = min(a.count, b.count)
        var head = 0, tail = 0
        while head < shortest, a[head] == b[head] { head += 1 }
        while tail < shortest - head, a[a.count - 1 - tail] == b[b.count - 1 - tail] { tail += 1 }
        let delta = b.count - a.count, end = a.count - tail
        return marks.compactMap { m in
            var m = m
            let lower = m.range.lowerBound >= end ? m.range.lowerBound + delta : min(m.range.lowerBound, head)
            let upper = m.range.upperBound >= end ? m.range.upperBound + delta : min(m.range.upperBound, head)
            guard upper > lower else { return nil }
            m.range = lower..<upper
            return m
        }
    }

    /// The changed parts of one side as editor highlights: words where the line was edited, whole lines otherwise.
    static func annotations(_ r: DiffReport, _ side: DiffSide) -> [Annotation] {
        guard r.basis == .text else { return [] }   // JSON is compared formatted, which is not the text being edited
        let source = side == .original ? r.left : r.right
        var starts = [0]
        for (i, u) in source.utf16.enumerated() where u == 0x0A { starts.append(i + 1) }
        var out: [Annotation] = []
        let style: Annotation.Style = side == .original ? .removed : .added
        for case .change(_, let pairs) in r.model.parts {
            for p in pairs {
                guard let c = side == .original ? p.left : p.right, starts.indices.contains(c.no - 1) else { continue }
                var at = starts[c.no - 1]
                for s in c.segs ?? [.init(text: c.text, changed: true)] {
                    let n = s.text.utf16.count
                    if s.changed, n > 0 { out.append(Annotation(.input, range: at..<(at + n), style: style)) }
                    at += n
                }
            }
        }
        return out
    }
}
