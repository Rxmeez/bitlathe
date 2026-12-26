import SwiftUI
import AppKit
import BitlatheCore
import BitlatheUI

private enum HomeMetrics {
    static let rowHeight: CGFloat = 36
    static let iconWidth: CGFloat = 20
    /// Names line up in a column, so the previews do too.
    static let nameWidth: CGFloat = 148
}

// MARK: - Home page

/// The empty box: one field, and under it what you would most likely want next. The keyboard never leaves the field;
/// the arrows move through the list and Return takes a row.
struct HomeEmptyState: View {
    let model: SmartBoxModel
    let window: CGSize
    let focus: () -> Void
    @Environment(AppModel.self) private var app
    /// The row the arrow keys are on. Nil: the keyboard is in the field, and Return takes the clipboard if it is on offer.
    @State private var selection: String?
    @State private var examples: [HomeExample] = []
    /// The page has faded in. Until then a row that joins the list is simply there; sliding is for later changes.
    @State private var hasArrived = false

    var body: some View {
        let rows = self.rows
        let field = FieldPlace.home(window)
        VStack(spacing: 0) {
            Text("Paste anything, or just ask")
                .font(.largeTitle.weight(.semibold))
                .frame(height: FieldPlace.headlineHeight)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, FieldPlace.headlineTop(window))
                // The field is drawn over this page, in the room left for it here.
                .padding(.bottom, Space.xl + field.height)
            ScrollViewReader { proxy in
                ScrollView {
                    list(rows)
                        .frame(width: field.width)
                        .padding(.top, Space.lg)
                        .padding(.bottom, Space.xl)
                        .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: selection) { _, new in if let new { proxy.scrollTo(new) } }
            }
        }
        // Clicks between the controls go through to the editor underneath, so you can just start typing.
        .background(Palette.editorBackground.allowsHitTesting(false))
        .background(ListKeys { press($0) })
        .onChange(of: rows.map(\.id)) { _, ids in if let selection, !ids.contains(selection) { self.selection = nil } }
        .task {
            examples = HomeExample.understood()
            app.forgetOwnCopy()
            await model.refreshRecent()
            try? await Task.sleep(for: .milliseconds(300))
            hasArrived = true
            // What was in the box a moment ago is written to the history two seconds after it ran.
            try? await Task.sleep(for: .milliseconds(2300))
            if !Task.isCancelled { await model.refreshRecent() }
        }
    }

    // MARK: List

    private func list(_ rows: [HomeRow]) -> some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            ForEach(HomeRow.Group.allCases, id: \.self) { group in
                let members = rows.filter { $0.group == group }
                if !members.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        if let title = group.title {
                            Text(title).font(.caption.weight(.medium)).foregroundStyle(Palette.subtle)
                                .padding(.horizontal, Space.md).padding(.bottom, Space.xs)
                                .accessibilityAddTraits(.isHeader)
                        }
                        ForEach(members) { row in
                            HomeRowView(row: row, selected: row.id == selection, takesReturn: row.id == (selection ?? defaultID)) { open(row) }
                                .id(row.id)
                        }
                    }
                    .transition(.opacity)
                }
            }
        }
        .animation(hasArrived ? Motion.animation(Motion.normal) : nil, value: rows.map(\.id))
    }

    private var rows: [HomeRow] {
        var rows: [HomeRow] = []
        if let offer = app.clipboardOffer {
            rows.append(HomeRow(id: "clipboard", group: .clipboard, symbol: "doc.on.clipboard", title: offer.title, preview: offer.preview ?? TextPreview.hidden,
                                isHidden: offer.preview == nil, trailing: offer.verb, use: .paste(offer.text)))
        }
        let recent = model.recent.filter { $0.input != app.clipboardOffer?.text }
        rows += recent.map { entry in
            let tool = app.registry.tool(entry.toolID)
            let hidden = TextPreview.isSecret(entry.input, tool: tool)
            // The box takes one text. A comparison goes back to the screen that has two sides.
            let use: HomeRow.Use = tool?.io.dualInput == true ? .tool(entry) : .paste(entry.input)
            return HomeRow(id: "recent:\(entry.id)", group: .recent, symbol: tool?.symbol ?? "doc.text", title: tool.map { DataWords.of($0).noun } ?? "Text",
                           preview: hidden ? TextPreview.hidden : TextPreview.line(entry.input), isHidden: hidden,
                           trailing: Self.when(entry.createdAt), use: use)
        }
        // Someone who has been here before has recent things to go back to; the field says what it takes.
        if recent.count < 2 {
            rows += examples.prefix(4).map {
                HomeRow(id: "example:\($0.phrase)", group: .examples, symbol: $0.symbol, title: $0.phrase, preview: nil, isHidden: false,
                        trailing: $0.gives, use: $0.toolID.map(HomeRow.Use.screen) ?? .paste($0.text))
            }
        }
        return rows
    }

    private var defaultID: String? { app.clipboardOffer == nil ? nil : "clipboard" }

    private static func when(_ date: Date) -> String {
        Date.now.timeIntervalSince(date) < 60 ? "just now" : date.formatted(.relative(presentation: .named))
    }

    // MARK: Behaviour

    private func press(_ key: ListKeys.Key) -> Bool {
        guard !app.showPalette, model.isEmpty else { return false }
        let ids = rows.map(\.id)
        let at = selection.flatMap(ids.firstIndex(of:))
        switch key {
        case .down:
            // The clipboard already answers to Return, so the first press goes past it.
            let next = at.map { $0 + 1 } ?? (defaultID != nil && ids.count > 1 ? 1 : 0)
            if ids.indices.contains(next) { select(ids[next]) }
        case .up:
            guard let at else { return true }
            if at == 0 || (at == 1 && defaultID != nil) { selection = nil } else { select(ids[at - 1]) }
        case .open:
            if let row = rows.first(where: { $0.id == selection ?? defaultID }) { open(row) }
        case .cancel:
            guard selection != nil else { return false }
            selection = nil
        }
        return true
    }

    private func select(_ id: String) {
        selection = id
        // The keyboard focus stays in the field, so VoiceOver has to be told what the arrows are on.
        if let row = rows.first(where: { $0.id == id }) {
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: row.spoken])
        }
    }

    private func open(_ row: HomeRow) {
        switch row.use {
        case .paste(let text): model.paste(text); focus()
        case .screen(let id): app.open(toolID: id, input: "", secondary: "")
        case .tool(let entry): app.open(toolID: entry.toolID, input: entry.input, options: entry.options)
        }
    }
}

// MARK: - Rows

private struct HomeRow: Identifiable {
    enum Group: CaseIterable {
        case clipboard, recent, examples
        var title: String? {
            switch self {
            case .clipboard: nil
            case .recent: "Recent"
            case .examples: "Things you can say"
            }
        }
    }
    enum Use { case paste(String), tool(HistoryEntry), screen(String) }

    let id: String
    let group: Group
    let symbol: String
    let title: String
    let preview: String?
    /// The preview says that something is hidden, rather than showing it.
    let isHidden: Bool
    let trailing: String
    let use: Use

    var spoken: String { [title, preview, trailing].compactMap { $0 }.joined(separator: ", ") }
}

private struct HomeRowView: View {
    let row: HomeRow
    let selected: Bool
    /// Return would open this one, so it says so.
    let takesReturn: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.md) {
                Image(systemName: row.symbol)
                    .foregroundStyle(takesReturn ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(Palette.subtle))
                    .frame(width: HomeMetrics.iconWidth)
                Text(row.title).lineLimit(1)
                    .frame(width: row.group == .recent ? HomeMetrics.nameWidth : nil, alignment: .leading)
                    .fixedSize(horizontal: row.group != .recent, vertical: false)
                if let preview = row.preview {
                    HStack(spacing: Space.xs) {
                        if row.isHidden { Image(systemName: "lock.fill").imageScale(.small) }
                        Text(preview).font(row.isHidden ? .callout : Typography.captionMono).lineLimit(1).truncationMode(.tail)
                    }
                    .foregroundStyle(Palette.subtle)
                }
                Spacer(minLength: Space.md)
                HStack(spacing: Space.sm) {
                    Text(row.trailing)
                        .font(.callout)
                        .foregroundStyle(row.group == .clipboard ? AnyShapeStyle(.primary) : AnyShapeStyle(Palette.subtle))
                    if takesReturn { ShellKeyCap("↩") }
                }
                .fixedSize()
            }
            .padding(.horizontal, Space.md)
            .frame(height: HomeMetrics.rowHeight)
            .background(takesReturn || hovering ? AnyShapeStyle(Palette.raised) : AnyShapeStyle(.clear),
                        in: RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(row.spoken)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Examples

/// Things to say, for someone who has nothing recent yet.
struct HomeExample: Equatable {
    /// As shown.
    let phrase: String
    /// What goes in the box: the phrase, and data for it when it needs some.
    let text: String
    let symbol: String
    let gives: String
    /// Saying it only leads to this screen, so choosing it goes straight there.
    let toolID: String?

    init(_ phrase: String, data: String? = nil, symbol: String, gives: String, toolID: String? = nil) {
        self.phrase = phrase
        self.text = data.map { phrase + "\n" + $0 } ?? phrase
        self.symbol = symbol
        self.gives = gives
        self.toolID = toolID
    }

    /// Only what the box really understands, best wording first in each group: the page never teaches something that fails.
    @MainActor
    static func understood() -> [HomeExample] {
        if let cached { return cached }
        let tools = ToolRegistry.shared.tools
        let found = groups.compactMap { group in
            group.first { SmartBox.analyse($0.text, tools: tools)?.kind == .command }
        }
        cached = found
        return found
    }
    @MainActor private static var cached: [HomeExample]?

    private static let groups: [[HomeExample]] = [
        [.init("give me 2 uuids", symbol: "number.square", gives: "Two fresh IDs"),
         .init("2 uuids", symbol: "number.square", gives: "Two fresh IDs")],
        [.init("what time is it in tokyo", symbol: "clock", gives: "The time there"),
         .init("tomorrow 9am", symbol: "clock", gives: "Every date format")],
        [.init("convert this csv to json", data: "name,qty\nwidget,2\ngear,5", symbol: "tablecells", gives: "Rows as JSON"),
         .init("to yaml", data: #"{"name":"widget","qty":2}"#, symbol: "tablecells", gives: "JSON as YAML")],
        [.init("compare two texts", symbol: "rectangle.split.2x1", gives: "Side by side", toolID: "text.diff")],
        [.init("sha256 of hello", symbol: "number", gives: "Its hash")],
        [.init("make me a strong password", symbol: "dice", gives: "A random one"),
         .init("password 24", symbol: "dice", gives: "24 random characters")],
    ]
}
