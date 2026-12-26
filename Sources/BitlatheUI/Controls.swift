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
                .foregroundStyle(isEnabled && (hovering || isOn) ? Color.primary : Palette.subtle)
                .opacity(isEnabled ? 1 : 0.5)
                .frame(minWidth: Layout.iconButton, minHeight: Layout.iconButton)
                .background(isOn || (hovering && isEnabled) ? Palette.raised : .clear, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                .contrastEdge(Radius.small, if: isOn)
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

/// One of a few, all in view. Of the same family as `ChoiceMenu` and the fields: as tall, on the same tone, no bezel.
/// ← and → move the choice while it has the keyboard, and VoiceOver hears the system's own picker.
public struct ChoiceSegments<Value: Hashable>: View {
    public struct Segment: Identifiable {
        public let value: Value
        public let label: String
        public let symbol: String?
        public var id: Value { value }
        /// With a symbol the label is what the pointer and VoiceOver are told.
        public init(_ value: Value, _ label: String, symbol: String? = nil) { self.value = value; self.label = label; self.symbol = symbol }
    }

    let title: String
    let segments: [Segment]
    @Binding var selection: Value
    @FocusState private var hasFocus: Bool

    public init(_ title: String, _ segments: [Segment], selection: Binding<Value>) {
        self.title = title; self.segments = segments; _selection = selection
    }

    /// Makes each of them a stop for Tab, on a screen that has those.
    public func tabStops(order: Int) -> Self { var copy = self; copy.order = order; return copy }
    private var order: Int?

    public var body: some View {
        HStack(spacing: 0) {
            ForEach(segments) { segment in
                SegmentButton(segment: segment, isChosen: segment.value == selection) { selection = segment.value }
                    .modifier(SegmentStop(id: "\(title) \(segment.label)", order: order, label: segment.label) { selection = segment.value })
            }
        }
        .padding(Space.xxs)
        .frame(height: Layout.iconButton)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
        .controlRing(hasFocus)
        .fixedSize()
        .focusable(interactions: .activate)
        .focusEffectDisabled()
        .focused($hasFocus)
        .onMoveCommand { direction in
            if direction == .left { move(-1) } else if direction == .right { move(1) }
        }
        .accessibilityRepresentation {
            Picker(title, selection: $selection) { ForEach(segments) { Text($0.label).tag($0.value) } }.pickerStyle(.segmented)
        }
    }

    private func move(_ by: Int) {
        guard let i = segments.firstIndex(where: { $0.value == selection }), segments.indices.contains(i + by) else { return }
        selection = segments[i + by].value
    }

    private struct SegmentButton: View {
        let segment: Segment
        let isChosen: Bool
        let choose: () -> Void
        @State private var hovering = false
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Radius.small - Space.xxs, style: .continuous)
            Button(action: choose) {
                Group { if let symbol = segment.symbol { Image(systemName: symbol) } else { Text(segment.label) } }
                    .font(.callout)
                    .foregroundStyle(isChosen || hovering ? Color.primary : Palette.subtle)
                    .padding(.horizontal, Space.sm)
                    .frame(maxHeight: .infinity)
                    .background { if isChosen { shape.fill(Palette.chosen).overlay(shape.strokeBorder(Palette.edge)) } }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            .onHover { hovering = $0 }
            .help(segment.symbol == nil ? "" : segment.label)
        }
    }
}

private struct SegmentStop: ViewModifier {
    let id: String
    let order: Int?
    let label: String
    let press: () -> Void
    func body(content: Content) -> some View {
        if let order { content.tabStop(id, order: order, label: label, press: press) } else { content }
    }
}

public extension ChoiceSegments where Value == String {
    init(_ title: String, _ choices: [OptionChoice], selection: Binding<String>) {
        self.init(title, choices.map { Segment($0.value, $0.label) }, selection: selection)
    }
}

extension View {
    /// Around the control that has the keyboard.
    public func controlRing(_ isOn: Bool) -> some View {
        overlay { if isOn { RoundedRectangle(cornerRadius: Radius.small, style: .continuous).strokeBorder(Palette.accent, lineWidth: Layout.focusRing) } }
    }

    /// Where something is typed: the tone of the other controls, and a line, as a field has to be found while it is empty.
    public func fieldBox(hasFocus: Bool, height: CGFloat? = Layout.iconButton) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
        return frame(height: height)
            .background(Palette.raised, in: shape)
            .overlay(shape.strokeBorder(Palette.edge))
            .controlRing(hasFocus)
    }
}

extension View {
    /// macOS puts a button of its own beside the caret, over whatever is there. Data and patterns are not prose to rewrite.
    @ViewBuilder
    public func withoutWritingTools() -> some View {
        if #available(macOS 15.0, *) { writingToolsBehavior(.disabled) } else { self }
    }

    /// What an empty field asks for. Drawn here because a field on macOS keeps to its own grey for a prompt, whatever colour
    /// it is given, and that one is too faint to read (1.8:1 on a light page). The field needs a label of its own.
    public func placeholder(_ text: String, isShown: Bool) -> some View {
        background(alignment: .leading) {
            if isShown { Text(verbatim: text).foregroundStyle(Palette.placeholder).lineLimit(1).accessibilityHidden(true) }
        }
    }
}

/// A line of text among other controls.
public struct QuietField: View {
    let title: String
    let example: String
    let isSecret: Bool
    @Binding var text: String
    @FocusState private var hasFocus: Bool
    public init(_ title: String, text: Binding<String>, example: String = "", isSecret: Bool = false) {
        self.title = title; _text = text; self.example = example; self.isSecret = isSecret
    }

    public var body: some View {
        Group {
            if isSecret { SecureField("", text: $text) } else { TextField("", text: $text) }
        }
        .textFieldStyle(.plain)
        .labelsHidden()
        .placeholder(example, isShown: text.isEmpty)
        .font(isSecret ? .callout : .system(.callout, design: .monospaced))
        .focused($hasFocus)
        .padding(.horizontal, Space.sm)
        .fieldBox(hasFocus: hasFocus)
        .accessibilityLabel(title)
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
                Text(size).foregroundStyle(Palette.subtle)
                Image(systemName: "chevron.down").imageScale(.small).foregroundStyle(Palette.subtle)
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

    public init(title: String, isCopied: Bool, action: @escaping () -> Void) {
        self.title = title; self.isCopied = isCopied; self.action = action
    }

    public var body: some View {
        Button(action: action) {
            ZStack {
                // Both labels are always laid out, so the button keeps its width.
                HStack(spacing: Space.sm) {
                    Text(title)
                    if !compact { MainButtonKeys("⌘↩") }
                }
                .opacity(isCopied ? 0 : 1)
                .animation(isCopied ? Motion.animation(Motion.leave) : Motion.arrive, value: isCopied)
                Label("Copied", systemImage: "checkmark").fontWeight(.semibold)
                    .opacity(isCopied ? 1 : 0)
                    .animation(isCopied ? Motion.arrive : Motion.animation(Motion.leave), value: isCopied)
            }
        }
        .buttonStyle(MainButtonStyle(isDone: isCopied))
        .fixedSize()
        .animation(Motion.animation(Motion.normal), value: isCopied)
        .animation(Motion.animation(), value: isEnabled)
        .help("Copy the answer (⌘↩)")
        .accessibilityLabel(isCopied ? "Copied" : title)
    }
}

/// The one thing a screen is for: Copy, or Paste while there is nothing yet. Drawn here rather than by the system, whose
/// prominent button is a brighter gradient, and loses its shortcut in a window that is not in front.
public struct MainButtonStyle: ButtonStyle {
    let isDone: Bool
    public init(isDone: Bool = false) { self.isDone = isDone }
    public func makeBody(configuration: Configuration) -> some View { Drawn(configuration: configuration, isDone: isDone) }

    /// A shade over the accent, which alone is too light for white text (3.9:1).
    static let shade = 0.22

    private struct Drawn: View {
        let configuration: Configuration
        let isDone: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Radius.small + Space.xxs, style: .continuous)
            configuration.label
                .fontWeight(.semibold)
                .foregroundStyle(isEnabled ? AnyShapeStyle(.white) : AnyShapeStyle(Palette.subtle))
                .padding(.horizontal, Space.md)
                .frame(minHeight: Layout.mainButton)
                .background(Color.black.opacity(!isEnabled ? 0 : isDone ? 0.36 : hovering ? 0.3 : MainButtonStyle.shade), in: shape)
                // Nothing to do yet: a plain button, still easy to read.
                .background(isEnabled ? Palette.accent : Palette.raised, in: shape)
                .contentShape(shape)
                .opacity(configuration.isPressed ? 0.85 : 1)
                .onHover { hovering = $0 }
        }
    }
}

/// The shortcut written on such a button.
public struct MainButtonKeys: View {
    let keys: String
    public init(_ keys: String) { self.keys = keys }
    public var body: some View { Text(keys).font(.callout).fontWeight(.regular).opacity(0.85).accessibilityHidden(true) }
}

/// Beside the main button, as tall as it.
public struct SecondButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View { Drawn(configuration: configuration) }

    private struct Drawn: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Radius.small + Space.xxs, style: .continuous)
            configuration.label
                .foregroundStyle(isEnabled ? Color.primary : Palette.subtle)
                .padding(.horizontal, Space.md)
                .frame(minHeight: Layout.mainButton)
                .background(hovering && isEnabled ? Palette.raised : .clear, in: shape)
                .background(Palette.raised, in: shape)
                .overlay(shape.strokeBorder(Palette.edge))
                .contentShape(shape)
                .opacity(configuration.isPressed ? 0.7 : 1)
                .onHover { hovering = $0 }
        }
    }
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
