import SwiftUI
import BitlatheCore

/// How much of a source there is to see.
enum SourceShape: Equatable {
    /// Nothing in it yet: the way in is what the screen is for.
    case empty
    /// A line of text, in large type.
    case line
    /// All of it, as far as there is room.
    case open
    /// One quiet line, with the way to open it at its end.
    case folded

    /// Shorter than this, a pasted line is shown whole. Something typed may wrap: folding it away would take the caret.
    private static let shortLine = 90, typedLine = 400
    /// A tool that works both ways is for going back and forth, so there a few lines stay in view as well.
    private static let fewLines = 5

    @MainActor
    init(_ session: ToolSession, style: ToolPageStyle) {
        let text = session.inputText
        if session.inputPayload.isEmpty {
            self = style.keepsSource ? .open : ToolLayout.takesALine(session.tool) ? .line : .empty
        } else if session.inputPayloadOverride == nil, session.layout != .document, Self.isLine(text, typed: !session.isWhole) {
            self = .line
        } else if session.sourceIsOpen || style.keepsSource || (session.output == nil && session.layout != .document) {
            self = .open
        } else if session.inputPayloadOverride == nil, session.labels.reversal != nil, session.layout != .document, Self.isShort(text) {
            self = .open
        } else {
            self = .folded
        }
    }

    private static func isLine(_ text: String, typed: Bool) -> Bool {
        text.utf8.count <= (typed ? typedLine : shortLine) && !text.hasNewline
    }

    private static func isShort(_ text: String) -> Bool {
        text.utf8.count <= typedLine && text.newlines(upTo: fewLines) < fewLines
    }

    /// `text` is how tall the text is when all of it is laid out.
    func height(text: CGFloat, limit: CGFloat, window: CGFloat) -> CGFloat {
        switch self {
        case .empty: min(max(window * 0.62, Layout.sidebarMax), Layout.readable * 0.6)
        case .folded: Layout.fieldHeight
        case .line, .open: min(max(text + Space.xs * 2, Layout.fieldHeight), max(limit, Layout.fieldHeight))
        }
    }
}

/// What goes in, whatever kind it is: text in an editor, an image, a file. One field, as on the home screen, and one
/// editor in it for as long as the screen lives.
struct SourceField: View {
    @Bindable var session: ToolSession
    let shape: SourceShape
    let place: PageLayout.Arrangement
    let isWide: Bool
    let column: CGFloat
    /// More text than the open field shows at once.
    let isLong: Bool
    let folds: Bool
    let placeholder: String?
    let editor: EditorController
    let onHeight: (CGFloat) -> Void
    @State private var isTargeted = false
    @State private var startsAfresh = false

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background {
                if place != .inPlace {
                    let shape = RoundedRectangle(cornerRadius: Radius.large, style: .continuous)
                    // The tone alone is all but the page's own in light mode: the line says where the field is.
                    shape.fill(isTargeted ? Palette.accent.opacity(0.14) : Palette.raised).overlay(shape.strokeBorder(Palette.edge))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: place == .inPlace ? 0 : Radius.large, style: .continuous))
            .contrastEdge(Radius.large, if: place != .inPlace)
            .inputDropTarget(session, isTargeted: $isTargeted)
            .animation(Motion.animation(), value: isTargeted)
    }

    @ViewBuilder
    private var content: some View {
        if case .image(let data, let format)? = session.inputPayloadOverride {
            GivenImage(session: session, data: data, format: format, isOpen: shape == .open)
        } else if case .file(let url)? = session.inputPayloadOverride {
            GivenFile(session: session, url: url)
        } else if session.inputText.isEmpty, [.image, .file, .binary].contains(session.tool.io.input) {
            DropZone(session: session, isTargeted: isTargeted)
        } else {
            text
        }
    }

    private var inColumn: Bool { place == .inPlace && !isWide }
    private var isFolded: Bool { shape == .folded && place != .inPlace }

    private var text: some View {
        let config = self.config
        return HStack(alignment: shape == .open ? .top : .center, spacing: Space.sm) {
            CodeEditor(text: Binding(get: { session.inputText }, set: { session.type($0, whole: startsAfresh); startsAfresh = false }),
                       language: isFolded ? .plain : session.inputLanguage, isEditable: true, placeholder: shape == .line ? example : placeholder ?? "",
                       error: session.mistake, annotations: session.error == nil && !isFolded ? session.output?.annotations.filter { $0.target == .input } ?? [] : [],
                       config: config, selection: $session.selection, onPaste: { _ in willPaste() }, onDrop: { session.load(urls: $0) },
                       controller: editor, history: session.inputHistory, onHeight: onHeight)
                // Exactly the first line of a folded text: the space under it would show the top of the second.
                .frame(height: isFolded ? config.lineHeight + config.verticalInset : shape == .line ? config.lineHeight + config.verticalInset * 2 : nil)
                .frame(maxHeight: shape == .line && session.inputText.utf8.count > 60 ? .infinity : nil)
                .padding(.bottom, isFolded ? Space.sm : 0)
                // The text view keeps 5 points of its own to the left of the text; a column lines up without them.
                .padding(.leading, inColumn ? -5 : 0)
                .frame(maxWidth: inColumn ? column : .infinity)
            if place != .inPlace, !session.inputText.isEmpty { controls.padding(.top, shape == .open ? Space.sm + Space.xxs : 0).padding(.trailing, Space.sm) }
        }
        .frame(maxHeight: .infinity)
        .overlay {
            if isFolded {
                Color.clear.contentShape(Rectangle()).onTapGesture { session.toggleSource() }
                    .padding(.trailing, Layout.factLabel)
                    .accessibilityHidden(true)
                    .help("Show and edit all of it (⌘E)")
            }
        }
        .overlay {
            // Over the editor rather than instead of it: swapping views on the first keystroke would drop the keyboard.
            if shape == .empty {
                EmptyState(symbol: session.tool.symbol, title: session.labels.invitation, detail: session.tool.summary, samples: session.tool.samples,
                           onPaste: { session.pasteFromClipboard() }, onSample: { session.useSample($0) })
            }
        }
        .overlay(alignment: .bottom) { if let notice = session.inputNotice { InputNotice(text: notice).padding(Space.sm) } }
    }

    private var controls: some View {
        HStack(spacing: Space.xs) {
            if let endings = SourceFacts.mixedLineEndings(session) {
                Label("Mixed line endings", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Palette.warning).fixedSize()
                    .help("This text mixes \(endings) line endings")
            }
            if folds, shape != .line, session.output != nil {
                SourceToggle(size: SourceToggle.size(of: session.inputText), isOpen: shape == .open) { session.toggleSource() }
            }
            ClearButton(session: session) { editor.focus() }
        }
    }

    /// What is on screen is an answer: a paste is new material and takes the place of the text it came from. Once someone
    /// has typed in it or opened it, a paste goes in at the caret.
    private func willPaste() {
        let length = (editor.string as NSString).length
        // Read where it stands, it is open all the time: there a click into the text says that it is being edited.
        if session.isWhole, shape != .open || (session.isReadInPlace && editor.selectedRanges == [NSRange(location: length, length: 0)]) { editor.setSelectedRanges([NSRange(location: 0, length: length)]) }
        startsAfresh = editor.selectedRanges.first?.length == length
    }

    private var example: String {
        if let placeholder { return placeholder }
        if session.tool.id == "oauth.pkce" { return "Leave empty for a new pair, or paste a verifier to check" }
        guard let sample = session.tool.samples.first?.input.trimmingCharacters(in: .whitespacesAndNewlines), !sample.isEmpty else { return "" }
        let line = sample.components(separatedBy: "\n")[0]
        return "Try “\(line.count > 60 ? String(line.prefix(60)) + "…" : line)”"
    }

    private var config: EditorConfig {
        if place == .inPlace { return .page(isWide: isWide, language: isWide ? session.inputLanguage : .plain) }
        // A plain field, not a code editor: no gutter, no band on the current line. Beside its result it is one.
        var c = EditorConfig.current
        if place != .beside(nil) || shape != .open {
            c.lineNumbers = false
            c.highlightCurrentLine = false
            c.wrap = true
        }
        c.horizontalInset = Space.md
        c.isTransparent = true
        c.showsScroller = shape == .open && isLong
        c.staysAtTop = isFolded
        if shape == .line { c.fontSize = max(Layout.lineFontSize, c.fontSize) }
        return c
    }
}

struct ClearButton: View {
    let session: ToolSession
    var then: () -> Void = {}
    var body: some View {
        QuietIconButton("Clear", symbol: "xmark", help: "Clear (⌘⌫)") { session.clear(); then() }.imageScale(.small)
    }
}

/// A file that was given, on one line.
private struct GivenFile: View {
    let session: ToolSession
    let url: URL
    var body: some View {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map { ByteFormatter.string($0) }
        GivenLine(name: url.lastPathComponent, detail: [size, url.deletingLastPathComponent().path].compactMap { $0 }.joined(separator: "  ·  ")) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().interpolation(.high)
        } trailing: {
            QuietIconButton("Reveal in Finder", symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            ClearButton(session: session)
        }
    }
}

/// An image that was given: small on its line, and as large as there is room for when it is opened.
private struct GivenImage: View {
    let session: ToolSession
    let data: Data
    let format: ImageFormat
    let isOpen: Bool

    var body: some View {
        let image = NSImage(data: data)
        VStack(spacing: 0) {
            GivenLine(name: session.inputFileName ?? "Image", detail: [format.rawValue.uppercased(), ByteFormatter.string(data.count)].joined(separator: "  ·  ")) {
                if let image { Image(nsImage: image).resizable().interpolation(.high) }
            } trailing: {
                SourceToggle(size: size(image), isOpen: isOpen) { session.toggleSource() }
                ClearButton(session: session)
            }
            .contentShape(Rectangle())
            .onTapGesture { session.toggleSource() }
            if isOpen { PayloadImageView(data) }
        }
    }

    private func size(_ image: NSImage?) -> String {
        guard let rep = image?.representations.first else { return "" }
        return "\(max(rep.pixelsWide, 1)) × \(max(rep.pixelsHigh, 1))"
    }
}

private struct GivenLine<Icon: View, Trailing: View>: View {
    let name: String
    let detail: String
    @ViewBuilder let icon: Icon
    @ViewBuilder let trailing: Trailing
    var body: some View {
        HStack(spacing: Space.md) {
            icon.aspectRatio(contentMode: .fit).frame(width: Space.xxl, height: Space.xxl)
                .clipShape(RoundedRectangle(cornerRadius: Radius.small / 2, style: .continuous))
                .accessibilityHidden(true)
            Text(name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
            Text(detail).font(.callout).foregroundStyle(Palette.subtle).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: Space.sm)
            HStack(spacing: Space.xs) { trailing }
        }
        .padding(.leading, Space.md)
        .padding(.trailing, Space.sm)
        .frame(height: Layout.fieldHeight)
    }
}

extension View {
    /// Puts the keyboard in the source when a tool opens, so pasting and typing work straight away.
    func focusesEditor(_ editor: EditorController, when wanted: Bool) -> some View {
        task {
            guard wanted else { return }
            // The palette that opened the tool has to give the keyboard back first, and the window then offers it to the
            // first field it finds (an option), so this asks again until the source has it.
            for _ in 0..<40 where !editor.isOnScreen { try? await Task.sleep(for: .milliseconds(50)) }
            for wait in [80, 160, 260] {
                try? await Task.sleep(for: .milliseconds(wait))
                if Task.isCancelled { return }
                editor.focus()
            }
        }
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
