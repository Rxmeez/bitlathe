import AppKit
@testable import BitlatheUI
import SwiftUI
@testable import BitlatheTools
@testable import BitlatheCore
import XCTest

/// Every pair of a grey or a status colour and what it stands on, measured as it is drawn: 4.5:1 for text, in light and dark.
@MainActor
final class PaletteContrastTests: XCTestCase {
    private typealias RGB = (r: Double, g: Double, b: Double)

    /// The colour as it comes out over `back`: most of the palette's surfaces are tints.
    private func drawn(_ color: NSColor, over back: RGB, _ look: NSAppearance) -> RGB {
        var out = back
        look.performAsCurrentDrawingAppearance {
            guard let c = color.usingColorSpace(.sRGB) else { return XCTFail("\(color) has no sRGB value") }
            let a = Double(c.alphaComponent)
            func mix(_ own: CGFloat, _ under: Double) -> Double { Double(own) * a + under * (1 - a) }
            out = (mix(c.redComponent, back.r), mix(c.greenComponent, back.g), mix(c.blueComponent, back.b))
        }
        return out
    }
    private func drawn(_ color: Color, over back: RGB, _ look: NSAppearance) -> RGB { drawn(NSColor(color), over: back, look) }

    private func contrast(_ a: RGB, _ b: RGB) -> Double {
        func light(_ c: RGB) -> Double {
            let v = [c.r, c.g, c.b].map { $0 <= 0.03928 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * v[0] + 0.7152 * v[1] + 0.0722 * v[2]
        }
        let l = [light(a), light(b)].sorted()
        return (l[1] + 0.05) / (l[0] + 0.05)
    }

    func testTextCanBeReadOnEverythingItStandsOn() throws {
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let look = try XCTUnwrap(NSAppearance(named: name))
            let theme = EditorTheme.named("bitlathe"), dark = name == .darkAqua
            let black: RGB = (0, 0, 0)
            let page = drawn(NSColor(hex: Surface.plain.background(theme, dark: dark)), over: black, look)
            let field = drawn(Palette.field, over: page, look)
            let chrome = drawn(Palette.chrome, over: page, look)
            let surfaces: [(String, RGB)] = [
                ("the page", page), ("a field", field), ("the chrome", chrome), ("a pane's title", drawn(Palette.paneTitle, over: page, look)),
                ("a menu", drawn(Palette.raised, over: page, look)), ("the one in use, in a footer", drawn(Palette.inUse, over: page, look)),
                ("the chosen segment", drawn(Palette.chosen, over: page, look)),
            ]
            for (surface, back) in surfaces {
                let inks: [(String, Color)] = [("subtle", Palette.subtle), ("success", Palette.success), ("warning", Palette.warning), ("danger", Palette.danger)]
                for (ink, color) in inks where surface != "the chosen segment" {
                    XCTAssertGreaterThanOrEqual(contrast(drawn(color, over: back, look), back), 4.5, "\(ink) on \(surface), dark: \(dark)")
                }
                XCTAssertGreaterThanOrEqual(contrast(drawn(NSColor.labelColor, over: back, look), back), 4.5, "text on \(surface), dark: \(dark)")
            }
            XCTAssertGreaterThanOrEqual(contrast(drawn(Palette.placeholder, over: field, look), field), 4.5, "a placeholder in a field, dark: \(dark)")
            let numbers = drawn(NSColor(hex: dark ? theme.dark.gutterText : theme.light.gutterText), over: page, look)
            XCTAssertGreaterThanOrEqual(contrast(numbers, page), 4.5, "line numbers, dark: \(dark)")
            // The chip of what is on screen can be told from the page at a glance.
            XCTAssertGreaterThan(contrast(drawn(Palette.inUse, over: page, look), page), 1.18, "the one in use, dark: \(dark)")
            // A field is found by its line, which has to differ from the page more than its fill does.
            let line = drawn(Palette.edge, over: field, look)
            XCTAssertGreaterThan(contrast(line, page), contrast(field, page), "a field's edge, dark: \(dark)")
        }
    }

    func testTheMainButtonsWordsCanBeRead() throws {
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let look = try XCTUnwrap(NSAppearance(named: name))
            for accent in [StandardPalette.appAccentLight, StandardPalette.appAccentDark, Color(nsColor: .systemBlue)] {
                let fill = drawn(Color.black.opacity(MainButtonStyle.shade), over: drawn(accent, over: (1, 1, 1), look), look)
                XCTAssertGreaterThanOrEqual(contrast((1, 1, 1), fill), 4.5, "white on \(accent), \(name.rawValue)")
            }
        }
    }

    func testTwoPartsKeepToTheMiddleOfABigWindow() {
        XCTAssertEqual(PageColumn.width(available: 1700, isWide: true, isPair: true), Layout.pairWidth)
        XCTAssertEqual(PageColumn.width(available: 900, isWide: true, isPair: true), 900 - 2 * Space.xl, "a small one is used whole")
        XCTAssertEqual(PageColumn.width(available: 1700, isWide: true), 1700 - 2 * Space.xl, "a document still has the window")
    }
}

/// Symbols and words say what a fact is. An emoji has its own colours and its own size, and reads aloud as its name.
final class PlainFactsTests: XCTestCase {
    func testNoFactCarriesAnEmoji() async throws {
        for id in ["jwt.debug", "env.inspect", "time.unix", "hash.generate", "gha.visualize", "cert.x509", "url.parse", "json.format", "cron.parse"] {
            let tool = try XCTUnwrap(ToolCatalog.all.first { $0.id == id }, id)
            for sample in tool.samples {
                guard let out = try? await tool.run(ToolInput(text: sample.input), options: sample.options) else { continue }
                for row in out.metadata {
                    let marks = (row.label + row.value).unicodeScalars.filter { $0.properties.isEmojiPresentation || $0.value == 0xFE0F }
                    XCTAssertTrue(marks.isEmpty, "\(tool.id): \(row.label) \(row.value)")
                }
            }
        }
    }

    func testCardsAboveOneAnotherKeepTheirDistance() {
        func card(_ id: String) -> Diagram.Node {
            Diagram.Node(id: id, title: id, subtitle: "ubuntu-latest", badge: "matrix", symbol: "gearshape", tone: .other, lines: ["checkout", "npm ci", "npm test"])
        }
        let frames = DiagramGeometry(Diagram(title: "", nodes: ["a", "b", "c"].map(card), edges: [.init("a", "b"), .init("a", "c")])).frames
        guard let b = frames["b"], let c = frames["c"] else { return XCTFail("a card has no place") }
        XCTAssertEqual(max(b.minY, c.minY) - min(b.maxY, c.maxY), Space.xl)
    }
}
