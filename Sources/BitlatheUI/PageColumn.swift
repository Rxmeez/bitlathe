import SwiftUI
import BitlatheCore

/// The width everything on a screen lines up with, at home and in a tool.
@MainActor
public enum PageColumn {
    /// In a big window the column takes this share of it, up to a limit, so it does not look lost there.
    private static let share: CGFloat = 0.62
    private static let limit: CGFloat = 1080
    /// A document with no more than this is read like any other answer, in the column. Past it, it is scrolled, and gets
    /// the whole window.
    public static let shortDocument = (lines: 40, width: 100)

    /// Answers you read rather than scroll (values, facts, choices) sit in a centred column, so a big window does not
    /// strand the title at one edge and Copy at the other.
    /// `isPair`: a text and its facts, which side by side are wider than one thing and not as wide as the window.
    public static func width(available: CGFloat, isWide: Bool, isPair: Bool = false) -> CGFloat {
        let full = max(available - Space.xl * 2, 1)
        return isPair ? min(full, Layout.pairWidth) : isWide ? full : min(full, min(max(Layout.readable, available * share), limit))
    }

    /// Whether a result is better read across the whole window: a long or wide document, a drawing, a table of facts
    /// beside a text.
    public static func wantsWindow(_ session: ToolSession, source: String) -> Bool {
        guard session.error == nil, let output = session.output else { return isLong(source, tooWide: nil) }
        // A table is as wide as its text; a page of prose reads best in the column, however long it is.
        if session.tool.id == "csv.viewer" { return isLong(source, tooWide: shortDocument.width) }
        if session.tool.id == "markdown.preview" { return false }
        // Names and values keep to the column. The text they come from says what its other forms (an .env file as JSON) need.
        if case .none = output.payload { return isLong(source, tooWide: shortDocument.width) }
        guard case .text(let text) = output.payload, ResultViewRegistry.builder(for: session.tool.id) == nil, MetadataStrip.fits(output.metadata) else { return true }
        return isLong(text, tooWide: shortDocument.width)
    }

    /// Whether the result is a text with a table of facts beside it (a decoded token).
    public static func isPair(_ session: ToolSession) -> Bool {
        guard session.error == nil, let output = session.output, case .text = output.payload, session.selectedFacet == nil else { return false }
        return ResultViewRegistry.builder(for: session.tool.id) == nil && (!MetadataStrip.fits(besides(output)) || session.tool.id == "http.reference" && !output.text.isEmpty && output.metadata.first?.label == "Status")
    }

    /// The facts that do not say the whole text again, as the explanation of a pattern does.
    public static func besides(_ output: ToolOutput) -> [MetaRow] { output.metadata.filter { $0.value != output.text } }

    /// The same for a tool's own screen, where some results are values or an image rather than a document.
    static func isWide(_ session: ToolSession) -> Bool {
        guard session.error == nil, let output = session.output else { return session.layout == .document && isLong(session.inputText, tooWide: nil) }
        return switch ResultForm.of(output, payload: session.currentOutputPayload ?? output.payload, session: session) {
        case .custom: true
        case .text, .textAndFacts: wantsWindow(session, source: session.inputText)
        default: false
        }
    }

    /// Looks no further than it has to: the text may be megabytes.
    static func isLong(_ text: String, tooWide: Int?) -> Bool {
        var lines = 1, column = 0
        for byte in text.utf8 {
            if byte == 10 { lines += 1; column = 0 } else { column += 1 }
            if lines > shortDocument.lines || column > tooWide ?? .max { return true }
        }
        return false
    }
}
