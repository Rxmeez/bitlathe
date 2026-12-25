import SwiftUI
import BitlatheCore

// MARK: - Source to result

/// Two cards with the direction between them: side by side or stacked, with a gutter that drags unless the source is
/// only as tall as its text. Until there is a result the source has the window to itself.
public struct SourceResultLayout<Source: View, Result: View>: View {
    @Bindable var session: ToolSession
    let stacked: Bool
    /// Height of the source when stacked. Nil shares the height.
    let sourceHeight: CGFloat?
    let showsResult: Bool
    let source: Source
    let result: Result
    @State private var ratio: CGFloat
    @State private var dragStart: CGFloat?

    public init(session: ToolSession, stacked: Bool, sourceHeight: CGFloat? = nil, showsResult: Bool, initialRatio: CGFloat = 0.42,
                @ViewBuilder source: () -> Source, @ViewBuilder result: () -> Result) {
        self.session = session
        self.stacked = stacked
        self.sourceHeight = sourceHeight
        self.showsResult = showsResult
        _ratio = State(initialValue: initialRatio)
        self.source = source()
        self.result = result()
    }

    public var body: some View {
        GeometryReader { geo in
            // Any layout keeps the same views, so turning the screen round never rebuilds an editor.
            let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(alignment: .top, spacing: 0))
            let total = stacked ? geo.size.height : geo.size.width
            let room = max(total - Layout.gutter, 1)
            let first = min(max(room * ratio, room * 0.2), room * 0.8)
            layout {
                source
                    .frame(width: stacked || !showsResult ? nil : first,
                           height: stacked && (showsResult || sourceHeight != nil) ? sourceHeight.map { min($0, room * 0.45) } ?? first : nil)
                if showsResult {
                    gutter(first: first, room: room)
                    result.transition(.opacity)
                }
            }
        }
        .padding(.horizontal, Space.lg)
        .padding(.bottom, Space.lg)
    }

    /// A source as tall as its text has nothing to drag.
    private var drags: Bool { !stacked || sourceHeight == nil }

    private func gutter(first: CGFloat, room: CGFloat) -> some View {
        DirectionControl(session: session, stacked: stacked)
            .frame(width: stacked ? nil : Layout.gutter, height: stacked ? Layout.gutter : Layout.cardHeader)
            .padding(.leading, stacked ? Space.sm : 0)
            .frame(maxWidth: stacked ? .infinity : nil, maxHeight: stacked ? nil : .infinity, alignment: stacked ? .leading : .top)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global).onChanged { v in
                guard drags else { return }
                let start = dragStart ?? first
                dragStart = start
                ratio = (start + (stacked ? v.translation.height : v.translation.width)) / room
            }.onEnded { _ in dragStart = nil })
            .onHover { inside in
                guard drags else { return }
                if inside { (stacked ? NSCursor.resizeUpDown : .resizeLeftRight).push() } else { NSCursor.pop() }
            }
    }
}

/// Every tool that turns one thing into another.
struct ConversionScreen: View {
    @Bindable var session: ToolSession
    @State private var editor = EditorController()
    @State private var editorHeight: CGFloat = 0

    private var isField: Bool { session.layout == .field }
    private var stacked: Bool { session.orientation == .vertical }
    /// Nothing to show is not worth a card of its own.
    private var showsResult: Bool { session.output != nil || session.settledError != nil }

    var body: some View {
        SourceResultLayout(session: session, stacked: stacked, sourceHeight: isField ? sourceHeight : nil, showsResult: showsResult) {
            SourceCard(session: session, isField: isField, controller: editor, onHeight: isField ? { grow(to: $0) } : nil)
        } result: {
            ResultCard(session: session, hugs: stacked, onJump: { editor.reveal($0) }) {
                if ToolLayout.isRandom(session.tool, options: session.options, input: session.inputText) { AgainButton(session: session) }
            }
        }
        .overlay(alignment: .top) {
            if isField, !showsResult, session.inputPayload.isEmpty {
                SampleChips(samples: session.tool.samples) { session.useSample($0) }
                .padding(.top, sourceHeight + Space.xxxl)
                .padding(.horizontal, Space.xl)
                .transition(.opacity)
            }
        }
        .focusesEditor(editor, when: session.tool.io.input == .text)
    }

    private func grow(to height: CGFloat) { withAnimation(Motion.animation()) { editorHeight = height } }

    /// A card's header, the text, and a little air under it.
    private var sourceHeight: CGFloat { Layout.cardHeader + max(editorHeight, Space.xl) + Space.md }
}

extension View {
    /// Puts the keyboard in the source when a tool opens, so pasting and typing work straight away.
    func focusesEditor(_ editor: EditorController, when wanted: Bool) -> some View {
        task {
            guard wanted else { return }
            // The palette that opened the tool has to give the keyboard back first, and the window then offers it to the
            // first field it finds (an option), so this asks again until the source has it.
            for _ in 0..<40 where !editor.isOnScreen { try? await Task.sleep(for: .milliseconds(50)) }
            for wait in [80, 160, 260] {
                try? await Task.sleep(for: .milliseconds(wait))
                if Task.isCancelled { return }
                editor.focus()
            }
        }
    }
}

// MARK: - Generators

struct AgainButton: View {
    @Bindable var session: ToolSession
    @Environment(\.compactHeader) private var compact
    var body: some View {
        Button { session.again() } label: {
            if compact { Image(systemName: "arrow.clockwise") } else {
                HStack(spacing: Space.sm) {
                    Label("Again", systemImage: "arrow.clockwise")
                    Text("⌘R").foregroundStyle(Palette.subtle).accessibilityHidden(true)
                }
            }
        }
        .keyboardShortcut("r", modifiers: .command)
        .fixedSize()
        .help("Make another (⌘R)")
        .accessibilityLabel("Again")
    }
}

/// Tools that make something from nothing: what goes in is a set of choices, so those take the source's place.
struct GeneratorScreen: View {
    @Bindable var session: ToolSession

    var body: some View {
        // In a narrow window the options give way first, down to what their controls need.
        GeometryReader { geo in
            HStack(alignment: .top, spacing: Space.lg) {
                SurfaceCard(.source) { OptionsColumn(session: session) }
                    .frame(width: min(Layout.optionsColumn, max(geo.size.width * 0.42, Layout.sidebarMin)))
                ResultCard(session: session, actions: {
                    if ToolLayout.isRandom(session.tool, options: session.options) { AgainButton(session: session) }
                })
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, Space.lg)
        .padding(.bottom, Space.lg)
        // Nothing here needs typing first, so no option field should look as if it does.
        .task {
            for wait in [80, 200] {
                try? await Task.sleep(for: .milliseconds(wait))
                if !Task.isCancelled { NSApp.keyWindow?.makeFirstResponder(nil) }
            }
        }
    }
}

// MARK: - Formatters

/// One document, formatted where it stands. The original is a click away for editing, and comes to the front by
/// itself while the text cannot be read, with the error where it is.
public struct DocumentScreen<Alternate: View>: View {
    @Bindable var session: ToolSession
    let alternateTitle: String?
    let alternate: Alternate
    @State private var face: Face = .original
    /// Text that arrived whole (a paste, a file, a sample) is shown formatted as soon as it can be. Typing is not
    /// interrupted.
    @State private var formatsNext = false
    @State private var editor = EditorController()
    @State private var reader = EditorController()

    enum Face: Hashable { case formatted, alternate, original }

    /// `alternate` is another way to see the result (a tree of the JSON), offered beside it under `alternateTitle`.
    public init(session: ToolSession, alternateTitle: String, @ViewBuilder alternate: () -> Alternate) {
        self.session = session
        self.alternateTitle = alternateTitle
        self.alternate = alternate()
    }

    /// A filter that matches nothing is not an error in the document, so it does not bring the original forward.
    private var sourceIsWrong: Bool { session.error != nil && session.option("query").stringValue.isEmpty }
    private var shown: Face { session.output == nil || session.inputText.isEmpty ? .original : face }

    public var body: some View {
        let original = shown == .original
        VStack(spacing: 0) {
            OptionBar(session: session)
            SurfaceCard(original ? .source : .result) {
                VStack(spacing: 0) {
                    CardHeader(title(original: original), detail: detail, surface: original ? .source : .result) { controls }
                    if let output = session.output, !original, !output.warnings.isEmpty {
                        WarningNote(output.warnings).padding(.horizontal, Space.md).padding(.bottom, Space.sm)
                    }
                    // Under the title, where the eye is after a paste, however tall the window.
                    if let error = session.settledError { ErrorNote(error: error, session: session, onJump: { editor.reveal($0) }) }
                    ZStack(alignment: .top) {
                        if original { source.transition(.opacity) } else { result.transition(.opacity) }
                    }
                    if !original, QueryBar.applies(to: session.tool) { QueryBar(session: session) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .padding(.horizontal, Space.lg)
            .padding(.bottom, Space.lg)
        }
        .onAppear { if !session.inputText.isEmpty { arrived() } }
        .onChange(of: session.inputText) { old, new in
            if new.isEmpty { formatsNext = false; face = .original } else if abs(new.count - old.count) > Self.typed { arrived() } else { formatsNext = false }
        }
        .onChange(of: session.runCount) { settle() }
        .onChange(of: session.settledError) { if sourceIsWrong { show(.original) } }
        .onChange(of: session.options) { if session.settledError != nil { formatsNext = true } }
        .focusesEditor(editor, when: session.inputText.isEmpty)
    }

    /// More than this in one go was not typed.
    private static var typed: Int { 8 }

    private func arrived() {
        formatsNext = true
        if session.output != nil, session.error == nil, session.runCount > 0, face == .original { settle() }
    }

    private func settle() {
        guard formatsNext, session.error == nil, session.output != nil else { return }
        formatsNext = false
        show(.formatted)
    }

    private func show(_ next: Face) {
        guard face != next else { return }
        withAnimation(Motion.animation(Motion.normal)) { face = next }
        // The keyboard goes with what is shown: ⌘C copies the result, ⌘V over it starts a new document.
        focus(next == .formatted ? reader : editor)
    }

    private var detail: String? {
        // The title is the language, and there is nothing to add.
        if session.tool.id == "code.view" { return nil }
        return shown == .original ? SourceFacts.summary(session) : session.output.flatMap { MetadataSummary.text($0.metadata) }
    }

    @ViewBuilder
    private var controls: some View {
        if !session.inputText.isEmpty {
            // A check has its verdict in the title already.
            if session.option("mode").stringValue != "validate" { ResultStatus(session: session) }
            Picker("Show", selection: Binding(get: { shown }, set: { show($0); formatsNext = false })) {
                Text(formattedTitle).tag(Face.formatted)
                if let alternateTitle { Text(alternateTitle).tag(Face.alternate) }
                Text(session.tool.isViewer ? "Edit" : "Original").tag(Face.original)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .disabled(session.output == nil || sourceIsWrong)
            .help("Show the result, or the text you gave to edit it")
            .accessibilityLabel("Show")
            CopyAnswerButton(session: session, title: shown == .original && !session.tool.isViewer ? "Copy \(formattedTitle.lowercased())" : "Copy")
        }
    }

    /// Asked whether it is valid, the title says so, or that it is not.
    private func title(original: Bool) -> String {
        guard original else { return session.labels.result }
        let verdict = sourceIsWrong && !session.inputText.isEmpty ? SmartBox.verdict(session.tool, options: session.options, output: nil, failed: true) : nil
        return verdict?.title ?? session.labels.source
    }

    private var formattedTitle: String {
        if session.tool.id == "text.lines" { return "Result" }
        if session.tool.isViewer { return "Read" }
        return ["minify": "Minified", "validate": "Checked"][session.option("mode").stringValue] ?? "Formatted"
    }

    /// Lines picked out of a log have other numbers there than here.
    private var resultConfig: EditorConfig {
        var c = EditorConfig.current.on(.result)
        if session.outputLanguage == .log, session.outputText != session.inputText { c.lineNumbers = false }
        return c
    }

    private func focus(_ target: EditorController) {
        Task { try? await Task.sleep(for: .milliseconds(60)); target.focus() }
    }

    private var source: some View {
        ZStack(alignment: .top) {
            CodeEditor(text: $session.inputText, language: session.inputLanguage, isEditable: true, error: session.settledError,
                       config: EditorConfig.current.on(.source), selection: $session.selection, onDrop: { session.load(urls: $0) }, controller: editor)
            if session.inputText.isEmpty {
                EmptyState(symbol: session.tool.symbol, title: session.labels.invitation, samples: session.tool.samples,
                           onPaste: { session.pasteFromClipboard() }, onSample: { session.useSample($0) })
            }
            if let notice = session.inputNotice { InputNotice(text: notice).padding(Space.sm) }
        }
    }

    @ViewBuilder
    private var result: some View {
        if shown == .alternate { alternate } else if let output = session.output {
            // Pasting over the formatted text replaces the document, as it would in any editor.
            CodeEditor(text: .constant(session.outputText), language: session.outputLanguage, isEditable: false,
                       annotations: output.annotations.filter { $0.target == .output }, config: resultConfig,
                       onPaste: { session.inputText = $0 }, onDrop: { session.load(urls: $0) }, controller: reader)
                .opacity(session.settledError == nil ? 1 : 0.35)
        }
    }
}

public extension DocumentScreen where Alternate == EmptyView {
    init(session: ToolSession) {
        self.session = session
        alternateTitle = nil
        alternate = EmptyView()
    }
}
