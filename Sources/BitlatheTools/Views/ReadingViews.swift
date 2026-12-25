import SwiftUI
import BitlatheCore
import BitlatheUI

// Results that are looked at rather than read as text: a table, a page. Used wherever a result is shown without its
// tool's whole screen around it, above all on the home screen.

/// The table itself, without the tool's toolbar. A click on a column's title sorts, and what is copied follows.
struct CSVResultTable: View {
    @Bindable var session: ToolSession
    @State private var model = CSVTableModel()

    private var source: [String] {
        [session.inputText, session.option("delimiter").stringValue, session.option("header").boolValue ? "1" : "0"]
    }

    var body: some View {
        CSVNSTable(model: model, showsRowNumbers: false,
                   onSort: { sort in session.setOption("sort", .string(CSVViewerTool.sortText(sort, header: model.header))) },
                   onCopy: { Clipboard.copy($0, toast: $1) })
            // The first column's text starts where the title above it does.
            .padding(.horizontal, Space.xl - CSVNSTable.cellInset)
            .onAppear { load() }
            .onChange(of: source) { load() }
            .onChange(of: session.option("sort").stringValue) { sort() }
            .onChange(of: model.header) { sort() }
            .accessibilityLabel("Table")
    }

    private func load() {
        model.load(text: session.inputText, delimiter: session.option("delimiter").stringValue, header: session.option("header").boolValue, immediate: true)
        sort()
    }

    private func sort() { model.sort = CSVViewerTool.sort(session.option("sort").stringValue, header: model.header) }
}

/// Markdown as the page it describes, on the screen's own background, in the screen's own colours.
struct MarkdownPage: View {
    @Bindable var session: ToolSession
    let output: ToolOutput
    @State private var assets: WebPreviewAssets.Bundle?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            if let assets {
                WebPreview(html: page(assets), javascript: true, appearance: "auto", waitsForPage: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { assets = await WebPreviewAssets.load() }
        .accessibilityLabel("Rendered page")
    }

    private func page(_ assets: WebPreviewAssets.Bundle) -> String {
        let theme = EditorTheme.named(Settings.shared.editorTheme), dark = scheme == .dark
        let background = String(format: "#%06X", Surface.plain.background(theme, dark: dark))
        let flush = "<style>html, body { background: \(background) !important; } body { max-width: none; margin: 0; padding: 0 0 \(Int(Space.xl))px; } body > :first-child { margin-top: 0; }</style>"
        return MarkdownPreviewTool.page(html: output.text, session: session, assets: assets, dark: dark).replacingOccurrences(of: "</head>", with: flush + "</head>")
    }
}

/// HTML as a browser would show it. Scripts stay off unless the option says otherwise.
struct HTMLPage: View {
    @Bindable var session: ToolSession
    let output: ToolOutput

    var body: some View {
        WebPreview(html: output.text, javascript: session.option("javascript").boolValue, appearance: session.option("appearance").stringValue, waitsForPage: true)
            .clipShape(RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
            .padding(.horizontal, Space.xl)
    }
}

@MainActor
enum ReadingViews {
    static func register() {
        ResultViewRegistry.register(CSVViewerTool.id) { session, _ in AnyView(CSVResultTable(session: session)) }
        ResultViewRegistry.register(MarkdownPreviewTool.id) { session, output in AnyView(MarkdownPage(session: session, output: output)) }
        ResultViewRegistry.register(HTMLPreviewTool.id) { session, output in AnyView(HTMLPage(session: session, output: output)) }
    }
}
