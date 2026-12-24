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
            DiffControls(state: state)
            DiffHeaders(state: state)
            ZStack {
                switch state.mode {
                case .collecting, .editing: DiffEditors(state: state).transition(.opacity)
                case .comparing: DiffResultView(state: state).transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(DiffTheme.background)
        .background(DiffKeys(state: state))
        .animation(Motion.animation(Motion.normal), value: state.mode)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { state.width = $0 }
        .onAppear { state.adoptSession() }
        // Restoring from history replaces every option, including the one that says this screen is showing.
        .onChange(of: state.session.options) { state.adoptSession() }
        .task(id: state.settings) { await compare() }
    }

    private func compare() async {
        let s = state.settings
        // Clear in the tool's own menu does not know about the second file's name.
        if s.b.isEmpty, state.name(.changed) != nil { state.session.setOption("secondName", .string("")) }
        guard !s.a.isEmpty, !s.b.isEmpty else { state.report = nil; return }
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

// MARK: - Control row

/// One line that says how the texts differ, with the few controls that change how that is shown.
private struct DiffControls: View {
    @Bindable var state: DiffState

    var body: some View {
        HStack(spacing: Space.md) {
            if state.pending != nil { pendingChoice } else {
                switch state.mode {
                case .collecting: collecting
                case .editing: editing
                case .comparing: comparing
                }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, Space.lg)
        .frame(height: Layout.optionBarHeight + Space.xs)
        .frame(maxWidth: .infinity)
        .background(Palette.chrome)
    }

    private func sentence(_ s: String) -> some View {
        Text(s).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.tail).layoutPriority(1)
            .accessibilityAddTraits(.updatesFrequently)
    }

    @ViewBuilder private var pendingChoice: some View {
        sentence("Both sides have text. Where should this go?")
        Spacer(minLength: Space.sm)
        Button("Original") { state.resolvePending(.original) }.help("Replace the original with it")
        Button("Changed") { state.resolvePending(.changed) }.help("Replace the changed version with it")
        Button("New comparison") { state.resolvePending(nil) }.help("Clear both and start with it")
        Button("Cancel") { state.pending = nil }.buttonStyle(.borderless).help("Leave both as they are (Esc)")
    }

    @ViewBuilder private var collecting: some View {
        let none = state.text(.original).isEmpty && state.text(.changed).isEmpty
        sentence(none ? "Add two texts to compare" : "Add the other version to compare")
        Spacer(minLength: Space.sm)
        if none {
            Button("Try an example") { state.setBoth(DiffExample.original, DiffExample.changed) }.buttonStyle(.borderless)
            Button("Open two files…") { state.open() }.help("Choose two files, or one after the other (⌘O)")
        }
    }

    @ViewBuilder private var editing: some View {
        sentence(state.report.map { $0.model.isIdentical ? "Identical" : DiffWording.summary($0) } ?? "")
        Spacer(minLength: Space.sm)
        Button { state.finishEditing() } label: { Text("Done") + Text("  esc").foregroundStyle(.secondary) }
            .help("Back to the comparison (Esc)")
            .accessibilityLabel("Done editing")
    }

    @ViewBuilder private var comparing: some View {
        if let r = state.report {
            // From roomy to tight: words become symbols first, the breakdown goes last. What is compared is always said.
            ViewThatFits(in: .horizontal) {
                row(r, short: false, basis: .full, icons: false)
                row(r, short: false, basis: .full, icons: true)
                row(r, short: false, basis: .brief, icons: true)
                row(r, short: true, basis: .full, icons: true)
                row(r, short: true, basis: .brief, icons: true)
            }
        } else { Spacer() }
    }

    private enum Room { case full, brief }

    private func row(_ r: DiffReport, short: Bool, basis room: Room, icons: Bool) -> some View {
        let all = r.model.isIdentical ? "Identical" : DiffWording.summary(r)
        return HStack(spacing: Space.md) {
            Text(short ? String(all.prefix { $0 != ":" }) : all).font(.callout.weight(.medium)).fixedSize()
                .help(r.footnote ?? all).accessibilityLabel(all)
            basis(r, room)
            Spacer(minLength: 0)
            steps(r)
            if !r.model.isIdentical || state.showsIdenticalText { layouts(icons: icons) }
            options(r)
        }
    }

    /// How the texts are being read, and the way to read them differently.
    @ViewBuilder private func basis(_ r: DiffReport, _ room: Room) -> some View {
        HStack(spacing: Space.sm) {
            if r.basis == .json {
                aside(room == .full ? "Comparing as JSON" : "As JSON")
                Button("Compare as text") { state.session.setOption("granularity", .string("word")) }
                    .help("Compare the two texts exactly as they are written")
            } else if let problem = r.jsonProblem {
                aside(room == .full ? problem : "Not JSON").help(problem)
            } else if r.bothJSON {
                Button("Compare as JSON") { state.session.setOption("granularity", .string("auto")) }
                    .help("Ignore spacing and the order of keys")
            } else if let key = r.onlyDiffersBy {
                if room == .full { aside(key == "ignoreCase" ? "Only capitals differ" : "Only spacing differs") }
                Button(key == "ignoreCase" ? "Ignore case" : "Ignore whitespace") { state.session.setOption(key, .bool(true)) }
            }
        }
        .fixedSize()
    }

    private func aside(_ s: String) -> some View { Text(s).font(.callout).foregroundStyle(.secondary).fixedSize() }

    @ViewBuilder private func steps(_ r: DiffReport) -> some View {
        if !r.model.isIdentical, state.layout != .paths {
            HStack(spacing: Space.xs) {
                if let i = state.currentBlock {
                    Text("\(i + 1) of \(r.model.blockCount)").font(.callout.monospacedDigit()).foregroundStyle(.secondary).padding(.trailing, Space.xs)
                }
                Button { state.step(-1) } label: { Image(systemName: "chevron.up").frame(width: Space.lg, height: Space.lg).contentShape(Rectangle()) }
                    .help("Previous change (⌥↑)").accessibilityLabel("Previous change")
                Button { state.step(1) } label: { Image(systemName: "chevron.down").frame(width: Space.lg, height: Space.lg).contentShape(Rectangle()) }
                    .help("Next change (⌥↓)").accessibilityLabel("Next change")
            }
            .buttonStyle(.borderless)
            .fixedSize()
        }
    }

    private func layouts(icons: Bool) -> some View {
        Picker("Layout", selection: Binding(get: { state.layout }, set: { state.choose($0) })) {
            if icons {
                Image(systemName: "rectangle.split.2x1").accessibilityLabel("Side by side").help("Side by side").tag(DiffState.Layout.sideBySide)
                Image(systemName: "rectangle").accessibilityLabel("Unified").help("Unified").tag(DiffState.Layout.unified)
                if state.isJSON { Image(systemName: "list.bullet").accessibilityLabel("Paths").help("Paths").tag(DiffState.Layout.paths) }
            } else {
                Text("Side by side").tag(DiffState.Layout.sideBySide)
                Text("Unified").tag(DiffState.Layout.unified)
                if state.isJSON { Text("Paths").tag(DiffState.Layout.paths) }
            }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .accessibilityLabel("Layout")
    }

    private func flag(_ key: String) -> Binding<Bool> {
        Binding(get: { state.session.option(key).boolValue }, set: { state.session.setOption(key, .bool($0)) })
    }

    private func options(_ r: DiffReport) -> some View {
        Menu {
            if r.bothJSON || r.basis == .json {
                Picker("Compare as", selection: Binding(get: { r.basis == .json }, set: { state.session.setOption("granularity", .string($0 ? "auto" : "word")) })) {
                    Text("JSON").tag(true)
                    Text("Text").tag(false)
                }
            }
            if r.basis == .text {
                Picker("Highlight", selection: Binding(get: { state.settings.granularity }, set: { state.session.setOption("granularity", .string($0)) })) {
                    Text("Words").tag(["auto", "json"].contains(state.settings.granularity) ? state.settings.granularity : "word")
                    Text("Characters").tag("char")
                    Text("Whole lines").tag("line")
                }
            }
            Picker("Unchanged lines", selection: Binding(get: { state.contextLines ?? -1 }, set: { n in
                state.showsAllLines = n < 0
                state.expanded = []
                if n >= 0 { state.session.setOption("context", .int(n)) }
            })) {
                ForEach(Array(Set([0, 3, 10] + [state.contextLines ?? 3])).sorted(), id: \.self) { n in
                    Text(n == 0 ? "Hide all" : "Show \(n) around each change").tag(n)
                }
                Text("Show all").tag(-1)
            }
            Divider()
            if r.basis == .json { Toggle("Ignore array order", isOn: flag("ignoreOrder")) }
            else { Toggle("Ignore whitespace", isOn: flag("ignoreWhitespace")) }
            Toggle("Ignore case", isOn: flag("ignoreCase"))
            Divider()
            Button("Copy patch") { state.copyPatch() }
            Button("Swap sides") { state.swap() }
            Button("Clear both") { state.clearBoth() }
        } label: { Image(systemName: "slider.horizontal.3") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Comparison options").accessibilityLabel("Comparison options")
    }
}

// MARK: - The two sides' headers

private struct DiffHeaders: View {
    @Bindable var state: DiffState

    var body: some View {
        HStack(spacing: 0) {
            side(.original)
            // One column below has no divider to continue.
            Rectangle().fill(state.mode == .comparing && state.layout != .sideBySide ? Color.clear : Palette.separator).frame(width: 1)
            side(.changed)
            // Over the change map, so the divider is in line with the one below.
            if state.mode == .comparing { Color.clear.frame(width: Space.md) }
        }
        .frame(height: Space.xxl)
        .background(Palette.paneTitle)
        .overlay {
            if !(state.text(.original).isEmpty && state.text(.changed).isEmpty) {
                Button { state.swap() } label: {
                    Image(systemName: "arrow.left.arrow.right").font(.caption).frame(width: Space.xl, height: Space.xl)
                        .background(Palette.chrome, in: Circle())
                        .overlay(Circle().strokeBorder(Palette.separator))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, state.mode == .comparing ? Space.md : 0)
                .help("Swap the two sides").accessibilityLabel("Swap the two sides")
            }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.separator).frame(height: 1) }
    }

    private func side(_ s: DiffSide) -> some View {
        let text = state.text(s)
        return HStack(spacing: Space.sm) {
            Text(state.title(s)).font(.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                .help(state.name(s).map { "\(s.title): \($0)" } ?? s.title)
            if !text.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.sm) { count(s, text); Spacer(minLength: 0); actions(s, labels: true) }
                    HStack(spacing: Space.sm) { Spacer(minLength: 0); actions(s, labels: false) }
                }
            } else { Spacer(minLength: 0) }
        }
        .controlSize(.small)
        .buttonStyle(.borderless)
        .padding(.horizontal, Space.lg)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(s.title)
    }

    /// Not for JSON: the rows there are the formatted text, so the number would contradict them.
    @ViewBuilder private func count(_ s: DiffSide, _ text: String) -> some View {
        if state.mode != .comparing || state.report?.basis == .text {
            let known = state.report.flatMap { $0.basis == .text ? (s == .original ? $0.model.leftCount : $0.model.rightCount) : nil }
            Text(DiffWording.lines(known ?? DiffEngine.lines(text).count)).font(.callout).foregroundStyle(.secondary).fixedSize()
        }
    }

    @ViewBuilder private func actions(_ s: DiffSide, labels: Bool) -> some View {
        let word = s.title.lowercased()
        HStack(spacing: Space.sm) {
            if state.mode == .comparing {
                button("Edit", "pencil", labels, "Edit the \(word) text (or double-click a line)") { state.edit(s) }
            }
            Menu {
                Button("Paste") { state.paste(into: s) }
                Button("Open file…") { state.open(into: s) }
            } label: {
                look("Replace", "clipboard", labels)
            }
            .menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden).fixedSize()
            .help("Replace the \(word) text").accessibilityLabel("Replace \(word)")
            button("Clear", "xmark", false, "Clear the \(word) text") { state.clear(s) }
            Menu {
                Button("Copy \(word)") { state.copy(s) }
                if state.isJSON, let r = state.report {
                    Button("Copy \(word), formatted") { Clipboard.copy(s == .original ? r.left : r.right) }
                }
                Divider()
                Button("Clear \(word)") { state.clear(s) }
                Button("Clear both") { state.clearBoth() }
            } label: { look("More", "ellipsis", false) }
                .menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden).fixedSize()
                .help("More for the \(word) text").accessibilityLabel("More for \(word)")
        }
        .fixedSize()
        // Keeps clear of the swap button on the divider.
        .padding(.trailing, s == .original ? Space.sm : 0)
    }

    private func button(_ title: String, _ symbol: String, _ label: Bool, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { look(title, symbol, label) }.help(help).accessibilityLabel(help)
    }

    /// Buttons and menus tint their labels differently by themselves; here they are one row of equals.
    private func look(_ title: String, _ symbol: String, _ label: Bool) -> some View {
        HStack(spacing: Space.xs) {
            Image(systemName: symbol).imageScale(.small)
            if label { Text(title) }
        }
        .font(.callout)
        .foregroundStyle(Color.primary)   // not .primary, which a borderless button dims
        .frame(minWidth: Space.lg, minHeight: Space.xl)
        .contentShape(Rectangle())
    }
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
            CodeEditor(text: Binding(get: { state.text(s) }, set: { state.typed(s, $0) }), language: .plain, isEditable: true,
                       annotations: marks(s, text), config: .current, onDrop: { state.load($0, into: $0.count > 1 ? nil : s) }, controller: state.editors[s])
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
                        .foregroundStyle(isNext || isTargeted ? .primary : .secondary)
                    Text(isNext ? "Or drop a file here, or start typing" : "You can drop a file here too").font(.callout).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                .allowsHitTesting(false)
                if isNext {
                    HStack(spacing: Space.sm) {
                        Button { state.paste(into: side) } label: { Text("Paste") + Text("  ⌘V").foregroundStyle(.white.opacity(0.8)) }
                            .buttonStyle(.borderedProminent).accessibilityLabel("Paste \(side.title.lowercased())")
                        Button("Open file…") { state.open(into: side) }
                        if !recent.isEmpty {
                            Menu("Recent") { ForEach(Array(recent.enumerated()), id: \.offset) { _, s in Button(Self.preview(s)) { state.set(side, s) } } }
                                .help("Something you copied earlier")
                        }
                    }
                    .fixedSize()
                }
                if let n = state.notice[side] {
                    Label(n, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Palette.warning)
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

private struct DiffIdentical: View {
    @Bindable var state: DiffState
    let report: DiffReport

    var body: some View {
        VStack(spacing: Space.md) {
            Image(systemName: "checkmark.circle").font(.system(size: Space.xxxl, weight: .light)).foregroundStyle(Palette.success).accessibilityHidden(true)
            VStack(spacing: Space.xs) {
                Text("Identical").font(.title2.weight(.semibold))
                Text(DiffWording.identical(report)).font(.body).foregroundStyle(.secondary)
                if let note = report.footnote { Text(note).font(.callout).foregroundStyle(.secondary) }
            }
            Button("Show the text") { state.showsIdenticalText = true }.controlSize(.regular).padding(.top, Space.sm)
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
                Text(c.path).font(Typography.mono)
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    if let b = c.before { Text(b).foregroundStyle(Palette.danger).strikethrough(c.after != nil) }
                    if c.before != nil, c.after != nil { Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary).accessibilityLabel("became") }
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

private enum DiffExample {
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
