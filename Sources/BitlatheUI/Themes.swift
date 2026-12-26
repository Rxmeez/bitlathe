import AppKit
import BitlatheCore
import SwiftUI

/// The look of the whole app: page, surfaces, text, accent, warnings, comparisons and code, each with a light and a dark
/// side. Which side shows is the Appearance setting's business, so following the system works with every theme.
///
/// A theme states a dozen colours for each side, as its makers published them. The rest is worked out here: surfaces are
/// tints of the page, and an ink that cannot be read on one of them moves towards black or white just until it can be
/// (4.5:1, and 7:1 with Increase Contrast). `ThemeTests` measures the outcome.
public struct Theme: Identifiable, Sendable {
    public let id: String
    public let name: String
    /// Nil for Bitlathe's own look, which is made of the system's colours and `StandardPalette`.
    let sides: (light: Side, dark: Side)?

    /// The colours one side of a theme is made from.
    struct Side: Sendable {
        /// What the screen stands on, and a step beside it: toolbars, sidebar, panels.
        var page, chrome: UInt32
        var text, quiet, accent: UInt32
        /// Behind selected text.
        var selection: UInt32
        var red, orange, yellow, green, teal, blue, purple: UInt32
        var code: Code
    }

    /// Inks for code. What they stand on is the page.
    struct Code: Sendable {
        var text, keyword, string, number, comment, key, punctuation, tag, attribute: UInt32
    }

    public var isStandard: Bool { sides == nil }

    public static let standard = Theme(id: "bitlathe", name: "Bitlathe", sides: nil)
    public static let all: [Theme] = [standard, linen, solarized, gruvbox, catppuccin, nord, dracula]

    public static func named(_ id: String) -> Theme { all.first { $0.id == id } ?? standard }

    /// The one on screen: the chosen one, or one that is being tried in ⌘K. Whoever reads it draws again when it changes.
    @MainActor
    public static var shown: Theme { named(Settings.shared.shownTheme) }

    /// The code colours that belong to it.
    @MainActor
    public var code: EditorTheme { EditorTheme.colors(EditorTheme.sameAsTheme, with: self, contrast: false) }

    @MainActor private static var made: [String: ThemeColors] = [:]
    @MainActor
    public var colors: ThemeColors {
        if let known = Self.made[id] { return known }
        let new = sides.map { ThemeColors(light: $0.light, dark: $0.dark) } ?? ThemeColors()
        Self.made[id] = new
        return new
    }
}

// MARK: - The palettes

extension Theme {
    /// Our own: warm paper and fountain pen ink, and the same desk by lamplight.
    static let linen = Theme(id: "linen", name: "Linen", sides: (
        light: Side(page: 0xFAF6EE, chrome: 0xF1EBDF, text: 0x2E2A25, quiet: 0x6F665A, accent: 0x2F5D8A, selection: 0xD3DEE6,
                    red: 0xA8321F, orange: 0xA65A12, yellow: 0xC9971C, green: 0x4B6B2A, teal: 0x2F6F68, blue: 0x2F5D8A, purple: 0x7E4568,
                    code: Code(text: 0x2E2A25, keyword: 0x8A3B5C, string: 0x4B6B2A, number: 0x945600, comment: 0x7A7062, key: 0x2F5D8A, punctuation: 0x4A443C, tag: 0xA23B22, attribute: 0x945600)),
        dark: Side(page: 0x211E1A, chrome: 0x2B2722, text: 0xECE4D6, quiet: 0xA89E8F, accent: 0x8FB3D9, selection: 0x3D4650,
                   red: 0xE58570, orange: 0xE0A062, yellow: 0xE3BE6A, green: 0xA9BD7A, teal: 0x86BDB2, blue: 0x8FB3D9, purple: 0xD09ABB,
                   code: Code(text: 0xE4DBCB, keyword: 0xD99AB5, string: 0xA9BD7A, number: 0xE0AA62, comment: 0x968B7C, key: 0x8FB3D9, punctuation: 0xC9BFAE, tag: 0xE58570, attribute: 0xE0AA62))))

    /// Ethan Schoonover's Solarized (MIT). Interface text is one step stronger than its body text, which is for code.
    static let solarized = Theme(id: "solarized", name: "Solarized", sides: (
        light: Side(page: 0xFDF6E3, chrome: 0xF3ECD8, text: 0x073642, quiet: 0x657B83, accent: 0x268BD2, selection: 0xD8E2DC,
                    red: 0xDC322F, orange: 0xCB4B16, yellow: 0xB58900, green: 0x859900, teal: 0x2AA198, blue: 0x268BD2, purple: 0x6C71C4,
                    code: Code(text: 0x586E75, keyword: 0x859900, string: 0x2AA198, number: 0xD33682, comment: 0x93A1A1, key: 0x268BD2, punctuation: 0x657B83, tag: 0xCB4B16, attribute: 0xB58900)),
        dark: Side(page: 0x002B36, chrome: 0x073642, text: 0xEEE8D5, quiet: 0x93A1A1, accent: 0x268BD2, selection: 0x14505F,
                   red: 0xDC322F, orange: 0xCB4B16, yellow: 0xB58900, green: 0x859900, teal: 0x2AA198, blue: 0x268BD2, purple: 0x6C71C4,
                   code: Code(text: 0x93A1A1, keyword: 0x859900, string: 0x2AA198, number: 0xD33682, comment: 0x586E75, key: 0x268BD2, punctuation: 0x839496, tag: 0xCB4B16, attribute: 0xB58900))))

    /// Pavel Pertsev's Gruvbox (MIT/X11), medium contrast.
    static let gruvbox = Theme(id: "gruvbox", name: "Gruvbox", sides: (
        light: Side(page: 0xFBF1C7, chrome: 0xF2E5BC, text: 0x3C3836, quiet: 0x7C6F64, accent: 0x076678, selection: 0xD5C4A1,
                    red: 0x9D0006, orange: 0xAF3A03, yellow: 0xB57614, green: 0x79740E, teal: 0x427B58, blue: 0x076678, purple: 0x8F3F71,
                    code: Code(text: 0x3C3836, keyword: 0x9D0006, string: 0x79740E, number: 0x8F3F71, comment: 0x928374, key: 0x076678, punctuation: 0x504945, tag: 0x427B58, attribute: 0xB57614)),
        dark: Side(page: 0x282828, chrome: 0x32302F, text: 0xEBDBB2, quiet: 0xA89984, accent: 0x83A598, selection: 0x504945,
                   red: 0xFB4934, orange: 0xFE8019, yellow: 0xFABD2F, green: 0xB8BB26, teal: 0x8EC07C, blue: 0x83A598, purple: 0xD3869B,
                   code: Code(text: 0xEBDBB2, keyword: 0xFB4934, string: 0xB8BB26, number: 0xD3869B, comment: 0x928374, key: 0x83A598, punctuation: 0xD5C4A1, tag: 0x8EC07C, attribute: 0xFABD2F))))

    /// Catppuccin (MIT): Latte by day, Mocha by night.
    static let catppuccin = Theme(id: "catppuccin", name: "Catppuccin", sides: (
        light: Side(page: 0xEFF1F5, chrome: 0xE6E9EF, text: 0x4C4F69, quiet: 0x6C6F85, accent: 0x8839EF, selection: 0xD3CFEA,
                    red: 0xD20F39, orange: 0xFE640B, yellow: 0xDF8E1D, green: 0x40A02B, teal: 0x179299, blue: 0x1E66F5, purple: 0x8839EF,
                    code: Code(text: 0x4C4F69, keyword: 0x8839EF, string: 0x40A02B, number: 0xFE640B, comment: 0x7C7F93, key: 0x1E66F5, punctuation: 0x7C7F93, tag: 0x1E66F5, attribute: 0xDF8E1D)),
        dark: Side(page: 0x1E1E2E, chrome: 0x181825, text: 0xCDD6F4, quiet: 0xA6ADC8, accent: 0xCBA6F7, selection: 0x45475A,
                   red: 0xF38BA8, orange: 0xFAB387, yellow: 0xF9E2AF, green: 0xA6E3A1, teal: 0x94E2D5, blue: 0x89B4FA, purple: 0xCBA6F7,
                   code: Code(text: 0xCDD6F4, keyword: 0xCBA6F7, string: 0xA6E3A1, number: 0xFAB387, comment: 0x9399B2, key: 0x89B4FA, punctuation: 0x9399B2, tag: 0x89B4FA, attribute: 0xF9E2AF))))

    /// Sven Greb's Nord (MIT): Snow Storm by day, Polar Night by night.
    static let nord = Theme(id: "nord", name: "Nord", sides: (
        light: Side(page: 0xECEFF4, chrome: 0xE5E9F0, text: 0x2E3440, quiet: 0x4C566A, accent: 0x5E81AC, selection: 0xC9D6E3,
                    red: 0xBF616A, orange: 0xD08770, yellow: 0xEBCB8B, green: 0xA3BE8C, teal: 0x8FBCBB, blue: 0x5E81AC, purple: 0xB48EAD,
                    code: Code(text: 0x2E3440, keyword: 0x5E81AC, string: 0xA3BE8C, number: 0xB48EAD, comment: 0x616E88, key: 0x8FBCBB, punctuation: 0x4C566A, tag: 0x5E81AC, attribute: 0xD08770)),
        dark: Side(page: 0x2E3440, chrome: 0x353C4A, text: 0xECEFF4, quiet: 0xB4BCCA, accent: 0x88C0D0, selection: 0x4C566A,
                   red: 0xBF616A, orange: 0xD08770, yellow: 0xEBCB8B, green: 0xA3BE8C, teal: 0x8FBCBB, blue: 0x81A1C1, purple: 0xB48EAD,
                   code: Code(text: 0xD8DEE9, keyword: 0x81A1C1, string: 0xA3BE8C, number: 0xB48EAD, comment: 0x616E88, key: 0x88C0D0, punctuation: 0xD8DEE9, tag: 0x81A1C1, attribute: 0x8FBCBB))))

    /// Zeno Rocha's Dracula (MIT), and Alucard, the light one its makers added later.
    static let dracula = Theme(id: "dracula", name: "Dracula", sides: (
        light: Side(page: 0xFFFBEB, chrome: 0xEFEDDC, text: 0x1F1F1F, quiet: 0x6C664B, accent: 0x644AC9, selection: 0xCFCFDE,
                    red: 0xCB3A2A, orange: 0xA34D14, yellow: 0x846E15, green: 0x14710A, teal: 0x036A96, blue: 0x036A96, purple: 0x644AC9,
                    code: Code(text: 0x1F1F1F, keyword: 0xA3144D, string: 0x846E15, number: 0x644AC9, comment: 0x6C664B, key: 0x036A96, punctuation: 0x1F1F1F, tag: 0xA3144D, attribute: 0x14710A)),
        dark: Side(page: 0x282A36, chrome: 0x21222C, text: 0xF8F8F2, quiet: 0xA9B0C9, accent: 0xBD93F9, selection: 0x44475A,
                   red: 0xFF5555, orange: 0xFFB86C, yellow: 0xF1FA8C, green: 0x50FA7B, teal: 0x8BE9FD, blue: 0x8BE9FD, purple: 0xBD93F9,
                   code: Code(text: 0xF8F8F2, keyword: 0xFF79C6, string: 0xF1FA8C, number: 0xBD93F9, comment: 0x6272A4, key: 0x8BE9FD, punctuation: 0xF8F8F2, tag: 0xFF79C6, attribute: 0x50FA7B))))
}

// MARK: - From a side to what is drawn

/// Kinds of things in a diagram or a table, told apart by colour (and always by a symbol or a word too).
public enum Hue: CaseIterable, Sendable { case red, orange, yellow, green, teal, blue, indigo, purple, pink, brown, gray }

/// One side, with every colour worked out and readable where it stands.
struct ResolvedSide: Sendable {
    let page, chrome, paneTitle, chosen: UInt32
    let text, secondary, subtle, placeholder: UInt32
    let accent, onAccent: UInt32
    let success, warning, danger: UInt32
    let selection: UInt32
    let hues: [Hue: UInt32]
    /// As they come, for a wash behind text or a mark beside it.
    let red, orange, yellow, green, teal, blue, purple: UInt32
    let code: EditorTheme.Colors

    /// A field is this much text colour over whatever it lies on.
    static func field(dark: Bool) -> Double { dark ? 0.07 : 0.045 }
    static func inUse(dark: Bool) -> Double { dark ? 0.12 : 0.09 }
    /// The strongest tint of a status colour or the accent that text in it stands on.
    static let tint = 0.14

    init(_ s: Theme.Side, dark: Bool, contrast: Bool) {
        let goal = contrast ? 7.0 : 4.5, field = Self.field(dark: dark)
        page = s.page; chrome = s.chrome
        paneTitle = s.page.mixed(with: s.chrome, 0.6)
        chosen = dark ? s.page.mixed(with: s.text, 0.2) : s.page.mixed(with: 0xFFFFFF, 0.75)
        let bases = [s.page, s.chrome, paneTitle]
        // Fields are tints of the text, so that comes first.
        let text = s.text.readable(on: bases + bases.map { $0.mixed(with: s.text, field) } + [s.page, s.chrome].map { $0.mixed(with: s.accent, Self.tint) } + [chosen, s.page.mixed(with: s.text, Self.inUse(dark: dark))], contrast ? 10 : goal)
        self.text = text
        let surfaces = bases + bases.map { $0.mixed(with: text, field) } + [s.page.mixed(with: text, Self.inUse(dark: dark))]
        /// Also on a tint of itself, as in a warning's strip.
        func ink(_ c: UInt32) -> UInt32 { c.readable(on: surfaces, goal, tinting: [s.page, s.chrome]) }

        let accent = ink(s.accent)
        let onTint = [s.page, s.chrome].map { $0.mixed(with: accent, Self.tint) }
        subtle = s.quiet.readable(on: surfaces + onTint, goal)
        secondary = subtle
        placeholder = s.quiet.mixed(with: s.page, 0.12).readable(on: surfaces, goal)
        self.accent = accent
        onAccent = [0xFFFFFF, s.page, 0x000000].first { Double.contrast($0, accent) >= goal } ?? (accent.luminance > 0.18 ? 0 : 0xFFFFFF)
        success = ink(s.green); warning = ink(s.orange); danger = ink(s.red)
        selection = s.selection
        red = s.red; orange = s.orange; yellow = s.yellow; green = s.green; teal = s.teal; blue = s.blue; purple = s.purple
        hues = [.red: s.red, .orange: s.orange, .yellow: s.yellow, .green: s.green, .teal: s.teal, .blue: s.blue, .purple: s.purple,
                .indigo: s.blue.mixed(with: s.purple, 0.5), .pink: s.red.mixed(with: s.purple, 0.5), .brown: s.orange.mixed(with: s.quiet, 0.5), .gray: s.quiet]
            .mapValues(ink)
        code = EditorTheme.Colors(s.code, on: s.page, chrome: s.chrome, dark: dark).readable(goal)
    }
}

extension EditorTheme.Colors {
    /// Inks on a page.
    init(_ c: Theme.Code, on page: UInt32, chrome: UInt32, dark: Bool) {
        self.init(background: page, text: c.text, keyword: c.keyword, string: c.string, number: c.number, comment: c.comment, key: c.key,
                  punctuation: c.punctuation, tag: c.tag, attribute: c.attribute, currentLine: page.mixed(with: chrome, 0.6), gutter: page.mixed(with: chrome, 0.35),
                  gutterText: c.comment)
    }

    var isDarkSide: Bool { background.luminance < 0.18 }

    /// The same inks, each moved just far enough to be read on the page, in a field on it and on the line with the caret.
    func readable(_ goal: Double) -> Self {
        let field = background.mixed(with: isDarkSide ? 0xFFFFFF : 0, ResolvedSide.field(dark: isDarkSide))
        var c = self
        for ink in [\Self.text, \.keyword, \.string, \.number, \.comment, \.key, \.punctuation, \.tag, \.attribute] {
            c[keyPath: ink] = self[keyPath: ink].readable(on: [background, field, currentLine], goal)
        }
        c.gutterText = gutterText.readable(on: [background, gutter], goal)
        return c
    }

    /// On another page than their own.
    func on(_ page: UInt32, like other: Self) -> Self {
        var c = self
        c.background = page; c.currentLine = other.currentLine; c.gutter = other.gutter
        return c
    }
}

extension EditorTheme {
    /// The setting's word for "whatever goes with the theme".
    public static let sameAsTheme = "theme"

    @MainActor private static var resolved: [String: EditorTheme] = [:]

    /// The code colours on screen. Bitlathe's page is the background of the code colours, whichever they are; every other
    /// theme has a page of its own, and other code colours come onto it.
    @MainActor
    public static var current: EditorTheme { colors(Settings.shared.editorTheme, with: .shown, contrast: NSAppearance.wantsContrast) }

    @MainActor
    static func colors(_ id: String, with theme: Theme, contrast: Bool) -> EditorTheme {
        let key = "\(id) \(theme.id) \(contrast)"
        if let known = resolved[key] { return known }
        let own = EditorTheme.all.first { $0.id == id && $0.id != all[0].id }
        var out = own ?? all[0]
        if let sides = theme.sides {
            let light = ResolvedSide(sides.light, dark: false, contrast: contrast).code, dark = ResolvedSide(sides.dark, dark: true, contrast: contrast).code
            out = EditorTheme(id: key, name: theme.name, light: own?.light.on(light.background, like: light).readable(contrast ? 7 : 4.5) ?? light,
                              dark: own?.dark.on(dark.background, like: dark).readable(contrast ? 7 : 4.5) ?? dark)
        } else if own != nil {
            out.light = out.light.readable(4.5); out.dark = out.dark.readable(4.5)
        }
        resolved[key] = out
        return out
    }
}

public extension UInt32 {
    /// WCAG's relative luminance of this RGB colour.
    var luminance: Double {
        func linear(_ shift: UInt32) -> Double {
            let v = Double((self >> shift) & 0xFF) / 255
            return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
    }

    /// This colour, or the nearest darker or lighter one that reaches `goal` on every one of `backs`.
    /// `tinting`: surfaces it also stands on with a tint of itself in between.
    func readable(on backs: [UInt32], _ goal: Double, tinting tinted: [UInt32] = []) -> UInt32 {
        let isLight = backs.map(\.luminance).reduce(0, +) / Double(Swift.max(backs.count, 1)) > 0.18
        // A little more than asked: what is drawn is rounded, and mixed in another order.
        for step in 0...50 {
            let c = mixed(with: isLight ? 0 : 0xFFFFFF, Double(step) / 50)
            if (backs + tinted.map { $0.mixed(with: c, ResolvedSide.tint) }).allSatisfy({ Double.contrast(c, $0) >= goal * 1.02 }) { return c }
        }
        return isLight ? 0 : 0xFFFFFF
    }
}

public extension Double {
    static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let x = a.luminance, y = b.luminance
        return (Swift.max(x, y) + 0.05) / (Swift.min(x, y) + 0.05)
    }
}

extension Theme {
    /// The same colours for a page that WebKit draws, or nil where the page's own are Bitlathe's.
    @MainActor
    public func css(dark: Bool) -> String? {
        guard let sides else { return nil }
        let side = ResolvedSide(dark ? sides.dark : sides.light, dark: dark, contrast: NSAppearance.wantsContrast)
        func hex(_ c: UInt32) -> String { String(format: "#%06X", c) }
        let line = side.page.mixed(with: side.text, 0.15), field = side.page.mixed(with: side.text, ResolvedSide.field(dark: dark)), c = side.code
        let inks: [(String, UInt32)] = [("keyword, .hljs-literal, .hljs-built_in, .hljs-type", c.keyword), ("string, .hljs-regexp, .hljs-addition", c.string), ("number, .hljs-symbol", c.number),
                                        ("comment, .hljs-quote, .hljs-meta", c.comment), ("attr, .hljs-property, .hljs-title, .hljs-variable, .hljs-section", c.key),
                                        ("name, .hljs-selector-tag, .hljs-deletion", c.tag), ("attribute, .hljs-selector-class, .hljs-params", c.attribute)]
        return ":root:root { --fg: \(hex(side.text)); --bg: \(hex(side.page)); --muted: \(hex(side.subtle)); --border: \(hex(line)); --code: \(hex(field)); --accent: \(hex(side.accent)); } "
            + "code.hljs { color: \(hex(c.text)); } " + inks.map { ".hljs .hljs-\($0.0) { color: \(hex($0.1)); }" }.joined(separator: " ")
    }
}

// MARK: - Tokens

/// Every colour the app draws with, for one theme. Views ask `Palette`; this is where its answers come from.
@MainActor
public struct ThemeColors {
    public let text, secondary, subtle, placeholder: Color
    public let success, warning, danger: Color
    public let chosen, raised, field, inUse, separator, chrome, paneTitle, edge, contrastEdge, shadow: Color
    /// Nil where the person's own accent colour is to be used.
    let themeAccent: Color?
    public let onAccent: Color
    /// Away from what is written on the accent, so that a shaded button is easier to read, never harder.
    let shade: Color
    let page: NSColor?
    let hues: [Hue: Color]
    // As AppKit draws them.
    let nsText, nsSecondary, nsRed, nsOrange, nsYellow, nsGreen, nsTeal, nsBlue, nsMoved, find: NSColor
    let selection, idleSelection: NSColor

    /// Bitlathe's own look: exactly what the system and `StandardPalette` give.
    init() {
        typealias S = StandardPalette
        text = .primary; secondary = .secondary; subtle = S.subtle; placeholder = S.placeholder
        success = S.success; warning = S.warning; danger = S.danger
        chosen = S.chosen; raised = S.raised; field = S.field; inUse = S.inUse; separator = S.separator; chrome = S.chrome; paneTitle = S.paneTitle
        edge = S.edge; contrastEdge = S.contrastEdge; shadow = S.shadow
        themeAccent = nil; onAccent = .white; shade = .black; page = nil
        hues = [.red: .red, .orange: .orange, .yellow: .yellow, .green: .green, .teal: .teal, .blue: .blue, .indigo: .indigo, .purple: .purple,
                .pink: .pink, .brown: .brown, .gray: .gray]
        nsText = .labelColor; nsSecondary = .secondaryLabelColor
        nsRed = .systemRed; nsOrange = .systemOrange; nsYellow = .systemYellow; nsGreen = .systemGreen; nsTeal = .systemTeal; nsBlue = .systemBlue; nsMoved = .systemIndigo
        find = .findHighlightColor
        selection = .selectedTextBackgroundColor; idleSelection = .unemphasizedSelectedTextBackgroundColor
    }

    init(light: Theme.Side, dark: Theme.Side) {
        let plain = (ResolvedSide(light, dark: false, contrast: false), ResolvedSide(dark, dark: true, contrast: false))
        let strong = (ResolvedSide(light, dark: false, contrast: true), ResolvedSide(dark, dark: true, contrast: true))
        func ns(alpha: @escaping @Sendable (_ dark: Bool, _ contrast: Bool) -> Double = { _, _ in 1 }, _ pick: @escaping @Sendable (ResolvedSide) -> UInt32) -> NSColor {
            NSColor(name: nil) { a in
                let isDark = a.isDark, isStrong = a.hasIncreasedContrast
                let side = isStrong ? (isDark ? strong.1 : strong.0) : isDark ? plain.1 : plain.0
                return NSColor(hex: pick(side)).withAlphaComponent(alpha(isDark, isStrong))
            }
        }
        func color(_ pick: @escaping @Sendable (ResolvedSide) -> UInt32) -> Color { Color(nsColor: ns(pick)) }
        func tint(_ alpha: @escaping @Sendable (_ dark: Bool, _ contrast: Bool) -> Double) -> Color { Color(nsColor: ns(alpha: alpha) { $0.text }) }
        text = color { $0.text }; secondary = color { $0.secondary }; subtle = color { $0.subtle }; placeholder = color { $0.placeholder }
        success = color { $0.success }; warning = color { $0.warning }; danger = color { $0.danger }
        chosen = color { $0.chosen }; chrome = color { $0.chrome }; paneTitle = color { $0.paneTitle }
        raised = tint { dark, _ in ResolvedSide.field(dark: dark) }; field = raised
        inUse = tint { dark, _ in ResolvedSide.inUse(dark: dark) }
        separator = tint { _, contrast in contrast ? 0.5 : 0.15 }
        edge = tint { _, contrast in contrast ? 0.6 : 0.12 }
        contrastEdge = tint { _, contrast in contrast ? 0.6 : 0 }
        shadow = StandardPalette.shadow
        themeAccent = color { $0.accent }; onAccent = color { $0.onAccent }
        shade = color { $0.onAccent.luminance > 0.18 ? 0 : 0xFFFFFF }
        page = ns { $0.page }
        hues = Dictionary(uniqueKeysWithValues: Hue.allCases.map { hue in (hue, color { $0.hues[hue] ?? $0.subtle }) })
        nsText = ns { $0.text }; nsSecondary = ns { $0.secondary }
        nsRed = ns { $0.red }; nsOrange = ns { $0.orange }; nsYellow = ns { $0.yellow }; nsGreen = ns { $0.green }; nsTeal = ns { $0.teal }; nsBlue = ns { $0.blue }; nsMoved = ns { $0.purple }
        // Over light text a strong yellow would hide it.
        find = ns { $0.page.luminance > 0.18 ? $0.yellow : $0.yellow.mixed(with: $0.page, 0.35) }
        selection = ns { $0.selection }; idleSelection = ns { $0.page.mixed(with: $0.selection, 0.6) }
    }

    public var accent: Color { themeAccent ?? (Settings.shared.useAppAccent ? StandardPalette.appAccentLight : .accentColor) }
    public func hue(_ hue: Hue) -> Color { hues[hue] ?? subtle }
    func mark(_ style: Annotation.Style) -> NSColor {
        switch style {
        case .match: nsYellow.withAlphaComponent(0.28)
        case .group: nsBlue.withAlphaComponent(0.20)
        case .error: nsRed.withAlphaComponent(0.22)
        case .warning: nsOrange.withAlphaComponent(0.22)
        case .added: nsGreen.withAlphaComponent(0.22)
        case .removed: nsRed.withAlphaComponent(0.18)
        case .info: nsTeal.withAlphaComponent(0.18)
        }
    }
}

/// The colours of the app, by what they are for. No view names a colour itself. They belong to the theme on screen, and
/// a view that asks for one is drawn again when the theme changes.
@MainActor
public enum Palette {
    private static var shown: ThemeColors { Theme.shown.colors }

    /// Where a window has nothing on it yet.
    public static var editorBackground: Color { shown.page.map(Color.init(nsColor:)) ?? StandardPalette.editorBackground }
    /// Text, and text beside it that says less.
    public static var text: Color { shown.text }
    public static var secondary: Color { shown.secondary }
    /// Low-emphasis text that still meets AA.
    public static var subtle: Color { shown.subtle }
    /// An example in an empty field: lighter than a label, and still text to read.
    public static var placeholder: Color { shown.placeholder }
    public static var success: Color { shown.success }
    public static var warning: Color { shown.warning }
    public static var danger: Color { shown.danger }
    /// The chosen part of a control with several. With Increase Contrast it has a border too.
    public static var chosen: Color { shown.chosen }
    /// What was put in stands on this, with a line round it: see `fieldSurface`.
    public static var field: Color { shown.field }
    /// The one in use, in a row of words with nothing else drawn behind them.
    public static var inUse: Color { shown.inUse }
    /// What a pattern found, and the groups inside it: the same in the text and in the table of matches.
    public static var matchMark: NSColor { shown.mark(.match) }
    public static var groupMark: NSColor { shown.mark(.group) }
    /// A menu of choices, or a quiet button: a tint of what it lies on.
    public static var raised: Color { shown.raised }
    public static var separator: Color { shown.separator }
    /// Solid chrome for header, option bar and status strip (no translucency over content).
    public static var chrome: Color { shown.chrome }
    public static var paneTitle: Color { shown.paneTitle }
    /// A hairline: just enough of an edge to tell two things apart.
    public static var edge: Color { shown.edge }
    /// Only drawn with Increase Contrast: see `contrastEdge(_:if:)`.
    public static var contrastEdge: Color { shown.contrastEdge }
    public static var shadow: Color { shown.shadow }
    /// Under what floats over the page: a panel, a card that is held.
    public static func shadow(_ strength: Double) -> Color { .black.opacity(strength) }
    /// Over the page while something in front of it wants an answer.
    public static func dim(_ strength: Double) -> Color { .black.opacity(strength) }

    public static var accent: Color { shown.accent }
    /// Words and symbols on the accent colour.
    public static var onAccent: Color { shown.onAccent }
    /// Over the accent on the main button. Bitlathe's is too light for white text by itself (3.9:1); a theme's is not, and
    /// may have dark text on it, which a darker shade would hide.
    public static func mainShade(isDone: Bool, isHovering: Bool) -> Color {
        if Theme.shown.isStandard { return .black.opacity(isDone ? 0.36 : isHovering ? 0.3 : MainButtonStyle.shade) }
        return shown.shade.opacity(isDone ? 0.18 : isHovering ? 0.1 : 0)
    }
    /// Behind what floats over the page: a hint, a small panel. The system's material, or a theme's solid chrome.
    public static var floating: AnyShapeStyle { shown.page == nil ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(chrome) }
    /// The strip under the sidebar.
    public static var bar: AnyShapeStyle { shown.page == nil ? AnyShapeStyle(.bar) : AnyShapeStyle(chrome) }
    /// A large, quiet card.
    public static var card: AnyShapeStyle { shown.page == nil ? AnyShapeStyle(.quaternary.opacity(0.5)) : AnyShapeStyle(raised) }
    public static var star: Color { shown.hue(.yellow) }
    public static func hue(_ hue: Hue) -> Color { shown.hue(hue) }

    // MARK: For AppKit

    public static var nsText: NSColor { shown.nsText }
    public static var nsSecondary: NSColor { shown.nsSecondary }
    /// Behind selected text, in the window in front and in the others.
    public static var selection: NSColor { shown.selection }
    public static var idleSelection: NSColor { shown.idleSelection }
    /// Behind a word that was searched for.
    public static var find: NSColor { shown.find }
    /// On the bubble the system shows a match in, which is yellow whatever the theme.
    public static let foundText = NSColor.black
    /// What a comparison took away and what it added, at full strength: washes and marks are made from it.
    public static var removed: NSColor { shown.nsRed }
    public static var added: NSColor { shown.nsGreen }
    /// What is still there, in another place.
    public static var moved: NSColor { shown.nsMoved }
    /// The line under a mistake.
    public static var mistake: NSColor { shown.nsRed }
    /// Behind a part of a text that something is said about.
    static func mark(_ style: Annotation.Style) -> NSColor { shown.mark(style) }
}
