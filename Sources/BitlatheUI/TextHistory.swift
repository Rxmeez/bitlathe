import AppKit
import BitlatheCore

/// The steps by which a text got to where it is. They belong to the text and not to the view it is shown in, so they are
/// still there after the screen has gone and come back, and a text that is on no screen can be undone too. What the view
/// types and what is put there from outside are steps alike: a text never goes without a way back.
@MainActor
public final class TextHistory {
    /// Two texts that are edited together (the sides of a comparison) share their steps.
    public let steps: UndoManager
    /// Changes the text while no editor shows it.
    public var write: ((String) -> Void)?
    weak var view: EditorTextView?

    private var text: String?
    private var isApplying = false
    /// The step that the next letter may still belong to.
    private var open: Step?

    public init(sharing steps: UndoManager? = nil) {
        self.steps = steps ?? UndoManager()
        guard steps == nil else { return }
        // Every step is a group of its own, however many arrive in one turn of the run loop.
        self.steps.groupsByEvent = false
        self.steps.levelsOfUndo = 200
    }

    public var isUndoing: Bool { steps.isUndoing || steps.isRedoing }

    /// The text is another one now. Telling it twice, from the view and from the model, does no harm.
    public func changed(from old: String, to new: String) {
        // Half-written accents and characters of other input methods are no steps.
        guard !isApplying, view?.hasMarkedText() != true else { return }
        let before = text ?? old
        guard let step = Step(from: before, to: new) else { text = new; return }
        text = new
        if let open, steps.canUndo, !steps.canRedo, open.takes(step) { return }
        open = step.isSmall ? step : nil
        steps.beginUndoGrouping()
        register(step, back: true)
        steps.endUndoGrouping()
    }

    /// What comes next is a step of its own.
    public func close() { open = nil }

    private func register(_ step: Step, back: Bool) {
        steps.registerUndo(withTarget: self) { me in MainActor.assumeIsolated { me.take(step, back: back) } }
    }

    private func take(_ step: Step, back: Bool) {
        open = nil
        register(step, back: !back)
        let gone = back ? step.inserted : step.removed, new = back ? step.removed : step.inserted
        guard var text, text.utf8.count >= step.at + gone.utf8.count else { return }
        let start = text.utf8.index(text.startIndex, offsetBy: step.at), end = text.utf8.index(start, offsetBy: gone.utf8.count)
        let length = text.utf16.count, range = NSRange(location: text.utf16.distance(from: text.startIndex, to: start), length: gone.utf16.count)
        text.replaceSubrange(start..<end, with: new)
        self.text = text
        isApplying = true
        defer { isApplying = false }
        if let view, view.isEditable, view.length == length, view.window != nil || write == nil { view.put(new, in: range) } else { write?(text) }
    }

    /// The part of the text that changed, counted in bytes.
    final class Step {
        private(set) var at: Int
        private(set) var removed: String
        private(set) var inserted: String

        init?(from old: String, to new: String) {
            var old = old, new = new
            old.makeContiguousUTF8()
            new.makeContiguousUTF8()
            let (head, tail) = old.utf8.withContiguousStorageIfAvailable { a in
                new.utf8.withContiguousStorageIfAvailable { b in Self.same(a, b) } ?? (0, 0)
            } ?? (0, 0)
            guard head < max(old.utf8.count, new.utf8.count) else { return nil }
            at = head
            // Most often all of it changed. Then no copy is made of what may be megabytes.
            func part(_ s: String) -> String {
                head == 0 && tail == 0 ? s : String(s[s.utf8.index(s.startIndex, offsetBy: head)..<s.utf8.index(s.endIndex, offsetBy: -tail)])
            }
            removed = part(old)
            inserted = part(new)
        }

        var isSmall: Bool { inserted.count == 1 && inserted != "\n" || inserted.isEmpty && removed.count == 1 }

        /// Letters typed one after the other are one step, and so are letters deleted that way.
        func takes(_ next: Step) -> Bool {
            guard next.isSmall else { return false }
            if next.removed.isEmpty, !inserted.isEmpty, next.at == at + inserted.utf8.count { inserted += next.inserted; return true }
            if next.inserted.isEmpty, inserted.isEmpty, next.at + next.removed.utf8.count == at { removed = next.removed + removed; at = next.at; return true }
            return false
        }

        /// How many bytes are the same at the start and at the end, in whole characters.
        private static func same(_ a: UnsafeBufferPointer<UInt8>, _ b: UnsafeBufferPointer<UInt8>) -> (Int, Int) {
            let shortest = min(a.count, b.count), block = 4096
            guard shortest > 0, let a0 = a.baseAddress, let b0 = b.baseAddress else { return (0, 0) }
            var head = 0
            while head + block <= shortest, memcmp(a0 + head, b0 + head, block) == 0 { head += block }
            while head < shortest, a[head] == b[head] { head += 1 }
            if head == a.count, head == b.count { return (head, 0) }
            func isInside(_ i: Int, _ s: UnsafeBufferPointer<UInt8>) -> Bool { i < s.count && s[i] & 0xC0 == 0x80 }
            while head > 0, isInside(head, a) || isInside(head, b) { head -= 1 }
            var tail = 0
            while tail + block <= shortest - head, memcmp(a0 + a.count - tail - block, b0 + b.count - tail - block, block) == 0 { tail += block }
            while tail < shortest - head, a[a.count - 1 - tail] == b[b.count - 1 - tail] { tail += 1 }
            while tail > 0, isInside(a.count - tail, a) { tail -= 1 }
            return (head, tail)
        }
    }
}
