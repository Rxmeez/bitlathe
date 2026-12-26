import AppKit
import SwiftUI
import BitlatheCore
import BitlatheUI

enum DiffSide: Int, Sendable, CaseIterable {
    case original, changed
    var title: String { self == .original ? "Original" : "Changed" }
    var other: DiffSide { self == .original ? .changed : .original }
}

/// What the drawing asks the screen to do.
struct DiffCanvasActions {
    var expand: (Int) -> Void = { _ in }
    var select: (Int) -> Void = { _ in }
    /// Side and line number, from 1. nil where the comparison is only shown.
    var edit: ((DiffSide, Int) -> Void)?
    var copyPatch: () -> Void = {}
    /// nil where there are no two whole texts, as in a patch.
    var copySide: ((DiffSide) -> Void)?
    var dropFiles: ([URL], DiffSide) -> Void = { _, _ in }
    var dropText: (String, DiffSide) -> Void = { _, _ in }
}

/// Handle for the controls around the comparison.
@MainActor
final class DiffCanvasController {
    fileprivate(set) weak var view: DiffCanvasView?
    func reveal(_ block: Int) { view?.document.reveal(block) }
    func focus() { if let v = view { v.window?.makeFirstResponder(v.document) } }
    /// The line at the top of the visible part, so that editing starts where the person was reading.
    func topLine(_ side: DiffSide) -> Int { view?.document.topLine(side) ?? 1 }
}

/// The two texts and their differences as one drawing.
///
/// Drawn by hand rather than built from a view per line: both sides must wrap together, thousands of lines must scroll
/// without a hitch, "next change" needs exact positions, and text has to be selectable down one side only.
struct DiffCanvas: NSViewRepresentable {
    var report: DiffReport
    var unified: Bool
    var context: Int?
    var expanded: Set<Int>
    var currentBlock: Int?
    var config: EditorConfig
    var controller: DiffCanvasController
    var actions: DiffCanvasActions
    /// Only shown, inside something else: no change map, nothing can be dropped on it, and one line needs no number.
    var isPreview = false
    /// Tells how tall all of it is, for a preview that takes no more room than that.
    var onHeight: ((CGFloat) -> Void)?

    func makeNSView(context ctx: Context) -> DiffCanvasView {
        let v = DiffCanvasView()
        if isPreview { v.becomePreview() }
        controller.view = v
        return v
    }

    func updateNSView(_ v: DiffCanvasView, context ctx: Context) {
        controller.view = v
        v.onHeight = onHeight
        v.document.actions = actions
        v.document.showsNumbers = !isPreview || max(report.model.leftCount, report.model.rightCount) > 1
        v.document.show(report, unified: unified, context: context, expanded: expanded, config: config)
        v.document.currentBlock = currentBlock
    }
}

final class DiffCanvasView: NSView {
    let document = DiffDocumentView()
    private let scroll = NSScrollView()
    private let map = DiffMapView()
    private let dropHint = DiffDropHint()
    fileprivate var onHeight: ((CGFloat) -> Void)?
    private var toldHeight: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        clipsToBounds = true
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.documentView = document
        scroll.contentView.postsBoundsChangedNotifications = true
        map.document = document
        dropHint.isHidden = true
        addSubview(scroll); addSubview(map); addSubview(dropHint)
        document.mapWidth = Space.md
        // The change map lies over the right edge, so that the scroller keeps to the left of it and the two sides are equal
        // halves of the whole width, exactly like the two editors.
        scroll.automaticallyAdjustsContentInsets = false
        scroll.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: Space.md)
        document.changed = { [weak self] in self?.moved() }
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        registerForDraggedTypes([.fileURL, .string])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func scrolled() { map.needsDisplay = true }

    private func moved() {
        map.needsDisplay = true
        showMap()
        guard let onHeight, document.contentHeight != toldHeight else { return }
        toldHeight = document.contentHeight
        DispatchQueue.main.async { [toldHeight] in onHeight(toldHeight) }      // never while SwiftUI is laying out
    }

    /// Where the changes are in the whole text says nothing while the whole text is in view.
    private func showMap() {
        document.hasMap = !isPreview && document.contentHeight > scroll.contentView.bounds.height
        map.isHidden = !document.hasMap
    }
    private var isPreview = false

    fileprivate func becomePreview() {
        isPreview = true
        map.isHidden = true
        document.mapWidth = 0
        scroll.scrollerInsets = NSEdgeInsets()
        unregisterDraggedTypes()
    }

    override func layout() {
        super.layout()
        // A scroller that takes room of its own would push the divider out of line with the one in the headers.
        scroll.scrollerStyle = .overlay
        scroll.frame = bounds
        map.frame = NSRect(x: bounds.width - Space.md, y: 0, width: Space.md, height: bounds.height)
        document.fit(scroll.contentView.bounds.size)
        showMap()
    }

    // MARK: Dropping replaces the side under the pointer; two files replace both.

    private func side(_ info: any NSDraggingInfo) -> DiffSide {
        convert(info.draggingLocation, from: nil).x < scroll.frame.midX ? .original : .changed
    }
    private func files(_ info: any NSDraggingInfo) -> [URL] {
        info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }
    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let both = files(sender).count > 1
        let s = side(sender), half = scroll.frame.width / 2
        dropHint.isHidden = false
        dropHint.text = both ? "Compare these two files" : "Replace \(s.title)"
        dropHint.frame = both ? scroll.frame : NSRect(x: s == .original ? 0 : half, y: 0, width: half, height: bounds.height)
        return .copy
    }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { dropHint.isHidden = true }
    override func draggingEnded(_ sender: any NSDraggingInfo) { dropHint.isHidden = true }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        dropHint.isHidden = true
        let urls = files(sender)
        if !urls.isEmpty { document.actions.dropFiles(urls, side(sender)); return true }
        guard let s = sender.draggingPasteboard.string(forType: .string), !s.isEmpty else { return false }
        document.actions.dropText(s, side(sender))
        return true
    }
}

private final class DiffDropHint: NSView {
    var text = "" { didSet { needsDisplay = true } }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        let accent = NSColor(Palette.accent)
        let box = NSBezierPath(roundedRect: bounds.insetBy(dx: Space.sm, dy: Space.sm), xRadius: Radius.medium, yRadius: Radius.medium)
        NSColor.textBackgroundColor.withAlphaComponent(0.85).setFill(); box.fill()
        accent.withAlphaComponent(0.1).setFill(); box.fill()
        accent.setStroke(); box.lineWidth = 2; box.stroke()
        let label = NSAttributedString(string: text, attributes: [.font: NSFont.preferredFont(forTextStyle: .headline), .foregroundColor: NSColor.labelColor])
        let size = label.size()
        label.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
    }
}

/// Where the changes are in the whole text, beside the scroller. Click or drag to go there.
final class DiffMapView: NSView {
    weak var document: DiffDocumentView?
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let doc = document, let clip = doc.enclosingScrollView?.contentView, doc.bounds.height > 0 else { return }
        let fits = doc.contentHeight <= clip.bounds.height
        // When everything is on screen the marks line up with the rows themselves.
        let scale = fits ? 1 : bounds.height / doc.contentHeight
        if !fits {
            NSColor.labelColor.withAlphaComponent(0.1).setFill()
            let thumb = NSRect(x: 1, y: clip.bounds.minY * scale, width: bounds.width - 2, height: max(Space.lg, clip.bounds.height * scale))
            NSBezierPath(roundedRect: thumb, xRadius: Space.xxs, yRadius: Space.xxs).fill()
        }
        let half = (bounds.width - Space.xs) / 2
        for (i, m) in doc.blockMarks.enumerated() {
            let y = m.rect.minY * scale, h = max(3, m.rect.height * scale)
            if m.moves { NSColor.systemIndigo.withAlphaComponent(0.6).setFill(); NSRect(x: Space.xxs, y: y, width: half * 2, height: h).fill() }
            if m.removes { NSColor.systemRed.setFill(); NSRect(x: Space.xxs, y: y, width: half, height: h).fill() }
            if m.adds { NSColor.systemGreen.setFill(); NSRect(x: Space.xxs + half, y: y, width: half, height: h).fill() }
            if i == doc.currentBlock {
                NSColor(Palette.accent).setStroke()
                let ring = NSBezierPath(rect: NSRect(x: 1, y: y - 1.5, width: bounds.width - 2, height: h + 3))
                ring.lineWidth = 1.5; ring.stroke()
            }
        }
    }

    override func mouseDown(with event: NSEvent) { go(event) }
    override func mouseDragged(with event: NSEvent) { go(event) }
    private func go(_ event: NSEvent) {
        guard let doc = document, let clip = doc.enclosingScrollView?.contentView, doc.contentHeight > clip.bounds.height else { return }
        let y = convert(event.locationInWindow, from: nil).y / bounds.height * doc.contentHeight - clip.bounds.height / 2
        doc.scroll(toY: y, animated: false)
    }
    // The rows say the same to VoiceOver, in order.
    override func isAccessibilityElement() -> Bool { false }
}
