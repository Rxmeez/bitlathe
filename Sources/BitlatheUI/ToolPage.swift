import SwiftUI
import BitlatheCore

/// A tool's screen, in the words of the home screen: the source in a field on top, one line saying what came of it with
/// Copy at its end, the options, and the result with all the room that is left.
///
/// Every tool is this page, arranged one of three ways (`PageLayout.Arrangement`):
/// - the source above its result, folded to a line unless it is short or being edited, or beside it if the person likes;
/// - a formatter's text in place, where the original and the formatted text take turns;
/// - for a generator, its options in the source's place.
public struct ToolPage<Extras: View, Result: View>: View {
    @Bindable var session: ToolSession
    let style: ToolPageStyle
    let extras: Extras
    let result: (PageFrame, EditorController) -> Result

    @State private var editor = EditorController()
    @State private var reader = EditorController()
    @State private var textHeight: CGFloat = 0
    @State private var isWide = false
    @State private var isPair = false
    @Environment(\.optionsInInspector) private var optionsInInspector

    /// `extras` stand with the other controls beside the title.
    public init(session: ToolSession, style: ToolPageStyle = .init(), @ViewBuilder extras: () -> Extras,
                @ViewBuilder result: @escaping (PageFrame, EditorController) -> Result) {
        self.session = session
        self.style = style
        self.extras = extras()
        self.result = result
    }

    public var body: some View {
        GeometryReader { geo in
            let shape = SourceShape(session, style: style)
            let place = arrangement(shape)
            let limit = geo.size.height * (hasResult ? Layout.sourceShare : 0.6)
            let height = place == .inPlace ? 0 : shape.height(text: textHeight, limit: limit, window: geo.size.height)
            let layout = PageLayout(arrangement: place, isWide: isWide, isPair: isPair, sourceHeight: height)
            let frame = layout.frame(in: geo.size)
            let swapsInPlace = place == .inPlace
            let showsSource = !swapsInPlace || shape != .folded
            layout {
                source(shape, place: place, column: frame.column, height: geo.size.height)
                    .opacity(showsSource ? 1 : 0)
                    .allowsHitTesting(showsSource)
                    .accessibilityHidden(!showsSource)
                PageBar(session: session, style: style, extras: extras, hasTitle: hasTitle, isOriginal: swapsInPlace && showsSource && !session.isReadInPlace,
                        showsError: !swapsInPlace && !hasResult && !style.showsOwnErrors, onJump: { editor.reveal($0) })
                ZStack(alignment: .top) {
                    if session.isSlow { StillWorking().frame(width: frame.column) } else if hasResult { result(frame, reader).opacity(swapsInPlace && showsSource ? 0 : session.mistake == nil ? 1 : 0.35) }
                    if !swapsInPlace, hasResult, let error = session.mistake, !style.showsOwnErrors {
                        ErrorNote(error: error, session: session, onJump: { session.showMistake(); editor.reveal($0) }).frame(width: frame.column)
                    }
                    if !hasResult, session.mistake == nil, session.inputPayload.isEmpty, shape == .line { hints.frame(width: frame.column) }
                }
                .allowsHitTesting(!(swapsInPlace && showsSource))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                let hasQuery = hasResult && QueryBar.applies(to: session.tool) && (!(swapsInPlace && showsSource) || session.isReadInPlace)
                // Under a text that is being written: over it, the line with the caret would jump down.
                let mistake = swapsInPlace && !style.showsOwnErrors ? session.mistake : nil
                if hasQuery || mistake != nil {
                    VStack(spacing: 0) {
                        if let mistake {
                            ErrorNote(mistake, onJump: { editor.reveal(mistake) }, onFix: { session.setOption($0.option, $0.value) })
                                .frame(width: frame.column).padding(.vertical, Space.md).transition(.opacity)
                        }
                        if hasQuery { QueryBar(session: session, column: frame.column) }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .animation(swapsInPlace ? nil : Motion.animation(Motion.normal), value: layout)
        }
        .onChange(of: session.runCount, initial: true) { settleWidth() }
        .onChange(of: session.selectedFacet) { settleWidth() }
        .onChange(of: style.isWide) { settleWidth() }
        .onChange(of: session.sourceIsOpen) { _, open in moveKeyboard(open: open) }
        .focusesEditor(session.sourceIsOpen || !isInPlace ? editor : reader, when: style.takesKeyboard && session.layout != .generator && session.tool.io.input == .text)
    }

    private var isInPlace: Bool { session.layout == .document }
    /// Nothing to show is not worth any room.
    private var hasResult: Bool { session.output != nil || style.alwaysShowsResult || session.isSlow }
    private var hasTitle: Bool { hasResult || (isInPlace && !session.inputPayload.isEmpty) }

    private func arrangement(_ shape: SourceShape) -> PageLayout.Arrangement {
        if session.layout == .generator { return .beside(optionsInInspector ? 0 : Layout.optionsColumn) }
        if isInPlace { return session.inputPayload.isEmpty ? .above : .inPlace }
        return hasResult && shape == .open && session.orientation == .horizontal ? .beside(nil) : .above
    }

    @ViewBuilder
    private func source(_ shape: SourceShape, place: PageLayout.Arrangement, column: CGFloat, height: CGFloat) -> some View {
        if session.layout == .generator {
            if optionsInInspector { Color.clear } else { OptionsColumn(session: session) }
        } else {
            SourceField(session: session, shape: shape, place: place, isWide: isWide, column: column, isLong: textHeight > height * Layout.sourceShare,
                        folds: !style.keepsSource, placeholder: style.placeholder, editor: editor) { textHeight = $0 }
        }
    }

    /// What a tool that takes a line is for, and something to try. (A larger field says so itself.)
    private var hints: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text(session.tool.summary).foregroundStyle(Palette.subtle).fixedSize(horizontal: false, vertical: true)
            SampleChips(samples: session.tool.samples) { session.useSample($0) }
        }
        .padding(.top, Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .transition(.opacity)
    }

    /// The width follows the result, but never while someone is typing: the line they are on would slide sideways.
    private func settleWidth() {
        guard session.isWhole || !session.sourceIsOpen || session.layout == .generator || session.runCount <= 1 else { return }
        isWide = style.isWide ?? PageColumn.isWide(session)
        // A screen with a width of its own keeps to it, whatever its result would be elsewhere.
        isPair = style.isWide == nil && session.output.map { ResultForm.of($0, payload: session.currentOutputPayload ?? $0.payload, session: session) == .textAndFacts } ?? false
    }

    /// The keyboard goes with what is shown: ⌘C copies the result, ⌘V over it starts afresh.
    private func moveKeyboard(open: Bool) {
        guard style.takesKeyboard, open || isInPlace else { return }
        // Someone writing a filter has turned the text of a log into a part of it, and goes on writing.
        if session.tool.isViewer, !editor.isFocused, !reader.isFocused { return }
        let target = open ? editor : reader
        Task { try? await Task.sleep(for: .milliseconds(60)); target.focus() }
    }
}

public extension ToolPage where Extras == EmptyView {
    init(session: ToolSession, style: ToolPageStyle = .init(), @ViewBuilder result: @escaping (PageFrame, EditorController) -> Result) {
        self.init(session: session, style: style, extras: { EmptyView() }, result: result)
    }
}

public extension ToolPage where Extras == EmptyView, Result == ResultBody {
    init(session: ToolSession) {
        self.init(session: session) { ResultBody(session: session, frame: $0, reader: $1) }
    }
}

/// What a tool with a screen of its own wants different.
public struct ToolPageStyle {
    /// Nil: what the tool's labels say.
    public var title: String?
    public var copyTitle: String?
    /// What Copy does, when that is not to copy the result as it is.
    public var copy: (() -> Void)?
    /// The tool shows its options in a way of its own.
    public var hidesOptions = false
    /// The source is as much to look at as the result (marked matches), and never folds.
    public var keepsSource = false
    public var alwaysShowsResult = false
    /// Off when the keyboard belongs somewhere else first.
    public var takesKeyboard = true
    /// Nil: as the result needs.
    public var isWide: Bool?
    public var placeholder: String?
    /// Errors the tool shows itself.
    public var showsOwnErrors = false
    public init() {}
}

/// Where the result goes.
public struct PageFrame: Equatable {
    /// What the title and Copy line up with, in the middle of the room there is.
    public let column: CGFloat
    /// The result may run from edge to edge.
    public let isWide: Bool
}

/// Places the source, the bar with the title and the options, and the result. The same three views whatever the
/// arrangement, so that the caret, the undo history and the keys being typed survive every change of it.
struct PageLayout: SwiftUI.Layout, Equatable {
    enum Arrangement: Equatable {
        case above
        /// Beside the result, as wide as given or a little under half.
        case beside(CGFloat?)
        case inPlace
    }
    var arrangement: Arrangement
    var isWide: Bool
    var isPair: Bool
    var sourceHeight: CGFloat

    /// Where things stand across the page: what is on the left, the column of the bar and the result, and the room the
    /// result has around that column.
    private struct Across { var side: ClosedRange<CGFloat>?; var column: ClosedRange<CGFloat>; var room: ClosedRange<CGFloat> }

    private func across(_ width: CGFloat) -> Across {
        func centred(in room: ClosedRange<CGFloat>, side: ClosedRange<CGFloat>? = nil) -> Across {
            let length = room.upperBound - room.lowerBound
            let column = MainActor.assumeIsolated { PageColumn.width(available: length, isWide: isWide, isPair: isPair) }
            let x = room.lowerBound + (length - column) / 2
            return Across(side: side, column: x...(x + column), room: room)
        }
        let whole = 0...max(width, 1)
        switch arrangement {
        case .above, .inPlace, .beside(0): return centred(in: whole)
        case .beside(let options?):
            // Options and their result are one thing, in the middle. In a narrow window the options give way first, down to
            // what their controls need.
            let pair = min(max(width - Space.xl * 2, 1), Layout.pairWidth), x = (width - pair) / 2
            let side = min(options, max(width * 0.42, Layout.sidebarMin)) - Space.xl
            let column = max(pair - side - Space.xxl, 1), start = x + pair - column
            return Across(side: x...(x + side), column: start...(start + column), room: (start - Space.xl)...(start + column + Space.xl))
        case .beside(nil):
            // An open source beside its result: two documents, with all the room there is.
            let side = width * 0.44
            return centred(in: side...max(width, side + 1), side: Space.xl...max(side, Space.xl))
        }
    }

    @MainActor
    func frame(in size: CGSize) -> PageFrame {
        let column = across(size.width).column
        return PageFrame(column: column.upperBound - column.lowerBound, isWide: isWide)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        func place(_ i: Int, _ r: CGRect) { subviews[i].place(at: r.origin, proposal: ProposedViewSize(r.size)) }
        let across = across(b.width)
        let x = b.minX + across.column.lowerBound, column = across.column.upperBound - across.column.lowerBound
        let left = b.minX + across.room.lowerBound, room = across.room.upperBound - across.room.lowerBound
        let bar = subviews[1].sizeThatFits(ProposedViewSize(width: column, height: nil)).height
        var top = b.minY
        switch arrangement {
        case .above:
            place(0, CGRect(x: x, y: top + Space.md, width: column, height: sourceHeight))
            top += Space.md + sourceHeight + Space.sm
        case .beside:
            let side = across.side ?? 0...0
            place(0, CGRect(x: b.minX + side.lowerBound, y: top + Space.md, width: side.upperBound - side.lowerBound, height: max(b.height - Space.md - Space.xl, 0)))
            top += Space.xs
        case .inPlace:
            top += Space.xs
        }
        place(1, CGRect(x: x, y: top, width: column, height: bar))
        // A filter runs along the bottom edge, whatever shows above it.
        let foot = subviews.count > 3 ? subviews[3].sizeThatFits(ProposedViewSize(width: room, height: nil)).height : 0
        if subviews.count > 3 { place(3, CGRect(x: left, y: b.maxY - foot, width: room, height: foot)) }
        let rest = CGRect(x: left, y: top + bar, width: room, height: max(b.maxY - top - bar - foot, 0))
        if arrangement == .inPlace { place(0, rest) }
        place(2, rest)
    }
}

// MARK: - The bar

/// What the result is, what can be done with it, and the options it was made with.
private struct PageBar<Extras: View>: View {
    @Bindable var session: ToolSession
    let style: ToolPageStyle
    let extras: Extras
    let hasTitle: Bool
    let isOriginal: Bool
    let showsError: Bool
    let onJump: (ToolError) -> Void
    @Environment(\.bringsInOptions) private var bringsInOptions
    @State private var hasArrived = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if hasTitle {
                // Narrower windows lose the facts first, then the shortcuts written on buttons, and last the other forms of
                // the result, which are under "Copy as" as well.
                ViewThatFits(in: .horizontal) {
                    if detail != nil { title(detail) }
                    title(nil)
                    title(nil).environment(\.compactHeader, true)
                    title(nil, showsVariants: false).environment(\.compactHeader, true)
                }
                .frame(height: Layout.titleHeight)
                .transition(.opacity)
            }
            if showsOptions || !hasTitle {
                HStack(spacing: Space.sm) {
                    if showsOptions { OptionBar(session: session) }
                    Spacer(minLength: 0)
                    if !hasTitle { ToolMenu(session: session) }
                }
                .frame(minHeight: Layout.optionBarHeight)
                .padding(.bottom, Space.sm)
                // The answer came along from the home page, and stood where this row is going to be.
                .modifier(OptionRowMotion(isShown: hasArrived, moves: bringsInOptions))
                .onAppear { withAnimation(Motion.animation(Motion.options)) { hasArrived = true } }
            }
            DirectionNote(session: session)
            if showsError, let error = session.mistake {
                ErrorNote(error, onJump: { onJump(error) }, onFix: { session.setOption($0.option, $0.value) }).padding(.bottom, Space.md).transition(.opacity)
            } else if let output = session.output, session.mistake == nil, !isOriginal, !output.warnings.isEmpty {
                WarningNote(output.warnings).padding(.bottom, Space.md)
            }
        }
        .announces(at: session.runCount) {
            guard session.runCount > 0, session.output != nil || session.mistake != nil, session.layout == .generator || !session.inputPayload.isEmpty else { return nil }
            return Spoken.answer(name, session)
        }
        .onChange(of: showsOptions, initial: true) { session.hasOptionRow = showsOptions }
    }

    private var showsOptions: Bool { !style.hidesOptions && session.layout != .generator && OptionBar.applies(to: session) }

    private func title(_ detail: Text?, showsVariants: Bool = true) -> some View {
        HStack(spacing: Space.sm) {
            if let verdict {
                Image(systemName: verdict.isGood ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(Typography.title).foregroundStyle(verdict.isGood ? Palette.success : Palette.danger).accessibilityHidden(true)
            }
            Text(name).font(Typography.title).lineLimit(1).layoutPriority(1)
                .contentTransition(.opacity)
                .accessibilityAddTraits(.isHeader)
            if let detail { detail.font(.callout).lineLimit(1).padding(.leading, Space.xs) }
            ResultStatus(session: session).padding(.leading, Space.xs)
            Spacer(minLength: Space.md)
            HStack(spacing: Space.xs) {
                extras
                if showsVariants, !isOriginal, !isOwnScreen { ResultVariants(session: session).padding(.trailing, Space.xs) }
                if session.layout == .document, !session.isReadInPlace {
                    OriginalToggle(isOn: isOriginal) { session.toggleSource() }.tabStop("original", order: 1, label: "Original").disabled(session.output == nil || session.error != nil)
                }
                if ToolLayout.isRandom(session.tool, options: session.options, input: session.inputText) {
                    QuietIconButton("New ones", symbol: "arrow.clockwise", help: "Make new ones (⌘R)") { session.again() }.tabStop("again", order: 2, label: "New ones")
                }
                if session.labels.reversal != nil {
                    QuietIconButton("Turn the conversion round", symbol: "arrow.up.arrow.down", help: "Turn round: use the result as the source (⇧⌘↩)") {
                        withAnimation(Motion.animation(Motion.normal)) { session.swapInputOutput() }
                    }
                    .tabStop("turn", order: 3, label: "Turn the conversion round")
                    .disabled(session.copyPayload == nil)
                }
                ToolMenu(session: session).tabStop("more", order: 4, label: "More")
            }
            CopyAnswerButton(session: session, title: style.copyTitle ?? copyTitle, action: style.copy).tabStop("copy", order: 0, label: style.copyTitle ?? copyTitle).padding(.leading, Space.xs)
        }
    }

    /// Such a screen says and offers what is worth it in its own way. (The JSON one only adds a tree.)
    private var isOwnScreen: Bool { ToolViewRegistry.builder(for: session.tool.id) != nil && session.layout != .document }

    /// Asked whether it is valid, the answer is yes or no, and that is the title.
    private var verdict: (title: String, isGood: Bool)? {
        let failed = session.mistake != nil
        guard !isOriginal || failed, !session.inputPayload.isEmpty else { return nil }
        return SmartBox.verdict(session.tool, options: session.options, output: session.output, failed: failed)
    }

    private var name: String {
        if let verdict { return verdict.title }
        if session.layout == .document {
            if showsError, session.mistake != nil, !session.inputPayload.isEmpty, session.option("query").stringValue.isEmpty { return "\(session.labels.source) with a mistake" }
            if isOriginal { return session.tool.isViewer ? "Original \(session.tool.id == "log.view" ? "log" : "code")" : "Original \(session.labels.source)" }
        }
        return session.isSlow ? "Working" : style.title ?? session.labels.title
    }

    private var form: ResultForm? {
        session.output.map { ResultForm.of($0, payload: session.currentOutputPayload ?? $0.payload, session: session) }
    }

    /// A few facts about a text go beside its name; a table of them has its own place.
    private var detail: Text? {
        if isOriginal { return SourceFacts.summary(session).map { Text($0).foregroundStyle(Palette.subtle) } }
        // The title is the language, and there is nothing to add.
        if session.tool.id == "code.view" { return nil }
        guard !isOwnScreen, let output = session.output, session.mistake == nil, session.selectedFacet == nil else { return nil }
        switch form {
        case .image: return output.metadata.first { $0.label == "Result" }.map { Text($0.value).foregroundStyle(Palette.subtle) } ?? MetadataSummary.line(output.metadata)
        // The filter line has the number of matches at its end.
        case .text, .hero: return MetadataSummary.line(output.metadata.filter { $0.label != "Matches" })
        default: return nil
        }
    }

    private var copyTitle: String {
        guard let output = session.output else { return "Copy" }
        if isOriginal, session.tool.isViewer { return session.tool.id == "log.view" ? "Copy filtered" : "Copy" }
        if isOriginal { return session.tool.id == "text.lines" ? "Copy result" : "Copy formatted" }
        if case .rows = form { return "Copy all" }
        if case .custom = form { return "Copy outline" }
        // What is on screen is a list, and what is copied is the JSON behind it, so the button says so.
        if session.selectedFacet == nil, ResultForm.hasTextVariant(output, tool: session.tool) { return "Copy as \(ToolSession.asText)" }
        return "Copy"
    }
}

/// The row of options opens under the title, or closes, and what is below it moves along.
public struct OptionRowMotion: ViewModifier {
    let isShown: Bool
    let moves: Bool
    public init(isShown: Bool, moves: Bool = true) { self.isShown = isShown; self.moves = moves }
    public func body(content: Content) -> some View {
        content
            .frame(height: moves ? (isShown ? Layout.optionBarHeight + Space.sm : 0) : nil, alignment: .top)
            .opacity(moves && !isShown ? 0 : 1)
            // What is below comes up over the place of the row, never over the row.
            .mask { Rectangle().padding(.horizontal, moves ? -Space.sm : -Space.xxl).padding(.vertical, moves ? 0 : -Space.xxl) }
    }
}

public extension EnvironmentValues {
    /// The screen opens with an answer that was on the home page a moment ago.
    @Entry var bringsInOptions = false
}

/// Everything about a tool that does not need a button of its own.
struct ToolMenu: View {
    @Bindable var session: ToolSession

    var body: some View {
        QuietMenu {
            if session.tool.io.input != .none {
                Button("Paste", systemImage: "doc.on.clipboard") { session.pasteFromClipboard() }
                Button("Open file…", systemImage: "folder") { session.openFile() }
                Divider()
            }
            if session.tool.io.input == .text, session.tool.io.output == .text {
                Button("Continue with this result", systemImage: "arrow.turn.left.up") { session.swapInputOutput() }
                    .keyboardShortcut(.return, modifiers: [.command, .shift]).disabled(session.copyPayload == nil)
            }
            if !forms.isEmpty {
                Menu("Copy as", systemImage: "doc.on.doc") {
                    ForEach(forms) { facet in Button(facet.title) { Clipboard.copy(facet.payload, toast: "Copied \(facet.title)") } }
                }
            }
            Button("Save…", systemImage: "square.and.arrow.down") { session.saveOutput() }.disabled(session.copyPayload == nil)
            Divider()
            if session.layout == .convert {
                Button(session.orientation == .horizontal ? "Edit above the result" : "Edit beside the result",
                       systemImage: session.orientation == .horizontal ? "rectangle.split.1x2" : "rectangle.split.2x1") { session.turnLayout() }
            }
            FavouriteButton(tool: session.tool, inMenu: true)
            if session.tool.io.input != .none {
                Divider()
                Button("Clear", systemImage: "trash", role: .destructive) { session.clear() }.disabled(session.inputPayload.isEmpty)
            }
        }
    }

    private var forms: [OutputFacet] {
        guard session.error == nil else { return [] }
        return (session.output?.facets ?? []).filter { !$0.payload.isEmpty && $0.title != Diagram.facetTitle }
    }
}

// MARK: - The result

/// A result with nothing drawn behind it.
public struct ResultBody: View {
    @Bindable var session: ToolSession
    let frame: PageFrame
    let reader: EditorController
    public init(session: ToolSession, frame: PageFrame, reader: EditorController) {
        self.session = session; self.frame = frame; self.reader = reader
    }

    public var body: some View {
        if let output = session.output {
            let payload = session.currentOutputPayload ?? output.payload
            let isText = ResultForm.of(output, payload: payload, session: session) == .text
            OutputContent(payload: payload, output: output, session: session, config: config, showsFacts: false, column: frame.column, reader: reader)
                // The text view keeps 5 points of its own to the left of the text; a column lines up without them.
                .padding(.leading, isText && !frame.isWide ? -5 : 0)
                .frame(maxWidth: isText && !frame.isWide ? frame.column : .infinity)
        }
    }

    /// Lines picked out of a log have other numbers there than here.
    private var config: EditorConfig {
        let isPart = session.outputLanguage == .log && session.outputText != session.inputText
        return .page(isWide: frame.isWide, language: isPart ? .plain : session.outputLanguage)
    }
}

public extension EditorConfig {
    /// Line numbers help with code across a wide window; prose, and a short text in a column, read better without.
    @MainActor
    static func page(isWide: Bool, language: CodeLanguage) -> EditorConfig {
        var c = EditorConfig.current
        if !isWide || language == .plain {
            c.lineNumbers = false
            c.horizontalInset = isWide ? Space.xl - 5 : 0
        }
        return c
    }
}

/// In the place of a result that is taking its time.
public struct StillWorking: View {
    public init() {}
    public var body: some View {
        HStack(spacing: Space.sm) {
            ProgressView().controlSize(.small)
            Text("Still working on this text").foregroundStyle(Palette.subtle)
        }
        .padding(.top, Space.xxl)
        .frame(maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .combine)
    }
}

/// Shown only for a check the person asked for: a signature, a password. ("Is this valid" has its answer in the title.)
struct ResultStatus: View {
    @Bindable var session: ToolSession
    @Environment(\.compactHeader) private var compact
    private static let checks: Set<String> = ["jwt.debug", "password.hash"]

    var body: some View {
        if let valid = session.output?.isValid, session.mistake == nil,
           Self.checks.contains(session.tool.id) {
            let badge = StatusBadge(valid ? "Valid" : "Not valid", valid ? .success : .danger).fixedSize().help(valid ? "Valid" : "Not valid")
            if compact { badge.labelStyle(.iconOnly) } else { badge }
        }
    }
}

public enum MetadataSummary {
    /// "4 rows, 3 columns": the short facts of a result on one line, or nil when they need more room than that.
    public static func text(_ rows: [MetaRow]) -> String? {
        let words = facts(rows).map(\.words)
        return words.isEmpty ? nil : words.joined(separator: separator)
    }

    /// The same with errors and warnings in their colours.
    @MainActor public static func line(_ rows: [MetaRow]) -> Text? {
        let facts = facts(rows)
        guard var line = facts.first.map({ coloured($0) }) else { return nil }
        for fact in facts.dropFirst() { line = Text("\(line)\(Text(separator).foregroundStyle(Palette.subtle))\(coloured(fact))") }
        return line
    }

    private static let separator = "  ·  "

    @MainActor private static func coloured(_ fact: (words: String, style: MetaRow.Style)) -> Text {
        Text(fact.words).foregroundStyle(fact.style == .danger ? Palette.danger : fact.style == .warning ? Palette.warning : Palette.subtle)
    }

    private static func facts(_ rows: [MetaRow]) -> [(words: String, style: MetaRow.Style)] {
        // How big the text was before and after is not something anyone acts on.
        let telling = rows.filter { !["Source", "Result", "Decoded", "Documents", "Bytes", "Characters", "Generated", "Type", "Depth", "Modules", "Payload", "Error correction"].contains($0.label) }
        guard MetadataStrip.fits(telling) else { return [] }
        return telling.prefix(4).map { row in (words(row), row.style) }
    }

    private static func words(_ row: MetaRow) -> String {
        // "PNG" and "1200 × 630" say what they are.
        if ["Format", "Size", "File size", "Dimensions"].contains(row.label) { return row.value }
        guard let n = Int(row.value), row.label.hasSuffix("s") else { return "\(row.label) \(row.value)" }
        let name = row.label.dropFirst().first?.isLowercase == true ? row.label.prefix(1).lowercased() + row.label.dropFirst() : row.label
        return "\(row.value) \(n == 1 ? String(name.dropLast(name.hasSuffix("ches") ? 2 : 1)) : name)"
    }
}
