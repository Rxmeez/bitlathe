import SwiftUI
import BitlatheCore

/// How a result is best read. Decided once, so the card's header and its body agree.
enum ResultForm: Equatable {
    case image
    /// A drawing registered for this tool.
    case custom
    /// Several short answers, each with its own copy button.
    case rows([MetaRow])
    /// Facts, with one value large above them when there is one that matters most.
    case facts(headline: String?)
    /// One short answer, large.
    case hero(String)
    case text
    /// A text and a table about it (a decoded token).
    case textAndFacts
    case data
    case file
    case nothing

    @MainActor
    static func of(_ output: ToolOutput, payload: ToolPayload, session: ToolSession) -> ResultForm {
        switch payload {
        case .image: return .image
        case .data: return .data
        case .file: return .file
        case .none: return output.metadata.isEmpty ? .nothing : .facts(headline: nil)
        case .text(let text):
            let chosen = session.selectedFacet != nil
            if !chosen {
                if ResultViewRegistry.builder(for: session.tool.id) != nil { return .custom }
                if session.tool.id == "cron.parse" { return .rows(AnswerRows.rows(for: output, tool: session.tool) ?? [MetaRow("", text, style: .mono)]) }
                if let rows = AnswerRows.rows(for: output, tool: session.tool) { return .rows(rows) }
                if text.isEmpty { return output.metadata.isEmpty ? .nothing : .facts(headline: session.answer?.headline ?? output.headline) }
                // A lookup: the text repeats the facts line by line.
                if !output.metadata.isEmpty, output.metadata.count == text.newlines(upTo: output.metadata.count) + 1, output.metadata.allSatisfy({ text.contains($0.label) }) { return .facts(headline: nil) }
                if hasTextVariant(output, tool: session.tool) { return .facts(headline: nil) }
            }
            if let headline = session.answer?.headline { return .facts(headline: headline) }
            let short = !text.isEmpty && text.utf8.count <= 1_000 && !text.hasNewline && text.count <= 240 && [.plain, .hex].contains(output.language)
                && !output.annotations.contains { $0.target == .output }
            if short { return !chosen && (output.metadata.count > 3 || output.metadata.first?.label == "Meaning" || !MetadataStrip.fits(output.metadata)) ? .facts(headline: text) : .hero(text) }
            return output.metadata.isEmpty || chosen || session.tool.id == "fake.data" || MetadataStrip.fits(output.metadata) ? .text : .textAndFacts
        }
    }

    /// Whether the facts say it better than the JSON they came from, which is then the other way to see it. A token's
    /// claims and an .env file's variables are the exceptions: there the text is the point.
    static func hasTextVariant(_ output: ToolOutput, tool: AnyTool) -> Bool {
        output.language == .json && output.metadata.count >= 5 && !["jwt.debug", "env.inspect"].contains(tool.id) && tool.category != .convert
    }
}

/// Renders a tool's result (text, facts, rows, image, binary). Shared by the tool screen and the Smart Box. It draws
/// no background of its own.
public struct OutputContent: View {
    let payload: ToolPayload
    let output: ToolOutput
    @Bindable var session: ToolSession
    let config: EditorConfig
    let showsFacts: Bool
    let column: CGFloat
    let reader: EditorController?

    /// - `showsFacts: false` leaves out the line of short facts under a text, for screens that show it themselves.
    /// - `column`: the width values and facts keep to, in the middle.
    /// - `reader`: a handle on the text; with one, pasting over the result starts afresh, as it would in any editor.
    public init(payload: ToolPayload, output: ToolOutput, session: ToolSession, config: EditorConfig, showsFacts: Bool = true,
                column: CGFloat = Layout.readable, reader: EditorController? = nil) {
        self.payload = payload
        self.output = output
        self.session = session
        self.config = config
        self.showsFacts = showsFacts
        self.column = column
        self.reader = reader
    }

    public var body: some View {
        content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var content: some View {
        switch ResultForm.of(output, payload: payload, session: session) {
        case .image:
            if case .image(let data, _) = payload {
                VStack(spacing: 0) {
                    PayloadImageView(data, column: column, isMade: ["qr.code", "barcode"].contains(session.tool.id))
                    facts
                }
            }
        case .custom:
            if let custom = ResultViewRegistry.builder(for: session.tool.id) { custom(session, output) }
        case .rows(let rows):
            // A schedule in words, above the times it gives.
            let words = session.tool.id == "cron.parse" ? output.metadata.first { $0.label == "Description" }?.value : nil
            AnswerRows(rows, headline: words, isInWords: true, column: column)
        case .facts(let headline):
            AnswerRows(output.metadata, headline: headline, column: column)
        case .hero(let text):
            VStack(spacing: 0) {
                AnswerRows([], headline: text, column: column)
                facts
            }
        case .text:
            VStack(spacing: 0) {
                editor
                facts
            }
        case .textAndFacts:
            // What is already in the text beside it is not said again.
            TextWithFacts(output.metadata.filter { !$0.value.contains("\n") || payload.text?.contains($0.value) != true }) { editor }
        case .data:
            if case .data(let data) = payload { BinaryOutputCard(data: data, output: output, session: session, config: config) }
        case .file:
            if case .file(let url) = payload { FileCard(url: url) }
        case .nothing: Color.clear
        }
    }

    private var editor: some View {
        CodeEditor(text: .constant(payload.text ?? ""), language: session.outputLanguage, isEditable: false,
                   annotations: session.selectedFacet == nil ? output.annotations.filter { $0.target == .output } : [], config: editorConfig,
                   onPaste: reader == nil ? nil : { session.inputText = $0 }, onDrop: reader == nil ? nil : { session.load(urls: $0) }, controller: reader)
    }

    /// A dump is read in columns, which wrapping would break up.
    private var editorConfig: EditorConfig {
        var c = config
        if session.outputLanguage == .hex { c.wrap = false }
        if ResultForm.of(output, payload: payload, session: session) == .textAndFacts { c = c.inPair }
        return c
    }

    @ViewBuilder
    private var facts: some View {
        if showsFacts, !output.metadata.isEmpty, session.selectedFacet == nil { MetadataStrip(rows: Array(output.metadata.prefix(6)), column: column) }
    }
}

/// A text and what there is to know about it (a decoded token), at home and in a tool: side by side in the middle of the
/// window, or the facts in the lower part of a narrow one.
public struct TextWithFacts<Content: View>: View {
    let facts: [MetaRow]
    let copy: (String) -> Void
    let text: Content
    public init(_ facts: [MetaRow], copy: @escaping (String) -> Void = { Clipboard.copy($0, toast: nil) }, @ViewBuilder text: () -> Content) {
        self.facts = facts; self.copy = copy; self.text = text()
    }

    public var body: some View {
        GeometryReader { geo in
            let pair = PageColumn.width(available: geo.size.width, isWide: true, isPair: true)
            let isRoomy = geo.size.width >= Layout.sidebarMax * 2.4
            let side = isRoomy ? ((pair - Space.xxl) * 0.46).rounded() : pair
            let layout = isRoomy ? AnyLayout(HStackLayout(alignment: .top, spacing: 0)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            layout {
                // The text view keeps 5 points of its own to the left of the text; the letters line up without them.
                text.padding(.leading, -5).frame(width: isRoomy ? pair - side - Space.xxl : pair)
                // The rows have a tone behind them under the pointer, which reaches a little further than their words.
                AnswerRows(facts, column: side, copy: copy)
                    .frame(width: side + Space.sm * 2, height: isRoomy ? nil : geo.size.height * 0.45)
                    .padding(.leading, isRoomy ? Space.xxl - Space.sm : -Space.sm)
            }
            .padding(.leading, (geo.size.width - pair) / 2)
        }
    }
}

public extension EditorConfig {
    /// Beside a table of facts a text is short, and lines up with the title: no numbers down its side.
    var inPair: EditorConfig {
        var c = self
        c.lineNumbers = false
        c.horizontalInset = 0
        return c
    }
}

/// The other forms of a result ("Header", "Payload"; the JSON behind a list of facts), where choosing one changes
/// what is shown and copied. Empty when there are none, or when every one is already on screen with its own copy button.
public struct ResultVariants: View {
    @Bindable var session: ToolSession
    @Environment(\.compactHeader) private var compact
    public init(session: ToolSession) { self.session = session }

    public var body: some View {
        let titles = Self.titles(session)
        if titles.count > 1 {
            let chosen = Binding(get: { session.selectedFacet ?? "" }, set: { session.selectedFacet = $0.isEmpty ? nil : $0 })
            Group {
                if titles.count == 2, !compact {
                    ChoiceSegments("Show", titles.map { OptionChoice($0.tag, $0.title) }, selection: chosen)
                } else {
                    // In a narrow header the choice shortens rather than the title beside it.
                    ChoiceMenu("Show", titles.map { OptionChoice($0.tag, $0.title) }, selection: chosen).frame(maxWidth: compact ? Layout.optionControl : nil)
                }
            }
            .help("Choose what to show and copy")
        }
    }

    private static func titles(_ session: ToolSession) -> [(title: String, tag: String)] {
        guard let output = session.output else { return [] }
        let first = ResultForm.of(output, payload: output.payload, session: session)
        let custom = ResultViewRegistry.builder(for: session.tool.id) != nil
        if ResultForm.hasTextVariant(output, tool: session.tool), !custom {
            return [("Details", ""), (ToolSession.asText, ToolSession.asText)] + output.facets.map { ($0.title, $0.title) }
        }
        if session.selectedFacet == nil, case .rows = first, session.tool.category != .generate || output.facets.count > 4 { return [] }
        if session.selectedFacet == nil, case .facts = first { return [] }
        let facets = output.facets.filter { $0.title != Diagram.facetTitle }
        guard !facets.isEmpty else { return [] }
        var name = custom ? "Diagram" : "Everything"
        if case .image = first { name = "Image" }
        if case .rows = ResultForm.of(output, payload: output.payload, session: session) { name = "List" }
        return [(name, "")] + facets.map { ($0.title, $0.title) }
    }
}

/// A line of short facts about a text ("Rows 2 · Columns 4").
public struct MetadataStrip: View {
    let rows: [MetaRow]
    let column: CGFloat?
    /// `column`: what it lines up with, in the middle.
    public init(rows: [MetaRow], column: CGFloat? = nil) { self.rows = rows; self.column = column }

    public nonisolated static func fits(_ rows: [MetaRow]) -> Bool {
        rows.count <= 6 && rows.allSatisfy { $0.value.count <= 40 && !$0.value.contains("\n") && $0.label.count <= 24 }
    }

    public var body: some View {
        FactLine(rows: rows)
            .frame(maxWidth: column ?? .infinity, alignment: .leading)
            .padding(.horizontal, column == nil ? Space.xl : 0)
            .padding(.vertical, Space.sm + Space.xxs)
            .frame(maxWidth: .infinity)
    }
}

struct FactLine: View {
    let rows: [MetaRow]
    var body: some View {
        FlowLayout(spacing: Space.lg, rowSpacing: Space.xs) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: Space.xs) {
                    Text(row.label).foregroundStyle(Palette.subtle)
                    Text(row.value).foregroundStyle(row.style.color).textSelection(.enabled)
                }
                .lineLimit(1)
                .contextMenu { Button("Copy \(row.label)") { Clipboard.copy(row.copyText) } }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.callout)
    }
}

extension MetaRow.Style {
    @MainActor var color: Color {
        switch self {
        case .success: Palette.success
        case .warning: Palette.warning
        case .danger: Palette.danger
        case .muted: Palette.subtle
        case .plain, .mono: Palette.text
        }
    }
}
