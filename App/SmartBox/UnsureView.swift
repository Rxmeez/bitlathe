import SwiftUI
import BitlatheCore
import BitlatheUI

/// We do not know what this is. Say so, and offer things to do with it: arrows and Return, ⌘1 to ⌘6, or a click.
struct UnsureView: View {
    let model: SmartBoxModel
    let available: CGSize

    var body: some View {
        let actions = Array((model.analysis?.actions ?? []).prefix(SmartMetrics.maxActionsWithShortcuts).enumerated())
        let width = AnswerColumn.width(model: model, available: available.width)
        VStack(spacing: 0) {
            SourceSlot(model: model, available: available)
            HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                Text(title).font(Typography.title).lineLimit(1).accessibilityAddTraits(.isHeader)
                Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1).contentTransition(.opacity)
                    .help(model.modelLabel == nil ? "" : "A guess by the model on this Mac")
                Spacer(minLength: 0)
            }
            .frame(width: width, height: SmartMetrics.headerHeight)
            .padding(.top, Space.sm)
            ScrollView {
                VStack(spacing: Space.xxs) {
                    // A place kept for the model's suggestion, so the rows do not move when it comes.
                    if model.isAskingModel { AskingRow() }
                    ForEach(actions, id: \.element.key) { i, action in
                        ChoiceRow(action: action, index: i, isHighlighted: i == model.highlighted && !model.isAskingModel) { model.choose(i) }
                    }
                }
                .padding(.bottom, Space.lg)
                .frame(width: width)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            HStack(spacing: Space.lg) {
                Hint(keys: "↑↓", label: "Choose")
                Hint(keys: "↩", label: "Use")
                Spacer(minLength: 0)
                Hint(keys: "⌘K", label: "Every tool")
                Hint(keys: "esc", label: "Clear")
            }
            .frame(width: width, height: SmartMetrics.footerHeight)
        }
    }

    private var facts: String {
        let words = model.text.split(whereSeparator: \.isWhitespace).count
        let lines = model.text.split(separator: "\n", omittingEmptySubsequences: true).count
        return (words == 1 ? "1 word" : "\(words.formatted()) words") + (lines > 1 ? ", \(lines.formatted()) lines" : "")
    }

    private var title: String {
        if model.isReconsidering { return "What is it, then?" }
        guard let analysis = model.analysis else { return "" }
        if analysis.formatKey == "lines" { return "A list" }
        // One word is a thing, a few are a request, and more than that is simply text.
        let words = model.text.split(maxSplits: 16, whereSeparator: \.isWhitespace).count
        if words > 16 || model.text.trimmingCharacters(in: .newlines).contains("\n") { return analysis.facts.first ?? "Plain text" }
        return words > 1 || analysis.actions.first?.opensTool == true ? "Not sure what you mean" : "Not sure what this is"
    }

    private var detail: String {
        if model.isAskingModel { return "Asking the model on this Mac" }
        if model.isReconsidering { return "Pick what you would like instead." }
        if let label = model.modelLabel { return "Perhaps: \(label)" }
        if model.analysis?.actions.first?.opensTool == true { return "These come closest." }
        if title.hasPrefix("Not sure") { return "Here is what works on any text." }
        return facts
    }
}

/// A few words on what each choice gives.
enum ChoiceText {
    static func explanation(_ action: SmartBox.Action) -> String {
        if action.reason == SmartBox.Advisor.reason { return "Suggested by the model on this Mac" }
        let known = ["string.inspect": "Characters, words, lines and anything invisible", "text.case": "camelCase, snake_case, Title Case and more",
                     "text.lines": "Sort, remove duplicates, trim or number", "hash.generate": "MD5, SHA-256, BLAKE3 and others",
                     "url.encode": "Percent-encoding, for a query or a path", "base64.text": "As plain letters and digits",
                     "qr.code": "To scan with a phone", "text.backslash": "For pasting into code"]
        // Several actions of one tool sit side by side here, so each says what it does itself.
        if action.tool.id == "text.lines", let operation = action.options["operation"]?.stringValue {
            let does = ["sort": "In order, A to Z", "join": "With a comma between them", "split": "At every comma or semicolon", "dedupe": "Keeps each line once"]
            if action.reason == "Works on any text", let line = does[operation] { return line }
        }
        if action.reason == "Works on any text" { return known[action.tool.id] ?? action.tool.summary }
        return action.reason
    }
}

private struct ChoiceRow: View {
    let action: SmartBox.Action
    let index: Int
    let isHighlighted: Bool
    let choose: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: choose) {
            HStack(spacing: Space.md) {
                Image(systemName: action.tool.symbol)
                    .foregroundStyle(isHighlighted ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(.secondary))
                    .frame(width: SmartMetrics.iconButton)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(action.title == action.tool.name ? AnswerText.chip(action) : action.title).fontWeight(.medium).lineLimit(1)
                    Text(ChoiceText.explanation(action)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: Space.md)
                if action.opensTool { Text("Opens the tool").font(.callout).foregroundStyle(Palette.subtle) }
                Keycap("⌘\(index + 1)")
            }
            .padding(.horizontal, Space.sm)
            .frame(height: SmartMetrics.choiceHeight)
            .background(isHighlighted ? Palette.accent.opacity(0.1) : hovering ? Palette.raised : .clear,
                        in: RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The icons line up with the title above; the tone behind a row sticks out.
        .padding(.horizontal, -Space.sm)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
    }
}

private struct AskingRow: View {
    var body: some View {
        HStack(spacing: Space.md) {
            ProgressView().controlSize(.small).frame(width: SmartMetrics.iconButton)
            Text("Working out what you mean").foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.sm)
        .frame(height: SmartMetrics.choiceHeight)
        .background(Palette.raised.opacity(0.5), in: RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))
        .padding(.horizontal, -Space.sm)
    }
}

private struct Hint: View {
    let keys: String
    let label: String
    var body: some View {
        HStack(spacing: Space.xs + Space.xxs) {
            Keycap(keys)
            Text(label).foregroundStyle(.secondary)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}
