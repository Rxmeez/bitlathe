import AppKit
import BitlatheCore
import SwiftUI

public extension View {
    /// Goes around everything in a window: controls in the colours of the theme, and the window's own parts too.
    /// Under Bitlathe's own look it changes nothing.
    func themed() -> some View { modifier(Themed()) }

    /// Text that says nothing about its colour is in the theme's. Not for a list with headings: the system has a quieter
    /// colour for those, which this would take the place of.
    func themedText() -> some View { modifier(ThemedText()) }

    /// A list or a form on a surface of the theme instead of the system's.
    func themedBackground(_ surface: ThemedSurface) -> some View { modifier(ThemedScroll(surface: surface)) }
}

public enum ThemedSurface { case page, chrome }

private struct Themed: ViewModifier {
    func body(content: Content) -> some View {
        let theme = Theme.shown
        ZStack {
            content
            bar(theme)
        }
        .tint(theme.isStandard ? nil : theme.colors.accent)
        .background(WindowColours(id: theme.id, colour: theme.isStandard ? nil : NSColor(theme.colors.chrome)))
    }

    /// Beside the content and not on it, and of no fixed type: a view that could ask for a colour of the toolbar is enough
    /// to take the system's own away, even while it does not ask.
    private func bar(_ theme: Theme) -> AnyView {
        guard !theme.isStandard else { return AnyView(EmptyView()) }
        return AnyView(Color.clear.frame(width: 0, height: 0)
            .toolbarBackground(theme.colors.chrome, for: .windowToolbar)
            .toolbarBackground(.visible, for: .windowToolbar)
            .accessibilityHidden(true))
    }
}

private struct ThemedText: ViewModifier {
    func body(content: Content) -> some View {
        let theme = Theme.shown
        content.foregroundStyle(theme.isStandard ? AnyShapeStyle(.foreground) : AnyShapeStyle(theme.colors.text))
    }
}

/// The heading of a group in a list.
public struct ListHeading: View {
    let title: String
    public init(_ title: String) { self.title = title }
    public var body: some View {
        if Theme.shown.isStandard { Text(title) } else { Text(title).foregroundStyle(Palette.subtle) }
    }
}

private struct ThemedScroll: ViewModifier {
    let surface: ThemedSurface
    func body(content: Content) -> some View {
        let isStandard = Theme.shown.isStandard
        content
            .scrollContentBackground(isStandard ? .automatic : .hidden)
            .background(isStandard ? Color.clear : surface == .page ? Surface.plain.color : Palette.chrome)
    }
}

/// The title bar and what shows around the content.
private struct WindowColours: NSViewRepresentable {
    let id: String
    let colour: NSColor?

    func makeNSView(context: Context) -> Reader { Reader() }
    func updateNSView(_ view: Reader, context: Context) { view.show(colour) }

    final class Reader: NSView {
        private var colour: NSColor?
        private var own: (colour: NSColor?, isTransparent: Bool)?

        func show(_ colour: NSColor?) { self.colour = colour; apply() }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); apply() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private func apply() {
            guard let window, window.styleMask.contains(.titled) else { return }
            if let colour {
                if own == nil { own = (window.backgroundColor, window.titlebarAppearsTransparent) }
                window.backgroundColor = colour
                window.titlebarAppearsTransparent = true
            } else if let own {
                window.backgroundColor = own.colour
                window.titlebarAppearsTransparent = own.isTransparent
                self.own = nil
            }
        }
    }
}

// MARK: - Preview

/// A theme as it looks: a field with a line of text, a little code and the main button, on its own page.
public struct ThemePreview: View {
    let theme: Theme
    public init(_ theme: Theme) { self.theme = theme }
    @Environment(\.colorScheme) private var scheme

    public var body: some View {
        let colors = theme.colors, code = scheme == .dark ? theme.code.dark : theme.code.light
        VStack(alignment: .leading, spacing: Space.xs + 1) {
            Text("Paste")
                .font(.system(size: 9, weight: .medium)).foregroundStyle(colors.text)
                .padding(.horizontal, Space.xs).frame(maxWidth: .infinity, minHeight: 15, alignment: .leading)
                .background(colors.raised, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(colors.edge))
            (piece("\"id\"", code.key) + piece(": ", code.punctuation) + piece("7", code.number)).lineLimit(1)
            HStack(spacing: Space.xs) {
                piece("\"ok\"", code.string).lineLimit(1)
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(colors.accent)
                    .overlay { Image(systemName: "checkmark").font(.system(size: 6, weight: .heavy)).foregroundStyle(colors.onAccent) }
                    .frame(width: 17, height: 11)
            }
        }
        .padding(Space.xs + Space.xxs)
        .background(Color(nsColor: NSColor(hex: code.background)))
        .accessibilityHidden(true)
    }

    private func piece(_ text: String, _ ink: UInt32) -> Text {
        Text(text).font(.system(size: 9, weight: .medium, design: .monospaced)).foregroundColor(Color(nsColor: NSColor(hex: ink)))
    }
}

/// The same in one line, beside a theme's name.
public struct ThemeDots: View {
    let theme: Theme
    public init(_ theme: Theme) { self.theme = theme }
    @Environment(\.colorScheme) private var scheme

    public var body: some View {
        let code = scheme == .dark ? theme.code.dark : theme.code.light
        HStack(spacing: 3) {
            Circle().fill(theme.colors.accent).frame(width: 8, height: 8)
            ForEach(Array([code.key, code.string, code.number, code.keyword].enumerated()), id: \.offset) { _, ink in
                Circle().fill(Color(nsColor: NSColor(hex: ink))).frame(width: 8, height: 8)
            }
        }
        .padding(.horizontal, Space.xs + Space.xxs).padding(.vertical, Space.xs)
        .background(Color(nsColor: NSColor(hex: code.background)), in: Capsule())
        .overlay(Capsule().strokeBorder(theme.colors.edge))
        .accessibilityHidden(true)
    }
}
