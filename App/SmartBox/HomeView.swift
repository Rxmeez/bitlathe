import SwiftUI
import AppKit
import BitlatheCore
import BitlatheUI

private enum HomeMetrics {
    static let fieldHeight: CGFloat = 56
    /// One line of text in the field: the box's real editor sits here.
    static let lineHeight: CGFloat = 24
    static let rowHeight: CGFloat = 36
    static let iconWidth: CGFloat = 20
    /// Names line up in a column, so the previews do too.
    static let nameWidth: CGFloat = 148
    static let minWidth: CGFloat = 620
    static let maxWidth: CGFloat = 880
    /// Of the window's height: the page grows with the window, and stays in proportion.
    static let widthForHeight: CGFloat = 0.88
    /// The field sits in the upper part of the window, where the eye lands, and does not move when the list grows.
    static let topFraction: CGFloat = 0.22
    static let exampleTime: Duration = .milliseconds(3600)
}

/// Where the box's one real text editor belongs on the home page: the text area inside the drawn field. The first letter
/// goes at its leading edge and one line fits its height. SmartBoxView places the editor there.
struct HomeFieldFrameKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

// MARK: - Home page

/// The empty box: one field, and under it what you would most likely want next. The keyboard never leaves the field;
/// the arrows move through the list and Return takes a row.
struct HomeEmptyState: View {
    let model: SmartBoxModel
    /// The visible height, which sets how far down the field sits and how wide it is.
    let minHeight: CGFloat
    let focus: () -> Void
    @Environment(AppModel.self) private var app
    /// The row the arrow keys are on. Nil: the keyboard is in the field, and Return takes the clipboard if it is on offer.
    @State private var selection: String?
    @State private var examples: [HomeExample] = []
    /// The page has faded in. Until then a row that joins the list is simply there; sliding is for later changes.
    @State private var hasArrived = false

    var body: some View {
        let rows = self.rows
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: Space.xl) {
                    Text("Paste anything, or just ask")
                        .font(.largeTitle.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    VStack(spacing: Space.lg) {
                        HomeField(examples: examples, showsExamples: model.text.isEmpty, focus: focus) { app.openClipboardInBox() }
                        list(rows)
                    }
                }
                .frame(maxWidth: min(max(minHeight * HomeMetrics.widthForHeight, HomeMetrics.minWidth), HomeMetrics.maxWidth))
                .padding(.horizontal, Space.xxl)
                .padding(.top, max(minHeight * HomeMetrics.topFraction, Space.xxl))
                .padding(.bottom, Space.xxl)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: selection) { _, new in if let new { proxy.scrollTo(new) } }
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
        // Someone who has been here before has recent things to go back to; the field still shows examples in passing.
        if recent.count < 2 {
            rows += examples.prefix(4).map {
                HomeRow(id: "example:\($0.phrase)", group: .examples, symbol: $0.symbol, title: $0.phrase, preview: nil, isHidden: false,
                        trailing: $0.gives, use: .paste($0.text))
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
        case .tool(let entry): app.open(toolID: entry.toolID, input: entry.input, options: entry.options)
        }
    }
}

// MARK: - The field

private struct HomeField: View {
    let examples: [HomeExample]
    /// Off while there is anything at all in the box, blank space included: the caret has moved on.
    let showsExamples: Bool
    let focus: () -> Void
    let paste: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: Space.md) {
            ZStack(alignment: .leading) {
                if showsExamples { HomePlaceholder(examples: examples) }
            }
            .frame(maxWidth: .infinity, minHeight: HomeMetrics.lineHeight, maxHeight: HomeMetrics.lineHeight, alignment: .leading)
            .anchorPreference(key: HomeFieldFrameKey.self, value: .bounds) { $0 }
            Button(action: paste) {
                HStack(spacing: Space.xs + Space.xxs) {
                    Text("Paste").font(.callout).foregroundStyle(Palette.subtle)
                    ShellKeyCap("⌘V")
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Paste the clipboard (⌘V)")
            .accessibilityLabel("Paste the clipboard")
        }
        .padding(.leading, Space.xl - Space.xs)
        .padding(.trailing, Space.lg)
        .frame(height: HomeMetrics.fieldHeight)
        .background(Palette.raised, in: shape)
        .overlay(shape.strokeBorder(Palette.accent.opacity(hovering ? 0.8 : 0.55), lineWidth: 1.5))
        .overlay(shape.strokeBorder(Palette.contrastEdge))
        .contentShape(shape)
        .onTapGesture(perform: focus)
        .onHover { hovering = $0 }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Radius.large, style: .continuous) }
}

/// Teaches what can be said, one example at a time. With Reduce Motion it stays on the first.
private struct HomePlaceholder: View {
    let examples: [HomeExample]
    @State private var index = 0

    var body: some View {
        ZStack(alignment: .leading) {
            if examples.indices.contains(index) {
                Text("Try “\(examples[index].phrase)”")
                    .id(index)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: Space.sm)), removal: .opacity.combined(with: .offset(y: -Space.sm))))
            }
        }
        .font(.title3)
        .foregroundStyle(Palette.subtle)
        .lineLimit(1)
        .accessibilityHidden(true)
        .task(id: examples.count) {
            index = 0
            while !Task.isCancelled, examples.count > 1 {
                try? await Task.sleep(for: HomeMetrics.exampleTime)
                guard !Task.isCancelled, let animation = Motion.animation(Motion.normal) else { return }
                withAnimation(animation) { index = (index + 1) % examples.count }
            }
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
    enum Use { case paste(String), tool(HistoryEntry) }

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

/// Things to say, for the field's placeholder and for someone who has nothing recent yet.
struct HomeExample: Equatable {
    /// As shown.
    let phrase: String
    /// What goes in the box: the phrase, and data for it when it needs some.
    let text: String
    let symbol: String
    let gives: String

    init(_ phrase: String, data: String? = nil, symbol: String, gives: String) {
        self.phrase = phrase
        self.text = data.map { phrase + "\n" + $0 } ?? phrase
        self.symbol = symbol
        self.gives = gives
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
        [.init("sha256 of hello", symbol: "number", gives: "Its hash")],
        [.init("make me a strong password", symbol: "dice", gives: "A random one"),
         .init("password 24", symbol: "dice", gives: "24 random characters")],
    ]
}
