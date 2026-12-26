import SwiftUI
import BitlatheCore

/// Design tokens — see Docs/DesignSystem.md. Never use raw numbers in views.
public enum Space {
    public static let xxs: CGFloat = 2
    public static let xs: CGFloat = 4
    public static let sm: CGFloat = 8
    public static let md: CGFloat = 12
    public static let lg: CGFloat = 16
    public static let xl: CGFloat = 24
    public static let xxl: CGFloat = 32
    public static let xxxl: CGFloat = 48
}

public enum Radius {
    public static let small: CGFloat = 6
    public static let medium: CGFloat = 10
    public static let large: CGFloat = 14
    public static let panel: CGFloat = 18
}

public enum Layout {
    public static let headerHeight: CGFloat = 48
    public static let optionBarHeight: CGFloat = 36
    public static let statusHeight: CGFloat = 24
    public static let sidebarMin: CGFloat = 220
    public static let sidebarIdeal: CGFloat = 250
    public static let sidebarMax: CGFloat = 320
    public static let inspectorMin: CGFloat = 260
    public static let inspectorIdeal: CGFloat = 300
    public static let inspectorMax: CGFloat = 380
    /// What a tool needs for its title, Copy and a few words of its options. With less than this beside it, the inspector
    /// is put away until there is room.
    public static let workMin: CGFloat = 480
    public static let minWindow = CGSize(width: 900, height: 600)
    /// A header over a comparison.
    public static let cardHeader: CGFloat = 44
    /// The field a source stands in while it is one line, or folded to one.
    public static let fieldHeight: CGFloat = 48
    /// The row that says what an answer is, with Copy at its end.
    public static let titleHeight: CGFloat = 56
    /// An open source grows with its text up to this share of the window; the answer keeps the rest.
    public static let sourceShare: CGFloat = 0.4
    /// A line of text that is the whole source is set larger than code.
    public static let lineFontSize: CGFloat = 17
    /// The controls of a list of options, all as wide.
    public static let optionControl: CGFloat = 148
    /// Facts and rows stop growing here, so a value never drifts away from its label in a big window.
    public static let readable: CGFloat = 860
    public static let optionsColumn: CGFloat = 288
    /// Two things side by side (a text and its facts, options and their result) drift apart when a page is wider.
    public static let pairWidth: CGFloat = 1120
    /// The ring around the control that has the keyboard.
    public static let focusRing: CGFloat = 2
    /// Buttons that a screen is about: Copy, Paste.
    public static let mainButton: CGFloat = 32
    /// The column of names beside a list of facts: the same in every list, so that values stand in one line all over the app.
    public static let factLabel: CGFloat = 168
    /// The space a borderless symbol takes and answers clicks in.
    public static let iconButton: CGFloat = 28
    /// The sample beside a colour that is the answer.
    public static let swatch: CGFloat = 56
    /// The most a QR code, a barcode or an SVG takes, each way.
    public static let drawing: CGFloat = 280
}

public enum Motion {
    /// What goes, before anything else takes its place. Two texts are never on top of each other.
    public static let leave: Double = 0.06
    public static let fast: Double = 0.12
    /// A tool's options, on the way in and out.
    public static let options: Double = 0.16
    public static let normal: Double = 0.2
    /// The field, from the middle of the home page to the top of an answer.
    public static let travel: Double = 0.22

    /// Nil when the person wants less motion: then everything changes at once.
    @MainActor
    public static func animation(_ duration: Double = fast, after delay: Double = 0) -> Animation? {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || Settings.shared.reduceMotionOverride { return nil }
        return .easeOut(duration: duration).delay(delay)
    }

    /// One thing in the place of another: the old goes, and then the new comes.
    @MainActor
    public static var arrive: Animation? { animation(fast, after: leave) }

    /// `after`: longer where something else has to pass first, and nothing where there was nothing to go.
    @MainActor
    public static func swap(after delay: Double = leave) -> AnyTransition {
        guard let out = animation(leave), let into = animation(fast, after: delay) else { return .identity }
        return .asymmetric(insertion: .opacity.animation(into), removal: .opacity.animation(out))
    }
}

public enum Typography {
    public static let title: Font = .title2.weight(.semibold)
    public static let headline: Font = .headline
    public static let body: Font = .body
    public static let caption: Font = .caption
    public static let captionMono: Font = .system(size: 11, design: .monospaced)
    /// The question a sheet or popover asks.
    public static let resultTitle: Font = .title3.weight(.semibold)
    /// Short answers, as large as lets the longest stay on one line of `width`: one stands out more than a few do.
    /// Longer ones wrap. Many of them are a list to look through, in the code face when they are long.
    @MainActor
    public static func values(longest: Int, count: Int, width: CGFloat, inWords: Bool = false) -> Font {
        let sizes: [CGFloat] = count <= 1 ? [28, 22, 18, 15] : count <= 8 ? [22, 18, 15] : [15]
        let advance = inWords ? 0.5 : 0.62      // a letter's width for each point of its size, with a little to spare
        let fitting = sizes.first { CGFloat(Double(longest) * advance) * $0 <= width }
        guard let size = fitting ?? (count <= 8 ? 15 : nil) else { return mono }
        return .system(size: size, design: inWords ? .default : .monospaced)
    }

    /// The size of an answer that stands in the title's place, or nil when it is too long to.
    public static func leadSize(of text: String, width: CGFloat, inWords: Bool) -> CGFloat? {
        guard !text.contains(where: \.isNewline) else { return nil }
        return [34, 28, 22].first { CGFloat(Double(text.count) * (inWords ? 0.5 : 0.62)) * $0 <= width }
    }

    @MainActor
    public static var mono: Font {
        .system(size: Settings.shared.effectiveMonoSize, design: .monospaced)
    }
    @MainActor
    public static var monoSmall: Font {
        .system(size: max(9, Settings.shared.effectiveMonoSize - 2), design: .monospaced)
    }
    @MainActor
    public static var nsMono: NSFont {
        let s = Settings.shared
        return NSFont(name: s.editorFontName, size: s.effectiveMonoSize) ?? .monospacedSystemFont(ofSize: s.effectiveMonoSize, weight: .regular)
    }
}

/// Bitlathe's own colours, for the theme of that name. Views use `Palette`, which asks the theme on screen.
enum StandardPalette {
    public static let appAccentLight = Color(red: 0.24, green: 0.48, blue: 1.0)
    public static let appAccentDark = Color(red: 0.36, green: 0.58, blue: 1.0)
    // Status colours are tuned so text in them reaches WCAG AA (>= 4.5:1) on chrome and on their own 14% tint,
    // in light and dark (system green/orange are only ~2.1:1 on white).
    // With Increase Contrast they reach 7:1.
    public static let success = adaptive(light: (0.04, 0.42, 0.16), dark: (0.30, 0.85, 0.45), contrast: ((0.0, 0.30, 0.10), (0.50, 0.95, 0.62)))
    public static let warning = adaptive(light: (0.60, 0.28, 0.0), dark: (1.0, 0.65, 0.25), contrast: ((0.44, 0.19, 0.0), (1.0, 0.76, 0.45)))
    public static let danger = adaptive(light: (0.70, 0.07, 0.06), dark: (1.0, 0.50, 0.47), contrast: ((0.55, 0.02, 0.02), (1.0, 0.68, 0.66)))
    /// Low-emphasis text that still meets AA (system tertiary label is only ~1.9:1 light / 2.3:1 dark).
    public static let subtle = adaptive(light: (0.38, 0.38, 0.38), dark: (0.66, 0.66, 0.66), contrast: ((0.20, 0.20, 0.20), (0.86, 0.86, 0.86)))
    /// An example in an empty field: lighter than a label, and still text to read.
    public static let placeholder = adaptive(light: (0.43, 0.43, 0.43), dark: (0.62, 0.62, 0.62), contrast: ((0.26, 0.26, 0.26), (0.82, 0.82, 0.82)))
    /// The chosen part of a control with several. With Increase Contrast it has a border too.
    public static let chosen = adaptive(light: (1, 1, 1), dark: (0.36, 0.36, 0.38), contrast: ((1, 1, 1), (0.30, 0.30, 0.32)))
    private typealias RGB = (CGFloat, CGFloat, CGFloat)
    private static func adaptive(light: RGB, dark: RGB, contrast: (light: RGB, dark: RGB)) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let c = a.hasIncreasedContrast ? (a.isDark ? contrast.dark : contrast.light) : a.isDark ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
    public static let editorBackground = Color(nsColor: .textBackgroundColor)
    public static let raised = Color(nsColor: .quaternarySystemFill)
    /// What was put in stands on this, with a line round it (`fieldSurface`): the same at home, over an answer and in a
    /// tool. A dark page needs more of it than the system's fill gives before it reads as a field.
    public static let field = tint(light: 0.025, dark: 0.075)
    /// The one in use, in a row of words with nothing else drawn behind them.
    public static let inUse = tint(light: 0.08, dark: 0.10)
    private static func tint(light: CGFloat, dark: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { a in a.isDark ? NSColor(white: 1, alpha: dark) : NSColor(white: 0, alpha: light) })
    }
    /// What a pattern found, and the groups inside it: the same in the text and in the table of matches.
    public static let matchMark = NSColor.systemYellow.withAlphaComponent(0.28)
    public static let groupMark = NSColor.systemBlue.withAlphaComponent(0.20)
    /// The border of a field or of the chosen one of several, where a tone alone tells them apart. Only drawn with
    /// Increase Contrast: see `contrastEdge(_:if:)`.
    public static let contrastEdge = Color(nsColor: NSColor(name: nil) { a in
        !a.hasIncreasedContrast ? .clear : a.isDark ? NSColor(white: 1, alpha: 0.6) : NSColor(white: 0, alpha: 0.6)
    })
    public static let separator = Color(nsColor: .separatorColor)
    /// Solid chrome for header / option bar / status strip (no translucency over content).
    public static let chrome = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 0.155, alpha: 1) : NSColor(white: 0.975, alpha: 1)
    })
    public static let paneTitle = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 0.135, alpha: 1) : NSColor(white: 0.955, alpha: 1)
    })

    /// A hairline: just enough of an edge to tell two things apart.
    public static let edge = Color(nsColor: NSColor(name: nil) { a in
        NSColor(white: a.isDark ? 1 : 0, alpha: a.hasIncreasedContrast ? 0.6 : 0.09)
    })
    public static let shadow = Color.black.opacity(0.10)
}

extension NSAppearance {
    #if DEBUG
    /// Screenshot harness: `-BLContrast YES` shows the app as Increase Contrast does. Tests set it.
    nonisolated(unsafe) static var isContrastForced = UserDefaults.standard.bool(forKey: "BLContrast")
    #else
    static let isContrastForced = false
    #endif
    static var wantsContrast: Bool { isContrastForced || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
    /// "Increase contrast" in System Settings > Accessibility > Display.
    /// SwiftUI resolves its colours against an appearance of its own, which need not carry the setting, so that is asked too.
    var hasIncreasedContrast: Bool {
        if Self.wantsContrast { return true }
        let best = bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
        return best == .accessibilityHighContrastAqua || best == .accessibilityHighContrastDarkAqua
    }
}

public extension View {
    /// Where something was put in: a tone, and a line that says where it ends. The tone alone is all but the page's own.
    func fieldSurface(_ radius: CGFloat = Radius.large, isTargeted: Bool = false, line: Bool = true) -> some View {
        background {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            shape.fill(isTargeted ? Palette.accent.opacity(0.14) : Palette.field).overlay(shape.strokeBorder(line ? Palette.edge : .clear))
        }
    }

    /// A border that shows only with Increase Contrast.
    func contrastEdge(_ radius: CGFloat, if isDrawn: Bool = true) -> some View {
        overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(isDrawn ? Palette.contrastEdge : .clear).allowsHitTesting(false))
    }
}

// MARK: - Surfaces

/// What every screen stands on: the editor theme's own background, so that a text lies on the window rather than in a
/// box on it. What went in is a field on that (`fieldSurface`), what came out needs nothing behind it.
public enum Surface: Sendable, Hashable {
    case plain

    public func background(_ theme: EditorTheme, dark: Bool) -> UInt32 { dark ? theme.dark.background : theme.light.background }

    /// The same colour for SwiftUI, following the chosen editor theme and the appearance.
    @MainActor
    public var color: Color {
        let theme = EditorTheme.current
        let light = background(theme, dark: false), dark = background(theme, dark: true)
        return Color(nsColor: NSColor(name: nil) { a in
            NSColor(hex: a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
        })
    }
}

public extension UInt32 {
    /// This RGB colour with `amount` (0 to 1) of another mixed in.
    func mixed(with other: UInt32, _ amount: Double) -> UInt32 {
        func channel(_ shift: UInt32) -> UInt32 {
            let a = Double((self >> shift) & 0xFF), b = Double((other >> shift) & 0xFF)
            return UInt32((a + (b - a) * amount).rounded()) << shift
        }
        return channel(16) | channel(8) | channel(0)
    }
}

// MARK: - Editor themes

public struct EditorTheme: Identifiable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var light: Colors
    public var dark: Colors

    public struct Colors: Sendable, Hashable {
        public var background: UInt32
        public var text: UInt32
        public var keyword: UInt32
        public var string: UInt32
        public var number: UInt32
        public var comment: UInt32
        public var key: UInt32
        public var punctuation: UInt32
        public var tag: UInt32
        public var attribute: UInt32
        public var currentLine: UInt32
        public var gutter: UInt32
        public var gutterText: UInt32

        // Red and amber mean the same in every theme, and both reach 4.5:1 on a light and on a dark one.
        private var isDark: Bool { (background >> 8) & 0xFF < 0x80 }
        public var error: UInt32 { isDark ? 0xFF8A80 : 0xB3261E }
        public var warning: UInt32 { isDark ? 0xF0B429 : 0x8A5A00 }
    }

    public static let all: [EditorTheme] = [
        EditorTheme(id: "bitlathe", name: "Bitlathe",
                    // Every code colour reaches 4.5:1 on the source and the result surface, in light and dark (SurfaceTests).
                    light: .init(background: 0xFFFFFF, text: 0x1D1D1F, keyword: 0xA626A4, string: 0x2E7833, number: 0x8A5A00, comment: 0x686A72, key: 0x2A5FD0, punctuation: 0x383A42, tag: 0xBE3427, attribute: 0x8A5A00, currentLine: 0xF5F7FA, gutter: 0xFAFAFA, gutterText: 0x6E6E73),
                    dark: .init(background: 0x1E1E22, text: 0xE6E6E6, keyword: 0xC678DD, string: 0x98C379, number: 0xD19A66, comment: 0x92979F, key: 0x61AFEF, punctuation: 0xABB2BF, tag: 0xE8808A, attribute: 0xD19A66, currentLine: 0x26262B, gutter: 0x1B1B1F, gutterText: 0x8A8D95)),
        EditorTheme(id: "paper", name: "Paper",
                    light: .init(background: 0xFDFBF7, text: 0x2B2B2B, keyword: 0x8F3F71, string: 0x79740E, number: 0xB57614, comment: 0x928374, key: 0x076678, punctuation: 0x3C3836, tag: 0x9D0006, attribute: 0xAF3A03, currentLine: 0xF5F1E8, gutter: 0xF7F3EA, gutterText: 0xA89984),
                    dark: .init(background: 0x282828, text: 0xEBDBB2, keyword: 0xD3869B, string: 0xB8BB26, number: 0xFABD2F, comment: 0x928374, key: 0x83A598, punctuation: 0xD5C4A1, tag: 0xFB4934, attribute: 0xFE8019, currentLine: 0x32302F, gutter: 0x242424, gutterText: 0x7C6F64)),
        EditorTheme(id: "graphite", name: "Graphite",
                    light: .init(background: 0xF7F7F8, text: 0x1F2328, keyword: 0xCF222E, string: 0x0A3069, number: 0x0550AE, comment: 0x6E7781, key: 0x8250DF, punctuation: 0x24292F, tag: 0x116329, attribute: 0x0550AE, currentLine: 0xEFF1F3, gutter: 0xF1F2F4, gutterText: 0x8C959F),
                    dark: .init(background: 0x0D1117, text: 0xE6EDF3, keyword: 0xFF7B72, string: 0xA5D6FF, number: 0x79C0FF, comment: 0x8B949E, key: 0xD2A8FF, punctuation: 0xC9D1D9, tag: 0x7EE787, attribute: 0x79C0FF, currentLine: 0x161B22, gutter: 0x0B0F14, gutterText: 0x484F58)),
        EditorTheme(id: "solar", name: "Solar",
                    light: .init(background: 0xFDF6E3, text: 0x586E75, keyword: 0x859900, string: 0x2AA198, number: 0xD33682, comment: 0x93A1A1, key: 0x268BD2, punctuation: 0x657B83, tag: 0xCB4B16, attribute: 0xB58900, currentLine: 0xEEE8D5, gutter: 0xF5EFDC, gutterText: 0x93A1A1),
                    dark: .init(background: 0x002B36, text: 0x93A1A1, keyword: 0x859900, string: 0x2AA198, number: 0xD33682, comment: 0x586E75, key: 0x268BD2, punctuation: 0x839496, tag: 0xCB4B16, attribute: 0xB58900, currentLine: 0x073642, gutter: 0x00252F, gutterText: 0x586E75)),
        EditorTheme(id: "midnight", name: "Midnight",
                    light: .init(background: 0xFFFFFF, text: 0x24292E, keyword: 0x005CC5, string: 0x032F62, number: 0xE36209, comment: 0x6A737D, key: 0x6F42C1, punctuation: 0x24292E, tag: 0x22863A, attribute: 0x6F42C1, currentLine: 0xF6F8FA, gutter: 0xFAFBFC, gutterText: 0x959DA5),
                    dark: .init(background: 0x11131A, text: 0xD6DEEB, keyword: 0xC792EA, string: 0xECC48D, number: 0xF78C6C, comment: 0x637777, key: 0x82AAFF, punctuation: 0xC5E4FD, tag: 0x7FDBCA, attribute: 0xADDB67, currentLine: 0x181B25, gutter: 0x0E1016, gutterText: 0x4B5263)),
        EditorTheme(id: "mono", name: "Monochrome",
                    light: .init(background: 0xFFFFFF, text: 0x111111, keyword: 0x111111, string: 0x444444, number: 0x111111, comment: 0x999999, key: 0x111111, punctuation: 0x777777, tag: 0x111111, attribute: 0x444444, currentLine: 0xF4F4F4, gutter: 0xF9F9F9, gutterText: 0xAAAAAA),
                    dark: .init(background: 0x161616, text: 0xEDEDED, keyword: 0xEDEDED, string: 0xBBBBBB, number: 0xEDEDED, comment: 0x666666, key: 0xEDEDED, punctuation: 0x888888, tag: 0xEDEDED, attribute: 0xBBBBBB, currentLine: 0x1E1E1E, gutter: 0x121212, gutterText: 0x555555)),
    ]

    public static func named(_ id: String) -> EditorTheme { all.first { $0.id == id } ?? all[0] }
}

public extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
