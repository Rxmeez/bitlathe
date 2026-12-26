import SwiftUI
import BitlatheCore

/// What VoiceOver says of an answer that appears by itself: its name and how it begins. The rest is there to be read.
@MainActor
public enum Spoken {
    static let lineLimit = 120

    public static func answer(_ title: String, _ session: ToolSession?, error: ToolError? = nil) -> String {
        if let error = error ?? session?.mistake { return "\(title). \(error.message)" }
        // Not read out to the room: that it is one is enough, and it is there to be read.
        if let session, session.tool.historyEnabledByDefault == false || SmartBox.looksSecret(session.inputText) || SmartBox.looksSecret(session.outputText) {
            return "\(title). Contains a secret"
        }
        // A password just made is nobody else's to hear.
        if session?.tool.id == "random.string" { return title }
        let text = session?.copyPayload?.text?.tellingLine ?? ""
        let fact = session?.output?.metadata.first { !$0.isHeading }.map { "\($0.label): \($0.value)" } ?? ""
        let line = text.isEmpty ? fact : text
        guard !line.isEmpty, line != title else { return title }
        return "\(title). \(line.count > lineLimit ? line.prefix(lineLimit) + "…" : line)"
    }
}

/// Says `text` once `moment` has stopped changing: an answer that follows the typing is said when the typing pauses, not
/// at each key, and not again while it stays the same.
private struct Announcing<Moment: Equatable>: ViewModifier {
    let moment: Moment
    let text: () -> String?
    @State private var last: String?

    func body(content: Content) -> some View {
        content.task(id: moment) {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            let now = text()
            if let now, now != last { Announcement.post(now) }
            last = now
        }
    }
}

public extension View {
    func announces<Moment: Equatable>(at moment: Moment, _ text: @escaping () -> String?) -> some View {
        modifier(Announcing(moment: moment, text: text))
    }
}
