import SwiftUI
import AppKit
import BitlatheUI

/// Sizes that only the Smart Box uses. Spacing, corners and colours come from the shared tokens.
enum SmartMetrics {
    static let maxActionsWithShortcuts = 6
    /// Answers you read rather than scroll (values, facts, choices) sit in a centred column, so a big window does not
    /// strand the title at one edge and Copy at the other.
    static let columnWidth = Layout.readable
    /// In a big window the column takes this share of it, up to a limit, so it does not look lost there.
    static let columnShare: CGFloat = 0.62
    static let columnLimit: CGFloat = 1080
    /// A document with no more than this is read like any other answer, in the column. Past it, it is scrolled, and gets
    /// the whole window.
    static let shortDocument = (lines: 40, width: 100)
    static let fieldHeight: CGFloat = 48
    static let headerHeight: CGFloat = 56
    static let footerHeight: CGFloat = 40
    static let choiceHeight: CGFloat = 52
    static let steppedBack = 0.45
    static let completionHeight: CGFloat = 40
    static let iconButton = Layout.iconButton
    /// An edited source grows with its text up to this share of the window; the answer keeps the rest.
    static let maxSourceShare: CGFloat = 0.4
    static let requestFontSize: CGFloat = 17
    static let landingTime: Duration = .milliseconds(200)
    /// After this long without a key, half-typed text is taken as it stands and what is wrong with it is said.
    static let typingPause: Duration = .milliseconds(1500)
}

/// A key combination, drawn small and quiet.
struct Keycap: View {
    let keys: String
    init(_ keys: String) { self.keys = keys }
    var body: some View {
        Text(keys)
            .font(.caption.monospacedDigit())
            .foregroundStyle(Palette.subtle)
            .accessibilityHidden(true)
    }
}

/// A borderless symbol with a tone behind it on hover: secondary actions must be findable, not loud.
struct QuietIconButton: View {
    let title: String
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    init(_ title: String, symbol: String, help: String? = nil, action: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.help = help ?? title; self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .foregroundStyle(hovering ? .primary : .secondary)
                .frame(width: SmartMetrics.iconButton, height: SmartMetrics.iconButton)
                .background(hovering ? Palette.raised : .clear, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(title)
    }
}
