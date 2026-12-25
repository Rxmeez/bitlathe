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
        if shown.action.opensTool {
            OpenToolInvitation(action: shown.action) { model.openTool() }.frame(width: width, alignment: .leading)
        } else if let error = model.mistake {
            VStack(spacing: 0) {
                MistakeNote(error: error, onJump: jumpToError) { shown.session?.setOption($0.option, $0.value) }
                    .frame(width: width)
                    .padding(.bottom, Space.md)
                if model.showsInPlace { OriginalSlot() }
            }
        } else if model.showsInPlace, model.isEditingSource {
            OriginalSlot()
        } else if let session = shown.result, let output = session.output, shown.error == nil || model.isTypingNow {
            VStack(spacing: 0) {
                let warnings = output.warnings.filter { !$0.hasPrefix("Repaired: ") }      // the header says this one
                if !warnings.isEmpty { WarningNote(messages: warnings).frame(width: width).padding(.bottom, Space.md) }
                switch AnswerShape.of(output, tool: session.tool, facet: session.selectedFacet, wants: shown.action.answerFact) {
                case .values(let values):
                    ValuesView(model: model, values: values, facts: output.metadata, tool: session.tool).frame(width: width)
                case .facts(let headline):
                    FactsView(model: model, headline: headline, rows: output.metadata, width: width)
                case .pairs(let rows):
                    FactsView(model: model, headline: nil, rows: rows, width: width)
                case .document:
                    DocumentView(model: model, session: session, output: output, isWide: isWide)
                        .frame(maxWidth: isWide ? .infinity : width)
                        // Already in place behind the formatted text, so ⌘E swaps one for the other without a move.
                        .background { if model.showsInPlace { OriginalSlot() } }
                }
                if QueryBar.applies(to: session.tool) { FilterStrip(model: model, session: session) }
            }
            // The last good answer waits, stepped back, while the text is halfway to the next one.
            .opacity(shown.error == nil ? 1 : SmartMetrics.steppedBack)
        } else if shown.error != nil {
            Color.clear
        } else if let session = shown.result, session.isRunning || session.runCount == 0 {
            ProgressView().controlSize(.small).padding(.top, Space.xxl)
        } else {
            Text("Nothing came out of this").foregroundStyle(Palette.subtle).padding(.top, Space.xxl)
        }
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
        let content = OutputContent(payload: session.currentOutputPayload ?? output.payload, output: trimmed, session: session, config: config)
            // The text view keeps 5 points of its own to the left of the text; a column lines up without them.
            .padding(.leading, isWide ? 0 : -5)
        if hasFacts {
            // A text and what there is to know about it (a decoded JWT), side by side when there is room.
            GeometryReader { geo in
                let isRoomy = geo.size.width >= SmartMetrics.columnWidth
                let side = isRoomy ? min(geo.size.width * 0.46, SmartMetrics.columnWidth * 0.75) : geo.size.width
                let layout = isRoomy ? AnyLayout(HStackLayout(alignment: .top, spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    content
                    FactsView(model: model, headline: nil, rows: output.metadata, width: max(side - Space.xl * 2, 1), labelWidth: SmartMetrics.factLabelWidth * 0.75)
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

// MARK: - Notes

/// What is wrong with the data, where, and the way to mend it.
private struct MistakeNote: View {
    let error: ToolError
    let onJump: () -> Void
    let onFix: (ToolError.Fix) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.md) {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Palette.danger).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(error.message).textSelection(.enabled)
                if let hint = error.hint { Text(hint).font(.callout).foregroundStyle(.secondary) }
            }
            Spacer(minLength: Space.md)
            if let location = error.location {
                Button(error.line.map { "Show line \($0)" } ?? "Show \(location)", action: onJump).buttonStyle(.link).font(.callout).help("Put the caret on the mistake")
            }
            if let fix = error.fix { Button(fix.label) { onFix(fix) }.help(error.hint ?? fix.label) }
        }
        .padding(Space.md)
        .background(Palette.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Mistake: \(error.description)")
    }
}

private struct WarningNote: View {
    let messages: [String]
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.md) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.warning).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.xs) {
                ForEach(Array(messages.prefix(4).enumerated()), id: \.offset) { Text($0.element).font(.callout) }
                if messages.count > 4 { Text("And \(messages.count - 4) more").font(.callout).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
        }
        .padding(Space.md)
        .background(Palette.warning.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))
    }
}

/// A request for a tool that needs its own screen (comparing two texts).
private struct OpenToolInvitation: View {
    let action: SmartBox.Action
    let open: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            if action.secondaryInput == nil { Text(action.tool.summary).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: Space.md) {
                Button(action.secondaryInput == nil ? "Open \(action.tool.name)" : "Show the comparison", action: open)
                    .buttonStyle(.borderedProminent).tint(Palette.accent).controlSize(.large)
                Keycap("↩")
            }
        }
        .padding(.top, Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
