import SwiftUI
import AppKit
import BitlatheUI

/// A key as printed on the keyboard, in quiet outline. For hints beside the thing the key does.
struct ShellKeyCap: View {
    let keys: String
    init(_ keys: String) { self.keys = keys }

    var body: some View {
        Text(keys)
            .font(.caption.weight(.medium))
            .foregroundStyle(Palette.subtle)
            .padding(.horizontal, Space.xs + 1)
            .padding(.vertical, 1)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: Space.xs, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Plain key presses for a list that is driven while the keyboard stays in a text field (home). Return true to use one up.
/// A monitor, because a text view handles Return and the arrows itself before SwiftUI ever sees them.
struct ListKeys: NSViewRepresentable {
    enum Key { case up, down, open, cancel }
    let handle: @MainActor (Key) -> Bool

    func makeNSView(context: Context) -> Catcher { Catcher(handle: handle) }
    func updateNSView(_ view: Catcher, context: Context) { view.handle = handle }

    @MainActor
    final class Catcher: NSView {
        var handle: @MainActor (Key) -> Bool
        private var monitor: Any?

        init(handle: @escaping @MainActor (Key) -> Bool) {
            self.handle = handle
            super.init(frame: .zero)
        }
        @available(*, unavailable) required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                nonisolated(unsafe) let event = event
                return MainActor.assumeIsolated { self?.take(event) == true } ? nil : event
            }
        }

        private func take(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, window.attachedSheet == nil,
                  event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty, isInField(window) else { return false }
            switch event.keyCode {
            case 125: return handle(.down)
            case 126: return handle(.up)
            case 36, 76: return handle(.open)
            case 53: return handle(.cancel)
            default: return false
            }
        }

        /// Not while an input method is composing, and not while the keyboard is in the sidebar or its search field.
        private func isInField(_ window: NSWindow) -> Bool {
            guard let text = window.firstResponder as? NSTextView else { return window.firstResponder === window }
            return !text.hasMarkedText() && !(text.delegate is NSSearchField)
        }
    }
}
