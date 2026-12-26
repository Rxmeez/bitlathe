import SwiftUI
import BitlatheCore
import BitlatheUI

/// Nothing here has one obvious answer. Say what it is, or that we do not know, and offer things to do with it: arrows and Return, ⌘1 to ⌘6, or a click.
struct UnsureView: View {
    let model: SmartBoxModel
    let available: CGSize

    var body: some View {
        let actions = Array((model.analysis?.actions ?? []).prefix(SmartMetrics.maxActionsWithShortcuts).enumerated())
        let width = AnswerColumn.width(model: model, available: available.width)
        VStack(spacing: 0) {
            SourceSlot(model: model, available: available)
            HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                Text(title).font(Typography.title).lineLimit(1).contentTransition(.opacity).accessibilityAddTraits(.isHeader)
                Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1).contentTransition(.opacity)
                    .help(model.modelLabel == nil ? "" : "A guess by the model on this Mac")
                Spacer(minLength: 0)
            }
            .frame(width: width, height: SmartMetrics.headerHeight)
            .padding(.top, Space.sm)
            ScrollView {
                VStack(spacing: Space.xxs) {
                    if let late = model.late { LateRow(late: late, isHighlighted: model.highlighted == SmartBoxModel.lateRow) { model.choose(SmartBoxModel.lateRow) } }
                    ForEach(actions, id: \.element.key) { i, action in
                        ChoiceRow(action: action, index: i, isHighlighted: i == model.highlighted) { model.choose(i) }
                    }
                }
                // They keep their place while the model is asked, and nothing moves when it has answered.
                .opacity(model.holdsChoices ? 0 : 1)
                .allowsHitTesting(!model.holdsChoices)
                .accessibilityHidden(model.holdsChoices)
                .padding(.bottom, Space.lg)
                .frame(width: width)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            HStack(spacing: Space.lg) {
                Group {
                    Hint(keys: "↑↓", label: "Choose")
                    Hint(keys: "↩", label: "Use")
                }
                .opacity(model.holdsChoices ? 0 : 1)
                .accessibilityHidden(model.holdsChoices)
                Spacer(minLength: 0)
                Hint(keys: "⌘K", label: "Every tool")
                Hint(keys: "esc", label: "Clear")
            }
            .frame(width: width, height: SmartMetrics.footerHeight)
        }
    }

    private var introduction: (title: String, detail: String) {
        model.analysis.map { SmartBox.introduction(to: model.text, $0) } ?? ("", "")
    }

    /// Once the choices are up, the place above them says that the model is still busy.
    private var isWaiting: Bool { model.isAskingModel && model.late == nil }

    private var title: String {
        if model.isReconsidering { return "What is it, then?" }
        return isWaiting ? "Working out what you mean" : introduction.title
    }

    private var detail: String {
        if isWaiting { return "Asking the model on this Mac" }
        if model.isReconsidering { return "Pick what you would like instead." }
        if let label = model.modelLabel { return "Perhaps: \(label)" }
        return introduction.detail
    }
}

/// A few words on what each choice gives.
enum ChoiceText {
    @MainActor static func title(_ action: SmartBox.Action) -> String {
        if action.reason == SmartBox.Advisor.reason { return action.headline ?? action.title }
        return action.title == action.tool.name ? AnswerText.chip(action) : action.title
    }

    @MainActor static func spoken(_ action: SmartBox.Action) -> String { "\(title(action)), \(explanation(action))" }

    static func explanation(_ action: SmartBox.Action) -> String {
        if let condition = action.unmet { return "Not done: “\(condition)”" }
        if action.reason == SmartBox.Advisor.reason { return "A guess by the model on this Mac" }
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

/// The place kept for a model that takes its time. As tall as a choice, whatever is in it.
private struct LateRow: View {
    let late: SmartBoxModel.Late
    let isHighlighted: Bool
    let choose: () -> Void

    var body: some View {
        switch late {
        case .found(let action): ChoiceRow(action: action, index: nil, isHighlighted: isHighlighted, choose: choose)
        case .asking, .nothing:
            HStack(spacing: Space.md) {
                Image(systemName: "sparkle").frame(width: SmartMetrics.iconButton)
                Text(late == .asking ? "Still asking the model on this Mac" : "The model on this Mac had nothing to add").font(.callout)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Palette.subtle)
            .padding(.horizontal, Space.sm)
            .frame(height: SmartMetrics.choiceHeight)
            .padding(.horizontal, -Space.sm)
            .accessibilityElement(children: .combine)
        }
    }
}

private struct ChoiceRow: View {
    let action: SmartBox.Action
    /// Nil for the place above the list, which the arrows reach.
    let index: Int?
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
                    Text(ChoiceText.title(action)).fontWeight(.medium).lineLimit(1)
                    Text(ChoiceText.explanation(action)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: Space.md)
                if action.opensTool { Text("Opens the tool").font(.callout).foregroundStyle(Palette.subtle) }
                Keycap(index.map { "⌘\($0 + 1)" } ?? "↑")
            }
            .padding(.horizontal, Space.sm)
            .frame(height: SmartMetrics.choiceHeight)
            .background(isHighlighted ? Palette.accent.opacity(0.1) : hovering ? Palette.raised : .clear,
                        in: RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))
            .contrastEdge(Radius.medium, if: isHighlighted)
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
