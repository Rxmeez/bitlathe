import SwiftUI
import BitlatheCore
import BitlatheUI
import BitlatheTools

/// One row: what the answer is, anything about it that matters, and Copy.
struct AnswerHeader: View {
    let model: SmartBoxModel
    let shown: SmartBoxModel.Shown
    @State private var showsOptions = false

    var body: some View {
        let result = shown.result
        let error = model.mistake
        let isOriginal = model.showsInPlace && model.isEditingSource
        HStack(spacing: Space.sm) {
            Text(title(error: error, isOriginal: isOriginal))
                .font(Typography.title).lineLimit(1)
                .accessibilityAddTraits(.isHeader)
                .layoutPriority(1)
            status(error: error)
            Spacer(minLength: Space.md)
            if !shown.action.opensTool || shown.session != nil {
                HStack(spacing: Space.xs) {
                    if shown.action.formatsInPlace, error == nil {
                        OriginalToggle(isOn: model.isEditingSource && (model.showsInPlace)) { model.toggleSource() }
                    }
                    if canRunAgain, let result {
                        QuietIconButton("New ones", symbol: "arrow.clockwise", help: "Make new ones (⌘R)") { result.run() }
                    }
                    if let session = shown.session, shown.chain == nil, !shown.action.isComparison, !optionKeysToHide.isSuperset(of: session.tool.optionFields.filter { !$0.advanced }.map(\.key)) {
                        QuietIconButton("Options", symbol: "slider.horizontal.3") { showsOptions = true }
                            .popover(isPresented: $showsOptions, arrowEdge: .bottom) { OptionsPopover(session: session, hiding: optionKeysToHide) }
                    }
                    more(result)
                }
                MainCopyButton(title: copyTitle(isOriginal: isOriginal && error == nil), isCopied: model.copiedRow == SmartBoxModel.wholeAnswer) { model.copy() }
                    .disabled(!model.canAccept)
                    .padding(.leading, Space.sm)
            }
        }
    }

    private func title(error: ToolError?, isOriginal: Bool) -> String {
        if error != nil { return shown.action.formatsInPlace ? "\(AnswerText.noun(shown.action.tool)) with a mistake" : "This did not work" }
        if shown.error != nil, shown.action.formatsInPlace, !isOriginal { return AnswerText.noun(shown.action.tool) }
        if isOriginal { return "Original \(AnswerText.noun(shown.action.tool))" }
        return AnswerText.title(shown.action)
    }

    private func copyTitle(isOriginal: Bool) -> String {
        if isOriginal { return "Copy formatted" }
        if shown.action.isComparison, let s = shown.session { return (s.inputText + s.secondaryText).contains(where: \.isNewline) ? "Copy patch" : "Copy" }
        if case .values(let values)? = shown.result.flatMap({ s in s.output.map { AnswerShape.of($0, tool: s.tool, input: s.inputText, facet: s.selectedFacet) } }), values.count > 1 { return "Copy all" }
        return "Copy"
    }

    @ViewBuilder
    private func status(error: ToolError?) -> some View {
        HStack(spacing: Space.md) {
            // A misspelt request was answered as if it had been spelled right: say as what.
            if let correction = shown.action.correction { Text(correction).foregroundStyle(.secondary).help("The request had a spelling mistake. This is how it was read.") }
            if error == nil {
                if shown.action.options["inputMode"]?.stringValue == "repair", !shown.action.key.hasSuffix("&lines") {
                    Label(shown.action.reason, systemImage: "wrench.adjustable").foregroundStyle(Palette.warning).help("Check the result against the original")
                } else if shown.result?.output?.isValid == false {
                    Label("Invalid", systemImage: "exclamationmark.circle.fill").foregroundStyle(Palette.danger)
                }
            }
            if model.analysis?.isSensitive == true {
                Label("Contains a secret", systemImage: "lock.fill").foregroundStyle(Palette.warning)
                    .help("Looks like a credential or key. It stays on this Mac; Bitlathe never sends anything anywhere.")
            }
            if model.isGuess { NotRight(model: model, action: shown.action) }
        }
        .font(.callout)
        .lineLimit(1)
        .padding(.leading, Space.xs)
    }

    /// A formatter's modes are already the alternatives below (Minify ⌘2, Validate ⌘3): one control, not two. Its
    /// filter has its own line.
    private var optionKeysToHide: Set<String> {
        guard let actions = model.analysis?.actions else { return ["query"] }
        let siblings = actions.filter { $0.tool.id == shown.action.tool.id && $0.then == nil }
        return siblings.count > 1 && siblings.contains { $0.options["mode"] != nil } ? ["mode", "query"] : ["query"]
    }

    /// Something random: the same request again gives different values.
    private var canRunAgain: Bool {
        ["id.generate", "random.string", "fake.data", "lorem.ipsum", "key.generate"].contains(shown.action.tool.id) && shown.action.options["mode"]?.stringValue != "decode"
    }

    private func more(_ result: ToolSession?) -> some View {
        let tool = shown.action.then?.tool ?? shown.action.tool
        return HStack(spacing: Space.xs) {
            QuietIconButton("Open \(tool.name)", symbol: "arrow.up.forward.app", help: "Open in \(tool.name) (⌥↩)") { model.openTool() }
            QuietMenu {
                Button("Use as the text (⇧⌘↩)", systemImage: "arrow.turn.left.up") { model.replace() }.disabled(!model.canAccept)
                if let output = result?.output, !output.facets.isEmpty {
                    Menu("Copy as") {
                        ForEach(output.facets.filter { $0.payload.text?.isEmpty == false && $0.title != "Diagram" }) { facet in
                            Button(facet.title) { Clipboard.copy(facet.payload, toast: "Copied \(facet.title)") }
                        }
                    }
                }
                Divider()
                Button("Save…", systemImage: "square.and.arrow.down") { result?.saveOutput() }.disabled(!model.canAccept)
            }
        }
    }
}

/// "Probably YAML. Not right?"
private struct NotRight: View {
    let model: SmartBoxModel
    let action: SmartBox.Action
    var body: some View {
        HStack(spacing: Space.xs) {
            Text(action.reason == SmartBox.Advisor.reason ? "A guess by the model on this Mac."
                 : action.tool.kind == .script ? "A guess, by your own script." : "Probably \(AnswerText.noun(action.tool)).")
                .foregroundStyle(.secondary)
            Button("Not right?") { model.reconsider() }.buttonStyle(.link).help("See what else this could be")
        }
    }
}

// MARK: - Footer

/// What else could be done with this, quietly, and the way out.
struct AnswerFooter: View {
    let model: SmartBoxModel
    let shown: SmartBoxModel.Shown

    var body: some View {
        let actions = Array((model.analysis?.actions ?? []).prefix(SmartMetrics.maxActionsWithShortcuts).enumerated())
        HStack(spacing: Space.lg) {
            if actions.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Space.xs) {
                        ForEach(actions, id: \.element.key) { i, action in
                            AlternativeChip(action: action, index: i, isSelected: i == model.selected) { model.choose(i) }
                        }
                    }
                }
                // The first label lines up with the title, its hover tone may stick out.
                .padding(.leading, -Space.sm)
            }
            Spacer(minLength: 0)
            if let session = shown.result, QueryBar.applies(to: session.tool), session.error == nil {
                FooterButton(title: "Filter", keys: "⌘/") { sendFilterKey() }.help("Narrow the result, for example $.user.id")
            }
            FooterButton(title: "Clear", keys: "esc") { model.clear() }.help("Start again")
        }
    }

    /// The filter line owns its focus and takes it on ⌘/, so a click presses that.
    private func sendFilterKey() {
        guard let window = NSApp.keyWindow,
              let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, characters: "/", charactersIgnoringModifiers: "/",
                                           isARepeat: false, keyCode: 44) else { return }
        NSApp.postEvent(event, atStart: false)
    }
}

private struct FooterButton: View {
    let title: String
    let keys: String
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.xs + Space.xxs) {
                Text(title).foregroundStyle(hovering ? .primary : .secondary)
                Keycap(keys)
            }
            .font(.callout)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .fixedSize()
        .accessibilityLabel(title)
    }
}

private struct AlternativeChip: View {
    let action: SmartBox.Action
    let index: Int
    let isSelected: Bool
    let tap: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: tap) {
            HStack(spacing: Space.xs + Space.xxs) {
                Text(AnswerText.chip(action)).foregroundStyle(isSelected || hovering ? .primary : .secondary).lineLimit(1)
                Keycap("⌘\(index + 1)")
            }
            .font(.callout)
            .padding(.horizontal, Space.sm)
            .frame(height: SmartMetrics.iconButton)
            .background(isSelected ? Palette.raised : .clear, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(action.learned > 0 ? "You chose this \(action.learned == 1 ? "once" : "\(action.learned) times") for this kind of data" : action.reason)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
