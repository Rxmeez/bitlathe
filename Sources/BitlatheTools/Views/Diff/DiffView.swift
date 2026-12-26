import SwiftUI
import UniformTypeIdentifiers
import BitlatheCore
import BitlatheUI

/// Compares two texts on one surface. Until both sides have text they are two places to put it; then the same two panes
/// become the comparison, and Edit turns them back into text. The texts are never shown twice.
struct DiffToolView: View {
    @State private var state: DiffState

    init(session: ToolSession) { _state = State(initialValue: DiffState(session: session)) }

    var body: some View {
        VStack(spacing: 0) {
            DiffBar(state: state)
            VStack(spacing: 0) {
                if state.mode != .patch { DiffHeaders(state: state) }
                if let r = state.report, !r.mistakes.isEmpty { DiffMistakes(state: state, report: r) }
                ZStack {
                    switch state.mode {
                    case .collecting, .editing: DiffEditors(state: state).transition(.opacity)
                    case .comparing: DiffResultView(state: state).transition(.opacity)
                    case .patch: DiffPatch(state: state).transition(.opacity)
                    }
                    if let pending = state.pending { DiffPastedCard(state: state, pending: pending).environment(\.tabStops, state.cardStops).transition(.opacity) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(DiffPointer { if state.hovered != $0 { state.hovered = $0 } })
        }
        .background(DiffTheme.background)
        .background(DiffKeys(state: state))
        .animation(Motion.animation(Motion.normal), value: state.mode)
        .animation(Motion.animation(Motion.fast), value: state.pending)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { state.width = $0 }
        .onAppear { state.adoptSession() }
        .onDisappear { state.leave(); state.tabStops.drop(); state.cardStops.drop() }
        .onChange(of: state.pending) { state.tabStops.drop(); state.cardStops.drop() }
        .onChange(of: state.mode) { state.tabStops.drop() }
        .environment(\.tabStops, state.tabStops)
        // Restoring from history replaces every option, including the one that says this screen is showing.
        .onChange(of: state.session.options) { state.adoptSession() }
        .task(id: state.settings) { await compare() }
        .announces(at: spoken) { spoken }
    }

    private var spoken: String? { state.mode == .comparing || state.mode == .patch ? state.report.map { DiffWording.summary($0) } : nil }

    private func compare() async {
        let s = state.settings
        // Clear in the tool's own menu does not know about the second file's name.
        if s.b.isEmpty, state.name(.changed) != nil { state.session.setOption("secondName", .string("")) }
        guard !s.a.isEmpty, !s.b.isEmpty else {
            let alone = state.lonePatch
            let r = await Task.detached(priority: .userInitiated) { alone.flatMap { DiffTool.detect($0) == nil ? nil : DiffComputer.patch($0) } }.value
            if !Task.isCancelled { state.report = r }
            return
        }
        // Only typing needs to settle first; a paste or a changed option should answer at once.
        if state.isEditing, state.report != nil { try? await Task.sleep(for: .milliseconds(120)) }
        if Task.isCancelled { return }
        let r = await Task.detached(priority: .userInitiated) { DiffComputer.compute(s) }.value
        if Task.isCancelled { return }
        if state.report?.left != r.left || state.report?.right != r.right { state.expanded = []; state.showsIdenticalText = false }
        if state.report?.model.blockCount != r.model.blockCount { state.currentBlock = nil }
        state.report = r
    }
}

/// The editor theme's background, so the panes keep one colour as they turn from text into comparison and back.
@MainActor
enum DiffTheme {
    static var nsBackground: NSColor {
        let theme = EditorConfig.current.theme
        return NSColor(name: nil) { NSColor(hex: $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? theme.dark.background : theme.light.background) }
    }
    static var background: Color { Color(nsColor: nsBackground) }
}

// MARK: - Two places for text

private struct DiffEditors: View {
    @Bindable var state: DiffState

    var body: some View {
        HStack(spacing: 0) {
            pane(.original)
            Rectangle().fill(Palette.separator).frame(width: 1)
            pane(.changed)
        }
        .onAppear { if let next = state.nextSide { state.focus(next) } }
        .onChange(of: state.nextSide) { _, next in if let next, !state.isEditing { state.focus(next) } }
    }

    private func pane(_ s: DiffSide) -> some View {
        let text = state.text(s)
        // One editor for both the empty and the filled side, so typing the first character does not lose the focus.
        return ZStack {
            CodeEditor(text: Binding(get: { state.text(s) }, set: { state.typed(s, $0) }), language: state.report?.syntax?.language ?? .plain, isEditable: true,
                       annotations: marks(s, text), config: .current, onDrop: { state.load($0, into: $0.count > 1 ? nil : s) }, controller: state.editors[s], history: s == .original ? state.session.inputHistory : state.session.secondaryHistory)
                .accessibilityLabel("\(s.title) text")
            if text.isEmpty { DiffEmptySide(state: state, side: s) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func marks(_ s: DiffSide, _ text: String) -> [Annotation] {
        guard state.mode == .editing, let r = state.report, text.utf8.count < 400_000 else { return [] }
        return DiffMarks.moved(DiffMarks.annotations(r, s), from: s == .original ? r.settings.a : r.settings.b, to: text)
    }
}

/// An empty side: what to do next, and a place to do it. Clicking anywhere else in it starts typing.
private struct DiffEmptySide: View {
    @Bindable var state: DiffState
    let side: DiffSide
    @State private var isTargeted = false
    @State private var recent: [String] = []

    var body: some View {
        let isNext = state.nextSide == side
        let otherIsFull = !state.text(side.other).isEmpty
        ZStack {
            // Covers the empty editor, whose caret and line number would only add noise.
            DiffDropCatcher(isTargeted: $isTargeted, register: { state.emptyFocus[side] = $0 }, onType: { state.editors[side]?.focus() },
                            label: "\(side.title), empty. Press to type", onPaste: { state.paste(into: side) },
                            onFiles: { state.load($0, into: $0.count > 1 ? nil : side) }, onText: { state.set(side, $0) })
            RoundedRectangle(cornerRadius: Radius.large, style: .continuous)
                .fill(isTargeted ? Palette.accent.opacity(0.08) : Color.clear)
                .strokeBorder(isTargeted ? Palette.accent : Palette.separator, style: StrokeStyle(lineWidth: isTargeted ? 2 : 1, dash: [6, 5]))
                .padding(Space.lg)
                .allowsHitTesting(false)
            VStack(spacing: Space.lg) {
                VStack(spacing: Space.xs) {
                    Text(isTargeted ? "Drop it here" : otherIsFull ? "Now paste the other version" : side == .original ? "Paste the original" : "Then the changed version")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(isNext || isTargeted ? Color.primary : Palette.subtle)
                    Text(isNext ? "Or drop a file here, or start typing" : "You can drop a file here too").font(.callout).foregroundStyle(Palette.subtle)
                }
                .multilineTextAlignment(.center)
                .allowsHitTesting(false)
                // The other side keeps the room for these, so that both titles are on one line.
                HStack(spacing: Space.sm) {
                    if isNext {
                        Button { state.paste(into: side) } label: { HStack(spacing: Space.sm) { Text("Paste"); MainButtonKeys("⌘V") } }
                            .buttonStyle(MainButtonStyle()).accessibilityLabel("Paste \(side.title.lowercased())")
                        Button("Open file…") { state.open(into: side) }.buttonStyle(SecondButtonStyle())
                        if !recent.isEmpty {
                            Menu("Recent") { ForEach(Array(recent.enumerated()), id: \.offset) { _, s in Button(Self.preview(s)) { state.set(side, s) } } }
                                .help("Something you copied earlier")
                        }
                    }
                }
                .fixedSize()
                .frame(height: Layout.mainButton)
                .overlay(alignment: .top) {
                    if let n = state.notice[side] {
                        Label(n, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Palette.warning)
                            .fixedSize().padding(.top, Layout.mainButton + Space.sm)
                    }
                }
            }
            .padding(Space.xxl)
        }
        .task(id: isNext) {
            // Only with the person's own clipboard history switched on. Nothing reads the clipboard until they paste.
            guard isNext, Settings.shared.clipboardHistoryEnabled else { recent = []; return }
            let entries = (try? await DataStore.shared.clipboard(limit: 12)) ?? []
            recent = Array(entries.map(\.content).filter { !$0.isEmpty && $0 != state.text(side.other) }.prefix(6))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(side.title), empty")
    }

    static func preview(_ s: String) -> String {
        let first = s.trimmed().prefix { !$0.isNewline }.prefix(50)
        let more = DiffEngine.lines(s).count
        return more > 1 ? "\(first)  (\(DiffWording.lines(more)))" : String(first)
    }
}

/// An AppKit view, because the editor underneath takes drags for itself: whatever is dropped on an empty side fills it.
private struct DiffDropCatcher: NSViewRepresentable {
    @Binding var isTargeted: Bool
    /// Hands out the way to focus this view.
    var register: (@escaping () -> Void) -> Void
    /// Puts the focus in the editor underneath, which then gets the key that was pressed.
    var onType: () -> Void
    var label: String
    var onPaste: () -> Void
    var onFiles: ([URL]) -> Void
    var onText: (String) -> Void

    func makeNSView(context: Context) -> Catcher {
        let v = Catcher(self)
        register { [weak v] in if let v { v.window?.makeFirstResponder(v) } }
        return v
    }
    func updateNSView(_ v: Catcher, context: Context) { v.parent = self }

    final class Catcher: NSView {
        var parent: DiffDropCatcher
        init(_ p: DiffDropCatcher) { parent = p; super.init(frame: .zero); clipsToBounds = true; registerForDraggedTypes([.fileURL, .string]) }
        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override var isOpaque: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            DiffTheme.nsBackground.setFill()
            bounds.fill()
        }
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
        override var acceptsFirstResponder: Bool { true }
        override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .iBeam) }
        override func keyDown(with event: NSEvent) {
            // Typing belongs to the editor. It gets the key itself, so accents and other input methods work from the first one.
            guard event.specialKey == nil || event.specialKey == .carriageReturn, event.modifierFlags.isDisjoint(with: [.command, .control]),
                  event.charactersIgnoringModifiers?.first.map({ $0 == "\r" || !$0.isASCII || $0.asciiValue ?? 0 >= 0x20 }) == true else { return super.keyDown(with: event) }
            parent.onType()
            if let editor = window?.firstResponder, editor !== self { editor.keyDown(with: event) }
        }
        @objc func paste(_ sender: Any?) { parent.onPaste() }
        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityRole() -> NSAccessibility.Role? { .button }
        override func accessibilityLabel() -> String? { parent.label }
        override func accessibilityPerformPress() -> Bool { parent.onType(); return true }
        override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { parent.isTargeted = true; return .copy }
        override func draggingExited(_ sender: (any NSDraggingInfo)?) { parent.isTargeted = false }
        override func draggingEnded(_ sender: any NSDraggingInfo) { parent.isTargeted = false }
        override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
            let pb = sender.draggingPasteboard
            if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty { parent.onFiles(urls); return true }
            guard let s = pb.string(forType: .string), !s.isEmpty else { return false }
            parent.onText(s)
            return true
        }
    }
}

// MARK: - The comparison

private struct DiffResultView: View {
    @Bindable var state: DiffState

    var body: some View {
        if let r = state.report {
            if r.model.isIdentical, !state.showsIdenticalText { DiffIdentical(state: state, report: r) }
            else if state.layout == .paths { DiffPathList(changes: r.jsonChanges) }
            else {
                DiffCanvas(report: r, unified: state.layout == .unified, context: state.contextLines, expanded: state.expanded,
                           currentBlock: state.currentBlock, config: .current, controller: state.canvas,
                           actions: DiffCanvasActions(expand: { state.expanded.insert($0) }, select: { state.currentBlock = $0 },
                                                      edit: { state.edit($0, line: $1) }, copyPatch: { state.copyPatch() }, copySide: { state.copy($0) },
                                                      dropFiles: { state.load($0, into: $0.count > 1 ? nil : $1) }, dropText: { state.set($1, $0) }))
                    .onAppear { DispatchQueue.main.async { state.canvas.focus() } }
            }
        } else { Color.clear }
    }
}

private struct DiffPatch: View {
    @Bindable var state: DiffState

    var body: some View {
        if let r = state.report {
            PatchCanvas(report: r, unified: state.chosenLayout.map { $0 == .unified } ?? PatchLayout.isUnified(r, width: state.width), controller: state.canvas,
                        copy: { state.copyPatch() }, currentBlock: state.currentBlock, select: { state.currentBlock = $0 })
                .onAppear { DispatchQueue.main.async { state.canvas.focus() } }
        } else { Color.clear }
    }
}

private struct DiffIdentical: View {
    @Bindable var state: DiffState
    let report: DiffReport

    var body: some View {
        VStack(spacing: Space.md) {
            Image(systemName: "checkmark.circle").font(.system(size: Space.xxxl, weight: .light)).foregroundStyle(Palette.success).accessibilityHidden(true)
            VStack(spacing: Space.xs) {
                Text(DiffWording.identicalTitle(report)).font(.title2.weight(.semibold))
                Text(DiffWording.identical(report)).font(.body).foregroundStyle(Palette.subtle)
                if let note = report.footnote { Text(note).font(.callout).foregroundStyle(Palette.subtle) }
            }
            Button("Show the text") { state.showsIdenticalText = true }.buttonStyle(SecondButtonStyle()).padding(.top, Space.sm)
        }
        .multilineTextAlignment(.center)
        .padding(Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }
}

/// Every changed value by its path. The same facts as the side-by-side view, for when the document is long.
private struct DiffPathList: View {
    let changes: [DiffEngine.JSONChange]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(changes.enumerated()), id: \.offset) { i, c in
                    row(c).background(i.isMultiple(of: 2) ? Color.clear : Palette.raised.opacity(0.4))
                }
            }
            .padding(.vertical, Space.sm)
        }
    }

    /// Items that moved because of others keep their old place in sight: `$[2].mail` was `$[1].mail`.
    private func place(_ c: DiffEngine.JSONChange) -> String? {
        if let old = c.oldPath { return "was \(old)" }
        return c.kind == .removed ? "in the original" : nil
    }

    private func look(_ k: DiffEngine.JSONChange.Kind) -> (sign: String, word: String, tint: Color) {
        switch k {
        case .added: ("plus", "Added", Palette.success)
        case .removed: ("minus", "Removed", Palette.danger)
        default: ("pencil", "Edited", Palette.warning)
        }
    }

    private func row(_ c: DiffEngine.JSONChange) -> some View {
        let l = look(c.kind)
        return HStack(alignment: .firstTextBaseline, spacing: Space.md) {
            Label(l.word, systemImage: l.sign).font(.callout.weight(.medium)).foregroundStyle(l.tint).frame(width: 90, alignment: .leading)
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    Text(c.path).font(Typography.mono)
                    if let place = place(c) { Text(place).font(.callout).foregroundStyle(Palette.subtle) }
                }
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    if let b = c.before { Text(b).foregroundStyle(Palette.danger).strikethrough(c.after != nil) }
                    if c.before != nil, c.after != nil { Image(systemName: "arrow.right").font(.caption).foregroundStyle(Palette.subtle).accessibilityLabel("became") }
                    if let a = c.after { Text(a).foregroundStyle(Palette.success) }
                }
                .font(Typography.mono).lineLimit(3)
            }
            .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.sm)
        .contextMenu {
            Button("Copy path") { Clipboard.copy(c.path) }
            if let a = c.after { Button("Copy new value") { Clipboard.copy(a) } }
            if let b = c.before { Button("Copy old value") { Clipboard.copy(b) } }
        }
        .accessibilityElement(children: .combine)
    }
}

enum DiffExample {
    static let original = "server:\n  host: localhost\n  port: 8080\n  debug: true\n\nfeatures:\n  - auth\n  - search\n\nlogging:\n  level: info\n"
    static let changed = "server:\n  host: example.com\n  port: 8080\n\nfeatures:\n  - auth\n  - search\n  - billing\n\nlogging:\n  level: info\n"
}

// MARK: - Registration

@MainActor
enum DiffToolViewRegistration {
    static func register() {
        ToolViewRegistry.register(DiffTool.id) { session in AnyView(DiffToolView(session: session)) }
    }
}
