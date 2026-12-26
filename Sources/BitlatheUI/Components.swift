import SwiftUI
import AppKit
import UniformTypeIdentifiers
import BitlatheCore

// MARK: - Toasts

@MainActor
@Observable
public final class ToastCenter {
    public static let shared = ToastCenter()
    public struct Toast: Identifiable, Equatable {
        public let id = UUID()
        public let message: String
        public let symbol: String
    }
    public private(set) var current: Toast?
    private var hideTask: Task<Void, Never>?

    public func show(_ message: String, symbol: String = "checkmark.circle.fill") {
        withAnimation(Motion.animation()) { current = Toast(message: message, symbol: symbol) }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: message])
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1400))
            guard !Task.isCancelled else { return }
            withAnimation(Motion.animation()) { self?.current = nil }
        }
    }
}

public struct ToastOverlay: ViewModifier {
    @State private var center = ToastCenter.shared
    @Environment(\.controlActiveState) private var active
    public func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            // In the window that is being used. With another app in front, in any.
            if let t = center.current, active != .inactive || !NSApp.isActive {
                Label(t.message, systemImage: t.symbol)
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, Space.lg)
                    .padding(.vertical, Space.sm)
                    .background(Palette.floating, in: Capsule())
                    .shadow(color: Palette.shadow(0.15), radius: 8, y: 2)
                    .padding(.bottom, Space.xl)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityAddTraits(.isStaticText)
            }
        }
    }
}

public extension View {
    func toastOverlay() -> some View { modifier(ToastOverlay()) }
}

// MARK: - Clipboard

public enum Clipboard {
    /// The system clipboard, except in screenshot-harness launches: those get a private one, so automated runs never
    /// read or overwrite what the person has copied.
    public static var board: NSPasteboard {
        StorePaths.isHarnessLaunch ? NSPasteboard(name: NSPasteboard.Name("bitlathe-harness-\(ProcessInfo.processInfo.processIdentifier)")) : .general
    }

    @MainActor
    public static func copy(_ text: String, toast: String? = "Copied") {
        let pb = board
        pb.clearContents()
        pb.setString(text, forType: .string)
        if let toast { ToastCenter.shared.show(toast) }
    }

    @MainActor
    public static func copy(_ payload: ToolPayload, toast: String? = "Copied") {
        switch payload {
        case .text(let s): copy(s, toast: toast)
        case .image(let d, _):
            if let img = NSImage(data: d) {
                let pb = board
                pb.clearContents()
                pb.writeObjects([img])
                if let toast { ToastCenter.shared.show(toast) }
            }
        case .data(let d): copy(d.base64EncodedString(), toast: toast)
        case .file(let url):
            let pb = board
            pb.clearContents()
            pb.writeObjects([url as NSURL])
            if let toast { ToastCenter.shared.show(toast) }
        case .none: break
        }
    }

    public static var string: String? { board.string(forType: .string) }

    public static var imageData: (Data, ImageFormat)? {
        let pb = board
        if let d = pb.data(forType: .png) { return (d, .png) }
        if let d = pb.data(forType: .tiff), let img = NSImage(data: d), let png = img.pngData { return (png, .png) }
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let u = urls.first, let d = try? Data(contentsOf: u), let f = ImageFormat.sniff(d) { return (d, f) }
        return nil
    }

    public static var fileURLs: [URL] {
        board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }
}

public extension NSImage {
    var pngData: Data? {
        guard let tiff = tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}

// MARK: - Small components

public struct CopyButton: View {
    let text: () -> String?
    let label: String
    public init(_ label: String = "Copy", text: @escaping () -> String?) {
        self.label = label
        self.text = text
    }
    public var body: some View {
        Button {
            if let t = text() { Clipboard.copy(t) }
        } label: {
            Label(label, systemImage: "doc.on.doc")
        }
        .help("Copy to clipboard")
        .accessibilityLabel("Copy \(label)")
    }
}

public struct Chip: View {
    let title: String
    let symbol: String?
    /// Nil for the accent.
    let tint: Color?
    let action: () -> Void
    public init(_ title: String, symbol: String? = nil, tint: Color? = nil, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.tint = tint
        self.action = action
    }
    public var body: some View {
        Button(action: action) {
            HStack(spacing: Space.xs) {
                if let symbol { Image(systemName: symbol).imageScale(.small) }
                Text(title).lineLimit(1)
            }
            .font(.callout)
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.xs + 1)
            .background((tint ?? Palette.accent).opacity(0.12), in: Capsule())
            .foregroundStyle(tint ?? Palette.accent)
        }
        .buttonStyle(.plain)
        .contentShape(Capsule())
    }
}

public struct StatusBadge: View {
    public enum Kind { case success, warning, danger, neutral }
    let text: String
    let kind: Kind
    public init(_ text: String, _ kind: Kind) {
        self.text = text
        self.kind = kind
    }
    var color: Color {
        switch kind {
        case .success: Palette.success
        case .warning: Palette.warning
        case .danger: Palette.danger
        case .neutral: Palette.subtle
        }
    }
    var symbol: String {
        switch kind {
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .danger: "xmark.octagon.fill"
        case .neutral: "circle"
        }
    }
    public var body: some View {
        Label(text, systemImage: symbol).font(.callout).foregroundStyle(color)
    }
}

/// What is wrong, where, and the way to mend it.
public struct ErrorNote: View {
    let error: ToolError
    let floats: Bool
    let onJump: (() -> Void)?
    let onFix: ((ToolError.Fix) -> Void)?

    /// `floats`: laid over the result, so nothing moves when it comes and goes.
    public init(_ error: ToolError, floats: Bool = false, onJump: (() -> Void)? = nil, onFix: ((ToolError.Fix) -> Void)? = nil) {
        self.error = error
        self.floats = floats
        self.onJump = onJump
        self.onFix = onFix
    }

    /// Over a card of `session`, whose options the fix changes.
    public init(error: ToolError, session: ToolSession, onJump: ((ToolError) -> Void)? = nil) {
        self.init(error, floats: true, onJump: onJump.map { jump in { jump(error) } }, onFix: { session.setOption($0.option, $0.value) })
    }

    public var body: some View {
        if floats {
            let shape = RoundedRectangle(cornerRadius: Radius.medium, style: .continuous)
            note
                .background(Surface.plain.color, in: shape)
                .overlay(shape.strokeBorder(tint.opacity(0.35)))
                .shadow(color: Palette.shadow, radius: Space.sm, y: Space.xxs)
                .padding(.bottom, Space.md)
                .transition(.opacity)
        } else {
            note
        }
    }

    private var note: some View {
        NoteBox(symbol: error.isRequest ? "hand.point.up.left.fill" : "exclamationmark.circle.fill", tint: tint) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(error.message).fontWeight(.medium).lineLimit(floats ? 4 : nil).textSelection(.enabled)
                if let hint = error.hint { Text(hint).font(.callout).foregroundStyle(Palette.subtle).lineLimit(floats ? 3 : nil) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Space.sm)
            if let location = error.location {
                if let onJump {
                    Button(error.line.map { "Show line \($0)" } ?? "Show \(location)", action: onJump).buttonStyle(.link).font(.callout).fixedSize()
                        .help("\(place ?? location): put the caret on the mistake")
                } else {
                    Text(place ?? location).font(.callout.monospacedDigit()).foregroundStyle(Palette.subtle).fixedSize()
                }
            }
            // The way past the error, one click away, rather than a sentence saying which control to change.
            if let fix = error.fix, let onFix {
                Button(fix.label) { onFix(fix) }.fixedSize()
                    .help(error.hint ?? fix.label)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(error.isRequest ? error.description : "Error: \(error.description)")
    }

    private var tint: Color { error.isRequest ? Palette.accent : Palette.danger }

    private var place: String? {
        error.line.map { line in "Line \(line)" + (error.column.map { ", column \($0)" } ?? "") }
    }
}

/// Something to know about a result that is still a result. Nothing at all without messages.
public struct WarningNote: View {
    let messages: [String]
    public init(_ messages: [String]) { self.messages = messages }
    public var body: some View {
        if !messages.isEmpty {
            NoteBox(symbol: "exclamationmark.triangle.fill", tint: Palette.warning) {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    ForEach(Array(messages.prefix(4).enumerated()), id: \.offset) { Text($0.element).fixedSize(horizontal: false, vertical: true) }
                    if messages.count > 4 { Text("And \(messages.count - 4) more").foregroundStyle(Palette.subtle) }
                }
                .font(.callout)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// Something worth knowing about an answer that is no warning.
public struct QuietNote: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text).font(.callout).foregroundStyle(Palette.secondary).lineLimit(3).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A symbol, what there is to say, and a tint behind both.
private struct NoteBox<Content: View>: View {
    let symbol: String
    let tint: Color
    @ViewBuilder let content: Content
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.md) {
            Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
            content
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm + Space.xxs)
        .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))
    }
}

/// What a tool shows before it has anything to work on: what it is for, the way in, and something to try.
public struct EmptyState: View {
    let symbol: String
    let title: String
    let detail: String?
    let samples: [ToolSample]
    let onOpen: (() -> Void)?
    let onPaste: () -> Void
    let onSample: (ToolSample) -> Void

    public init(symbol: String, title: String, detail: String? = nil, samples: [ToolSample], onOpen: (() -> Void)? = nil,
                onPaste: @escaping () -> Void, onSample: @escaping (ToolSample) -> Void) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.samples = samples
        self.onOpen = onOpen
        self.onPaste = onPaste
        self.onSample = onSample
    }

    public var body: some View {
        VStack(spacing: Space.xl) {
            VStack(spacing: Space.sm) {
                Image(systemName: symbol)
                    .font(.system(size: Space.xxl, weight: .light))
                    .foregroundStyle(Palette.subtle)
                    .frame(height: Space.xxxl)
                    .accessibilityHidden(true)
                Text(title).font(Typography.title).multilineTextAlignment(.center)
                if let detail {
                    Text(detail).font(.callout).foregroundStyle(Palette.subtle).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: Layout.inspectorMax)
                }
            }
            HStack(spacing: Space.sm) {
                Button(action: onPaste) { HStack(spacing: Space.sm) { Text("Paste"); MainButtonKeys("⌘V") } }
                    .buttonStyle(MainButtonStyle())
                    .help("Paste from the clipboard (⌘V)")
                    .accessibilityLabel("Paste")
                if let onOpen { Button("Open…", action: onOpen).buttonStyle(SecondButtonStyle()).help("Open a file (⌘O)") }
            }
            SampleChips(samples: samples, onSample: onSample)
        }
        .padding(Space.xl)
        // Clicks beside the buttons fall through: as an overlay on an empty editor, they have to reach the text view
        // so the person can start typing.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// "Try  JSON5 with comments · Messy object": a tool's own examples, one click away.
public struct SampleChips: View {
    let samples: [ToolSample]
    let onSample: (ToolSample) -> Void
    public init(samples: [ToolSample], onSample: @escaping (ToolSample) -> Void) {
        self.samples = samples
        self.onSample = onSample
    }
    public var body: some View {
        if !samples.isEmpty {
            // As many as there is room for.
            ViewThatFits(in: .horizontal) {
                ForEach(Array(stride(from: min(samples.count, 4), through: 1, by: -1)), id: \.self) { row(showing: $0) }
            }
        }
    }

    private func row(showing count: Int) -> some View {
        HStack(spacing: Space.sm) {
            Text("Try").font(.callout).foregroundStyle(Palette.subtle)
            ForEach(samples.prefix(count)) { s in
                Button { onSample(s) } label: {
                    Text(s.title).font(.callout).lineLimit(1)
                        .padding(.horizontal, Space.md).padding(.vertical, Space.xs + Space.xxs)
                        .background(Palette.raised, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Use this example")
            }
        }
        .fixedSize()
    }
}

// MARK: - File helpers

public enum FilePanels {
    @MainActor
    public static func open(types: [UTType] = [.data], multiple: Bool = false) -> [URL] {
        let p = NSOpenPanel()
        p.allowedContentTypes = types
        p.allowsMultipleSelection = multiple
        p.canChooseDirectories = false
        return p.runModal() == .OK ? p.urls : []
    }

    @MainActor
    public static func openFolder() -> URL? {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        return p.runModal() == .OK ? p.url : nil
    }

    @MainActor
    public static func save(_ data: Data, suggestedName: String, type: UTType? = nil) {
        let p = NSSavePanel()
        p.nameFieldStringValue = suggestedName
        if let type { p.allowedContentTypes = [type] }
        guard p.runModal() == .OK, let url = p.url else { return }
        do {
            try data.write(to: url)
            ToastCenter.shared.show("Saved \(url.lastPathComponent)", symbol: "square.and.arrow.down.fill")
        } catch {
            ToastCenter.shared.show("Could not save: \(error.localizedDescription)", symbol: "xmark.octagon.fill")
        }
    }
}

// MARK: - Image view

/// How large a picture is drawn. What was made here or has no pixels (a QR code, an SVG) is looked at, or pointed a
/// phone at, and past a certain size only pushes the rest away. A photo is as large as there is room for, and never
/// larger than it is.
public enum PictureSize {
    public static func fitted(_ own: CGSize, in room: CGSize, isDrawing: Bool) -> CGSize {
        let most = isDrawing ? CGSize(width: min(room.width, Layout.drawing), height: min(room.height, Layout.drawing)) : room
        let fits = min(max(most.width, 1) / max(own.width, 1), max(most.height, 1) / max(own.height, 1))
        let scale = isDrawing ? fits : min(fits, 1)
        return CGSize(width: own.width * scale, height: own.height * scale)
    }
}

public struct PayloadImageView: View {
    let data: Data
    let column: CGFloat?
    let isMade: Bool
    @State private var actualSize = false
    /// - `column`: the text above it, in the middle: the picture starts where that does. Without one it is in the middle itself.
    /// - `isMade`: drawn from what was typed, so its size in pixels is only a setting.
    public init(_ data: Data, column: CGFloat? = nil, isMade: Bool = false) { self.data = data; self.column = column; self.isMade = isMade }

    public var body: some View {
        if let img = NSImage(data: data), let rep = img.representations.first {
            // An SVG has no pixels of its own, only a size.
            let isVector = rep.pixelsWide <= 0
            let own = isVector ? CGSize(width: max(img.size.width, 1), height: max(img.size.height, 1)) : CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
            GeometryReader { geo in
                let margin = column.map { max((geo.size.width - $0) / 2, 0) } ?? Space.xl
                let room = CGSize(width: geo.size.width - margin * 2, height: geo.size.height - Space.sm * 3 - Layout.iconButton)
                let fitted = PictureSize.fitted(own, in: room, isDrawing: isVector || isMade)
                VStack(alignment: column == nil ? .center : .leading, spacing: Space.sm) {
                    if actualSize {
                        ScrollView([.horizontal, .vertical]) { picture(img, own, isEnlarged: true) }
                            .frame(maxWidth: min(own.width, room.width), maxHeight: min(own.height, room.height))
                    } else {
                        picture(img, fitted, isEnlarged: fitted.width >= own.width)
                    }
                    HStack(spacing: Space.xs) {
                        Text(verbatim: "\(Int(own.width)) × \(Int(own.height)) px").lineLimit(1).fixedSize()
                        if fitted != own {
                            QuietIconButton(actualSize ? "Fit" : "Actual size", symbol: actualSize ? "arrow.down.right.and.arrow.up.left" : "1.magnifyingglass",
                                            help: actualSize ? "Fit to the window" : "Actual size (one pixel of the image to a point)") { actualSize.toggle() }
                        }
                    }
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(Palette.subtle)
                    .frame(height: Layout.iconButton)
                }
                .padding(.top, Space.sm)
                .padding(.horizontal, margin)
                .frame(width: geo.size.width, height: geo.size.height, alignment: column == nil ? .center : .topLeading)
            }
        } else {
            ContentUnavailableView("Unsupported image", systemImage: "photo.badge.exclamationmark")
        }
    }

    private func picture(_ image: NSImage, _ size: CGSize, isEnlarged: Bool) -> some View {
        Image(nsImage: image)
            .resizable()
            .interpolation(isEnlarged ? .none : .high)
            .frame(width: size.width, height: size.height)
            .background(CheckerboardBackground())
            .overlay(Rectangle().strokeBorder(Palette.edge))
    }
}

public struct CheckerboardBackground: View {
    public init() {}
    public var body: some View {
        Canvas { ctx, size in
            let s: CGFloat = 8
            var y: CGFloat = 0
            while y < size.height {
                var x: CGFloat = 0
                while x < size.width {
                    if Int((x + y) / s) % 2 == 0 {
                        ctx.fill(Path(CGRect(x: x, y: y, width: s, height: s)), with: .color(Palette.hue(.gray).opacity(0.15)))
                    }
                    x += s
                }
                y += s
            }
        }
    }
}

// MARK: - Focus plumbing for menu commands

public struct ToolSessionFocusKey: FocusedValueKey {
    public typealias Value = ToolSession
}

public extension FocusedValues {
    var toolSession: ToolSession? {
        get { self[ToolSessionFocusKey.self] }
        set { self[ToolSessionFocusKey.self] = newValue }
    }
}

// MARK: - Custom tool views

/// Tools whose screen is not quite the page they all share register it here. Such a screen has its own Copy button.
@MainActor
public enum ToolViewRegistry {
    public typealias Builder = @MainActor (ToolSession) -> AnyView
    private static var builders: [String: Builder] = [:]

    public static func register(_ id: String, _ builder: @escaping Builder) { builders[id] = builder }
    public static func builder(for id: String) -> Builder? { builders[id] }
}

/// Views that draw one tool's result (a diagram rather than text), wherever results are shown: the tool's own screen,
/// the Smart Box. Choosing another output facet (the Mermaid source, say) falls back to the text view.
@MainActor
public enum ResultViewRegistry {
    public typealias Builder = @MainActor (ToolSession, ToolOutput) -> AnyView
    private static var builders: [String: Builder] = [:]

    /// `inMargins` keeps the view between the margins of the text around it; a diagram uses the whole width.
    public static func register(_ id: String, inMargins: Bool = false, _ builder: @escaping Builder) {
        builders[id] = builder
        if inMargins { withMargins.insert(id) } else { withMargins.remove(id) }
    }
    public static func builder(for id: String) -> Builder? { builders[id] }
    public static func keepsMargins(_ id: String) -> Bool { withMargins.contains(id) }
    private static var withMargins: Set<String> = []
}
