import SwiftUI
import AppKit
import BitlatheCore
import BitlatheUI

/// How the source is drawn in the current state: a request is one prominent line, data is a recessed strip that opens
/// when it is edited, and a document that is formatted in place takes the body when its original is asked for.
@MainActor
struct SourceLayout {
    let isOneLine: Bool
    /// The first line with its secret hidden, where the folded strip would show one. Opening the strip shows the text itself.
    let masked: String?
    let isExpanded: Bool
    /// The body is the text's: it shows there, or waits behind the document made from it, set in the same way.
    let isDocument: Bool
    let isVisible: Bool
    /// More text than the open strip can show at once in a window of the usual size.
    private let isLong: Bool
    /// A document that has the whole window, rather than the column.
    let isWide: Bool

    init(model: SmartBoxModel) {
        // Something typed stays a prominent line while it wraps; a long token that was pasted folds away.
        masked = model.maskedFirstLine
        isOneLine = masked == nil && model.text.utf8.count <= (model.isTyped ? 400 : 90) && !model.text.utf8.contains(10)
        isExpanded = model.isEditingSource
        isLong = model.text.utf8.count > 800 || model.text.utf8.lazy.filter { $0 == 10 }.count > 8
        isDocument = model.screen == .answer && model.showsInPlace
        isWide = AnswerColumn.isWide(model)
        isVisible = (!isDocument || model.showsText) && (masked == nil || model.isEditingSource)
    }

    var config: EditorConfig {
        var c = EditorConfig.current
        if isDocument {
            // As the formatted text beside it is set, so that ⌘E swaps the two without a shift.
            if !isWide { c.lineNumbers = false; c.horizontalInset = 0 }
            return c
        }
        // A plain field, not a code editor: no gutter, no band on the current line.
        c.lineNumbers = false
        c.highlightCurrentLine = false
        c.wrap = true
        c.horizontalInset = Space.md
        // It lies on the field the screen draws. The bar would flash by as the field moves and grows, so only where a
        // long text is open to be scrolled.
        c.isTransparent = true
        c.showsScroller = isExpanded && isLong
        c.staysAtTop = isFolded
        if isOneLine { c.fontSize = max(SmartMetrics.requestFontSize, c.fontSize) }
        return c
    }

    /// The editor's frame for a line of text that should sit in `text`.
    func frame(aroundText text: CGRect) -> CGRect {
        let config = self.config
        var frame = CGRect(x: text.minX, y: text.midY, width: text.width, height: 0)
            .insetBy(dx: -(config.horizontalInset + 5), dy: -(config.lineHeight / 2 + config.verticalInset))
        // Of a text with more lines, the room below would show the top of the second.
        if !isOneLine { frame.size.height -= config.verticalInset }
        return frame
    }

    var isFolded: Bool { !isOneLine && !isExpanded }

    /// Height of the text itself, as laid out: a line for folded data, otherwise what it needs up to a limit.
    func height(of text: String, width: CGFloat, limit: CGFloat) -> CGFloat {
        let config = self.config
        let line = config.lineHeight
        let inset = config.verticalInset * 2
        // Exactly the first line: the space under it would show the top of the second.
        if isFolded { return line + config.verticalInset }
        // The editor sets its lines further apart than the font alone would.
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = line
        paragraph.maximumLineHeight = line
        // Enough of a long text to know it reaches the limit.
        let sample = String(text.prefix(8000)) as NSString
        let bounds = sample.boundingRect(with: CGSize(width: max(width - (config.horizontalInset + 5) * 2, 80), height: .greatestFiniteMagnitude),
                                         options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: config.font, .paragraphStyle: paragraph])
        let lines = max(1, (bounds.height / line).rounded(.up)) + (text.hasSuffix("\n") ? 1 : 0)
        return min(max(lines * line + inset, line + inset), max(limit, line + inset))
    }
}

/// The strip at the top that shows the source: the field from the home screen, risen to make room for the answer.
struct SourceSlot: View {
    let model: SmartBoxModel
    let available: CGSize

    var body: some View {
        let layout = SourceLayout(model: model)
        let isLong = !layout.isOneLine
        HStack(alignment: isLong && layout.isExpanded ? .top : .center, spacing: Space.sm) {
            GeometryReader { geo in
                let height = layout.height(of: model.text, width: geo.size.width, limit: available.height * SmartMetrics.maxSourceShare)
                Color.clear
                    .frame(height: height)
                    .anchorPreference(key: HomeFieldFrameKey.self, value: .bounds) { $0 }
                    .padding(.bottom, layout.isFolded ? Space.sm : 0)
                    .frame(maxHeight: .infinity)
                    .overlay(alignment: .leading) {
                        if layout.isFolded, let masked = layout.masked {
                            Text(masked).font(Font(layout.config.font as CTFont)).lineLimit(1)
                                .padding(.leading, layout.config.horizontalInset + 5)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                                .onTapGesture { model.editSource() }
                                .accessibilityLabel("Source, with its secrets hidden")
                        }
                    }
            }
            if isLong {
                SourceToggle(size: SourceToggle.size(of: model.text), isOpen: model.isEditingSource) { model.toggleSource() }
                    .padding(.top, model.isEditingSource ? Space.sm : 0)
            }
        }
        .padding(.trailing, isLong ? Space.sm : 0)
        .frame(height: slotHeight(layout))
        .anchorPreference(key: SourceFieldKey.self, value: .bounds) { $0 }
        .frame(maxWidth: AnswerColumn.width(model: model, available: available.width))
        .padding(.top, Space.md)
        .frame(maxWidth: .infinity)
    }

    private func slotHeight(_ layout: SourceLayout) -> CGFloat {
        let width = AnswerColumn.width(model: model, available: available.width)
        let text = layout.height(of: model.text, width: width, limit: available.height * SmartMetrics.maxSourceShare)
        return max(SmartMetrics.fieldHeight, text + Space.xs * 2)
    }
}

/// The width everything on the screen lines up with.
@MainActor
enum AnswerColumn {
    static func width(model: SmartBoxModel, available: CGFloat) -> CGFloat {
        let isWide = isWide(model)
        return PageColumn.width(available: available, isWide: isWide, isPair: isWide && model.shown?.result.map(PageColumn.isPair) == true)
    }

    /// Pasted data whose answer is a long document gets the whole window. A typed request keeps the column it was typed in,
    /// whatever its answer is, so the line being typed never slides sideways.
    static func isWide(_ model: SmartBoxModel) -> Bool {
        guard model.screen == .answer, !model.isTyped, model.analysis?.kind != .command, let shown = model.shown else { return false }
        guard let result = shown.result, let output = result.output else { return model.showsInPlace && model.needsWindow }
        return AnswerShape.of(output, tool: result.tool, input: result.inputText, facet: result.selectedFacet) == .document && model.needsWindow
    }
}
