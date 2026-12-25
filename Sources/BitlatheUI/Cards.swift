import SwiftUI
import BitlatheCore

// MARK: - Surfaces

/// A panel on one of the two surfaces: the source recessed into the window, the result raised off it.
public struct SurfaceCard<Content: View>: View {
    let surface: Surface
    let content: Content
    public init(_ surface: Surface, @ViewBuilder content: () -> Content) {
        self.surface = surface
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.large, style: .continuous)
        content
            .background(surface.color)
            .clipShape(shape)
            .overlay { if surface == .result { shape.strokeBorder(Palette.edge).allowsHitTesting(false) } }
            .background { if surface == .result { shape.fill(surface.color).shadow(color: Palette.shadow, radius: Space.sm, y: Space.xxs) } }
    }
}

/// The name at the top of a card, with whatever belongs to it on the right.
public struct CardHeader<Trailing: View>: View {
    let title: String
    let detail: String?
    let surface: Surface
    let trailing: Trailing
    public init(_ title: String, detail: String? = nil, surface: Surface, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.detail = detail
        self.surface = surface
        self.trailing = trailing()
    }

    public var body: some View {
        // Narrower cards lose the facts first, then the shortcuts written on the buttons, and never a control.
        ViewThatFits(in: .horizontal) {
            if detail != nil { row(detail) }
            row(nil)
            row(nil).environment(\.compactHeader, true)
        }
        .frame(height: Layout.cardHeader)
    }

    private func row(_ detail: String?) -> some View {
        HStack(spacing: Space.sm) {
            Text(title)
                .font(surface == .result ? Typography.resultTitle : Typography.sourceTitle)
                .foregroundStyle(surface == .result ? Color.primary : Palette.subtle)
                .lineLimit(1)
                .layoutPriority(1)
                .contentTransition(.opacity)
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail).font(.callout).foregroundStyle(Palette.subtle).lineLimit(1).padding(.leading, Space.xs)
            }
            Spacer(minLength: Space.sm)
            trailing
        }
        .padding(.leading, Space.lg)
        .padding(.trailing, Space.md)
    }
}

extension EnvironmentValues {
    /// Set on a card's header when there is not room for all of it: controls drop their shortcuts and shorten.
    @Entry public var compactHeader = false
}

// MARK: - Copy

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

/// The one main action of a screen: white on the accent colour, a shade darker, since the accent alone is too light for
/// white text (3.9:1). Drawn here rather than by the system, whose label turned black on blue in light mode.
public struct MainButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View { Drawn(configuration: configuration) }

    private struct Drawn: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
            configuration.label
                .fontWeight(.medium)
                .foregroundStyle(isEnabled ? AnyShapeStyle(.white) : AnyShapeStyle(Palette.subtle))
                .padding(.horizontal, Space.md)
                .frame(height: 24)
                .background(Color.black.opacity(!isEnabled ? 0 : configuration.isPressed ? 0.36 : hovering ? 0.12 : 0.2), in: shape)
                .background(isEnabled ? Palette.accent : Palette.raised, in: shape)
                .contentShape(shape)
                .onHover { hovering = $0 }
        }
    }
}

/// The one prominent control of a tool screen, beside the thing it copies.
public struct CopyAnswerButton: View {
    @Bindable var session: ToolSession
    let title: String
    let action: (() -> Void)?
    @Environment(\.compactHeader) private var compact
    public init(session: ToolSession, title: String = "Copy", action: (() -> Void)? = nil) {
        self.session = session
        self.title = title
        self.action = action
    }

    public var body: some View {
        HStack(spacing: Space.xs) {
            if !otherForms.isEmpty {
                Menu {
                    ForEach(otherForms) { facet in
                        Button("Copy \(facet.title)") { Clipboard.copy(facet.payload) }
                    }
                } label: { Text("Copy as") }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Copy another form of the result")
            }
            Button { if let action { action() } else { session.copyOutput() } } label: {
                HStack(spacing: Space.sm) {
                    Text(title)
                    if !compact { Text("⌘↩").opacity(0.7).accessibilityHidden(true) }
                }
            }
            .buttonStyle(MainButtonStyle())
            .background(ReturnKey(.command, enabled: session.copyPayload != nil) { if let action { action() } else { session.copyOutput() } })
            .disabled(session.copyPayload == nil)
            .fixedSize()
            .help("Copy the result (⌘↩)")
            .accessibilityLabel(title)
        }
    }

    /// Facets that are not offered by `ResultVariants`, because the card already lists their values.
    private var otherForms: [OutputFacet] {
        guard let output = session.output, session.error == nil, session.selectedFacet == nil else { return [] }
        guard ResultViewRegistry.builder(for: session.tool.id) == nil, !ResultForm.hasTextVariant(output, tool: session.tool) else { return [] }
        guard case .facts = ResultForm.of(output, payload: output.payload, session: session) else { return [] }
        let listed = Set(output.metadata.flatMap { [$0.value, $0.copyText] } + [output.headline ?? ""])
        return output.facets.filter { !listed.contains($0.payload.text ?? "") }
    }
}

// MARK: - Direction

/// Which way things go, between the two cards. For a tool that works both ways it is a button that turns it round.
struct DirectionControl: View {
    @Bindable var session: ToolSession
    let stacked: Bool
    @State private var hovering = false

    var body: some View {
        if session.labels.reversal != nil {
            Button {
                withAnimation(Motion.animation(Motion.normal)) { session.swapInputOutput() }
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .rotationEffect(.degrees(stacked ? 90 : 0))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(hovering ? Color.primary : Palette.subtle)
                    .frame(width: Space.xl + Space.xs, height: Space.xl + Space.xs)
                    .background(hovering ? Palette.raised : .clear, in: Circle())
                    .overlay(Circle().strokeBorder(Palette.edge))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .disabled(session.copyPayload == nil)
            .help("Turn round: use the result as the source (⇧⌘↩)")
            .accessibilityLabel("Turn the conversion round")
        } else {
            Image(systemName: stacked ? "arrow.down" : "arrow.right")
                .font(.callout.weight(.medium))
                .foregroundStyle(Palette.subtle)
                .frame(width: Space.xl + Space.xs, height: Space.xl + Space.xs)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Source

/// What goes in, whatever kind it is: text in an editor, an image, a file.
public struct SourceCard: View {
    @Bindable var session: ToolSession
    /// A line of text on top of the screen rather than a pane beside the result: larger type, no line numbers.
    let isField: Bool
    let title: String?
    let controller: EditorController?
    let onHeight: ((CGFloat) -> Void)?

    public init(session: ToolSession, isField: Bool = false, title: String? = nil, controller: EditorController? = nil, onHeight: ((CGFloat) -> Void)? = nil) {
        self.session = session
        self.isField = isField
        self.title = title
        self.controller = controller
        self.onHeight = onHeight
    }

    public var body: some View {
        SurfaceCard(.source) {
            VStack(spacing: 0) {
                CardHeader([title ?? session.labels.source, session.inputPayloadOverride == nil ? session.inputFileName : nil].compactMap { $0 }.joined(separator: "  "),
                           detail: SourceFacts.summary(session), surface: .source) {
                    if let endings = SourceFacts.mixedLineEndings(session) {
                        Label("Mixed line endings", systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Palette.warning)
                            .help("This text mixes \(endings) line endings")
                    }
                    if !session.inputPayload.isEmpty {
                        Button { session.clear(); controller?.focus() } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain)
                            .foregroundStyle(Palette.subtle)
                            .help("Clear (⌘⌫)")
                            .accessibilityLabel("Clear")
                    }
                }
                content
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    @ViewBuilder
    private var content: some View {
        if case .image(let data, let format)? = session.inputPayloadOverride {
            LoadedImageInput(session: session, data: data, format: format)
        } else if case .file(let url)? = session.inputPayloadOverride {
            FileCard(url: url, session: session)
        } else if session.inputText.isEmpty, [.image, .file, .binary].contains(session.tool.io.input) {
            DropZone(session: session)
        } else {
            // One editor for both the empty and the filled state: swapping views on the first keystroke would drop
            // keyboard focus. The empty state lies over it and lets clicks through.
            ZStack(alignment: .top) {
                CodeEditor(text: $session.inputText, language: session.inputLanguage, isEditable: true, placeholder: placeholder,
                           error: session.settledError, annotations: session.output?.annotations.filter { $0.target == .input } ?? [],
                           config: config, selection: $session.selection, onDrop: { session.load(urls: $0) },
                           controller: controller, onHeight: onHeight)
                if !isField, session.inputPayload.isEmpty {
                    EmptyState(symbol: session.tool.symbol, title: session.labels.invitation, samples: session.tool.samples,
                               onPaste: { session.pasteFromClipboard() }, onSample: { session.useSample($0) })
                }
                if let notice = session.inputNotice { InputNotice(text: notice).padding(Space.sm) }
            }
            if session.tool.io.dualInput {
                CardHeader("Second text", surface: .source)
                CodeEditor(text: $session.secondaryText, language: session.inputLanguage, isEditable: true, config: config)
            }
        }
    }

    private var placeholder: String {
        guard isField else { return "" }
        if session.tool.id == "oauth.pkce" { return "Leave empty for a new pair, or paste a verifier to check" }
        guard let sample = session.tool.samples.first?.input.trimmingCharacters(in: .whitespacesAndNewlines), !sample.isEmpty else { return "" }
        let line = sample.components(separatedBy: "\n")[0]
        return line.count > 60 ? String(line.prefix(60)) + "…" : line
    }

    private var config: EditorConfig {
        var c = EditorConfig.current.on(.source)
        if isField {
            c.lineNumbers = false
            // Lines up with the card's title: the text view adds five points of its own.
            c.horizontalInset = Space.lg - 5
            c.verticalInset = Space.xxs
            if session.inputText.count <= 200, !session.inputText.contains("\n") { c.fontSize += Space.xxs }
        }
        return c
    }
}

/// The little there is to say about a source: its size once that matters, and trouble nobody can see.
@MainActor
enum SourceFacts {
    static func summary(_ session: ToolSession) -> String? {
        guard case .text(let text) = session.inputPayload else { return nil }
        let lines = text.lineCount
        guard lines > 1 || text.utf8.count > 1000 else { return nil }
        return [lines > 1 ? "\(lines.formatted()) lines" : nil, ByteFormatter.string(text.utf8.count)].compactMap { $0 }.joined(separator: ", ")
    }

    static func mixedLineEndings(_ session: ToolSession) -> String? {
        guard case .text(let text) = session.inputPayload else { return nil }
        let kinds = text.lineEndingKinds
        return kinds.count > 1 ? kinds.joined(separator: " and ") : nil
    }
}

// MARK: - Result

/// What came out, with its name, its other forms and Copy attached to it.
public struct ResultCard<Actions: View>: View {
    @Bindable var session: ToolSession
    /// Shrink to a short result rather than fill the height, when nothing stands beside the card.
    let hugs: Bool
    let actions: Actions
    let onJump: ((ToolError) -> Void)?

    public init(session: ToolSession, hugs: Bool = false, onJump: ((ToolError) -> Void)? = nil, @ViewBuilder actions: () -> Actions = { EmptyView() }) {
        self.session = session
        self.hugs = hugs
        self.onJump = onJump
        self.actions = actions()
    }

    public var body: some View {
        let form = session.output.map { ResultForm.of($0, payload: session.currentOutputPayload ?? $0.payload, session: session) }
        let shrinks = hugs && (form?.hugs ?? true)
        SurfaceCard(.result) {
            VStack(spacing: 0) {
                CardHeader(session.labels.result, detail: detail(form), surface: .result) {
                    ResultStatus(session: session)
                    ResultVariants(session: session)
                    actions
                    CopyAnswerButton(session: session, title: copyTitle(form))
                }
                if let output = session.output, session.settledError == nil, !output.warnings.isEmpty {
                    WarningNote(output.warnings).padding(.horizontal, Space.md).padding(.bottom, Space.sm)
                }
                ResultBody(session: session, form: form, onJump: onJump)
                if QueryBar.applies(to: session.tool) { QueryBar(session: session) }
            }
            .frame(maxWidth: .infinity, maxHeight: shrinks ? nil : .infinity, alignment: .top)
        }
        .environment(\.hugsResult, shrinks)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// A few facts about a text go beside its name; a table of them has its own place.
    private func detail(_ form: ResultForm?) -> String? {
        guard let output = session.output, session.settledError == nil, session.selectedFacet == nil else { return nil }
        switch form {
        case .image: return output.metadata.first { $0.label == "Result" }?.value ?? MetadataSummary.text(output.metadata)
        case .text, .hero: return MetadataSummary.text(output.metadata)
        default: return nil
        }
    }

    private func copyTitle(_ form: ResultForm?) -> String {
        guard let output = session.output else { return "Copy" }
        if case .rows = form { return "Copy all" }
        if case .custom = form { return "Copy outline" }
        // What is on screen is a list, and what is copied is the JSON behind it, so the button says so.
        if session.selectedFacet == nil, ResultForm.hasTextVariant(output, tool: session.tool) { return "Copy as \(ToolSession.asText)" }
        return "Copy"
    }
}

/// The result itself, dimmed under an error rather than swept away: the last good answer is still useful to look at,
/// and nothing jumps while a half-typed text is wrong.
struct ResultBody: View {
    @Bindable var session: ToolSession
    let form: ResultForm?
    let onJump: ((ToolError) -> Void)?

    var body: some View {
        ZStack(alignment: .top) {
            if let output = session.output {
                OutputContent(payload: session.currentOutputPayload ?? output.payload, output: output, session: session,
                              config: EditorConfig.current.on(.result), showsFacts: false)
                    .opacity(session.settledError == nil ? 1 : 0.35)
            } else if session.settledError == nil {
                Color.clear.frame(height: Layout.cardHeader)
            }
            if let error = session.settledError {
                ErrorNote(error: error, session: session, onJump: onJump)
            }
        }
    }
}

/// Shown only for a check the person asked for: a signature, a password, "is this valid".
struct ResultStatus: View {
    @Bindable var session: ToolSession
    @Environment(\.compactHeader) private var compact
    private static let checks: Set<String> = ["jwt.debug", "password.hash"]

    var body: some View {
        if let valid = session.output?.isValid, session.settledError == nil,
           Self.checks.contains(session.tool.id) || session.option("mode").stringValue == "validate" {
            let badge = StatusBadge(valid ? "Valid" : "Not valid", valid ? .success : .danger).fixedSize().help(valid ? "Valid" : "Not valid")
            if compact { badge.labelStyle(.iconOnly) } else { badge }
        }
    }
}

public enum MetadataSummary {
    /// "4 rows, 3 columns": the short facts of a result on one line, or nil when they need more room than that.
    public static func text(_ rows: [MetaRow]) -> String? {
        // How big the text was before and after is not something anyone acts on.
        let telling = rows.filter { !["Source", "Result", "Decoded", "Documents", "Bytes", "Characters", "Generated", "Type", "Depth", "Modules", "Payload", "Error correction"].contains($0.label) }
        guard !telling.isEmpty, MetadataStrip.fits(telling) else { return nil }
        return telling.prefix(4).map { row in
            // "PNG" and "1200 × 630" say what they are.
            if ["Format", "Size", "File size", "Dimensions"].contains(row.label) { return row.value }
            guard let n = Int(row.value), row.label.hasSuffix("s") else { return "\(row.label) \(row.value)" }
            let name = row.label.dropFirst().first?.isLowercase == true ? row.label.prefix(1).lowercased() + row.label.dropFirst() : row.label
            return "\(row.value) \(n == 1 ? String(name.dropLast()) : name)"
        }.joined(separator: "  ·  ")
    }
}
