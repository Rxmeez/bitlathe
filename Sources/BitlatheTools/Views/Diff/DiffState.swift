import AppKit
import SwiftUI
import BitlatheCore
import BitlatheUI

/// The whole-text changes made on the comparison screen, for ⌘Z. It belongs to the session rather than the screen, which is
/// gone once clearing both sides has led back home.
@MainActor
final class DiffHistory {
    struct Snapshot { var a: String; var b: String; var nameA: String?; var nameB: String? }
    /// The screen that is showing the session now. A screen on its way out must not take the session's actions with it.
    weak var owner: DiffState?

    static func of(_ session: ToolSession) -> DiffHistory {
        if let known = session.screenMemory as? DiffHistory { return known }
        let new = DiffHistory()
        session.screenMemory = new
        return new
    }

    /// One step on the session's own trail, where what is typed is too: both texts, and the names of the files they came from.
    static func write(_ s: Snapshot, to session: ToolSession) {
        session.asOneStep {
            session.inputText = s.a
            session.secondaryText = s.b
            setNames(s.nameA, s.nameB, in: session)
        }
    }

    private static func setNames(_ a: String?, _ b: String?, in session: ToolSession) {
        let oldA = session.inputFileName, oldB = session.option("secondName").stringValue
        guard oldA != a || oldB != b ?? "" else { return }
        session.inputHistory.steps.registerUndo(withTarget: session) { s in MainActor.assumeIsolated { setNames(oldA, oldB, in: s) } }
        session.inputFileName = a
        if oldB != b ?? "" { session.setOption("secondName", .string(b ?? "")) }
    }
}

/// State and actions of the comparison screen. The texts and options live in the session; this holds what is only on screen.
@MainActor
@Observable
final class DiffState {
    /// A text that arrived while both sides were full: the person says where it goes, nothing is overwritten by guessing.
    struct Pending: Equatable { var text: String; var name: String? }
    enum Layout: Equatable { case sideBySide, unified, paths }
    enum Mode { case collecting, editing, comparing, patch }
    private typealias Snapshot = DiffHistory.Snapshot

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
    /// The side the pointer is over: its buttons show.
    var hovered: DiffSide?
    /// Which layout the person asked for. nil follows the width.
    var chosenLayout: Layout? = UserDefaults.standard.bool(forKey: DiffState.unifiedKey) ? .unified : nil
    /// True from the first typed character or Edit until Done: typing must never be interrupted by the panes changing.
    var isEditing = false

    let canvas = DiffCanvasController()
    let editors: [DiffSide: EditorController] = [.original: EditorController(), .changed: EditorController()]
    /// The view that has the focus while a side is empty, set by that side.
    @ObservationIgnored var emptyFocus: [DiffSide: () -> Void] = [:]
    private let history: DiffHistory
    /// Where Tab goes over a comparison, and in the question about a pasted text.
    let tabStops = TabStops()
    let cardStops = TabStops()
    /// What is typed while the editor it is for is still on its way.
    @ObservationIgnored private var earlyKeys: [NSEvent]?

    static let unifiedKey = "diff.prefersUnified"
    /// Below this, two columns leave too few characters each to read code.
    static let narrow: CGFloat = 700

    init(session: ToolSession) {
        self.session = session
        history = .of(session)
        #if DEBUG
        // Screenshot harness: `-BLDiffLayout paths|unified` opens on that layout.
        switch UserDefaults.standard.string(forKey: "BLDiffLayout") { case "paths": chosenLayout = .paths; case "unified": chosenLayout = .unified; default: break }
        // `-BLDiffHover original|changed` as if the pointer were over that side, which a script cannot do.
        switch UserDefaults.standard.string(forKey: "BLDiffHover") { case "original": hovered = .original; case "changed": hovered = .changed; default: break }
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
    var mode: Mode { nextSide != nil ? (report?.patch != nil && !isEditing && !comparesPatch ? .patch : .collecting) : (isEditing ? .editing : .comparing) }
    /// A patch is shown as what it is, until somebody wants to hold another text against it.
    var comparesPatch = false
    /// What there is of a patch when only one side has a text.
    var lonePatch: String? { [text(.original), text(.changed)].filter { !$0.isEmpty }.count == 1 && !comparesPatch ? text(text(.original).isEmpty ? .changed : .original) : nil }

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
                     ignoreOrder: session.option("ignoreOrder").boolValue, names: DiffSide.allCases.compactMap { name($0) })
    }

    var contextLines: Int? {
        if showsAllLines { return nil }
        return session.options["context"] == nil ? 3 : max(0, session.option("context").intValue)
    }

    /// Tells the tool it is on this screen, so what Copy gives is the patch for what is shown. "auto" only replaces the
    /// default, once, so a choice made in the inspector or restored from history stays.
    func adoptSession() {
        // The menus and ⌘K act on the session: here they are to do what the screen does, with its way back.
        history.owner = self
        session.clearAction = { [weak self] in self?.clearBoth() }
        session.swapAction = { [weak self] in self?.swap() }
        session.commands = { [weak self] in self?.commands ?? [] }
        guard !session.option("surface").boolValue else { return }
        var o = session.options
        o["surface"] = .bool(true)
        if session.option("granularity").stringValue == "line" { o["granularity"] = .string("auto") }
        session.options = o
    }

    /// The screen is going: from now on the session is on its own.
    func leave() {
        guard history.owner === self || history.owner == nil else { return }
        session.clearAction = nil
        session.swapAction = nil
        session.commands = nil
    }

    private var commands: [ToolCommand] {
        guard !text(.original).isEmpty || !text(.changed).isEmpty else { return [] }
        var list = [ToolCommand("swap-sides", "Swap sides", symbol: "arrow.left.arrow.right", keywords: "exchange original changed reverse turn round") { [weak self] in self?.swap() }]
        guard mode == .comparing else { return list }
        list += DiffSide.allCases.map { s in
            ToolCommand("edit-\(s.rawValue)", "Edit \(s.title.lowercased())", symbol: "pencil", keywords: "change text side") { [weak self] in self?.edit(s) }
        }
        if report?.model.isIdentical == false, layout != .paths {
            list.append(ToolCommand("next-change", "Next change", symbol: "chevron.down", shortcut: "⌥↓", keywords: "difference jump") { [weak self] in self?.step(1) })
            list.append(ToolCommand("previous-change", "Previous change", symbol: "chevron.up", shortcut: "⌥↑", keywords: "difference jump") { [weak self] in self?.step(-1) })
            let other: Layout = layout == .unified ? .sideBySide : .unified
            list.append(ToolCommand("layout", other == .unified ? "Unified layout" : "Side by side layout", symbol: "rectangle.split.2x1", keywords: "view columns") { [weak self] in self?.choose(other) })
        }
        return list
    }

    // MARK: Changing the texts

    private var snapshot: Snapshot { Snapshot(a: text(.original), b: text(.changed), nameA: name(.original), nameB: name(.changed)) }

    /// Everything that replaces a whole text goes through here, so ⌘Z always brings it back.
    private func change(toast: String? = nil, _ edit: (inout Snapshot) -> Void) {
        let before = snapshot
        var after = before
        edit(&after)
        pending = nil
        guard after.a != before.a || after.b != before.b else { return }
        DiffHistory.write(after, to: session)
        notice = [:]
        currentBlock = nil
        comparesPatch = false
        if after.a.isEmpty || after.b.isEmpty { report = nil; isEditing = false }
        if let toast { ToastCenter.shared.show("\(toast). ⌘Z brings it back", symbol: "arrow.uturn.backward.circle.fill") }
    }

    func undo() -> Bool { travel(session.undo) }
    func redo() -> Bool { travel(session.redo) }

    private func travel(_ step: () -> Bool) -> Bool {
        guard step() else { return false }
        currentBlock = nil
        if nextSide != nil { report = nil }
        // The side that had the keyboard may have come or gone, or there is a comparison again.
        if mode == .comparing { canvas.focus() } else if let next = nextSide, !isEditing { focus(next) }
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
        // A text that comes back whole is not being written.
        if !session.inputHistory.isUndoing { isEditing = true }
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

    /// nil starts a new comparison with it.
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

    static func read(_ url: URL) -> String? { TextFile.read(url) }

    // MARK: Editing

    func edit(_ s: DiffSide, line: Int? = nil, then: (() -> Void)? = nil) {
        // Formatted JSON has other line numbers than the text the person pasted, unless it was formatted already.
        let shown = s == .original ? report?.left : report?.right
        let start = shown == text(s) || isJSON == false ? (line ?? canvas.topLine(s)) : 1
        isEditing = true
        focus(s, line: start, then: then)
    }

    func finishEditing() {
        isEditing = false
        DispatchQueue.main.async { [canvas] in canvas.focus() }
    }

    /// Puts the caret in a side once its editor is on screen.
    func focus(_ s: DiffSide, line: Int = 1, then: (() -> Void)? = nil) {
        let text = text(s)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(30))
            if text.isEmpty, let empty = emptyFocus[s] { then?(); return empty() }
            guard let e = editors[s] else { then?(); return }
            e.focus()
            defer { then?() }
            guard line > 1 else { return e.setSelectedRanges([NSRange(location: 0, length: 0)]) }
            e.setSelectedRanges([NSRange(location: min(text.utf16Offset(line: line), text.utf16.count), length: 0)])
            guard let tv = NSApp.keyWindow?.firstResponder as? NSTextView, let lm = tv.layoutManager, let clip = tv.enclosingScrollView?.contentView else { return }
            // In the upper part of the window, where the line was in the comparison.
            lm.ensureLayout(forCharacterRange: NSRange(location: 0, length: tv.selectedRange().location))
            let y = lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: tv.selectedRange(), actualCharacterRange: nil), in: tv.textContainer ?? NSTextContainer()).minY
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: max(0, min(y - clip.bounds.height / 3, tv.frame.height - clip.bounds.height))))
            tv.enclosingScrollView?.reflectScrolledClipView(clip)
        }
    }

    /// To the place in a side that keeps it from being JSON, ready to mend.
    func show(_ m: DiffReport.JSONMistake) {
        isEditing = true
        Task { @MainActor [weak self] in
            // The editor appears a moment after the comparison goes.
            try? await Task.sleep(for: .milliseconds(60))
            self?.editors[m.side]?.reveal(m.error)
        }
    }

    // MARK: Moving between changes

    func step(_ d: Int) {
        guard let n = report?.model.blockCount, n > 0, mode == .comparing || mode == .patch, layout != .paths else { return }
        let next = currentBlock.map { ($0 + d + n) % n } ?? (d > 0 ? 0 : n - 1)
        currentBlock = next
        canvas.reveal(next)
    }

    // MARK: Copying

    func copy(_ s: DiffSide) { Clipboard.copy(text(s), toast: "Copied \(s.title.lowercased())") }
    func copyPatch() {
        if mode == .patch, let lonePatch { return Clipboard.copy(lonePatch, toast: "Copied the patch") }
        guard let p = session.copyPayload else { return ToastCenter.shared.show("Nothing differs, so there is no patch", symbol: "equal.circle") }
        Clipboard.copy(p, toast: report?.footnote == report?.unseen ? "Copied as a patch" : "Copied as a patch, line endings included")
    }

    // MARK: Keys that work whatever has the focus

    /// Returns true when the key was for the comparison. Text fields elsewhere in the window (the palette, an option) keep theirs.
    func handle(_ e: NSEvent, in window: NSWindow?) -> Bool {
        let responder = window?.firstResponder as? NSText
        if responder?.isFieldEditor == true { return false }
        let flags = e.modifierFlags.intersection([.command, .option, .shift, .control])
        if earlyKeys != nil { earlyKeys?.append(e); return true }
        if tabStops.current != nil || cardStops.current != nil { return false }
        let key = e.charactersIgnoringModifiers?.lowercased()
        if pending != nil { return answerCard(e, flags, key, in: window) }
        if mode == .comparing, let window, compare(e, flags, in: window) { return true }
        switch (flags, key) {
        case (.command, "v"):
            // In an editor with both sides filled, paste is ordinary editing.
            if mode == .editing, responder != nil { return false }
            paste(); return true
        case (.command, "o"): open(); return true
        case (.command, "z"): return undo() || nextSide != nil
        case ([.command, .shift], "z"): return redo() || nextSide != nil
        case (.command, "\u{7f}") where responder == nil:   // the menu's Clear, but with a way back
            guard nextSide == nil || !text(.original).isEmpty || !text(.changed).isEmpty else { return false }
            clearBoth(); return true
        case (.command, "e") where nextSide == nil:
            if mode == .editing { finishEditing() } else { edit(.changed) }
            return true
        case (.option, _) where e.specialKey == .upArrow && (mode == .comparing || mode == .patch): step(-1); return true
        case (.option, _) where e.specialKey == .downArrow && (mode == .comparing || mode == .patch): step(1); return true
        case ([], "\u{1b}"):
            if mode == .editing { finishEditing(); return true }
            return false
        default: return false
        }
    }

    /// The question about a pasted text has the keyboard to itself: the texts behind it are not to change unseen. The arrows
    /// point at the side it goes to. What belongs to the window or the app still works.
    private func answerCard(_ e: NSEvent, _ flags: NSEvent.ModifierFlags, _ key: String?, in window: NSWindow?) -> Bool {
        switch (flags, key) {
        case ([], _) where e.specialKey == .leftArrow: resolvePending(.original)
        case ([], _) where e.specialKey == .rightArrow: resolvePending(.changed)
        case ([], "\u{1b}"), (.command, "z"): pending = nil
        case (.command, "v"): paste()
        case (_, _) where e.keyCode == 48 && flags.subtracting([.shift, .control]).isEmpty:
            if let window { cardStops.move(flags.contains(.shift) ? -1 : 1, in: window) }
        case (_, let key?) where flags.contains(.command): return "zaxceofg\u{7f}\r".contains(key)
        default: break
        }
        return true
    }

    /// Over a finished comparison Tab goes to Copy and the controls, and typing goes on in the changed text.
    private func compare(_ e: NSEvent, _ flags: NSEvent.ModifierFlags, in window: NSWindow) -> Bool {
        if e.keyCode == 48, flags.subtracting([.shift, .control]).isEmpty { return tabStops.move(flags.contains(.shift) ? -1 : 1, in: window) }
        guard flags.subtracting([.shift, .option]).isEmpty, e.specialKey == nil, let c = e.characters?.unicodeScalars.first?.value, c > 32, c != 127, c < 0xF700 else { return false }
        earlyKeys = [e]
        edit(.changed) { [self] in
            let keys = earlyKeys ?? []
            earlyKeys = nil
            for key in keys { NSApp.postEvent(key, atStart: false) }
        }
        return true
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
