import SwiftUI
import BitlatheCore
import BitlatheUI

/// We know what it is: the source on top, one line saying what happened, the answer, and other things to do with it.
struct AnswerView: View {
    let model: SmartBoxModel
    let available: CGSize
    let jumpToError: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        if let shown = model.shown {
            let width = AnswerColumn.width(model: model, available: available.width)
            let lead = Lead(model, shown, width: width)
            VStack(spacing: 0) {
                if !model.showsInPlace { SourceSlot(model: model, available: available) }
                AnswerHeader(model: model, shown: shown, lead: lead)
                    .frame(width: width, height: SmartMetrics.headerHeight)
                    .padding(.top, model.showsInPlace ? Space.xs : Space.sm)
                if let tool = app.sharedAnswer { LeavingOptions(tool: tool).frame(width: width) }
                AnswerBody(model: model, shown: shown, lead: lead, width: width, isWide: AnswerColumn.isWide(model), jumpToError: jumpToError)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                AnswerFooter(model: model, shown: shown)
                    .frame(width: width, height: SmartMetrics.footerHeight)
            }
            .environment(\.copies, model.copies)
            // One value for another at once: letters of both on the same spot are neither.
            .contentTransition(.identity)
        }
    }
}

/// Back from the tool, with the same answer: the row of its options closes, and the answer moves up into its place.
private struct LeavingOptions: View {
    let tool: ToolSession
    @State private var hasLeft = false
    var body: some View {
        if tool.hasOptionRow {
            OptionBar(session: tool)
                .frame(minHeight: Layout.optionBarHeight).padding(.bottom, Space.sm)
                .modifier(OptionRowMotion(isShown: !hasLeft))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .onAppear { withAnimation(Motion.animation(Motion.options)) { hasLeft = true } }
        }
    }
}

private struct AnswerBody: View {
    let model: SmartBoxModel
    let shown: SmartBoxModel.Shown
    /// The answer that already stands above, in the title's place.
    let lead: Lead?
    let width: CGFloat
    let isWide: Bool
    let jumpToError: () -> Void

    var body: some View {
        if shown.action.opensTool, shown.session == nil {
            OpenToolInvitation(action: shown.action) { model.openTool() }.frame(width: width, alignment: .leading)
        } else if shown.action.isComparison, model.mistake == nil, let session = shown.session {
            ComparisonAnswer(session: session, width: width)
        } else {
            VStack(spacing: 0) {
                content
                // Under every state of the answer, so that it keeps the caret whatever its filter does to the result.
                if let session = shown.result, QueryBar.applies(to: session.tool) { FilterStrip(model: model, session: session, width: width) }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        let mistake = model.mistake
        if mistake == nil, !model.showsText, let rest = shown.action.leftOut { QuietNote(rest).frame(width: width).padding(.bottom, Space.md) }
        if let mistake, !model.showsEdited { note(mistake).padding(.bottom, Space.md) }
        if mistake == nil, !model.showsEdited, let changes = shown.result?.output?.repairs {
            // One value on each line is a format of its own, and nothing was wrong with it.
            Group { if shown.action.title == "Join into an array" { QuietNote("JSON Lines: one value after another, here as the items of one array.") } else { WarningNote([changes]) } }.frame(width: width).padding(.bottom, Space.md)
        }
        if mistake == nil, !model.showsText, shown.action.tool.id == "regex.test", shown.action.inputOverride == "", let session = shown.session { TryStrip(session: session).frame(width: width).padding(.bottom, Space.md) }
        if model.showsText {
            original
            // Below, where it moves nothing that is being written.
            if let mistake, model.showsEdited { note(mistake).padding(.top, Space.sm).transition(.opacity) }
        } else if mistake != nil {
            Color.clear
        } else if let session = shown.result, let output = session.output, shown.error == nil || model.isTypingNow {
            VStack(spacing: 0) {
                let warnings = output.warnings.filter { !$0.hasPrefix(ToolOutput.repairPrefix) }
                if !warnings.isEmpty { WarningNote(warnings).frame(width: width).padding(.bottom, Space.md) }
                switch AnswerShape.of(output, tool: session.tool, input: session.inputText, facet: session.selectedFacet, wants: shown.action.answerFact) {
                case .values(let values):
                    // One value stands on its own: the button above copies it.
                    AnswerRows(values.count > 1 ? values.map { MetaRow("", $0, style: .mono) } : [], headline: values.count == 1 && lead == nil ? values[0] : nil,
                               notes: notes(output.metadata, besides: values), column: width, copy: model.copyValue)
                case .facts(let headline, let rows, let more):
                    AnswerRows(lead == nil ? rows : rows.beside(headline, request: shown.request), more: more, headline: lead == nil ? headline : nil, column: width, copy: model.copyValue)
                        .environment(\.copies, lead == nil ? model.copies : 0)
                case .pairs(let rows):
                    AnswerRows(rows, column: width, copy: model.copyValue)
                case .document:
                    DocumentView(model: model, session: session, output: output, isWide: isWide, width: width)
                        .frame(maxWidth: isWide ? .infinity : width)
                        // Already in place behind the formatted text, so ⌘E swaps one for the other without a move.
                        .background { if model.showsInPlace { original } }
                }
            }
            // The last good answer waits, stepped back, while the text is halfway to the next one.
            .opacity(shown.error == nil ? 1 : SmartMetrics.steppedBack)
        } else if shown.error != nil {
            Color.clear
        } else if let session = shown.result, session.isRunning || session.runCount == 0 {
            ProgressView().controlSize(.small).padding(.top, Space.xxl).frame(maxHeight: .infinity, alignment: .top)
        } else {
            Text("Nothing came out of this").foregroundStyle(Palette.subtle).padding(.top, Space.xxl).frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func note(_ mistake: ToolError) -> some View {
        ErrorNote(mistake, onJump: jumpToError) { model.apply($0) }.frame(width: width)
    }

    private var original: some View {
        // The text view keeps 5 points of its own to the left of the text; in a column the letters line up without them.
        OriginalSlot().padding(.leading, isWide ? 0 : -5).frame(maxWidth: isWide ? .infinity : width)
    }

    /// A few facts worth knowing (a password's strength); a lone "Generated 2" is not.
    private func notes(_ facts: [MetaRow], besides values: [String]) -> [MetaRow] {
        let extra = facts.filter { !values.contains($0.value) }
        return extra.count > 1 ? Array(extra.prefix(3)) : []
    }
}

private extension [MetaRow] {
    /// Under an answer in the title's place: not that fact again, nor the request ("Sum: 3 + 4 × 2").
    func beside(_ lead: String?, request: String) -> [MetaRow] {
        var rows = self
        if let i = rows.firstIndex(where: { $0.value == lead }) { rows.remove(at: i) }
        return rows.filter { !($0.style == .plain && $0.value.contains(" ") && SmartBox.repeats(title: $0.value, request: request)) }
    }
}

/// The one editor moves in here to show the document as it was pasted.
private struct OriginalSlot: View {
    var body: some View { Color.clear.anchorPreference(key: DocumentFrameKey.self, value: .bounds) { $0 } }
}

/// Long results in the shared result view, without the strip of trivia under formatted text.
private struct DocumentView: View {
    let model: SmartBoxModel
    let session: ToolSession
    let output: ToolOutput
    let isWide: Bool
    let width: CGFloat

    var body: some View {
        let content = Group {
            if model.canEditInPlace {
                CodeEditor(text: .constant(output.text), language: session.outputLanguage, annotations: output.annotations.filter { $0.target == .output },
                           config: config, controller: model.document) { range, new in
                    // What does not come from the keyboard: the Edit menu, a drop, dictation.
                    if model.editInPlace() { model.editorOnScreen?.insert(new, at: range) }
                }
            } else {
                OutputContent(payload: session.currentOutputPayload ?? output.payload, output: trimmed, session: session, config: config, column: width)
            }
        }
            .overlay(alignment: .top) { if case .text? = session.currentOutputPayload, ResultViewRegistry.builder(for: session.tool.id) == nil { CopiedText(text: session.outputText, config: config, isWide: isWide) } }
            // The text view keeps 5 points of its own to the left of the text; a column lines up without them.
            .padding(.leading, isWide || ResultViewRegistry.builder(for: session.tool.id) != nil ? 0 : -5)
            .padding(.horizontal, isWide && ResultViewRegistry.keepsMargins(session.tool.id) ? Space.xl : 0)
        if hasFacts {
            // Facts this answer cannot do without, and a text in the column it was asked in, stay in that column.
            TextWithFacts(PageColumn.besides(output), copy: model.copyValue) { content }.padding(.horizontal, isWide ? 0 : -Space.xl)
        } else {
            // The text view keeps 5 points of its own to the left of the text; a column lines up without them.
            content.padding(.leading, isWide || !isTextView ? 0 : -5)
                .padding(.horizontal, isWide && ResultViewRegistry.keepsMargins(session.tool.id) ? Space.xl : 0)
        }
    }

    private var isTextView: Bool {
        guard case .text = session.currentOutputPayload ?? output.payload else { return false }
        return ResultViewRegistry.builder(for: session.tool.id) == nil
    }

    private var hasFacts: Bool { PageColumn.isPair(session) }

    private var trimmed: ToolOutput {
        guard case .text = output.payload else { return output }
        var out = output
        out.metadata = []
        return out
    }

    private var config: EditorConfig {
        var c = EditorConfig.current
        // Line numbers help with code across a wide window; prose, and a short result in a column, read better without.
        if !isWide || session.outputLanguage == .plain {
            c.lineNumbers = false
            c.horizontalInset = isWide ? Space.xl - 5 : 0
        }
        // Lines picked out of a log have other numbers there than here.
        if session.outputLanguage == .log, session.outputText != session.inputText { c.lineNumbers = false; c.horizontalInset = isWide ? Space.xl - 5 : 0 }
        return hasFacts ? c.inPair : c
    }
}

/// The tint over a copied text, as tall as the text is or as far as it can be seen.
private struct CopiedText: View {
    let text: String
    let config: EditorConfig
    let isWide: Bool
    var body: some View {
        GeometryReader { geo in
            // The letters start here, and the tint a little before them.
            let left = config.horizontalInset + 5
            Color.clear
                .frame(width: max(geo.size.width - left - (isWide ? Space.xl : 0), 1),
                       height: min(SourceLayout.height(of: text, config: config, width: geo.size.width) - config.verticalInset * 2, geo.size.height - config.verticalInset - Space.sm))
                .tintedWhenCopied()
                .offset(x: left, y: config.verticalInset)
        }
        .allowsHitTesting(false)
    }
}

/// The shared filter line, folded away until ⌘/ or while it is filtering. It stays in the tree so that its own
/// shortcut can put the caret in it as it opens.
private struct FilterStrip: View {
    let model: SmartBoxModel
    let session: ToolSession
    let width: CGFloat
    var body: some View {
        let open = model.showsFilter || !session.option("query").stringValue.isEmpty
        QueryBar(session: session, column: width)
            .frame(height: open ? nil : 0, alignment: .top)
            .clipped()
            .opacity(open ? 1 : 0)
            .allowsHitTesting(open)
            .accessibilityHidden(!open)
            .animation(Motion.animation(), value: open)
    }
}

/// Under a pattern pasted by itself: a line of text to try it on.
private struct TryStrip: View {
    @Bindable var session: ToolSession
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "text.cursor").foregroundStyle(Palette.subtle).accessibilityHidden(true)
            TextField("", text: $session.inputText)
                .textFieldStyle(.plain)
                .placeholder("Type or paste a text to try it on", isShown: session.inputText.isEmpty)
                .font(.system(.callout, design: .monospaced))
                .autocorrectionDisabled()
                .focused($focused)
                .onExitCommand { if session.inputText.isEmpty { focused = false } else { session.inputText = "" } }
                .accessibilityLabel("Text to try the pattern on")
            if !session.inputText.isEmpty, session.error == nil, let matches = session.output?.metadata.first(where: { $0.label == "Matches" }) {
                Text(matches.value == "1" ? "1 match" : "\(matches.value) matches").font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .padding(.horizontal, Space.md).padding(.vertical, Space.sm)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .tabStop("try", order: 10, label: "Text to try it on") { focused = true }
    }
}

/// A request for a tool that needs its own screen.
private struct OpenToolInvitation: View {
    let action: SmartBox.Action
    let open: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text(action.awaitsTwoTexts ? "Paste one text and then the other. The differences are marked side by side." : action.tool.summary).foregroundStyle(Palette.subtle).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Space.md) {
                Button("Open \(action.tool.name)", action: open)
                    .buttonStyle(MainButtonStyle())
                Keycap("↩")
                if action.awaitsTwoTexts {
                    HStack(spacing: Space.sm) {
                        Keycap("⌘V")
                        Text("Paste the first text").font(.callout).foregroundStyle(.secondary)
                    }
                    .padding(.leading, Space.md)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(.top, Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
