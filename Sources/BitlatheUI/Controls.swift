import SwiftUI
import AppKit
import BitlatheCore

// The controls that the home screen and the tool screens are both made of, so that they are one app.

/// A key combination, drawn small and quiet.
public struct Keycap: View {
    let keys: String
    public init(_ keys: String) { self.keys = keys }
    public var body: some View {
        Text(keys)
            .font(.caption.monospacedDigit())
            .foregroundStyle(Palette.subtle)
            .accessibilityHidden(true)
    }
}

/// Nothing but its label, until the pointer is over it or it is on: then a tone behind it. Secondary actions must be
/// findable, not loud.
public struct QuietButtonStyle: ButtonStyle {
    let isOn: Bool
    public init(isOn: Bool = false) { self.isOn = isOn }
    public func makeBody(configuration: Configuration) -> some View { Drawn(configuration: configuration, isOn: isOn) }

    private struct Drawn: View {
        let configuration: Configuration
        let isOn: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false
        var body: some View {
            configuration.label
                .foregroundStyle(isEnabled && (hovering || isOn) ? .primary : .secondary)
                .opacity(isEnabled ? 1 : 0.5)
                .frame(minWidth: Layout.iconButton, minHeight: Layout.iconButton)
                .background(isOn || (hovering && isEnabled) ? Palette.raised : .clear, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// A borderless symbol.
public struct QuietIconButton: View {
    let title: String
    let symbol: String
    let help: String
    let action: () -> Void

    public init(_ title: String, symbol: String, help: String? = nil, action: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.help = help ?? title; self.action = action
    }

    public var body: some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(QuietButtonStyle())
            .help(help)
            .accessibilityLabel(title)
    }
}

/// A menu behind such a symbol.
public struct QuietMenu<Content: View>: View {
    let title: String
    let symbol: String
    let content: Content
    public init(_ title: String = "More actions", symbol: String = "ellipsis", @ViewBuilder content: () -> Content) {
        self.title = title; self.symbol = symbol; self.content = content()
    }

    public var body: some View {
        Menu { content } label: { Image(systemName: symbol) }
            .menuStyle(.button)
            .buttonStyle(QuietButtonStyle())
            .menuIndicator(.hidden)
            .fixedSize()
            .help(title)
            .accessibilityLabel(title)
    }
}

/// One of several, as a word that opens a menu. The system's own has an accent-coloured end, which beside Copy is one
/// coloured control too many. `fills`: as wide as the place it is given, so that several line up.
public struct ChoiceMenu: View {
    let title: String
    let choices: [OptionChoice]
    @Binding var selection: String
    let fills: Bool
    public init(_ title: String, _ choices: [OptionChoice], selection: Binding<String>, fills: Bool = false) {
        self.title = title; self.choices = choices; _selection = selection; self.fills = fills
    }

    private var chosen: String { choices.first { $0.value == selection }?.label ?? selection }

    public var body: some View {
        Menu {
            Picker(title, selection: $selection) { ForEach(choices) { Text($0.label).tag($0.value) } }.pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: Space.xs) {
                Text(chosen).foregroundStyle(.primary).lineLimit(1)
                if fills { Spacer(minLength: 0) }
                Image(systemName: "chevron.up.chevron.down").imageScale(.small)
            }
            .font(.callout)
            .padding(.horizontal, Space.sm)
        }
        .menuStyle(.button)
        .buttonStyle(QuietButtonStyle(isOn: true))
        .menuIndicator(.hidden)
        .fixedSize(horizontal: !fills, vertical: true)
        .accessibilityLabel(title)
        .accessibilityValue(chosen)
    }
}

/// "Original ⌘E": the text as it was given, in place of what was made of it.
public struct OriginalToggle: View {
    let title: String
    let isOn: Bool
    /// The text was changed by hand: the other way to see it is formatted again.
    let formats: Bool
    let action: () -> Void
    public init(title: String = "Original", isOn: Bool, formats: Bool = false, action: @escaping () -> Void) {
        self.title = title; self.isOn = isOn; self.formats = formats; self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: Space.sm) {
                Text(formats ? "Format" : title)
                Keycap("⌘E")
            }
            .font(.callout)
            .padding(.horizontal, Space.sm)
        }
        .buttonStyle(QuietButtonStyle(isOn: isOn))
        .fixedSize()
        .help(formats ? "Format the text as you have changed it (⌘E)" : isOn ? "Back to the answer (⌘E)" : "See and edit the text as you gave it (⌘E)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// At the end of a folded source: how much there is of it, and the way to open it.
public struct SourceToggle: View {
    let size: String
    let isOpen: Bool
    let action: () -> Void
    public init(size: String, isOpen: Bool, action: @escaping () -> Void) { self.size = size; self.isOpen = isOpen; self.action = action }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: Space.sm) {
                Text(size).foregroundStyle(.secondary)
                Image(systemName: "chevron.down").imageScale(.small).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
                Keycap("⌘E")
            }
            .font(.caption)
            .monospacedDigit()
            .padding(.horizontal, Space.sm)
        }
        .buttonStyle(QuietButtonStyle())
        .fixedSize()
        .help(isOpen ? "Fold it away (⌘E)" : "Show and edit all of it (⌘E)")
        .accessibilityLabel(isOpen ? "Fold the source away" : "Show the whole source")
    }

    /// "172 characters", "14 lines", or bytes where counting would take a while.
    public static func size(of text: String) -> String {
        let bytes = text.utf8.count
        // Asked for on every redraw: past this, the size in bytes says as much.
        if bytes > 500_000 { return ByteFormatter.string(bytes) }
        let lines = text.utf8.reduce(1) { $1 == 10 ? $0 + 1 : $0 } - (text.hasSuffix("\n") ? 1 : 0)
        return lines == 1 ? "\(text.count.formatted()) characters" : "\(lines.formatted()) lines"
    }
}

/// The one filled control on a screen. It answers a copy itself: the label turns into a tick, in place.
public struct MainCopyButton: View {
    let title: String
    let isCopied: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.compactHeader) private var compact
    @State private var hovering = false

    public init(title: String, isCopied: Bool, action: @escaping () -> Void) {
        self.title = title; self.isCopied = isCopied; self.action = action
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.small + Space.xxs, style: .continuous)
        Button(action: action) {
            ZStack {
                // Both labels are always laid out, so the button keeps its width.
                HStack(spacing: Space.sm) {
                    Text(title).fontWeight(.semibold)
                    if !compact { Text("⌘↩").font(.callout).opacity(0.85) }
                }
                .opacity(isCopied ? 0 : 1)
                .animation(isCopied ? Motion.animation(Motion.leave) : Motion.arrive, value: isCopied)
                Label("Copied", systemImage: "checkmark").fontWeight(.semibold)
                    .opacity(isCopied ? 1 : 0)
                    .animation(isCopied ? Motion.arrive : Motion.animation(Motion.leave), value: isCopied)
            }
            .foregroundStyle(isEnabled ? AnyShapeStyle(.white) : AnyShapeStyle(Palette.subtle))
            .padding(.horizontal, Space.md)
            .frame(height: Layout.iconButton + Space.xs)
            // A shade under the accent, which alone is too light for white text (3.9:1).
            .background(Color.black.opacity(!isEnabled ? 0 : isCopied ? 0.36 : hovering ? 0.12 : 0.2), in: shape)
            // Nothing to copy: a plain button, still easy to read.
            .background(isEnabled ? Palette.accent : Palette.raised, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(AsDrawn())
        .fixedSize()
        .onHover { hovering = $0 }
        .animation(Motion.animation(Motion.normal), value: isCopied)
        .animation(Motion.animation(), value: isEnabled)
        .help("Copy the answer (⌘↩)")
        .accessibilityLabel(isCopied ? "Copied" : title)
    }
}

/// Leaves the label as it is. The plain style greys out what is disabled, on top of the quiet colours it already has.
private struct AsDrawn: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.85 : 1) }
}

extension EnvironmentValues {
    /// Set on a header when there is not room for all of it: controls drop their shortcuts and shorten.
    @Entry public var compactHeader = false
}

/// A tool screen's Copy, and its tick, whichever way the result was copied.
public struct CopyAnswerButton: View {
    @Bindable var session: ToolSession
    let title: String
    let action: (() -> Void)?
    @State private var isCopied = false
    @State private var forgetting: Task<Void, Never>?
    public init(session: ToolSession, title: String = "Copy", action: (() -> Void)? = nil) {
        self.session = session
        self.title = title
        self.action = action
    }

    public var body: some View {
        MainCopyButton(title: title, isCopied: isCopied) { copy() }
            .background(ReturnKey(.command, enabled: session.copyPayload != nil) { copy() })
            .disabled(session.copyPayload == nil)
            .onChange(of: session.copyCount) { tick() }
    }

    private func copy() {
        if let action { action(); tick() } else { session.copyOutput() }
    }

    private func tick() {
        isCopied = true
        forgetting?.cancel()
        forgetting = Task {
            try? await Task.sleep(for: .milliseconds(1500))
            if !Task.isCancelled { isCopied = false }
        }
    }
}

/// ⌘↩ or ⇧⌘↩, and only exactly that. SwiftUI's own shortcuts take one for the other when both are on screen, so
/// "use the result" would copy it instead.
struct ReturnKey: NSViewRepresentable {
    let modifiers: NSEvent.ModifierFlags
    let enabled: Bool
    let action: () -> Void
    init(_ modifiers: NSEvent.ModifierFlags, enabled: Bool, action: @escaping () -> Void) {
        self.modifiers = modifiers
        self.enabled = enabled
        self.action = action
    }

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) {
        view.modifiers = modifiers
        view.action = enabled ? action : nil
    }

    final class Catcher: NSView {
        var modifiers: NSEvent.ModifierFlags = []
        var action: (() -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            let isReturn = event.keyCode == 36 || event.keyCode == 76
            guard isReturn, event.modifierFlags.intersection([.command, .shift, .option, .control]) == modifiers, let action else {
                return super.performKeyEquivalent(with: event)
            }
            action()
            return true
        }
    }
}
