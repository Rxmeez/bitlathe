import AppKit
import SwiftUI
import BitlatheCore

/// Everything the editor needs from settings, computed in a SwiftUI body so changes are observed.
public struct EditorConfig: Equatable {
    public var fontName: String
    public var fontSize: CGFloat
    public var theme: EditorTheme
    public var wrap: Bool
    public var invisibles: Bool
    public var lineNumbers: Bool
    public var tabWidth: Int
    public var highlightCurrentLine: Bool
    /// Space left of the text when there is no line-number gutter. The Smart Box widens it to line up with its chrome.
    public var horizontalInset: CGFloat = Space.sm
    /// Space above the first line and below the last.
    public var verticalInset: CGFloat = Space.sm
    /// Text on a field that the screen draws: the editor paints nothing of its own behind it.
    public var isTransparent = false
    public var showsScroller = true
    /// Shows the first lines and nothing else, wherever the caret is: text folded down to a strip.
    public var staysAtTop = false

    /// Lines are a little over one and a half times the type size. Whoever makes room for a number of lines asks here.
    @MainActor
    public var lineHeight: CGFloat { CodeEditor.Coordinator.lineHeight(font) }

    /// Without what can change at no cost: only the rest makes the editor lay its text out again.
    fileprivate var typesetting: EditorConfig {
        var c = self
        c.isTransparent = false; c.showsScroller = true; c.staysAtTop = false
        return c
    }

    @MainActor
    public static var current: EditorConfig {
        let s = Settings.shared
        return EditorConfig(fontName: s.editorFontName, fontSize: s.effectiveMonoSize, theme: EditorTheme.named(s.editorTheme),
                            wrap: s.wrapLines, invisibles: s.showInvisibles, lineNumbers: s.showLineNumbers, tabWidth: s.tabWidth,
                            highlightCurrentLine: s.highlightCurrentLine)
    }

    public var font: NSFont {
        NSFont(name: fontName, size: fontSize) ?? .monospacedSystemFont(ofSize: fontSize, weight: .regular)
    }
}

extension EnvironmentValues {
    /// What ⌘C does in an editor with nothing selected: copy the whole answer. Set by the screen around the editors.
    @Entry public var copyAnswer: (@MainActor () -> Void)?
}

/// Bitlathe's code editor: NSTextView + line-number ruler + regex highlighting + error underlines + find bar.
public struct CodeEditor: NSViewRepresentable {
    @Binding public var text: String
    public var language: CodeLanguage
    public var isEditable: Bool
    public var placeholder: String
    public var error: ToolError?
    public var annotations: [Annotation]
    public var config: EditorConfig
    public var selection: Binding<NSRange>?
    public var onPaste: ((String) -> Void)?
    public var onDrop: (([URL]) -> Void)?
    /// scratchpad: optional handle for multi-selection access and grouped in-place edits.
    public var controller: EditorController?
    /// The steps of the text, where it outlives the editor.
    public var history: TextHistory?
    /// The text can be clicked into and has a caret, but is not changed here: whoever gave it is told what was to be
    /// replaced with what, and makes the change where the text belongs.
    public var onEdit: ((NSRange, String) -> Void)?
    /// Told how tall the text is whenever that changes, for editors that grow with what is in them.
    public var onHeight: ((CGFloat) -> Void)?

    public init(text: Binding<String>, language: CodeLanguage = .plain, isEditable: Bool = true, placeholder: String = "",
                error: ToolError? = nil, annotations: [Annotation] = [], config: EditorConfig, selection: Binding<NSRange>? = nil,
                onPaste: ((String) -> Void)? = nil, onDrop: (([URL]) -> Void)? = nil, controller: EditorController? = nil, history: TextHistory? = nil,
                onEdit: ((NSRange, String) -> Void)? = nil, onHeight: ((CGFloat) -> Void)? = nil) {
        _text = text
        self.language = language
        self.isEditable = isEditable
        self.placeholder = placeholder
        self.error = error
        self.annotations = annotations
        self.config = config
        self.selection = selection
        self.onPaste = onPaste
        self.onDrop = onDrop
        self.controller = controller
        self.history = history
        self.onEdit = onEdit
        self.onHeight = onHeight
    }

    public func makeCoordinator() -> Coordinator { Coordinator(self) }

    public func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.clipsToBounds = true
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true

        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        layout.allowsNonContiguousLayout = true
        layout.typesetter = LongLineTypesetter()
        layout.delegate = context.coordinator
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)

        let tv = EditorTextView(frame: .zero, textContainer: container)
        tv.coordinator = context.coordinator
        tv.delegate = context.coordinator
        tv.isRichText = false
        // `TextHistory` does that.
        tv.allowsUndo = false
        if let history { tv.history = history }
        tv.history.view = tv
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        // The system's button for rewriting prose floats over the text, and stays there after the text has gone.
        if #available(macOS 15.0, *) { tv.writingToolsBehavior = .none }
        tv.isGrammarCheckingEnabled = false
        tv.smartInsertDeleteEnabled = false
        tv.importsGraphics = false
        tv.textContainerInset = CGSize(width: config.lineNumbers ? Space.xs : config.horizontalInset, height: config.verticalInset)
        tv.minSize = .zero
        tv.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = true
        tv.autoresizingMask = [.width]
        tv.registerForDraggedTypes([.fileURL])

        scroll.documentView = tv
        let ruler = LineNumberRulerView(textView: tv)
        scroll.verticalRulerView = ruler
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = config.lineNumbers

        context.coordinator.textView = tv
        context.coordinator.copyAnswer = context.environment.copyAnswer
        context.coordinator.tabStops = context.environment.tabStops
        controller?.textView = tv
        context.coordinator.ruler = ruler
        context.coordinator.apply(self, initial: true)
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.clipFrameChanged(_:)),
                                               name: NSView.frameDidChangeNotification, object: scroll.contentView)
        // A wrapping editor must never be scrolled sideways: programmatic text changes and caret moves can
        // otherwise leave the clip view offset so the first columns hide under the line-number ruler.
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.clipFrameChanged(_:)),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        return scroll
    }

    public func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.copyAnswer = context.environment.copyAnswer
        context.coordinator.tabStops = context.environment.tabStops
        controller?.textView = context.coordinator.textView
        context.coordinator.apply(self, initial: false)
        scroll.rulersVisible = config.lineNumbers
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextViewDelegate, NSLayoutManagerDelegate {
        var parent: CodeEditor
        var copyAnswer: (@MainActor () -> Void)?
        weak var tabStops: TabStops?
        /// How far text moves up to sit in the middle of its taller line.
        nonisolated(unsafe) private var baselineLift: CGFloat = 0
        private var lastHeight: CGFloat = 0
        weak var textView: EditorTextView?
        weak var ruler: LineNumberRulerView?
        private var lastConfig: EditorConfig?
        private var lastLanguage: CodeLanguage?
        private var isUpdating = false
        private var lastAnnouncedError: String?
        /// What the selection binding last held when looked at, and what it was last given from here.
        private var seenSelection: NSRange?
        private var sentSelection: NSRange?
        private var highlightWork: DispatchWorkItem?

        init(_ parent: CodeEditor) { self.parent = parent }

        var isDark: Bool {
            textView?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        }
        var colors: EditorTheme.Colors { isDark ? parent.config.theme.dark : parent.config.theme.light }

        func apply(_ p: CodeEditor, initial: Bool) {
            guard let tv = textView else { return }
            isUpdating = true
            defer { isUpdating = false }
            tv.isEditable = p.isEditable
            tv.placeholder = p.placeholder
            let lang = p.language == .plain ? "" : ", \(p.language.displayName)"
            tv.setAccessibilityLabel((p.isEditable ? "Source" : "Result") + lang)
            tv.setAccessibilityHelp(p.placeholder.isEmpty ? nil : p.placeholder)
            announceErrorIfNeeded(p.error, in: tv)
            tv.highlightCurrentLine = p.config.highlightCurrentLine && p.isEditable

            defer { updateScroller() }
            if initial || lastConfig?.isTransparent != p.config.isTransparent {
                tv.drawsBackground = !p.config.isTransparent
                tv.enclosingScrollView?.drawsBackground = !p.config.isTransparent
            }
            defer { if p.config.staysAtTop { holdAtTop() } }
            let configChanged = lastConfig?.typesetting != p.config.typesetting
            if configChanged || initial {
                // Each of these makes the text lay itself out again, changed or not. In a line of a megabyte that is a
                // second's work, and going from a column to the full width of the window changes none of them.
                if tv.font != p.config.font { tv.font = p.config.font }
                let background = NSColor(hex: colors.background), ink = NSColor(hex: colors.text)
                if tv.backgroundColor != background { tv.backgroundColor = background }
                tv.enclosingScrollView?.backgroundColor = background
                tv.insertionPointColor = ink
                if tv.textColor != ink { tv.textColor = ink }
                tv.currentLineColor = NSColor(hex: colors.currentLine)
                if tv.layoutManager?.showsInvisibleCharacters != p.config.invisibles { tv.layoutManager?.showsInvisibleCharacters = p.config.invisibles }
                let paragraph = Self.paragraphStyle(font: p.config.font, tabWidth: p.config.tabWidth), isNewParagraph = tv.defaultParagraphStyle != paragraph
                if isNewParagraph { tv.defaultParagraphStyle = paragraph }
                tv.typingAttributes = [.font: p.config.font, .foregroundColor: NSColor(hex: colors.text), .paragraphStyle: tv.defaultParagraphStyle!]
                let font = p.config.font
                baselineLift = (Self.lineHeight(font) - tv.layoutManager!.defaultLineHeight(for: font)) / 2
                tv.textContainerInset = CGSize(width: p.config.lineNumbers ? Space.xs : p.config.horizontalInset, height: p.config.verticalInset)
                setWrap(p.config.wrap, tv)
                ruler?.update(font: p.config.font, colors: colors)
                // The font reaches the text that is already there; its line spacing has to be told. Lines set for a
                // larger font sat too low, and in a strip one line high their lower half was cut off.
                if isNewParagraph, let storage = tv.textStorage, storage.length > 0 {
                    storage.addAttribute(.paragraphStyle, value: tv.defaultParagraphStyle!, range: NSRange(location: 0, length: storage.length))
                }
            }
            lastConfig = p.config

            if !holds(p.text) {
                // Text that arrives from outside (a paste, a sample, the result put back in) leaves the caret at its end,
                // ready to go on typing. An edit made elsewhere keeps the caret where it was.
                let old = tv.selectedRange(), oldLen = tv.length
                let wasAtEnd = old.location >= oldLen || abs((p.text as NSString).length - oldLen) > 1
                tv.isBeingWritten = false
                tv.searchedTextWillChange()
                if p.isEditable, p.onEdit == nil, !initial { tv.history.changed(from: held, to: p.text) }
                tv.textStorage?.setAttributedString(NSAttributedString(string: p.text, attributes: tv.typingAttributes))
                held = p.text
                isPlain = true
                ruler?.invalidateLineIndex()
                if p.config.wrap, let clip = tv.enclosingScrollView?.contentView, clip.bounds.origin.x != -clip.contentInsets.left {
                    clip.scroll(to: NSPoint(x: -clip.contentInsets.left, y: clip.bounds.origin.y))
                }
                let newLen = (p.text as NSString).length
                // The caret at the end of a very long text would have all of it laid out, just to be drawn there.
                let caret = NSRange(location: p.isEditable && newLen <= Highlighter.sizeLimit ? (wasAtEnd ? newLen : min(old.location, newLen)) : 0, length: 0)
                tv.setSelectedRange(caret)
                highlightNow()
                measure()
                // Read from the top, even with the caret waiting at the end.
                if p.controller?.takeUpAgain() != true, p.isEditable { staysAtTopUntil = Date(timeIntervalSinceNow: 0.8); toTop() }
                lastLanguage = p.language
                sentSelection = caret
                if let selection = p.selection { DispatchQueue.main.async { selection.wrappedValue = caret } }
                applyAnnotations(p)
                ruler?.needsDisplay = true
                return
            } else if configChanged || lastLanguage != p.language || initial {
                highlightNow()
            }
            lastLanguage = p.language
            if configChanged || initial { measure() }
            // Only a selection somebody else asked for. The binding is a step behind while text is being inserted, and
            // taking its old value then would throw the caret back to where it was before a paste.
            if let sel = p.selection?.wrappedValue {
                let asked = sel != seenSelection && sel != sentSelection
                seenSelection = sel
                if asked, sel != tv.selectedRange(), NSMaxRange(sel) <= tv.length { tv.setSelectedRange(sel) }
            }
            applyAnnotations(p)
            ruler?.needsDisplay = true
        }

        /// The text in the view, as Swift has it. Asking the view would copy all of it, and comparing that copy goes
        /// character by character.
        private var held = ""
        private func holds(_ text: String) -> Bool { held.utf8.count == text.utf8.count && held == text && tv(has: held) }
        /// Something changed the text without telling: it has another length.
        private func tv(has text: String) -> Bool { textView?.length == text.utf16.count }

        /// A new text is read from its start. The panes settle and the keyboard arrives just after it does, and either
        /// would scroll to the caret at the end, so for a moment the editor goes back to the top.
        private var staysAtTopUntil = Date.distantPast
        private func toTop() {
            DispatchQueue.main.async { [weak self] in
                guard let self, Date.now < staysAtTopUntil, let tv = textView, tv.visibleRect.minY > 0.5 else { return }
                tv.scroll(.zero)
            }
        }

        /// A short text that fits has no scroll bar to show. AppKit works that out a frame late while a pane grows or
        /// shrinks, and where scroll bars are always visible one flashed by.
        private func updateScroller() {
            guard let tv = textView, let scroll = tv.enclosingScrollView else { return }
            var needed = parent.config.showsScroller
            if needed, (tv.textStorage?.length ?? 0) <= 8_000, let lm = tv.layoutManager, let container = tv.textContainer {
                lm.ensureLayout(for: container)
                needed = lm.usedRect(for: container).height + tv.textContainerInset.height * 2 > scroll.contentView.bounds.height
            }
            if scroll.hasVerticalScroller != needed { scroll.hasVerticalScroller = needed }
        }

        private var lastClipHeight: CGFloat = 0
        /// A note that comes up below takes its room from the end of the pane. The line being written stays in sight.
        private func keepCaretInSight(_ clip: NSClipView) {
            let before = lastClipHeight, now = clip.bounds.height
            lastClipHeight = now
            guard now < before, now > 0, !parent.config.staysAtTop, Date.now >= staysAtTopUntil, let tv = textView, tv.isEditable, tv.window?.firstResponder === tv,
                  let lm = tv.layoutManager, let container = tv.textContainer else { return }
            let glyphs = lm.glyphRange(forCharacterRange: tv.selectedRange(), actualCharacterRange: nil)
            let caret = lm.boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: 0, dy: tv.textContainerInset.height)
            let top = clip.bounds.origin.y
            guard caret.maxY > top + now, caret.maxY <= top + before + 1 else { return }
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: caret.maxY + tv.textContainerInset.height - now))
            clip.enclosingScrollView?.reflectScrolledClipView(clip)
        }

        private func holdAtTop() {
            guard let scroll = textView?.enclosingScrollView, scroll.contentView.bounds.origin.y != 0 else { return }
            scroll.contentView.scroll(to: NSPoint(x: scroll.contentView.bounds.origin.x, y: 0))
            scroll.reflectScrolledClipView(scroll.contentView)
        }

        static func paragraphStyle(font: NSFont, tabWidth: Int) -> NSParagraphStyle {
            let ps = NSMutableParagraphStyle()
            let charWidth = (" " as NSString).size(withAttributes: [.font: font]).width
            ps.defaultTabInterval = charWidth * CGFloat(tabWidth)
            ps.tabStops = []
            ps.lineBreakMode = .byWordWrapping
            // Room to read: lines a little over one and a half times the type size. The layout manager's delegate
            // centres the text in the line, which a paragraph style alone cannot (it adds the space on top).
            ps.minimumLineHeight = lineHeight(font)
            ps.maximumLineHeight = ps.minimumLineHeight
            return ps
        }

        static func lineHeight(_ font: NSFont) -> CGFloat { (font.pointSize * 1.54).rounded() }

        public nonisolated func layoutManager(_ layoutManager: NSLayoutManager, shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
                                              lineFragmentUsedRect: UnsafeMutablePointer<NSRect>, baselineOffset: UnsafeMutablePointer<CGFloat>,
                                              in textContainer: NSTextContainer, forGlyphRange glyphRange: NSRange) -> Bool {
            baselineOffset.pointee -= baselineLift
            return true
        }

        /// Reports the height of the text to whoever asked. Long text is not laid out just to be measured: an editor
        /// that grows stops growing well before that.
        func measure() {
            guard let onHeight = parent.onHeight, let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer, tv.frame.width > 1 else { return }
            let length = tv.length
            var height = Self.lineHeight(parent.config.font)
            if length > 20_000 { height = 10_000 } else if length > 0 {
                lm.ensureLayout(for: tc)
                height = max(height, lm.usedRect(for: tc).height)
            }
            height += tv.textContainerInset.height * 2
            guard abs(height - lastHeight) > 0.5 else { return }
            lastHeight = height
            DispatchQueue.main.async { onHeight(height) }
        }

        /// Keep a wrapping text view exactly as wide as the visible text area and scrolled fully left.
        /// On macOS 14+ the scroll view makes room for the line-number ruler with a content inset, so "fully left"
        /// is x = -contentInsets.left (not 0); forcing 0 slides the first columns underneath the ruler.
        @objc func clipFrameChanged(_ note: Notification) {
            paintSoon()
            if parent.config.staysAtTop { holdAtTop() } else if Date.now < staysAtTopUntil { toTop() }
            guard parent.config.wrap, let tv = textView, let clip = tv.enclosingScrollView?.contentView else { return }
            updateScroller()
            keepCaretInSight(clip)
            let insets = clip.contentInsets
            let width = clip.bounds.width - insets.left - insets.right
            if width > 0, abs(tv.frame.width - width) > 0.5 {
                tv.setFrameSize(NSSize(width: width, height: tv.frame.height))
                measure()
            }
            let minX = -insets.left
            if abs(clip.bounds.origin.x - minX) > 0.5 {
                clip.scroll(to: NSPoint(x: minX, y: clip.bounds.origin.y))
                tv.enclosingScrollView?.reflectScrolledClipView(clip)
            }
        }

        private func setWrap(_ wrap: Bool, _ tv: NSTextView) {
            guard let container = tv.textContainer, let scroll = tv.enclosingScrollView else { return }
            scroll.hasHorizontalScroller = !wrap
            defer { scroll.tile() }
            if wrap {
                tv.isHorizontallyResizable = false
                tv.autoresizingMask = [.width]
                container.widthTracksTextView = true
                let clip = scroll.contentView
                tv.setFrameSize(NSSize(width: max(clip.bounds.width - clip.contentInsets.left - clip.contentInsets.right, 1), height: tv.frame.height))
                clip.scroll(to: NSPoint(x: -clip.contentInsets.left, y: clip.bounds.origin.y))
            } else {
                container.widthTracksTextView = false
                container.containerSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
                tv.isHorizontallyResizable = true
            }
        }

        func highlightNow() {
            guard let tv = textView, let storage = tv.textStorage else { return }
            let top = tv.enclosingScrollView?.contentView.bounds.origin.y ?? 0
            // A long text has one colour of its own, and those of its words only where it is seen.
            let ink = colors.text, isLong = storage.length > Highlighter.sizeLimit
            if isLong, isPlain, inkUsed == ink { painted.isEmpty ? () : unpaint(tv); paintSoon(); return }
            isPlain = isLong
            inkUsed = ink
            storage.beginEditing()
            Highlighter.highlight(storage, language: parent.language, colors: colors)
            storage.endEditing()
            unpaint(tv)
            paintSoon()
            // New colours make the text lay itself out again. Until it has, the view is short, and a long text that is
            // scrolled down would jump.
            guard top > 0, storage.length < 200_000, let lm = tv.layoutManager, let container = tv.textContainer, let scroll = tv.enclosingScrollView else { return }
            lm.ensureLayout(for: container)
            let clip = scroll.contentView
            guard abs(clip.bounds.origin.y - top) > 0.5 else { return }
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: top))
            scroll.reflectScrolledClipView(clip)
        }

        private func unpaint(_ tv: EditorTextView) {
            if !painted.isEmpty { tv.layoutManager?.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(location: 0, length: tv.length)) }
            painted = []
        }
        /// All of a long text has its one colour already, and which.
        private var isPlain = false
        private var inkUsed: UInt32?

        /// The parts of a very long text that have their colours. Colouring all of it at once would hold up the paste, so
        /// it is done for what is on screen, as it comes into view.
        private var painted = IndexSet()
        private var willPaint = false

        private func paintSoon() {
            guard !willPaint, parent.language != .plain, (textView?.textStorage?.length ?? 0) > Highlighter.sizeLimit else { return }
            willPaint = true
            DispatchQueue.main.async { [weak self] in
                self?.willPaint = false
                self?.paintVisible()
            }
        }

        private func paintVisible() {
            guard let tv = textView, let lm = tv.layoutManager, let container = tv.textContainer, let text = tv.textStorage?.mutableString,
                  parent.language != .plain, text.length > Highlighter.sizeLimit else { return }
            // Half a screen more on either side, so that scrolling seldom overtakes it.
            let rect = tv.visibleRect.insetBy(dx: 0, dy: -tv.visibleRect.height / 2)
            let seen = lm.characterRange(forGlyphRange: lm.glyphRange(forBoundingRect: rect, in: container), actualGlyphRange: nil)
            guard seen.length > 0, !painted.contains(integersIn: seen.location..<NSMaxRange(seen)) else { return }
            let range = Highlighter.whole(seen, in: text, language: parent.language)
            for run in Highlighter.runs(in: text.substring(with: range), language: parent.language) {
                lm.addTemporaryAttribute(.foregroundColor, value: NSColor(hex: Highlighter.color(for: run.token, colors)),
                                         forCharacterRange: NSRange(location: range.location + run.range.lowerBound, length: run.range.count))
            }
            painted.insert(integersIn: range.location..<NSMaxRange(range))
        }

        private func scheduleHighlight() {
            highlightWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.highlightNow()
                self.applyAnnotations(self.parent)
            }
            highlightWork = work
            let length = textView?.textStorage?.length ?? 0
            DispatchQueue.main.asyncAfter(deadline: .now() + (length > 100_000 ? 0.25 : 0.05), execute: work)
        }

        /// Exposes the current error as the editor's accessibility value suffix and announces it once when it appears.
        private func announceErrorIfNeeded(_ error: ToolError?, in tv: NSTextView) {
            let message = error.map { "Error: \($0.message)" + ($0.location.map { " at \($0)" } ?? "") }
            guard message != lastAnnouncedError else { return }
            lastAnnouncedError = message
            tv.setAccessibilityRoleDescription(message == nil ? nil : "text area with error")
            if let message {
                NSAccessibility.post(element: tv, notification: .announcementRequested,
                                     userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue])
            }
        }

        private var hasMarks = false
        func applyAnnotations(_ p: CodeEditor) {
            guard let tv = textView, let lm = tv.layoutManager else { return }
            let len = tv.length
            if p.annotations.isEmpty, p.error == nil, !hasMarks { return }
            hasMarks = !p.annotations.isEmpty || p.error != nil
            lm.removeTemporaryAttribute(.underlineStyle, forCharacterRange: NSRange(location: 0, length: len))
            lm.removeTemporaryAttribute(.underlineColor, forCharacterRange: NSRange(location: 0, length: len))
            lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: len))
            lm.removeTemporaryAttribute(.toolTip, forCharacterRange: NSRange(location: 0, length: len))
            for a in p.annotations where NSMaxRange(NSRange(a.range)) <= len {
                let r = NSRange(a.range)
                let color: NSColor = switch a.style {
                case .match: NSColor.systemYellow.withAlphaComponent(0.28)
                case .group: NSColor.systemBlue.withAlphaComponent(0.20)
                case .error: NSColor.systemRed.withAlphaComponent(0.22)
                case .warning: NSColor.systemOrange.withAlphaComponent(0.22)
                case .added: NSColor.systemGreen.withAlphaComponent(0.22)
                case .removed: NSColor.systemRed.withAlphaComponent(0.18)
                case .info: NSColor.systemTeal.withAlphaComponent(0.18)
                }
                lm.addTemporaryAttribute(.backgroundColor, value: color, forCharacterRange: r)
                if let tip = a.tooltip { lm.addTemporaryAttribute(.toolTip, value: tip, forCharacterRange: r) }
            }
            if let e = p.error {
                let range = CodeEditor.range(of: e, in: tv.string)
                if let range, range.length > 0, range.location < len {
                    lm.addTemporaryAttribute(.underlineStyle, value: NSUnderlineStyle.thick.rawValue | NSUnderlineStyle.patternDot.rawValue, forCharacterRange: range)
                    lm.addTemporaryAttribute(.underlineColor, value: NSColor.systemRed, forCharacterRange: range)
                    lm.addTemporaryAttribute(.toolTip, value: e.message, forCharacterRange: range)
                }
            }
        }

        // MARK: Delegate

        public func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            guard let onEdit = parent.onEdit, !isUpdating, let replacementString else { return true }
            onEdit(range, replacementString)
            return false
        }

        public func textDidChange(_ notification: Notification) {
            guard !isUpdating, let tv = textView else { return }
            staysAtTopUntil = .distantPast
            ruler?.invalidateLineIndex()
            measure()
            updateScroller()
            // A text view's string is AppKit's, and everything that looks at one of those goes through it a unit at a time.
            var text = tv.longPaste.flatMap { $0.utf16.count == tv.length ? $0 : nil } ?? tv.string
            text.makeContiguousUTF8()
            tv.history.changed(from: held, to: text)
            held = text
            parent.text = text
            scheduleHighlight()
        }

        public func textViewDidChangeSelection(_ notification: Notification) {
            guard let tv = textView else { return }
            if let selection = parent.selection {
                sentSelection = tv.selectedRange()
                selection.wrappedValue = tv.selectedRange()
            }
            parent.controller?.onSelectionChange?(tv.selectedRanges.map(\.rangeValue).sorted { $0.location < $1.location })
            if tv.highlightCurrentLine { tv.needsDisplay = true }
        }

        func appearanceChanged() {
            guard let tv = textView else { return }
            tv.backgroundColor = NSColor(hex: colors.background)
            tv.enclosingScrollView?.backgroundColor = tv.backgroundColor
            tv.insertionPointColor = NSColor(hex: colors.text)
            tv.typingAttributes[.foregroundColor] = NSColor(hex: colors.text)
            tv.currentLineColor = NSColor(hex: colors.currentLine)
            ruler?.update(font: parent.config.font, colors: colors)
            highlightNow()
        }
    }
}

extension CodeEditor {
    /// The text an error is about: its own range, or from its line and column to the end of that line.
    static func range(of error: ToolError, in text: String) -> NSRange? {
        let length = (text as NSString).length
        if let r = error.range, r.upperBound <= length { return NSRange(r) }
        guard let line = error.line else { return nil }
        let start = text.utf16Offset(line: line, column: 1)
        let end = text.utf16Offset(line: line + 1, column: 1)
        guard let column = error.column, column > 0 else {
            return NSRange(location: start, length: max(0, min(end - start - 1, length - start)))
        }
        let location = min(start + column - 1, max(length - 1, 0))
        return NSRange(location: location, length: min(max(1, end - location - 1), length - location))
    }
}

// MARK: - Long lines

/// A paragraph is always laid out whole, and a file of minified JSON is one paragraph: showing its first screen took as
/// long as laying out five megabytes. Here such a line is laid out in pieces. All that shows is that a line of text now and
/// then ends a few characters early, once in a thousand lines or more.
final class LongLineTypesetter: NSATSTypesetter {
    static let piece = 128 * 1024

    override func setParagraphGlyphRange(_ range: NSRange, separatorGlyphRange: NSRange) {
        guard range.length > Self.piece * 2 else { return super.setParagraphGlyphRange(range, separatorGlyphRange: separatorGlyphRange) }
        var end = range.location + Self.piece
        // Not in the middle of a character.
        if let text = attributedString?.string as NSString?, let lm = layoutManager {
            let at = lm.characterIndexForGlyph(at: end)
            if at > 0, at < text.length { end = max(range.location + 1, lm.glyphIndexForCharacter(at: text.rangeOfComposedCharacterSequence(at: at).location)) }
        }
        super.setParagraphGlyphRange(NSRange(location: range.location, length: end - range.location), separatorGlyphRange: NSRange(location: end, length: 0))
    }
}

// MARK: - NSTextView subclass

public final class EditorTextView: NSTextView {
    weak var coordinator: CodeEditor.Coordinator?
    var placeholder = "" { didSet { if placeholder != oldValue { needsDisplay = true } } }
    var length: Int { textStorage?.length ?? 0 }
    var highlightCurrentLine = true
    var currentLineColor = NSColor.clear
    /// The find bar, once it has been asked for.
    var search: TextSearch?
    var searchClient: EditorSearchClient?

    override public var acceptsFirstResponder: Bool { true }

    /// The steps belong to the text. The window's are shared: steps of an editor that had left the screen stayed there, and
    /// undoing one of them brought the app down.
    var history = TextHistory()
    /// AppKit asks for it to add steps of its own, whatever `allowsUndo` says.
    override public var undoManager: UndoManager? { isAsking ? nil : history.steps }
    private var isAsking = false

    /// Undoes or makes again a step, with the caret after what came back.
    func put(_ new: String, in range: NSRange) {
        guard let storage = textStorage, shouldChangeText(in: range, replacementString: new) else { return }
        storage.replaceCharacters(in: range, with: NSAttributedString(string: new, attributes: typingAttributes))
        didChangeText()
        // The end of a very long text would have all of it laid out first.
        let end = NSRange(location: new.utf16.count > Highlighter.sizeLimit ? range.location : range.location + new.utf16.count, length: 0)
        setSelectedRange(end)
        scrollRangeToVisible(end)
    }

    /// Return with ⌘ belongs to the screen (copy, use as the source). A text that is only read would keep it for itself.
    override public func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 36 || event.keyCode == 76, event.modifierFlags.contains(.command) { return false }
        return super.performKeyEquivalent(with: event)
    }

    override public func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        coordinator?.appearanceChanged()
    }

    override public func draw(_ dirtyRect: NSRect) {
        if highlightCurrentLine, isEditable, window?.firstResponder == self, let lm = layoutManager, let tc = textContainer {
            let sel = selectedRange()
            let charIndex = min(sel.location, max((string as NSString).length - 1, 0))
            var lineRect: NSRect
            if (string as NSString).length == 0 {
                lineRect = NSRect(x: 0, y: textContainerInset.height, width: bounds.width, height: CodeEditor.Coordinator.lineHeight(font ?? .systemFont(ofSize: 13)))
            } else {
                let glyph = lm.glyphIndexForCharacter(at: charIndex)
                lineRect = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                if sel.location >= (string as NSString).length, string.hasSuffix("\n") {
                    lineRect.origin.y += lineRect.height
                }
                lineRect.origin.y += textContainerInset.height
                lineRect.origin.x = 0
                lineRect.size.width = bounds.width
            }
            _ = tc
            currentLineColor.setFill()
            lineRect.fill()
        }
        super.draw(dirtyRect)
        if isSearched { search?.drawMatches(in: shownCharacters) }
        if string.isEmpty, !placeholder.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [.font: font ?? NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor(Palette.placeholder)]
            let size = (placeholder as NSString).size(withAttributes: attrs)
            let lineHeight = CodeEditor.Coordinator.lineHeight(font ?? .systemFont(ofSize: 13))
            let origin = NSPoint(x: textContainerInset.width + 5, y: textContainerInset.height + (lineHeight - size.height) / 2)
            (placeholder as NSString).draw(at: origin, withAttributes: attrs)
        }
    }

    // Services and other apps' menus use the same action.
    override public func performTextFinderAction(_ sender: Any?) {
        if let action = NSTextFinder.Action(rawValue: (sender as? NSValidatedUserInterfaceItem)?.tag ?? 0) { find(action) }
    }

    override public func shouldChangeText(inRanges ranges: [NSValue], replacementStrings: [String]?) -> Bool {
        isAsking = true
        let may = super.shouldChangeText(inRanges: ranges, replacementStrings: replacementStrings)
        isAsking = false
        if may { searchedTextWillChange() }
        return may
    }

    override public func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }

    override public func resignFirstResponder() -> Bool {
        needsDisplay = true
        return super.resignFirstResponder()
    }

    override public func paste(_ sender: Any?) {
        let string = Clipboard.string
        if let string, let onPaste = coordinator?.parent.onPaste { onPaste(string) }
        guard isEditable else { return }
        if let string, string.utf8.count > Highlighter.sizeLimit { return pasteLong(string) }
        // Screenshot launches have their own clipboard, which the system's paste knows nothing about.
        if StorePaths.isHarnessLaunch, let string { insertText(string, replacementRange: selectedRange()) } else { pasteAsPlainText(sender) }
    }

    /// A very long text is read from where it begins. The caret at its end would have all of it laid out first.
    private func pasteLong(_ text: String) {
        let range = selectedRange()
        guard shouldChangeText(in: range, replacementString: text) else { return }
        longPaste = text
        textStorage?.replaceCharacters(in: range, with: NSAttributedString(string: text, attributes: typingAttributes))
        setSelectedRange(NSRange(location: range.location, length: 0))
        didChangeText()
        longPaste = nil
        updateInsertionPointStateAndRestartTimer(true)
        scrollRangeToVisible(selectedRange())
    }

    /// The text of a long paste, while it goes in.
    private(set) var longPaste: String?

    /// While it does the caret stands at its end for a moment, and is not to be drawn there.
    override public func updateInsertionPointStateAndRestartTimer(_ restart: Bool) {
        if longPaste == nil { super.updateInsertionPointStateAndRestartTimer(restart) }
    }

    /// ⌘C with nothing selected would do nothing at all. In a tool it copies the answer.
    override public func copy(_ sender: Any?) {
        if selectedRanges.allSatisfy({ $0.rangeValue.length == 0 }), let copyAnswer = coordinator?.copyAnswer { copyAnswer(); return }
        if StorePaths.isHarnessLaunch { Clipboard.copy((string as NSString).substring(with: selectedRange()), toast: nil) } else { super.copy(sender) }
    }

    override public func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) {
            return .copy
        }
        return super.draggingEntered(sender)
    }

    override public func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty, let onDrop = coordinator?.parent.onDrop {
            onDrop(urls)
            return true
        }
        return super.performDragOperation(sender)
    }

    // MARK: Tab

    /// Typed or clicked into since the text got here. Until then an editor only has the keyboard because it is the main
    /// thing on the screen, and Tab means "on to the next control".
    var isBeingWritten = false

    /// The one rule for Tab in the app: it is a character of the text only in a source of several lines that someone is
    /// writing. Everywhere else it moves the focus, and ⌃Tab always does.
    var takesTab: Bool { isEditable && coordinator?.parent.onEdit == nil && isBeingWritten && (textStorage?.mutableString.range(of: "\n").location ?? NSNotFound) != NSNotFound }

    override public func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if event.keyCode == 48, flags.contains(.control), flags.subtracting([.control, .shift]).isEmpty { moveFocus(back: flags.contains(.shift)); return }
        // Letters, Return and the two deletes; arrows and Esc only look around.
        let c = event.charactersIgnoringModifiers?.unicodeScalars.first?.value ?? 0
        if event.keyCode != 48, event.keyCode != 53, !flags.contains(.command), !(0xF700...0xF8FF).contains(c) || event.keyCode == 117 { isBeingWritten = true }
        super.keyDown(with: event)
    }

    override public func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        isBeingWritten = true
    }

    private func moveFocus(back: Bool) {
        isBeingWritten = false
        if let window, coordinator?.tabStops?.move(back ? -1 : 1, in: window) == true { return }
        if back { window?.selectPreviousKeyView(self) } else { window?.selectNextKeyView(self) }
    }

    override public func insertTab(_ sender: Any?) {
        guard takesTab else { return moveFocus(back: false) }
        let width = coordinator?.parent.config.tabWidth ?? 4, indent = String(repeating: " ", count: width)
        // With lines selected they all move in; with less than that it goes where the caret is.
        guard (string as NSString).substring(with: selectedRange()).hasNewline else { return insertText(indent, replacementRange: selectedRange()) }
        changeLines { $0.isEmpty ? $0 : indent + $0 }
    }

    override public func insertBacktab(_ sender: Any?) {
        guard takesTab else { return moveFocus(back: true) }
        let width = coordinator?.parent.config.tabWidth ?? 4
        changeLines { line in
            if line.hasPrefix("\t") { return String(line.dropFirst()) }
            return String(line.dropFirst(min(width, line.prefix { $0 == " " }.count)))
        }
    }

    /// Changes each line the selection touches, as one step to undo.
    private func changeLines(_ change: (String) -> String) {
        let text = string as NSString, selected = selectedRange()
        var range = text.lineRange(for: selected)
        if range.length > 0, text.character(at: NSMaxRange(range) - 1) == 10 { range.length -= 1 }
        let old = text.substring(with: range), new = old.components(separatedBy: "\n").map(change).joined(separator: "\n")
        guard new != old, shouldChangeText(in: range, replacementString: new) else { return }
        textStorage?.replaceCharacters(in: range, with: NSAttributedString(string: new, attributes: typingAttributes))
        didChangeText()
        let grown = (new as NSString).length - (old as NSString).length
        setSelectedRange(selected.length > 0 ? NSRange(location: range.location, length: (new as NSString).length)
                         : NSRange(location: max(range.location, selected.location + grown), length: 0))
    }
}

// MARK: - Ruler

public final class LineNumberRulerView: NSRulerView {
    private weak var textView: NSTextView?
    private var font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    private var textColor = NSColor.secondaryLabelColor
    private var background = NSColor.windowBackgroundColor
    /// UTF-16 offsets of each line start.
    private var lineStarts: [Int] = [0]
    private var lineIndexValid = false

    init(textView: NSTextView) {
        self.textView = textView
        super.init(scrollView: textView.enclosingScrollView, orientation: .verticalRuler)
        clientView = textView
        clipsToBounds = true
        ruleThickness = 40
        NotificationCenter.default.addObserver(self, selector: #selector(boundsChanged), name: NSView.boundsDidChangeNotification, object: textView.enclosingScrollView?.contentView)
        textView.enclosingScrollView?.contentView.postsBoundsChangedNotifications = true
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func boundsChanged() { needsDisplay = true }

    func update(font: NSFont, colors: EditorTheme.Colors) {
        self.font = NSFont.monospacedDigitSystemFont(ofSize: max(9, font.pointSize - 2), weight: .regular)
        textColor = NSColor(hex: colors.gutterText)
        background = NSColor(hex: colors.gutter)
        needsDisplay = true
    }

    func invalidateLineIndex() { lineIndexValid = false; needsDisplay = true }

    private func rebuildLineIndex() {
        guard let tv = textView else { return }
        var starts = [0]
        UnitScan.positions(of: 10, in: tv.textStorage?.mutableString ?? "") { starts.append($0 + 1); return true }
        lineStarts = starts
        lineIndexValid = true
        let digits = max(2, String(starts.count).count)
        let width = CGFloat(digits) * ("0" as NSString).size(withAttributes: [.font: font]).width + Space.lg
        if abs(width - ruleThickness) > 1 {
            ruleThickness = width
            // AppKit doesn't re-lay out the clip view when the ruler's thickness changes; without this the text
            // keeps its old origin and its first columns end up underneath the ruler.
            scrollView?.tile()
        }
    }

    private func lineNumber(for charIndex: Int) -> Int {
        var lo = 0
        var hi = lineStarts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lineStarts[mid] <= charIndex { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// Only our own background: the numbers are quieter than the text, which is separation enough without a line.
    override public func draw(_ dirtyRect: NSRect) {
        background.setFill()
        bounds.fill()
        drawHashMarksAndLabels(in: dirtyRect)
    }

    override public func drawHashMarksAndLabels(in rect: NSRect) {
        guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
        if !lineIndexValid { rebuildLineIndex() }
        background.setFill()
        bounds.fill()
        let visible = tv.visibleRect
        let glyphRange = lm.glyphRange(forBoundingRect: visible, in: tc)
        let charRange = lm.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
        let inset = tv.textContainerInset.height
        let yOffset = convert(NSPoint.zero, from: tv).y
        let total = lineStarts.count
        var line = lineNumber(for: charRange.location)
        let length = tv.textStorage?.length ?? 0

        func draw(_ n: Int, at rectY: CGFloat, height: CGFloat) {
            let label = String(n) as NSString
            let size = label.size(withAttributes: attrs)
            let y = rectY + inset + yOffset + (height - size.height) / 2
            label.draw(at: NSPoint(x: ruleThickness - size.width - Space.sm, y: y), withAttributes: attrs)
        }

        while line < total {
            let start = lineStarts[line]
            if start > NSMaxRange(charRange) { break }
            if start >= length {
                // Empty trailing line.
                let extra = lm.extraLineFragmentRect
                if extra.height > 0, length > 0 { draw(line + 1, at: extra.minY, height: extra.height) }
                break
            }
            let glyph = lm.glyphIndexForCharacter(at: start)
            let frag = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            draw(line + 1, at: frag.minY, height: frag.height)
            line += 1
        }
    }
}
