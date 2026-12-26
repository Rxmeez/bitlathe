import AppKit
@testable import BitlatheCore
@testable import BitlatheUI
import SwiftUI
import XCTest

/// Every pair of an ink and what it stands on, in every theme, on both sides, with and without Increase Contrast,
/// measured as it is drawn.
@MainActor
final class ThemeTests: XCTestCase {
    private typealias RGB = SIMD3<Double>

    private func drawn(_ color: NSColor, over back: RGB, _ look: NSAppearance) -> RGB {
        var out = back
        look.performAsCurrentDrawingAppearance {
            guard let c = color.usingColorSpace(.sRGB) else { return XCTFail("\(color) has no sRGB value") }
            let a = Double(c.alphaComponent)
            out = RGB(Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent)) * a + back * (1 - a)
        }
        return out
    }
    private func drawn(_ color: Color, over back: RGB, _ look: NSAppearance) -> RGB { drawn(NSColor(color), over: back, look) }

    private func contrast(_ a: RGB, _ b: RGB) -> Double {
        func light(_ c: RGB) -> Double {
            func linear(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(c.x) + 0.7152 * linear(c.y) + 0.0722 * linear(c.z)
        }
        let l = [light(a), light(b)].sorted()
        return (l[1] + 0.05) / (l[0] + 0.05)
    }

    private struct Case { let theme: Theme, look: NSAppearance, goal: Double, name: String, isDark: Bool }
    private func cases() throws -> [Case] {
        try Theme.all.filter { !$0.isStandard }.flatMap { theme in
            try [NSAppearance.Name.aqua, .darkAqua].map { look in
                Case(theme: theme, look: try XCTUnwrap(NSAppearance(named: look)), goal: NSAppearance.isContrastForced ? 7 : 4.5,
                     name: "\(theme.name), \(look == .darkAqua ? "dark" : "light")\(NSAppearance.isContrastForced ? ", more contrast" : "")", isDark: look == .darkAqua)
            }
        }
    }

    /// As the setting is, and with Increase Contrast.
    private func forEachCase(_ check: (Case) throws -> Void) throws {
        let was = NSAppearance.isContrastForced
        defer { NSAppearance.isContrastForced = was }
        for isForced in [false, true] {
            NSAppearance.isContrastForced = isForced
            try cases().forEach(check)
        }
    }

    func testEveryInkCanBeReadOnEverythingItStandsOn() throws {
        try forEachCase { c in
            let t = c.theme.colors, black = RGB(repeating: 0)
            let page = drawn(try XCTUnwrap(t.page), over: black, c.look)
            let bases = [("the page", page), ("the chrome", drawn(t.chrome, over: page, c.look)), ("a pane's title", drawn(t.paneTitle, over: page, c.look))]
            let surfaces = bases + bases.map { ("a field on \($0.0)", drawn(t.raised, over: $0.1, c.look)) } + [("the one in use, in a footer", drawn(t.inUse, over: page, c.look))]
            let inks = [("text", t.text), ("secondary", t.secondary), ("subtle", t.subtle), ("placeholder", t.placeholder), ("success", t.success),
                        ("warning", t.warning), ("danger", t.danger), ("the accent", t.accent)] + Hue.allCases.map { ("\($0)", t.hue($0)) }
            for (surface, back) in surfaces {
                for (ink, color) in inks { XCTAssertGreaterThanOrEqual(contrast(drawn(color, over: back, c.look), back), c.goal, "\(ink) on \(surface), \(c.name)") }
            }
            // On a tint of itself (a warning's strip, a badge), and text on a chosen row.
            for (surface, back) in bases.prefix(2) {
                for (ink, color) in inks.dropFirst(4) {
                    let tint = drawn(color.opacity(0.14), over: back, c.look)
                    XCTAssertGreaterThanOrEqual(contrast(drawn(color, over: tint, c.look), tint), 4.5, "\(ink) on its own tint on \(surface), \(c.name)")
                }
                let row = drawn(t.accent.opacity(0.14), over: back, c.look)
                XCTAssertGreaterThanOrEqual(contrast(drawn(t.text, over: row, c.look), row), c.goal, "text on a chosen row, \(c.name)")
                XCTAssertGreaterThanOrEqual(contrast(drawn(t.subtle, over: row, c.look), row), c.goal, "subtle on a chosen row, \(c.name)")
            }
            let chosen = drawn(t.chosen, over: page, c.look)
            XCTAssertGreaterThanOrEqual(contrast(drawn(t.text, over: chosen, c.look), chosen), c.goal, "text on the chosen segment, \(c.name)")
        }
    }

    func testTheMainButtonCanBeReadAndSeen() throws {
        try forEachCase { c in
            let t = c.theme.colors, page = drawn(try XCTUnwrap(t.page), over: RGB(repeating: 0), c.look)
            let fill = drawn(t.accent, over: page, c.look)
            for shade in [0, 0.1, 0.18] {
                let back = drawn(t.shade.opacity(shade), over: fill, c.look)
                XCTAssertGreaterThanOrEqual(contrast(drawn(t.onAccent, over: back, c.look), back), 4.5, "words on the main button, \(c.name)")
                XCTAssertGreaterThanOrEqual(contrast(back, page), 3, "the main button on the page, \(c.name)")
            }
        }
    }

    func testTextCanBeReadWhereSomethingIsMarked() throws {
        try forEachCase { c in
            let t = c.theme.colors, page = drawn(try XCTUnwrap(t.page), over: RGB(repeating: 0), c.look), text = drawn(t.nsText, over: page, c.look)
            XCTAssertGreaterThanOrEqual(contrast(text, drawn(t.selection, over: page, c.look)), 4.5, "selected text, \(c.name)")
            XCTAssertGreaterThanOrEqual(contrast(text, drawn(t.idleSelection, over: page, c.look)), 4.5, "selected text in another window, \(c.name)")
            for style in [Annotation.Style.match, .group, .error, .warning, .added, .removed, .info] {
                let back = drawn(t.mark(style), over: page, c.look)
                XCTAssertGreaterThanOrEqual(contrast(text, back), 4.5, "text on a mark (\(style)), \(c.name)")
            }
            // What is found is marked over the text: multiplied on a light page, and laid over a dark one.
            let marker = drawn(t.find, over: page, c.look), share = c.isDark ? 0.35 : 0.6
            func marked(_ under: RGB) -> RGB { c.isDark ? marker * share + under * (1 - share) : under * marker * share + under * (1 - share) }
            XCTAssertGreaterThanOrEqual(contrast(marked(text), marked(page)), 4.5, "a word that was found, \(c.name)")
        }
    }

    func testCodeCanBeReadInEveryCombination() {
        func rgb(_ c: UInt32) -> RGB { RGB(Double(c >> 16 & 0xFF), Double(c >> 8 & 0xFF), Double(c & 0xFF)) / 255 }
        for theme in Theme.all {
            for id in [EditorTheme.sameAsTheme] + EditorTheme.all.map(\.id) {
                for (strong, goal) in [(false, 4.5), (true, theme.isStandard ? 4.5 : 7)] {
                    let code = EditorTheme.colors(id, with: theme, contrast: strong)
                    for (side, c, field) in [("light", code.light, (0.0, 0.025)), ("dark", code.dark, (1.0, 0.06))] {
                        let page = rgb(c.background), inField = page * (1 - field.1) + RGB(repeating: field.0) * field.1
                        let inks = [c.text, c.keyword, c.string, c.number, c.comment, c.key, c.punctuation, c.tag, c.attribute]
                        for ink in inks {
                            for back in [page, inField, rgb(c.currentLine)] {
                                XCTAssertGreaterThanOrEqual(contrast(rgb(ink), back), goal, "\(String(ink, radix: 16)) in \(id) with \(theme.name), \(side)")
                            }
                        }
                        XCTAssertGreaterThanOrEqual(contrast(rgb(c.gutterText), rgb(c.gutter)), goal, "line numbers in \(id) with \(theme.name), \(side)")
                    }
                }
            }
        }
    }

    // MARK: The default

    func testBitlathesOwnLookIsMadeOfTheSameColoursAsBefore() {
        let t = Theme.standard.colors
        XCTAssertEqual([t.subtle, t.placeholder, t.success, t.warning, t.danger, t.chosen, t.raised, t.field, t.inUse, t.separator, t.chrome, t.paneTitle, t.edge],
                       [StandardPalette.subtle, StandardPalette.placeholder, StandardPalette.success, StandardPalette.warning, StandardPalette.danger, StandardPalette.chosen,
                        StandardPalette.raised, StandardPalette.field, StandardPalette.inUse, StandardPalette.separator, StandardPalette.chrome, StandardPalette.paneTitle, StandardPalette.edge])
        XCTAssertEqual(t.text, .primary)
        XCTAssertEqual(EditorTheme.colors(EditorTheme.sameAsTheme, with: .standard, contrast: false), EditorTheme.all[0])
        XCTAssertEqual(Theme.named("no such theme").id, Theme.standard.id)
    }

    // MARK: Settings

    private func settings(_ values: [String: Any] = [:]) throws -> (BitlatheCore.Settings, UserDefaults) {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "bl.tests.\(UUID().uuidString)"))
        for (key, value) in values { defaults.set(value, forKey: "bl." + key) }
        return (BitlatheCore.Settings(defaults: defaults), defaults)
    }

    func testCodeColoursThatWereChosenBeforeThemesAreKept() throws {
        XCTAssertEqual(try settings(["editorTheme": "midnight"]).0.editorTheme, "midnight")
        XCTAssertEqual(try settings(["editorTheme": "bitlathe"]).0.editorTheme, EditorTheme.sameAsTheme)
        XCTAssertEqual(try settings().0.editorTheme, EditorTheme.sameAsTheme)
        XCTAssertEqual(try settings().0.theme, Theme.standard.id)
        // Under Bitlathe's own look they still bring their page with them.
        let midnight = EditorTheme.named("midnight")
        XCTAssertEqual(EditorTheme.colors("midnight", with: .standard, contrast: false).dark.background, midnight.dark.background)
    }

    func testWhatIsOnlyTriedIsNotSaved() throws {
        let (settings, defaults) = try settings(["theme": "nord", "appearance": "light"])
        settings.triedTheme = "dracula"; settings.triedAppearance = .dark
        XCTAssertEqual(settings.shownTheme, "dracula"); XCTAssertEqual(settings.shownAppearance, .dark)
        settings.triedTheme = nil; settings.triedAppearance = nil
        XCTAssertEqual(settings.shownTheme, "nord"); XCTAssertEqual(settings.shownAppearance, .light)
        XCTAssertEqual(defaults.string(forKey: "bl.theme"), "nord")
    }

    // MARK: The code

    /// A colour written into a view stays the same in every theme. They belong in Tokens.swift and Themes.swift.
    func testNoViewNamesAColourItself() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let names = "black|white|gray|red|green|blue|orange|yellow|purple|pink|teal|indigo|brown|mint|cyan"
        let written = try NSRegularExpression(pattern: #"Color\.(primary|secondary|accentColor|\#(names))\b|NSColor\.(system[A-Z]\w+|\w*[lL]abelColor|\#(names)|\w*(Background|Highlight|Text|Separator)Color)\b|"#
            + #"Color\((red|white|hue|\.sRGB)|NSColor\((srgb|red|white|calibrated|device)|[(:?] ?\.(\#(names)|accentColor|primary|secondary|tertiary|quaternary)(\)|,|\.opacity| :|$)|(regular|thin|thick|ultraThin)Material"#)
        // Data, not decoration: a swatch shows the colour it was given.
        let allowed = ["Tokens.swift", "Themes.swift", "Swatch.swift"]
        var found: [String] = []
        for folder in ["Sources/BitlatheUI", "Sources/BitlatheTools/Views", "App"] {
            for case let file as URL in try XCTUnwrap(FileManager.default.enumerator(at: root.appending(path: folder), includingPropertiesForKeys: nil))
            where file.pathExtension == "swift" && !allowed.contains(file.lastPathComponent) {
                for (i, line) in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").enumerated() {
                    let line = line.replacing(/hue\(\.\w+\)/, with: "")
                    if written.firstMatch(in: line, range: NSRange(location: 0, length: line.utf16.count)) != nil { found.append("\(file.lastPathComponent):\(i + 1) \(line.trimmingCharacters(in: .whitespaces))") }
                }
            }
        }
        XCTAssertEqual(found, [])
    }
}
