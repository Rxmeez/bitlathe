import SwiftUI
import BitlatheCore
import BitlatheUI

/// We know what it is: the source on top, one line saying what happened, the answer, and other things to do with it.
struct AnswerView: View {
    let model: SmartBoxModel
    let available: CGSize
    let jumpToError: () -> Void

    var body: some View {
        if let shown = model.shown {
            let width = AnswerColumn.width(model: model, available: available.width)
            VStack(spacing: 0) {
                if !model.showsInPlace { SourceSlot(model: model, available: available) }
                AnswerHeader(model: model, shown: shown)
                    .frame(width: width, height: SmartMetrics.headerHeight)
                    .padding(.top, model.showsInPlace ? Space.xs : Space.sm)
                AnswerBody(model: model, shown: shown, width: width, isWide: AnswerColumn.isWide(model), jumpToError: jumpToError)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .overlay(alignment: .top) { CopyFlash(model: model) }
                AnswerFooter(model: model, shown: shown)
                    .frame(width: width, height: SmartMetrics.footerHeight)
            }
        }
    }
}

private struct AnswerBody: View {
    let model: SmartBoxModel
    let shown: SmartBoxModel.Shown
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
                if let session = shown.result, QueryBar.applies(to: session.tool) { FilterStrip(model: model, session: session) }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        let mistake = model.mistake
        if let mistake, !model.showsEdited { note(mistake).padding(.bottom, Space.md) }
        if mistake == nil, !model.showsEdited, let changes = shown.result?.output?.repairs { WarningNote([changes]).frame(width: width).padding(.bottom, Space.md) }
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
                    AnswerRows(values.count > 1 ? values.map { MetaRow("", $0, style: .mono) } : [], headline: values.count == 1 ? values[0] : nil,
                               notes: notes(output.metadata, besides: values), column: width, copy: model.copyValue)
                case .facts(let headline, let rows, let more):
                    AnswerRows(rows, more: more, headline: headline, column: width, copy: model.copyValue)
                case .pairs(let rows):
                    AnswerRows(rows, column: width, copy: model.copyValue)
                case .document:
                    DocumentView(model: model, session: session, output: output, isWide: isWide)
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

/// The one editor moves in here to show the document as it was pasted.
private struct OriginalSlot: View {
    var body: some View { Color.clear.anchorPreference(key: HomeFieldFrameKey.self, value: .bounds) { $0 } }
}

/// Long results in the shared result view, without the strip of trivia under formatted text.
private struct DocumentView: View {
    let model: SmartBoxModel
    let session: ToolSession
    let output: ToolOutput
    let isWide: Bool

    var body: some View {
        let content = Group {
            if model.canEditInPlace {
                CodeEditor(text: .constant(output.text), language: session.outputLanguage, annotations: output.annotations.filter { $0.target == .output },
                           config: config, controller: model.document) { range, new in
                    // What does not come from the keyboard: the Edit menu, a drop, dictation.
                    if model.editInPlace() { model.editorOnScreen?.insert(new, at: range) }
                }
            } else {
                OutputContent(payload: session.currentOutputPayload ?? output.payload, output: trimmed, session: session, config: config)
            }
        }
            // The text view keeps 5 points of its own to the left of the text; a column lines up without them.
            .padding(.leading, isWide || ResultViewRegistry.builder(for: session.tool.id) != nil ? 0 : -5)
            .padding(.horizontal, isWide && ResultViewRegistry.keepsMargins(session.tool.id) ? Space.xl : 0)
        if hasFacts {
            // A text and what there is to know about it (a decoded JWT), side by side when there is room.
            GeometryReader { geo in
                let isRoomy = geo.size.width >= SmartMetrics.columnWidth
                let side = isRoomy ? min(geo.size.width * 0.46, SmartMetrics.columnWidth * 0.75) : geo.size.width
                let layout = isRoomy ? AnyLayout(HStackLayout(alignment: .top, spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    content
                    AnswerRows(output.metadata, column: max(side - Space.xl * 2, 1), copy: model.copyValue)
                        .frame(width: side, height: isRoomy ? nil : geo.size.height * 0.45)
                }
            }
        } else {
            content
        }
    }

    private var hasFacts: Bool {
        guard case .text = output.payload, session.selectedFacet == nil, ResultViewRegistry.builder(for: session.tool.id) == nil else { return false }
        return !MetadataStrip.fits(output.metadata)
    }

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
        return c
    }
}

/// The shared filter line, folded away until ⌘/ or while it is filtering. It stays in the tree so that its own
/// shortcut can put the caret in it as it opens.
private struct FilterStrip: View {
    let model: SmartBoxModel
    let session: ToolSession
    var body: some View {
        let open = model.showsFilter || !session.option("query").stringValue.isEmpty
        QueryBar(session: session)
            .frame(height: open ? nil : 0, alignment: .top)
            .clipped()
            .opacity(open ? 1 : 0)
            .allowsHitTesting(open)
            .accessibilityHidden(!open)
            .animation(Motion.animation(), value: open)
    }
}

/// A breath of the accent colour over the answer when it is copied, so the eye sees what went.
private struct CopyFlash: View {
    let model: SmartBoxModel
    @State private var strength = 0.0
    var body: some View {
        Palette.accent.opacity(strength)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: model.copiedRow) { _, row in
                guard row == SmartBoxModel.wholeAnswer, Motion.animation() != nil else { return }
                strength = 0.09
                withAnimation(.easeOut(duration: Motion.normal * 2)) { strength = 0 }
            }
    }
}

/// A request for a tool that needs its own screen.
private struct OpenToolInvitation: View {
    let action: SmartBox.Action
    let open: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text(action.awaitsTwoTexts ? "Paste one text and then the other. The differences are marked side by side." : action.tool.summary).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Space.md) {
                Button("Open \(action.tool.name)", action: open)
                    .buttonStyle(.borderedProminent).tint(Palette.accent).controlSize(.large)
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
