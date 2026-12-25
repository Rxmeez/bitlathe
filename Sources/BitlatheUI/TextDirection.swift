import SwiftUI
import BitlatheCore

/// Which way round a two-way tool goes, worked out from text that arrives whole: Base64 pasted into the Base64 tool is
/// there to be decoded, not to be encoded again.
public struct TextDirection: Equatable, Sendable {
    /// What was recognised, as in "Base64 text".
    public let reason: String
    public let options: OptionValues

    /// The way `text` asks for when that is not the way the tool is set. Nil when it is, or when nobody can tell.
    public static func other(for text: String, tool: AnyTool, options: OptionValues) -> TextDirection? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let wanted = PaneLabels(tool: tool, options: options).reversal?["mode"] else { return nil }
        // The tool has been chosen already, so less has to speak for its format than when any tool could be meant.
        if let score = tool.detect(text), score.confidence >= 0.45, score.options["mode"] == wanted {
            return TextDirection(reason: score.reason, options: score.options)
        }
        switch (tool.id, wanted.stringValue) {
        case ("binary.decode", "encode") where isJSON(text): return TextDirection(reason: "JSON", options: ["mode": wanted])
        case ("string.escape", "unescape") where text.wholeMatch(of: /(?s)"(?:[^"\\\n]|\\.)*\\(?:[^"\\\n]|\\.)*"/) != nil:
            return TextDirection(reason: "Escaped string", options: ["mode": wanted])
        default: return nil
        }
    }

    /// Whether text came in one go, by paste, drop or file, rather than letter by letter.
    static func isWhole(_ new: String, after old: String) -> Bool {
        old.isEmpty ? new.count > 1 : new.count > 1 && new.first != old.first && new.last != old.last
    }

    private static func isJSON(_ text: String) -> Bool {
        guard let first = text.first, first == "{" || first == "[", let data = text.data(using: .utf8) else { return false }
        return (try? JSONSerialization.jsonObject(with: data)) != nil
    }
}

/// Says that a tool turned round by itself, and turns it back.
struct DirectionNote: View {
    @Bindable var session: ToolSession

    var body: some View {
        if let turned = session.turned {
            HStack(spacing: Space.sm) {
                Image(systemName: "arrow.left.arrow.right").foregroundStyle(Palette.accent).accessibilityHidden(true)
                Text("\(turned.reason) recognised. Switched to \(title(session.option("mode")).lowercased()).")
                Button("\(title(turned.before["mode"] ?? .string(""))) instead") { session.turnBack() }.buttonStyle(.link)
                Spacer(minLength: 0)
            }
            .font(.callout)
            .padding(.horizontal, Space.lg)
            .padding(.bottom, Space.sm)
            .accessibilityElement(children: .contain)
            .transition(.opacity)
        }
    }

    private func title(_ mode: OptionValue) -> String {
        guard let field = session.tool.optionFields.first(where: { $0.key == "mode" }), case .segmented(let choices) = field.kind else { return mode.stringValue }
        return choices.first { $0.value == mode.stringValue }?.label ?? mode.stringValue
    }
}
