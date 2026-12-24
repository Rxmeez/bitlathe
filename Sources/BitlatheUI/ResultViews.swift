import SwiftUI
import BitlatheCore

/// How a result is best read. Decided once, so the card's header and its body agree.
enum ResultForm: Equatable {
    case image
    /// A drawing registered for this tool.
    case custom
    /// Several short answers, each with its own copy button.
    case rows([AnswerRow])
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
                if session.tool.id == "cron.parse" { return .rows(AnswerRows.rows(for: output, tool: session.tool) ?? [AnswerRow(id: 0, value: text)]) }
                if let rows = AnswerRows.rows(for: output, tool: session.tool) { return .rows(rows) }
                if text.isEmpty { return output.metadata.isEmpty ? .nothing : .facts(headline: output.headline) }
                // A lookup: the text repeats the facts line by line.
                if output.metadata.count == text.lineCount, output.metadata.allSatisfy({ text.contains($0.label) }) { return .facts(headline: nil) }
                if hasTextVariant(output, tool: session.tool) { return .facts(headline: nil) }
            }
            let short = !text.isEmpty && !text.contains("\n") && text.count <= 240 && [.plain, .hex].contains(output.language)
                && !output.annotations.contains { $0.target == .output }
            if short { return output.metadata.count > 3 && !chosen ? .facts(headline: text) : .hero(text) }
            return output.metadata.isEmpty || chosen || session.tool.id == "fake.data" || MetadataStrip.fits(output.metadata) ? .text : .textAndFacts
        }
    }

    /// Whether the facts say it better than the JSON they came from, which is then the other way to see it. A token's
    /// claims and an .env file's variables are the exceptions: there the text is the point.
    static func hasTextVariant(_ output: ToolOutput, tool: AnyTool) -> Bool {
        output.language == .json && output.metadata.count >= 5 && !["jwt.debug", "env.inspect"].contains(tool.id) && tool.category != .convert
    }

    /// Whether the card should be only as tall as this needs, when nothing beside it asks for more.
    var hugs: Bool {
        switch self {
        case .rows, .facts, .hero: true
        default: false
        }
    }
}

extension EnvironmentValues {
    /// Set by cards that shrink to a short result. Elsewhere a result fills the space it is given, from the top.
    @Entry var hugsResult = false
}

/// Renders a tool's result (text, facts, rows, image, binary). Shared by the tool screen and the Smart Box. It draws
/// no background of its own; pass a `config` on the surface it is placed on (`EditorConfig.current.on(.result)`).
public struct OutputContent: View {
    let payload: ToolPayload
    let output: ToolOutput
    @Bindable var session: ToolSession
    let config: EditorConfig
    let showsFacts: Bool
    @Environment(\.hugsResult) private var hugs

    /// `showsFacts: false` leaves out the line of short facts under a text, for screens that show it themselves.
    public init(payload: ToolPayload, output: ToolOutput, session: ToolSession, config: EditorConfig, showsFacts: Bool = true) {
        self.payload = payload
        self.output = output
        self.session = session
        self.config = config
        self.showsFacts = showsFacts
    }

    public var body: some View {
        content.frame(maxWidth: .infinity, maxHeight: hugs ? nil : .infinity, alignment: .top)
    }

    @ViewBuilder
    private var content: some View {
        switch ResultForm.of(output, payload: payload, session: session) {
        case .image:
            if case .image(let data, _) = payload {
                VStack(spacing: 0) {
                    PayloadImageView(data)
                    facts
                }
            }
        case .custom:
            if let custom = ResultViewRegistry.builder(for: session.tool.id) { custom(session, output) }
        case .rows(let rows):
            VStack(spacing: 0) {
                if session.tool.id == "cron.parse", let description = output.metadata.first(where: { $0.label == "Description" })?.value {
                    ResultHeader(text: description, prose: true)
                }
                AnswerRows(rows)
            }
        case .facts(let headline):
            VStack(spacing: 0) {
                if let headline { ResultHeader(text: headline) }
                KeyValueList(output.metadata)
            }
        case .hero(let text):
            VStack(spacing: 0) {
                ResultHeader(text: text)
                facts
            }
        case .text:
            VStack(spacing: 0) {
                editor
                facts
            }
        case .textAndFacts:
            // With room they sit side by side, each at full height. Without, the table gets the lower part.
            GeometryReader { geo in
                let beside = geo.size.width >= Layout.sidebarMax * 2.4
                let layout = beside ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    editor
                    Rectangle().fill(Palette.edge).frame(width: beside ? 1 : nil, height: beside ? nil : 1)
                    // What is already in the text beside it is not said again.
                    KeyValueList(output.metadata.filter { !$0.value.contains("\n") || payload.text?.contains($0.value) != true })
                        .frame(maxHeight: .infinity, alignment: .top)
                        .frame(width: beside ? min(geo.size.width * 0.46, Layout.readable * 0.7) : nil, height: beside ? nil : geo.size.height * 0.44)
                }
            }
        case .data:
            if case .data(let data) = payload { BinaryOutputCard(data: data, output: output, session: session, config: config) }
        case .file:
            if case .file(let url) = payload { FileCard(url: url, session: nil) }
        case .nothing: Color.clear
        }
    }

    private var editor: some View {
        CodeEditor(text: .constant(payload.text ?? ""), language: session.outputLanguage, isEditable: false,
                   annotations: session.selectedFacet == nil ? output.annotations.filter { $0.target == .output } : [], config: config)
    }

    @ViewBuilder
    private var facts: some View {
        if showsFacts, !output.metadata.isEmpty, session.selectedFacet == nil { MetadataStrip(rows: Array(output.metadata.prefix(6))) }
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
            let picker = Picker("Show", selection: Binding(get: { session.selectedFacet ?? "" }, set: { session.selectedFacet = $0.isEmpty ? nil : $0 })) {
                ForEach(titles, id: \.tag) { Text($0.title).tag($0.tag) }
            }
            .labelsHidden()
            .help("Choose what to show and copy")
            .accessibilityLabel("Show")
            // In a narrow header the choice shortens rather than the title beside it.
            if titles.count == 2, !compact { picker.pickerStyle(.segmented).fixedSize() }
            else { picker.pickerStyle(.menu).fixedSize(horizontal: !compact, vertical: true).frame(maxWidth: compact ? Layout.gutter * 3 : nil) }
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
        if case .rows = ResultForm.of(output, payload: output.payload, session: session) { name = "List" }
        return [(name, "")] + facets.map { ($0.title, $0.title) }
    }
}

/// A line of short facts about a text ("Rows 2 · Columns 4").
public struct MetadataStrip: View {
    let rows: [MetaRow]
    public init(rows: [MetaRow]) { self.rows = rows }

    public nonisolated static func fits(_ rows: [MetaRow]) -> Bool {
        rows.count <= 6 && rows.allSatisfy { $0.value.count <= 40 && !$0.value.contains("\n") && $0.label.count <= 24 }
    }

    public var body: some View {
        FlowLayout(spacing: Space.lg, rowSpacing: Space.xs) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: Space.xs) {
                    Text(row.label).foregroundStyle(Palette.subtle)
                    Text(row.value).foregroundStyle(color(row.style)).textSelection(.enabled)
                }
                .lineLimit(1)
                .contextMenu { Button("Copy \(row.label)") { Clipboard.copy(row.value) } }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.callout)
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.sm + Space.xxs)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func color(_ s: MetaRow.Style) -> Color {
        switch s {
        case .success: Palette.success
        case .warning: Palette.warning
        case .danger: Palette.danger
        case .muted: Palette.subtle
        default: .primary
        }
    }
}

/// One short answer shown large.
struct ResultHeader: View {
    let text: String
    /// Words rather than a value, so not in the code face.
    var prose = false
    var body: some View {
        HStack(alignment: .center, spacing: Space.md) {
            if let c = KeyValueRow.colour(text) { SwatchDot(color: c, size: Layout.cardHeader) }
            Text(text)
                .font(prose || text.count <= 64 ? (prose ? Typography.title : Typography.hero) : Typography.mono)
                .lineSpacing(Space.xs)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.lg)
        .padding(.top, Space.xs)
        .padding(.bottom, Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
