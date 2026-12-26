import AppKit
import BitlatheCore
import BitlatheUI
import QuartzCore

/// Changes the look of every window at once, softly.
@MainActor
enum ThemeSwitch {
    /// Everything on screen melts from what it was into what it becomes. No view moves: only colours differ.
    static func change(_ change: () -> Void) {
        let settings = Settings.shared
        let before = (settings.shownTheme, settings.shownAppearance)
        change()
        guard before != (settings.shownTheme, settings.shownAppearance) else { return }
        if Motion.animation() != nil {
            for window in NSApp.windows where window.isVisible {
                let melt = CATransition()
                melt.type = .fade
                melt.duration = Motion.normal
                melt.timingFunction = CAMediaTimingFunction(name: .easeOut)
                (window.contentView?.superview ?? window.contentView)?.layer?.add(melt, forKey: "theme")
            }
        }
        AppearanceController.apply(settings.shownAppearance)
    }

    static func choose(theme id: String) {
        change { Settings.shared.theme = id; Settings.shared.triedTheme = nil; Settings.shared.triedAppearance = nil }
    }
    static func choose(_ appearance: AppearanceMode) {
        change { Settings.shared.appearance = appearance; Settings.shared.triedTheme = nil; Settings.shared.triedAppearance = nil }
    }

    /// Shows one without choosing it. Nil for both puts back what was chosen.
    static func show(theme id: String? = nil, appearance: AppearanceMode? = nil) {
        change { Settings.shared.triedTheme = id; Settings.shared.triedAppearance = appearance }
    }
}
