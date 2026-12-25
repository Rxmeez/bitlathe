import SwiftUI
import AppKit
import BitlatheUI

/// Sizes that only the Smart Box uses. Spacing, corners and colours come from the shared tokens.
enum SmartMetrics {
    static let maxActionsWithShortcuts = 6
    static let columnWidth = Layout.readable
    static let fieldHeight = Layout.fieldHeight
    static let headerHeight = Layout.titleHeight
    static let footerHeight: CGFloat = 40
    static let choiceHeight: CGFloat = 52
    static let steppedBack = 0.45
    static let completionHeight: CGFloat = 40
    static let iconButton = Layout.iconButton
    /// An edited source grows with its text up to this share of the window; the answer keeps the rest.
    static let maxSourceShare = Layout.sourceShare
    static let requestFontSize = Layout.lineFontSize
    static let landingTime: Duration = .milliseconds(200)
    /// After this long without a key, half-typed text is taken as it stands and what is wrong with it is said.
    static let typingPause: Duration = .milliseconds(1500)
}
