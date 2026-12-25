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
            if let verdict {
                Image(systemName: verdict.isGood ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(Typography.title).foregroundStyle(verdict.isGood ? Palette.success : Palette.danger).accessibilityHidden(true)
            }
            Text(title(error: error, isOriginal: isOriginal))
                .font(Typography.title).lineLimit(1)
                .accessibilityAddTraits(.isHeader)
                .layoutPriority(1)
            status(error: error)
            Spacer(minLength: Space.md)
            if !shown.action.opensTool || shown.session != nil {
                HStack(spacing: Space.xs) {
                    if shown.action.formatsInPlace, error == nil {
                        OriginalToggle(title: shown.action.tool.isViewer ? "Edit" : "Original", isOn: model.isEditingSource && (model.showsInPlace)) { model.toggleSource() }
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
                CopyAnswerButton(title: copyTitle(isOriginal: isOriginal && error == nil), isCopied: model.copiedRow == SmartBoxModel.wholeAnswer) { model.copy() }
                    .disabled(!model.canAccept)
                    .padding(.leading, Space.sm)
            }
        }
    }

    /// Asked whether it is valid, the answer is yes or no.
    private var verdict: (title: String, isGood: Bool)? {
        guard let session = shown.result, shown.chain == nil, !model.isTypingNow else { return nil }
        return SmartBox.verdict(session.tool, options: session.options, output: session.output, failed: shown.error != nil)
    }

    /// A few words about the answer that belong beside its name: how big a table is, how many errors a log has.
    private var detail: [MetaRow] {
        guard let session = shown.result, session.error == nil, let output = session.output, verdict != nil || ["csv.viewer", "log.view"].contains(session.tool.id) else { return [] }
        return session.tool.id == "csv.viewer" ? Array(output.metadata.prefix(2)) : output.metadata
    }

    private func title(error: ToolError?, isOriginal: Bool) -> String {
        if let verdict { return verdict.title }
        if error != nil { return shown.action.formatsInPlace ? "\(AnswerText.noun(shown.action.tool)) with a mistake" : "This did not work" }
        if shown.error != nil, shown.action.formatsInPlace, !isOriginal { return AnswerText.noun(shown.action.tool) }
        if isOriginal, !shown.action.tool.isViewer { return "Original \(AnswerText.noun(shown.action.tool))" }
        return AnswerText.title(shown.action)
    }

    private func copyTitle(isOriginal: Bool) -> String {
        if isOriginal { return shown.action.tool.isViewer ? "Copy" : "Copy formatted" }
        // What is on screen is a table or a page; what is copied is a text, and which one is worth saying.
        if let s = shown.result, s.selectedFacet == nil, let name = ["csv.viewer": "Copy CSV", "markdown.preview": "Copy HTML", "html.preview": "Copy HTML"][s.tool.id] { return name }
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
                } else if verdict == nil, shown.result?.output?.isValid == false {
                    Label("Invalid", systemImage: "exclamationmark.circle.fill").foregroundStyle(Palette.danger)
                }
            }
            if error == nil {
                ForEach(detail, id: \.label) { row in
                    if let text = MetadataSummary.text([row]) { Text(text).foregroundStyle(row.style == .plain || row.style == .mono ? AnyShapeStyle(.secondary) : AnyShapeStyle(row.style == .danger ? Palette.danger : Palette.warning)) }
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
            Menu {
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
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(.secondary)
                    .frame(width: SmartMetrics.iconButton, height: SmartMetrics.iconButton)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More")
            .accessibilityLabel("More actions")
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

private struct OriginalToggle: View {
    let title: String
    let isOn: Bool
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.sm) {
                Text(title).foregroundStyle(isOn ? .primary : .secondary)
                Keycap("⌘E")
            }
            .font(.callout)
            .padding(.horizontal, Space.sm)
            .frame(height: SmartMetrics.iconButton)
            .background(isOn || hovering ? Palette.raised : .clear, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(isOn ? "Back to the answer (⌘E)" : "See and edit the text as you pasted it (⌘E)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct OptionsPopover: View {
    let session: ToolSession
    let hiding: Set<String>
    var body: some View {
        Form { OptionBar(session: session, asForm: true, hiding: hiding) }
            .formStyle(.grouped)
            .frame(width: Layout.inspectorIdeal)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The one filled control on the screen. It answers a copy itself: the label turns into a tick, in place.
struct CopyAnswerButton: View {
    let title: String
    let isCopied: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                // Both labels are always laid out, so the button keeps its width.
                HStack(spacing: Space.sm) {
                    Text(title).fontWeight(.semibold)
                    Text("⌘↩").font(.callout).opacity(0.85)
                }
                .opacity(isCopied ? 0 : 1)
                Label("Copied", systemImage: "checkmark").fontWeight(.semibold)
                    .opacity(isCopied ? 1 : 0)
                    .scaleEffect(isCopied ? 1 : 0.9)
            }
            .foregroundStyle(isEnabled ? AnyShapeStyle(.white) : AnyShapeStyle(Palette.subtle))
            .padding(.horizontal, Space.md)
            .frame(height: SmartMetrics.iconButton + Space.xs)
            // A shade under the accent, which alone is too light for white text (3.9:1).
            .background(Color.black.opacity(!isEnabled ? 0 : isCopied ? 0.36 : hovering ? 0.12 : 0.2), in: shape)
            // Nothing to copy: a plain button, still easy to read.
            .background(isEnabled ? Palette.accent : Palette.raised, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(AsDrawn())
        .onHover { hovering = $0 }
        .animation(Motion.animation(Motion.normal), value: isCopied)
        .animation(Motion.animation(), value: isEnabled)
        .help("Copy the answer (⌘↩)")
        .accessibilityLabel(isCopied ? "Copied" : title)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Radius.small + Space.xxs, style: .continuous) }
}

/// Leaves the label as it is. The plain style greys out what is disabled, on top of the quiet colours it already has.
private struct AsDrawn: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.85 : 1) }
}

// MARK: - Footer

/// What else could be done with this, quietly, and the way out.
struct AnswerFooter: View {
    let model: SmartBoxModel
    let shown: SmartBoxModel.Shown

    var body: some View {
        let actions = Array((model.analysis?.actions ?? []).prefix(SmartMetrics.maxActionsWithShortcuts).enumerated())
        let titles = AnswerText.chips(actions.map(\.element))
        HStack(spacing: Space.lg) {
            if actions.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Space.xs) {
                        ForEach(actions, id: \.element.key) { i, action in
                            AlternativeChip(action: action, title: titles[i], index: i, isSelected: i == model.selected) { model.choose(i) }
                        }
                    }
                }
                // The first label lines up with the title, its hover tone may stick out.
                .padding(.leading, -Space.sm)
            }
            Spacer(minLength: 0)
            if let session = shown.result, QueryBar.applies(to: session.tool), session.error == nil {
                FooterButton(title: "Filter", keys: "⌘/") { sendFilterKey() }.help(session.tool.id == "json.format" ? "Narrow the result, for example $.user.id" : "Show only what contains a text")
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
    let title: String
    let index: Int
    let isSelected: Bool
    let tap: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: tap) {
            HStack(spacing: Space.xs + Space.xxs) {
                Text(title).foregroundStyle(isSelected || hovering ? .primary : .secondary).lineLimit(1)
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
