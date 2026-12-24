import SwiftUI
import BitlatheCore
import BitlatheUI

/// Short answers: large, selectable type, one row each with its own Copy.
struct ValuesView: View {
    let model: SmartBoxModel
    let values: [String]
    let facts: [MetaRow]
    let tool: AnyTool

    var body: some View {
        let size = Self.fontSize(for: values)
        ScrollView {
            VStack(alignment: .leading, spacing: values.count > 1 ? Space.xxs : 0) {
                ForEach(Array(values.enumerated()), id: \.offset) { i, value in
                    ValueRow(value: value, size: size, isCopied: model.copiedRow == i, showsCopy: values.count > 1) { model.copyValue(value, row: i) }
                }
                if !notes.isEmpty { FactLine(rows: notes).padding(.top, Space.lg) }
            }
            .padding(.top, Space.xs)
            .padding(.bottom, Space.xl)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    /// A few facts worth knowing (a password's strength); a lone "Generated 2" is not.
    private var notes: [MetaRow] {
        let extra = facts.filter { !values.contains($0.value) }
        return extra.count > 1 ? Array(extra.prefix(3)) : []
    }

    /// As large as fits the longest value on a line of the column.
    static func fontSize(for values: [String]) -> CGFloat {
        let longest = values.map(\.count).max() ?? 0
        if values.count > 8 { return longest <= 64 ? 15 : 13 }
        return longest <= 40 ? (values.count > 1 ? 22 : 28) : longest <= 72 ? 18 : 15
    }
}

private struct ValueRow: View {
    let value: String
    let size: CGFloat
    let isCopied: Bool
    let showsCopy: Bool
    let copy: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .center, spacing: Space.md) {
            Text(value.isEmpty ? " " : value)
                .font(.system(size: size, weight: .regular, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if showsCopy { RowCopyButton(isCopied: isCopied, isProminent: hovering, action: copy) }
        }
        .padding(.vertical, Space.xs + Space.xxs)
        .padding(.horizontal, Space.sm)
        .background(hovering && showsCopy ? Palette.raised.opacity(0.7) : .clear, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
        .padding(.horizontal, -Space.sm)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu { Button("Copy", action: copy) }
        .accessibilityElement(children: .contain)
    }
}

private struct RowCopyButton: View {
    let isCopied: Bool
    let isProminent: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(isCopied ? AnyShapeStyle(Palette.accent) : isProminent ? AnyShapeStyle(.primary) : AnyShapeStyle(Palette.subtle))
                .frame(width: SmartMetrics.iconButton, height: SmartMetrics.iconButton)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(Motion.animation(), value: isCopied)
        .help("Copy this one")
        .accessibilityLabel(isCopied ? "Copied" : "Copy this one")
    }
}

/// "Entropy 155 bits   Strength Excellent", under a value.
private struct FactLine: View {
    let rows: [MetaRow]
    var body: some View {
        FlowLayout(spacing: Space.xl, rowSpacing: Space.xs) {
            ForEach(rows) { row in
                HStack(spacing: Space.xs + Space.xxs) {
                    Text(row.label).foregroundStyle(.secondary)
                    Text(row.value).foregroundStyle(FactRow.colour(row.style)).textSelection(.enabled)
                }
                .font(.callout)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// The same thing said in several ways (a time, a colour, a URL): the way most people want in large type, then the rest.
struct FactsView: View {
    let model: SmartBoxModel
    let headline: String?
    let rows: [MetaRow]
    let width: CGFloat
    var labelWidth = SmartMetrics.factLabelWidth

    var body: some View {
        // The scroll bar belongs at the window's edge, the text in the column.
        // Placed from the full width, so a scroll bar that takes up room does not push the text out of line with its title.
        GeometryReader { geo in
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let headline {
                    HStack(spacing: Space.lg) {
                        if let colour = FactRow.swatch(headline) { SwatchDot(color: colour, size: SmartMetrics.swatch) }
                        Text(headline)
                            .font(.system(size: ValuesView.fontSize(for: [headline]), weight: .regular, design: isWords(headline) ? .default : .monospaced))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, Space.xs).padding(.bottom, Space.lg)
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                    if row.value == headline { EmptyView() }
                    else if row.label.hasPrefix("── ") {
                        Text(row.label.dropFirst(3)).font(.callout.weight(.semibold)).padding(.top, Space.lg).padding(.bottom, Space.xs)
                    } else {
                        FactRow(row: row, labelWidth: labelWidth, isCopied: model.copiedRow == i) { model.copyValue(row.value, row: i) }
                    }
                }
            }
            .frame(width: width, alignment: .leading)
            .padding(.bottom, Space.xl)
            .padding(.leading, max(0, (geo.size.width - width) / 2))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        }
    }

    /// "Friday, 25 December 2026 at 08:25" is read, not compared digit by digit: no monospaced type.
    private func isWords(_ headline: String) -> Bool { rows.first { $0.value == headline }.map { $0.style != .mono } ?? false }
}

struct FactRow: View {
    let row: MetaRow
    let labelWidth: CGFloat
    let isCopied: Bool
    let copy: () -> Void
    @State private var hovering = false

    var body: some View {
        let isNested = row.label.hasPrefix("  ")
        HStack(alignment: .firstTextBaseline, spacing: Space.md) {
            Text(row.label.trimmingCharacters(in: .whitespaces))
                .foregroundStyle(.secondary)
                .padding(.leading, isNested ? Space.lg : 0)
                .frame(width: labelWidth, alignment: .leading)
            HStack(alignment: .center, spacing: Space.sm) {
                if let colour = Self.swatch(row.value) { SwatchDot(color: colour) }
                Text(row.value)
                    .font(row.style == .mono ? Typography.mono : .body)
                    .foregroundStyle(Self.colour(row.style))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.trailing, SmartMetrics.iconButton)
        .padding(.vertical, Space.xs + Space.xxs)
        .overlay(alignment: .trailing) {
            RowCopyButton(isCopied: isCopied, isProminent: true, action: copy).opacity(hovering || isCopied ? 1 : 0)
        }
        .padding(.horizontal, Space.sm)
        .background(hovering ? Palette.raised.opacity(0.7) : .clear, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
        .padding(.horizontal, -Space.sm)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu { Button("Copy \(row.label.trimmingCharacters(in: .whitespaces))", action: copy) }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Copy", copy)
    }

    static func colour(_ style: MetaRow.Style) -> Color {
        switch style {
        case .success: Palette.success
        case .warning: Palette.warning
        case .danger: Palette.danger
        case .muted: .secondary
        default: .primary
        }
    }

    /// A value that is exactly a hex colour (#RGB, #RRGGBB or #RRGGBBAA) gets a swatch.
    static func swatch(_ s: String) -> Color? {
        guard s.hasPrefix("#"), [4, 7, 9].contains(s.count) else { return nil }
        let digits = s.dropFirst()
        let hex = digits.count == 3 ? digits.map { "\($0)\($0)" }.joined() : String(digits)
        guard let v = UInt64(hex.count == 6 ? hex + "FF" : hex, radix: 16) else { return nil }
        func part(_ shift: UInt64) -> Double { Double((v >> shift) & 0xFF) / 255 }
        return Color(.sRGB, red: part(24), green: part(16), blue: part(8), opacity: part(0))
    }
}
