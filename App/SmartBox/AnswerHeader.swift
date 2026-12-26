import SwiftUI
import BitlatheCore
import BitlatheUI
import BitlatheTools

/// An answer that stands in the title's place.
struct Lead: Equatable {
    let text: String
    let isInWords: Bool
    let size: CGFloat
    /// Room for the buttons on the same row.
    private static let controls: CGFloat = 270

    /// Nil when the title has something to say, or the answer is too long for a title.
    @MainActor
    init?(_ model: SmartBoxModel, _ shown: SmartBoxModel.Shown, width: CGFloat) {
        guard model.answerLeads, model.mistake == nil, shown.error == nil, !model.showsText, let session = shown.result, let output = session.output else { return nil }
        switch AnswerShape.of(output, tool: session.tool, input: session.inputText, facet: session.selectedFacet, wants: shown.action.answerFact) {
        case .values(let values) where values.count == 1: (text, isInWords) = (values[0], false)
        case .facts(let headline?, let rows, _): (text, isInWords) = (headline, rows.first { $0.value == headline }.map { $0.style != .mono } ?? false)
        default: return nil
        }
        guard let size = Typography.leadSize(of: text, width: width - Self.controls, inWords: isInWords) else { return nil }
        self.size = size
    }
}

/// One row: what the answer is, anything about it that matters, and Copy. Where the title would only say the request again,
/// the answer itself stands there.
struct AnswerHeader: View {
    let model: SmartBoxModel
    let shown: SmartBoxModel.Shown
    let lead: Lead?
    @State private var showsOptions = false

    var body: some View {
        let result = shown.result
        // On its way out it still says what it said, whatever has become of the text.
        let error = model.screen == .answer ? model.mistake : shown.error
        let isEdited = model.showsEdited
        let isOriginal = model.showsText && !isEdited
        HStack(spacing: Space.sm) {
            if let verdict {
                Image(systemName: verdict.isGood ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(Typography.title).foregroundStyle(verdict.isGood ? Palette.success : Palette.danger).accessibilityHidden(true)
            }
            if let lead {
                HStack(spacing: Space.md) {
                    if let colour = SwatchDot.color(in: lead.text) { SwatchDot(color: colour, size: lead.size) }
                    Text(lead.text)
                        .font(.system(size: lead.size, design: lead.isInWords ? .default : .monospaced)).lineLimit(1)
                        .textSelection(.enabled)
                        .accessibilityLabel("\(AnswerText.title(shown.action)): \(lead.text)")
                        .accessibilityAddTraits(.isHeader)
                }
                .tintedWhenCopied()
                .layoutPriority(1)
            } else {
                Text(title(error: error, isOriginal: isOriginal, isEdited: isEdited))
                    .font(Typography.title).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                    .layoutPriority(1)
            }
            // Of a mistake the title and the note under it say all there is to say.
            if error == nil { status }
            Spacer(minLength: Space.md)
            if !shown.action.opensTool || shown.session != nil {
                HStack(spacing: Space.xs) {
                    // A log or code is edited where it stands. Only with a part of it on screen is there another text to see.
                    if shown.action.formatsInPlace, error == nil, !shown.action.tool.isViewer || model.isFiltering {
                        OriginalToggle(isOn: isOriginal, formats: isEdited) { model.toggleSource() }.tabStop("original", order: 1, label: isEdited ? "Format" : "Original")
                    }
                    if canRunAgain, let result {
                        QuietIconButton("New ones", symbol: "arrow.clockwise", help: "Make new ones (⌘R)") { result.run() }.tabStop("again", order: 2, label: "New ones")
                    }
                    if let session = shown.session, shown.chain == nil, !shown.action.isComparison, !optionKeysToHide.isSuperset(of: session.tool.optionFields.filter { !$0.advanced }.map(\.key)) {
                        QuietIconButton("Options", symbol: "slider.horizontal.3") { showsOptions = true }
                            .popover(isPresented: $showsOptions, arrowEdge: .bottom) { OptionsPopover(session: session, hiding: optionKeysToHide) }
                            .tabStop("options", order: 3, label: "Options")
                    }
                    more(result)
                }
                MainCopyButton(title: copyTitle(isOriginal: isOriginal && error == nil), isCopied: model.copiedRow == SmartBoxModel.wholeAnswer) { model.copy() }
                    .tabStop("copy", order: 0, label: copyTitle(isOriginal: isOriginal && error == nil))
                    .disabled(!model.canAccept && !model.isComing)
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

    private func title(error: ToolError?, isOriginal: Bool, isEdited: Bool) -> String {
        if let verdict { return verdict.title }
        // Read, not formatted: with a word changed it is still the same log.
        if shown.action.tool.isViewer, error == nil, !isOriginal { return AnswerText.title(shown.action) }
        if error != nil { return shown.action.formatsInPlace ? "\(AnswerText.noun(shown.action.tool)) with a mistake" : "This did not work" }
        if isEdited { return "Edited \(AnswerText.noun(shown.action.tool))" }
        if shown.error != nil, shown.action.formatsInPlace, !isOriginal { return AnswerText.noun(shown.action.tool) }
        if isOriginal { return "Original \(AnswerText.noun(shown.action.tool))" }
        // Mended by the button beside the mistake, rather than from the start.
        if shown.result?.output?.repairs != nil, shown.action.formatsInPlace, shown.action.options["inputMode"] == nil { return "Repaired \(AnswerText.noun(shown.action.tool))" }
        return AnswerText.title(shown.action)
    }

    private func copyTitle(isOriginal: Bool) -> String {
        if isOriginal { return shown.action.tool.isViewer ? "Copy filtered" : "Copy formatted" }
        // What is on screen is a table or a page; what is copied is a text, and which one is worth saying.
        if let s = shown.result, s.selectedFacet == nil, let name = ["csv.viewer": "Copy CSV", "markdown.preview": "Copy HTML", "html.preview": "Copy HTML"][s.tool.id] { return name }
        if shown.error == nil, shown.action.asksForSeveral { return "Copy all" }
        if shown.action.isComparison, let s = shown.session { return s.inputText.hasNewline || s.secondaryText.hasNewline ? "Copy patch" : "Copy" }
        if case .values(let values)? = shown.result.flatMap({ s in s.output.map { AnswerShape.of($0, tool: s.tool, input: s.inputText, facet: s.selectedFacet) } }), values.count > 1 { return "Copy all" }
        return "Copy"
    }

    @ViewBuilder
    private var status: some View {
        HStack(spacing: Space.md) {
            // A misspelt request was answered as if it had been spelled right: say as what.
            if let correction = shown.action.correction { Text(correction).foregroundStyle(Palette.subtle).help("This is how the request was read.") }
            if model.mistake == nil, verdict == nil, !model.showsEdited, shown.result?.output?.isValid == false {
                Label("Invalid", systemImage: "exclamationmark.circle.fill").foregroundStyle(Palette.danger)
            }
            if let line = MetadataSummary.line(detail) { line }
            if model.analysis?.isSensitive == true {
                Label("Contains a secret", systemImage: "lock.fill").foregroundStyle(Palette.warning)
                    .help("Looks like a credential or key. It stays on this Mac; Bitlathe never sends anything anywhere.")
            }
            if let condition = shown.action.unmet {
                Label("Not done: “\(condition)”", systemImage: "exclamationmark.triangle").foregroundStyle(Palette.warning)
                    .help("The tool cannot do this part of the request.")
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
            QuietIconButton("Open \(tool.name)", symbol: "arrow.up.forward.app", help: "Open in \(tool.name) (⌥↩)") { model.openTool() }.tabStop("open", order: 4, label: "Open \(tool.name)")
            QuietMenu {
                Button("Continue with this result", systemImage: "arrow.turn.left.up") { model.replace() }
                    .keyboardShortcut(.return, modifiers: [.command, .shift]).disabled(!model.canAccept)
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
            .tabStop("more", order: 5, label: "More")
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
                .foregroundStyle(Palette.subtle)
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
        let titles = AnswerText.chips(actions.map(\.element))
        HStack(spacing: Space.lg) {
            ZStack(alignment: .leading) {
                Color.clear
                if actions.count > 1 {
                    // As many as fit, whole. The rest are a click away rather than cut in half at the edge.
                    ViewThatFits(in: .horizontal) {
                        ForEach(Array(stride(from: actions.count, to: 0, by: -1)), id: \.self) { alternatives(actions, titles, showing: $0) }
                    }
                    // The first label lines up with the title, its hover tone may stick out.
                    .padding(.leading, -Space.sm)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let session = shown.result, QueryBar.applies(to: session.tool), shown.error == nil {
                FooterButton(title: "Filter", keys: "⌘/") { sendFilterKey() }.help(session.tool.id == "json.format" ? "Narrow the result, for example $.user.id" : "Show only what contains a text")
                    .tabStop("filter", order: 40, label: "Filter")
            }
            FooterButton(title: "Clear", keys: "esc") { model.clear() }.help("Start again").tabStop("clear", order: 41, label: "Clear")
        }
    }

    private func alternatives(_ actions: [(offset: Int, element: SmartBox.Action)], _ titles: [String], showing count: Int) -> some View {
        // The one in use is always among those that show.
        var visible = Array(actions.prefix(count))
        if count < actions.count, model.selected >= count, let chosen = actions.first(where: { $0.offset == model.selected }) { visible[count - 1] = chosen }
        // Over the text as it came, none of these is what is on screen.
        let isOriginal = model.showsText && !model.showsEdited
        let rest = actions.filter { action in !visible.contains { $0.offset == action.offset } }
        return HStack(spacing: Space.xs) {
            ForEach(visible, id: \.element.key) { i, action in
                AlternativeChip(action: action, title: titles[i], index: i, isSelected: i == model.selected && !isOriginal) { model.choose(i) }.tabStop("choice \(i)", order: 10 + i, label: titles[i])
            }
            if !rest.isEmpty {
                Menu {
                    ForEach(rest, id: \.element.key) { i, _ in Button(titles[i]) { model.choose(i) }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)"))) }
                } label: {
                    HStack(spacing: Space.xs) {
                        Text("\(rest.count) more")
                        Image(systemName: "chevron.down").imageScale(.small)
                    }
                    .font(.callout)
                    .foregroundStyle(Palette.subtle)
                    .padding(.horizontal, Space.sm)
                    .frame(height: SmartMetrics.iconButton)
                    .contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .accessibilityLabel("\(rest.count) more things to do with this")
                .tabStop("rest", order: 30, label: "\(rest.count) more")
            }
        }
        .fixedSize()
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
                Text(title).foregroundStyle(hovering ? Color.primary : Palette.subtle)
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
                Text(title).foregroundStyle(isSelected || hovering ? Color.primary : Palette.subtle).lineLimit(1)
                Keycap("⌘\(index + 1)")
            }
            .font(.callout)
            .padding(.horizontal, Space.sm)
            .frame(height: SmartMetrics.iconButton)
            .background(isSelected ? Palette.inUse : .clear, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
            .contrastEdge(Radius.small, if: isSelected)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(action.learned > 0 ? "You chose this \(action.learned == 1 ? "once" : "\(action.learned) times") for this kind of data" : action.reason)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
