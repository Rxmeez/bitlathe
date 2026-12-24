import SwiftUI
import BitlatheCore

/// One of several short answers: a value, and what it is when that needs saying ("SHA-256", "camelCase").
public struct AnswerRow: Identifiable, Equatable, Sendable {
    public let id: Int
    public var label: String?
    public var value: String
    public init(id: Int, label: String? = nil, value: String) {
        self.id = id
        self.label = label
        self.value = value
    }
}

/// Several short answers as rows (five UUIDs, a text's hashes, a name in every case). Clicking a row copies it.
public struct AnswerRows: View {
    let rows: [AnswerRow]
    @State private var labelWidth: CGFloat = 0
    @State private var width: CGFloat = 0
    public init(_ rows: [AnswerRow]) { self.rows = rows }

    /// The rows a result is best shown as, or nil when it is a text, a document or a single value.
    public static func rows(for output: ToolOutput, tool: AnyTool) -> [AnswerRow]? {
        guard case .text(let text) = output.payload, text.utf8.count <= 64 * 1024 else { return nil }
        let lines = text.components(separatedBy: "\n")
        guard lines.count > 1 else { return nil }
        // "camelCase   userId" with a facet for each: the facets hold the same answers without the padding.
        if output.facets.count == lines.count, zip(lines, output.facets).allSatisfy({ $0.hasPrefix($1.title) }) {
            return output.facets.enumerated().map { AnswerRow(id: $0.offset, label: $0.element.title, value: $0.element.payload.text ?? "") }
        }
        let numbered = tool.id == "cron.parse"
        guard numbered || (tool.category == .generate && output.language == .plain && tool.id != "lorem.ipsum"), lines.count <= 1000,
              lines.allSatisfy({ !$0.isEmpty && $0.count <= 200 && !$0.hasPrefix("-----") && !$0.hasPrefix("#") }) else { return nil }
        return lines.enumerated().map { i, line in
            if numbered {
                let number = line.prefix(while: \.isNumber)
                return AnswerRow(id: i, label: String(number), value: line.dropFirst(number.count).split(separator: " ").joined(separator: " "))
            }
            return AnswerRow(id: i, value: line)
        }
    }

    public var body: some View {
        HuggingScroll(count: rows.count, width: .infinity) {
            ForEach(rows) { AnswerRowView(row: $0, labelWidth: labelWidth, font: font) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onAppear { labelWidth = Self.width(of: rows) }
        .onChange(of: rows) { labelWidth = Self.width(of: rows) }
    }

    /// Values on their own are the answer, so they are as large as fits. Beside labels they are a table to look things up in.
    private var font: Font {
        guard rows.allSatisfy({ $0.label == nil }) else { return Typography.mono }
        let room = width - Space.sm * 4 - Space.lg - Space.xl
        return Typography.values(longest: rows.map(\.value.count).max() ?? 0, count: rows.count, width: room)
    }

    /// Labels share one column, as wide as the longest of them. Measured rather than laid out, as the rows are lazy.
    private static func width(of rows: [AnswerRow]) -> CGFloat {
        let font = NSFont.preferredFont(forTextStyle: .callout)
        let widest = rows.prefix(200).compactMap(\.label).map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return min(widest.rounded(.up) + Space.xxs, Layout.sidebarMin)
    }
}

private struct AnswerRowView: View {
    let row: AnswerRow
    let labelWidth: CGFloat
    let font: Font
    @State private var hovering = false
    @State private var copied = false

    var body: some View {
        Button { copy() } label: {
            HStack(alignment: .firstTextBaseline, spacing: Space.lg) {
                if let label = row.label {
                    Text(label).font(.callout).foregroundStyle(Palette.subtle).lineLimit(1)
                        .frame(width: labelWidth, alignment: .leading)
                }
                Text(row.value).font(font).foregroundStyle(.primary)
                    .lineLimit(3).truncationMode(.middle).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.callout)
                    .foregroundStyle(copied ? Palette.success : Palette.subtle)
                    .opacity(hovering || copied ? 1 : 0.45)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.sm)
            .contentShape(Rectangle())
            .background(hovering ? Palette.raised : .clear, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Copy")
        .contextMenu { Button("Copy") { copy() } }
        .accessibilityLabel([row.label, row.value].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint("Copies this value")
    }

    private func copy() {
        Clipboard.copy(row.value)
        copied = true
        Task {
            try? await Task.sleep(for: .milliseconds(1200))
            copied = false
        }
    }
}
