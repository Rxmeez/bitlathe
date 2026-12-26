import AppKit
import WebKit

/// A view with a text to look in: Edit > Find finds it on the screen.
@MainActor
public protocol SearchableView: NSView {
    var isSearched: Bool { get }
    var hasTextToSearch: Bool { get }
    func find(_ action: NSTextFinder.Action)
    func endSearch()
}

/// Edit > Find: opens the standard find bar in the text a person would say is on the screen.
///
/// The keyboard is not always in that text. It may be in the source above a long result, or already in the find bar.
@MainActor
public enum TextFinding {
    /// A text needs room for the find bar and some lines under it.
    static let minHeight: CGFloat = 80

    @discardableResult
    public static func perform(_ action: NSTextFinder.Action, in window: NSWindow?) -> Bool {
        guard let root = window?.contentView, let place = place(in: root, responder: window?.firstResponder) else { NSSound.beep(); return false }
        // The bar opens, and later closes, over the text that then has the keyboard again.
        if action == .showFindInterface, !place.isSearched, window?.firstResponder !== place { window?.makeFirstResponder(place) }
        place.find(action)
        return true
    }

    /// Closes an open find bar and gives its text the keyboard. False when there is none.
    public static func close(in window: NSWindow?) -> Bool {
        guard let root = window?.contentView, let text = texts(in: root).first(where: \.isSearched) else { return false }
        text.endSearch()
        window?.makeFirstResponder(text)
        return true
    }

    /// Where to look: a text whose find bar is open, the one with the keyboard, or the largest.
    static func place(in root: NSView, responder: NSResponder?) -> (any SearchableView)? {
        let all = texts(in: root).filter { $0.hasTextToSearch && isVisible($0) }
        if let open = all.first(where: \.isSearched) { return open }
        let roomy = all.filter { shown($0).height >= minHeight }
        if let own = roomy.first(where: { $0 === responder }) { return own }
        return roomy.max { area($0) < area($1) }
    }

    /// The part of the window a text has, however short the text is.
    private static func shown(_ v: NSView) -> NSRect { (v.enclosingScrollView ?? v).visibleRect }
    private static func area(_ v: NSView) -> CGFloat { shown(v).width * shown(v).height }

    private static func texts(in view: NSView) -> [any SearchableView] {
        if let text = view as? any SearchableView { return [text] }
        return view.subviews.flatMap(texts(in:))
    }

    /// The original and the formatted text lie over each other, and the one that is not shown is only transparent.
    private static func isVisible(_ view: NSView) -> Bool {
        if view.isHiddenOrHasHiddenAncestor { return false }
        return sequence(first: view, next: \.superview).allSatisfy { $0.alphaValue > 0.5 && ($0.layer?.opacity ?? 1) > 0.5 }
    }
}

/// The system's find bar for one text in a scroll view. What is found is marked where it stands: the system's way of
/// dimming everything else darkens a column in the middle of a window that is otherwise plain.
@MainActor
public final class TextSearch {
    private let finder = NSTextFinder()
    private weak var scroll: NSScrollView?
    private weak var view: NSView?
    private let client: any NSTextFinderClient
    private var watch: NSKeyValueObservation?
    private var isStale = false

    public init(_ client: any NSTextFinderClient, view: NSView, in scroll: NSScrollView) {
        self.client = client
        self.view = view
        self.scroll = scroll
        finder.client = client
        finder.findBarContainer = scroll
        finder.isIncrementalSearchingEnabled = true
        finder.incrementalSearchingShouldDimContentView = false
        // Matches come in many small batches.
        watch = finder.observe(\.incrementalMatchRanges) { [weak self] _, _ in MainActor.assumeIsolated { self?.redraw() } }
    }

    public var isOpen: Bool { scroll?.isFindBarVisible == true }
    public func perform(_ action: NSTextFinder.Action) { finder.performAction(action) }
    public func close() { finder.performAction(.hideFindInterface); view?.needsDisplay = true }
    /// To be told before the text changes: what was found may be gone.
    public func textWillChange() { finder.noteClientStringWillChange() }

    private func redraw() {
        guard !isStale else { return }
        isStale = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.isStale = false; self?.view?.needsDisplay = true }
    }

    /// Marks what was found in the part of the text that is being drawn.
    public func drawMatches(in range: NSRange) {
        guard isOpen else { return }
        for match in finder.incrementalMatchRanges.lazy.map(\.rangeValue) where NSIntersectionRange(match, range).length > 0 {
            for rect in client.rects?(forCharacterRange: match) ?? [] { mark(rect.rectValue) }
        }
    }

    /// Goes over the text, like a marker pen: dark text stays dark on it, and light text light.
    private func mark(_ rect: NSRect) {
        let isDark = view?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        NSGraphicsContext.saveGraphicsState()
        if !isDark { NSGraphicsContext.current?.compositingOperation = .multiply }
        NSColor.findHighlightColor.withAlphaComponent(isDark ? 0.35 : 0.6).setFill()
        NSBezierPath(roundedRect: rect, xRadius: Radius.small / 2, yRadius: Radius.small / 2).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// An editor's text, as the find bar reads it.
@MainActor
final class EditorSearchClient: NSObject, @preconcurrency NSTextFinderClient {
    private unowned let view: EditorTextView
    /// The text is asked for again and again, and each answer would be a copy of all of it.
    private var held: NSString?

    init(_ view: EditorTextView) { self.view = view }
    func textWillChange() { held = nil }

    var string: String {
        if let held { return held as String }
        let copy = (view.textStorage?.mutableString.copy() as? NSString) ?? ""
        held = copy
        return copy as String
    }
    var isSelectable: Bool { true }
    var allowsMultipleSelection: Bool { false }
    /// Replacing is for a source. An answer is changed by changing what it was made from.
    var isEditable: Bool { view.isEditable && view.coordinator?.parent.onEdit == nil }
    var firstSelectedRange: NSRange { view.selectedRange() }
    var selectedRanges: [NSValue] {
        get { view.selectedRanges }
        set { if !newValue.isEmpty { view.selectedRanges = newValue } }
    }
    func scrollRangeToVisible(_ range: NSRange) { view.scrollRangeToVisible(range) }
    func contentView(at index: Int, effectiveCharacterRange range: NSRangePointer) -> NSView {
        range.pointee = NSRange(location: 0, length: view.textStorage?.length ?? 0)
        return view
    }
    func rects(forCharacterRange range: NSRange) -> [NSValue]? {
        guard let lm = view.layoutManager, let container = view.textContainer else { return nil }
        var out: [NSValue] = []
        let glyphs = lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil), origin = view.textContainerOrigin
        lm.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
            out.append(NSValue(rect: rect.offsetBy(dx: origin.x, dy: origin.y)))
        }
        return out
    }
    var visibleCharacterRanges: [NSValue] { [NSValue(range: view.shownCharacters)] }
    func drawCharacters(in range: NSRange, forContentView content: NSView) {
        guard let lm = view.layoutManager else { return }
        lm.drawGlyphs(forGlyphRange: lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil), at: view.textContainerOrigin)
    }
    func shouldReplaceCharacters(inRanges ranges: [NSValue], with strings: [String]) -> Bool { view.shouldChangeText(inRanges: ranges, replacementStrings: strings) }
    func replaceCharacters(in range: NSRange, with string: String) {
        view.textStorage?.replaceCharacters(in: range, with: NSAttributedString(string: string, attributes: view.typingAttributes))
    }
    func didReplaceCharacters() { view.didChangeText() }
}

extension EditorTextView: SearchableView {
    /// The characters on screen, or a little more.
    var shownCharacters: NSRange {
        guard let lm = layoutManager, let container = textContainer else { return NSRange() }
        let origin = textContainerOrigin
        return lm.characterRange(forGlyphRange: lm.glyphRange(forBoundingRect: visibleRect.offsetBy(dx: -origin.x, dy: -origin.y), in: container), actualGlyphRange: nil)
    }

    public var isSearched: Bool { search?.isOpen == true }
    public var hasTextToSearch: Bool { (textStorage?.length ?? 0) > 0 }
    public func endSearch() { search?.close() }

    public func find(_ action: NSTextFinder.Action) {
        if search == nil, let scroll = enclosingScrollView {
            let client = EditorSearchClient(self)
            searchClient = client
            search = TextSearch(client, view: self, in: scroll)
        }
        search?.perform(action)
    }

    /// Called before every change of the text.
    func searchedTextWillChange() {
        guard let search else { return }
        search.textWillChange()
        searchClient?.textWillChange()
    }
}

/// A page has no find bar of its own on the Mac. This one looks and answers like the standard one: Return and ⌘G for the
/// next match, Esc or Done to close.
open class SearchableWebView: WKWebView, SearchableView, NSSearchFieldDelegate {
    private var bar: NSView?
    private let field = NSSearchField()
    private let none = NSTextField(labelWithString: "Not found")

    public var isSearched: Bool { bar != nil }
    public var hasTextToSearch: Bool { url != nil }

    public func find(_ action: NSTextFinder.Action) {
        switch action {
        case .showFindInterface: open()
        case .nextMatch: look(back: false)
        case .previousMatch: look(back: true)
        case .setSearchString:
            evaluateJavaScript("window.getSelection().toString()") { [weak self] text, _ in
                if let text = text as? String, !text.isEmpty { self?.field.stringValue = text }
            }
        default: break
        }
    }

    public func endSearch() {
        bar?.removeFromSuperview()
        bar = nil
        makeRoom(0)
    }

    /// The page moves down under the bar, so its first line is not covered.
    private func makeRoom(_ height: CGFloat) { evaluateJavaScript("document.documentElement.style.paddingTop = '\(Int(height))px'") { _, _ in } }

    private func open() {
        if bar == nil {
            none.textColor = .secondaryLabelColor
            none.isHidden = true
            field.delegate = self
            field.placeholderString = "Find"
            field.setAccessibilityLabel("Find")
            let steps = NSSegmentedControl(images: [NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Find previous") ?? NSImage(),
                                                    NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Find next") ?? NSImage()],
                                           trackingMode: .momentary, target: self, action: #selector(step(_:)))
            let done = NSButton(title: "Done", target: self, action: #selector(finish))
            for control in [field, steps, done, none] as [NSControl] { control.controlSize = .small; control.font = .systemFont(ofSize: NSFont.smallSystemFontSize) }
            let row = NSStackView(views: [field, none, steps, done])
            row.spacing = Space.sm
            row.edgeInsets = NSEdgeInsets(top: Space.xs, left: Space.sm, bottom: Space.xs, right: Space.sm)
            let back = NSVisualEffectView()
            back.material = .titlebar
            back.blendingMode = .withinWindow
            for v in [row, back] { v.translatesAutoresizingMaskIntoConstraints = false }
            back.addSubview(row)
            addSubview(back)
            NSLayoutConstraint.activate([
                back.topAnchor.constraint(equalTo: topAnchor), back.leadingAnchor.constraint(equalTo: leadingAnchor), back.trailingAnchor.constraint(equalTo: trailingAnchor),
                row.topAnchor.constraint(equalTo: back.topAnchor), row.bottomAnchor.constraint(equalTo: back.bottomAnchor),
                row.leadingAnchor.constraint(equalTo: back.leadingAnchor), row.trailingAnchor.constraint(equalTo: back.trailingAnchor),
            ])
            bar = back
            back.layoutSubtreeIfNeeded()
            makeRoom(back.fittingSize.height)
        }
        window?.makeFirstResponder(field)
    }

    private func look(back: Bool) {
        guard !field.stringValue.isEmpty else { none.isHidden = true; return bar == nil ? open() : () }
        let how = WKFindConfiguration()
        how.backwards = back
        how.wraps = true
        find(field.stringValue, configuration: how) { [weak self] result in
            guard let self else { return }
            none.isHidden = result.matchFound
            if !result.matchFound { Announcement.post("Not found") }
        }
    }

    @objc private func step(_ sender: NSSegmentedControl) { look(back: sender.selectedSegment == 0) }
    @objc private func finish() { endSearch(); window?.makeFirstResponder(self) }

    public func controlTextDidChange(_ note: Notification) { look(back: false) }
    public func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.insertNewline(_:)): look(back: NSApp.currentEvent?.modifierFlags.contains(.shift) == true)
        case #selector(NSResponder.cancelOperation(_:)): finish()
        default: return false
        }
        return true
    }
}
