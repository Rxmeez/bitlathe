import SwiftUI
import BitlatheCore

/// A result as a list, on the home page and in a tool: short values on their own in large type (five UUIDs),
/// or facts with a name for each (a URL's parts). The value that matters most can stand above them. Every row has its
/// own Copy, which turns into a tick.
public struct AnswerRows: View {
    let rows: [MetaRow]
    let more: [MetaRow]
    let headline: String?
    let isInWords: Bool
    let notes: [MetaRow]
    let column: CGFloat
    let copy: (String) -> Void

    @State private var isOpen = false
    @State private var copied: Int?
    @State private var forgetting: Task<Void, Never>?

    /// - Parameters:
    ///   - rows: a row without a label is a value on its own.
    ///   - more: facts few people need, folded away under a quiet "More".
    ///   - headline: shown large above the rows, and not said again among them.
    ///   - isInWords: whether the headline is read as a sentence rather than compared letter by letter. Known from its
    ///     row when it has one.
    ///   - notes: a line of short facts under the values (a password's strength).
    ///   - column: the width of the centred column the rows stand in, scrolling at the edge of the space they are given.
    ///   - copy: what a row's Copy does.
    public init(_ rows: [MetaRow], more: [MetaRow] = [], headline: String? = nil, isInWords: Bool? = nil, notes: [MetaRow] = [], column: CGFloat,
                copy: @escaping (String) -> Void = { Clipboard.copy($0, toast: nil) }) {
        self.rows = rows
        self.more = more
        self.headline = headline
        self.isInWords = isInWords ?? rows.first { $0.value == headline }.map { $0.style != .mono } ?? false
        self.notes = notes
        self.column = column
        self.copy = copy
    }

    public var body: some View {
        // The scroll bar belongs at the window's edge, the text in the column. The column is placed from the full width, so
        // a scroll bar that takes up room does not push the text out of line with its title.
        GeometryReader { geo in
            ScrollView {
                list.frame(width: column + inset * 2, alignment: .leading)
                    .padding(.bottom, Space.xl)
                    .padding(.leading, (geo.size.width - column) / 2 - inset)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .onChange(of: more.map(\.label)) { isOpen = false }
    }

    /// The room between a row's edge, which shows on hover, and its text.
    private var inset: CGFloat { Space.sm }
    private var isLong: Bool { rows.count > 60 }

    @ViewBuilder
    private var list: some View {
        // Without one that stands out, the list is the answer. Its rows already reach past their words, as far as the tint does.
        Group {
            if isLong { LazyVStack(alignment: .leading, spacing: 0) { content } } else { VStack(alignment: .leading, spacing: 0) { content } }
        }
        .tintedWhenCopied(headline == nil && !rows.isEmpty, outset: 0)
    }

    @ViewBuilder
    private var content: some View {
        if let headline {
            AnswerHeadline(text: headline, swatch: SwatchDot.color(in: headline) ?? rows.first { $0.label == "HEX" }.flatMap { SwatchDot.color(in: $0.value) },
                           isInWords: isInWords, width: column)
                .tintedWhenCopied()
                .padding(.horizontal, inset)
                .padding(.top, Space.sm)
                .padding(.bottom, rows.isEmpty && notes.isEmpty ? Space.sm : Space.lg)
        }
        // Only the fact the headline comes from: another may happen to have the same value.
        let answering = headline.flatMap { h in rows.firstIndex { $0.value == h } }
        let font = Typography.values(longest: rows.map(\.value.count).max() ?? 0, count: rows.count, width: column - Layout.iconButton - Space.md)
        ForEach(Array((isOpen ? rows + more : rows).enumerated()), id: \.offset) { i, row in
            if row.isHeading {
                Text(row.label.trimmingCharacters(in: ["─", " "]))
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, inset).padding(.top, Space.lg).padding(.bottom, Space.xs)
                    .accessibilityAddTraits(.isHeader)
            } else if i != answering {
                AnswerRowView(row: row, valueFont: font, labelWidth: min(Layout.factLabel, column * 0.4), isStacked: column < Layout.inspectorMax, inset: inset,
                              isCopied: copied == i) { copy(row, at: i) }
            }
        }
        if !more.isEmpty { MoreButton(isOpen: $isOpen, count: more.count).padding(.horizontal, inset).padding(.vertical, Space.sm) }
        if !notes.isEmpty { FactLine(rows: notes).padding(.horizontal, inset).padding(.top, rows.isEmpty ? 0 : Space.lg) }
    }

    private func copy(_ row: MetaRow, at index: Int) {
        copy(row.copyText)
        copied = index
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: "Copied"])
        forgetting?.cancel()
        forgetting = Task {
            try? await Task.sleep(for: .milliseconds(1500))
            if !Task.isCancelled { copied = nil }
        }
    }

    /// The rows a result is best shown as, or nil when it is a text, a document or a single value.
    public static func rows(for output: ToolOutput, tool: AnyTool) -> [MetaRow]? {
        guard case .text(let text) = output.payload, text.utf8.count <= 64 * 1024 else { return nil }
        let lines = text.components(separatedBy: "\n")
        guard lines.count > 1 else { return nil }
        // "camelCase   userId" with a facet for each: the facets hold the same answers without the padding.
        if output.facets.count == lines.count, zip(lines, output.facets).allSatisfy({ $0.hasPrefix($1.title) }) {
            return output.facets.map { MetaRow($0.title, $0.payload.text ?? "", style: .mono) }
        }
        let numbered = tool.id == "cron.parse"
        guard numbered || (tool.category == .generate && output.language == .plain && tool.id != "lorem.ipsum"), lines.count <= 1000,
              // A comment or the edge of a key means a document. (A password may well start with "#".)
              lines.allSatisfy({ !$0.isEmpty && $0.count <= 200 && (tool.id == "random.string" || !($0.hasPrefix("-----") || $0.hasPrefix("#"))) }) else { return nil }
        return lines.map { line in
            guard numbered else { return MetaRow("", line, style: .mono) }
            let number = line.prefix(while: \.isNumber)
            return MetaRow(String(number), line.dropFirst(number.count).split(separator: " ").joined(separator: " "), style: .mono)
        }
    }
}

private extension MetaRow {
    /// Labels start with two spaces when they belong to the row above.
    var isNested: Bool { label.hasPrefix("  ") }
    var name: String { label.trimmingCharacters(in: .whitespaces) }
}

/// Unfolds the facts that are there for the few who need them.
private struct MoreButton: View {
    @Binding var isOpen: Bool
    let count: Int
    @State private var hovering = false

    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack(spacing: Space.xs) {
                Text(isOpen ? "Less" : "More")
                Image(systemName: "chevron.down").imageScale(.small).rotationEffect(.degrees(isOpen ? 180 : 0))
            }
            .foregroundStyle(hovering ? AnyShapeStyle(Palette.text) : AnyShapeStyle(Palette.subtle))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Motion.animation(), value: isOpen)
        .accessibilityLabel(isOpen ? "Show fewer facts" : "Show \(count) more facts")
    }
}

/// The one value that answers the question, as large as fits.
private struct AnswerHeadline: View {
    let text: String
    /// The colour, when that is the answer, whichever way it is written.
    let swatch: Color?
    let isInWords: Bool
    let width: CGFloat

    var body: some View {
        HStack(spacing: Space.lg) {
            if let swatch { SwatchDot(color: swatch, size: Layout.swatch) }
            Text(text)
                .font(Typography.values(longest: text.count, count: 1, width: width - (swatch == nil ? 0 : Layout.swatch + Space.lg), inWords: isInWords))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

public extension EnvironmentValues {
    /// Goes up when the whole answer is copied.
    @Entry var copies = 0
}

public extension View {
    /// A breath of the accent colour behind what has just been copied, and nothing else, so the eye sees what went.
    /// `isWhat`: this is what Copy takes.
    func tintedWhenCopied(_ isWhat: Bool = true, outset: CGFloat = Space.sm) -> some View { modifier(CopiedTint(isWhat: isWhat, outset: outset)) }
}

private struct CopiedTint: ViewModifier {
    let isWhat: Bool
    let outset: CGFloat
    @Environment(\.copies) private var copies
    @State private var strength = 0.0
    private static let full = 0.12

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: Radius.medium, style: .continuous).fill(Palette.accent.opacity(strength))
                    .padding(-outset)
                    .accessibilityHidden(true)
            }
            .onChange(of: copies) {
                guard isWhat, Motion.animation() != nil else { return }
                strength = Self.full
                withAnimation(Motion.animation(Motion.normal * 2, after: Motion.fast)) { strength = 0 }
            }
    }
}

private struct AnswerRowView: View {
    let row: MetaRow
    let valueFont: Font
    let labelWidth: CGFloat
    /// Too narrow for two columns: the name goes above its value.
    let isStacked: Bool
    let inset: CGFloat
    let isCopied: Bool
    let copy: () -> Void
    @State private var hovering = false

    var body: some View {
        let isValue = row.label.isEmpty
        let layout = isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xxs)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.lg))
        layout {
            if !isValue {
                Text(row.name)
                    .foregroundStyle(Palette.subtle)
                    .padding(.leading, row.isNested ? Space.lg : 0)
                    .frame(width: isStacked ? nil : labelWidth, alignment: .leading)
            }
            HStack(alignment: .center, spacing: Space.sm) {
                if let colour = SwatchDot.color(in: row.value) { SwatchDot(color: colour) }
                Text(row.value)
                    .font(isValue ? valueFont : row.style == .mono ? Typography.mono : .body)
                    .foregroundStyle(row.style.color)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.trailing, Layout.iconButton + Space.md)
        .padding(.vertical, isValue ? Space.sm : Space.xs + Space.xxs)
        // Values are there to be copied, so their buttons always show. A long list of facts is calmer without.
        .overlay(alignment: .trailing) { button.opacity(isValue || hovering || isCopied ? 1 : 0) }
        .padding(.horizontal, inset)
        .background(hovering ? Palette.raised : .clear, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu { Button(title, action: copy) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isValue ? row.value : "\(row.name), \(row.value)")
        .accessibilityHint("Copies this value")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, copy)
    }

    private var title: String { row.label.isEmpty ? "Copy" : "Copy \(row.name)" }

    private var button: some View {
        Button(action: copy) {
            Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(isCopied ? AnyShapeStyle(Palette.success) : hovering ? AnyShapeStyle(Palette.text) : AnyShapeStyle(Palette.subtle))
                .frame(width: Layout.iconButton, height: Layout.iconButton)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(Motion.animation(), value: isCopied)
        .help(title)
    }
}
