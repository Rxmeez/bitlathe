import AppKit
import SwiftUI
import BitlatheCore

/// The controls Tab goes through on a screen whose main thing is a text, in a fixed order: the text, then Copy, the
/// options, and what else can be done.
///
/// macOS gives buttons the keyboard only when "Keyboard navigation" is on in System Settings, and then in an order of its
/// own. Here Tab works for everyone and always starts at Copy. Space or Return presses what is marked, Esc goes back to
/// the text, and any other key is meant for the text, which has the keyboard again before it arrives.
@MainActor
@Observable
public final class TabStops {
    /// The marked control, if any.
    public private(set) var current: String?
    @ObservationIgnored private var stops: [String: Stop] = [:]
    /// Who had the keyboard before.
    @ObservationIgnored private weak var origin: NSResponder?
    @ObservationIgnored private var monitor: Any?
    /// Clicks that come from here are not taken for ones that move on.
    @ObservationIgnored private var clicksToCome = 0

    struct Stop {
        var order: Int
        var label: String
        /// What Space does. Nil: a click in the middle, which opens a menu just as well.
        var press: (() -> Void)?
        weak var view: NSView?
    }

    public init() {}

    func add(_ id: String, _ stop: Stop) { stops[id] = stop }
    /// A control that is drawn afresh arrives before its old self leaves.
    func remove(_ id: String, view: NSView) { if let held = stops[id]?.view, held !== view { return }; stops[id] = nil }

    private var inOrder: [String] {
        stops.filter { $0.value.view.map { $0.window != nil && !$0.isHiddenOrHasHiddenAncestor } ?? false }.sorted { $0.value.order < $1.value.order }.map(\.key)
    }

    /// Marks the next control, or the one before. Past either end the text has the keyboard again. False when there is
    /// nowhere to go.
    @discardableResult
    public func move(_ step: Int, in window: NSWindow) -> Bool {
        let ids = inOrder
        guard !ids.isEmpty else { return false }
        let at = current.flatMap(ids.firstIndex(of:)).map { $0 + step } ?? (step > 0 ? 0 : ids.count - 1)
        guard ids.indices.contains(at) else { leave(in: window); return true }
        if current == nil { origin = window.firstResponder; window.makeFirstResponder(nil); listen(in: window) }
        current = ids[at]
        // The keyboard did not really move, so VoiceOver has to be told.
        Announcement.post((stops[ids[at]]?.label ?? "") + ", button")
        return true
    }

    /// Back to the text.
    public func leave(in window: NSWindow) {
        guard current != nil else { return }
        let origin = origin
        drop()
        if let origin { window.makeFirstResponder(origin) }
    }

    /// No control is marked any more, and the keyboard goes wherever it is put.
    public func drop() {
        current = nil; origin = nil
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
    }

    /// While a control is marked its keys are taken here.
    private func listen(in window: NSWindow) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self, weak window] event in
            nonisolated(unsafe) let event = event
            let isUsed = MainActor.assumeIsolated { () -> Bool in
                guard let self, let window, self.current != nil, event.window === window else { return false }
                return self.handle(event, in: window)
            }
            return isUsed ? nil : event
        }
    }

    private func handle(_ event: NSEvent, in window: NSWindow) -> Bool {
        if event.type == .leftMouseDown {
            if clicksToCome > 0 { clicksToCome -= 1 } else { drop() }
            return false
        }
        // Something else has taken the keyboard since: a field that was pressed, a popover that closed.
        if let responder = window.firstResponder, responder !== window { drop(); return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        switch event.keyCode {
        case 48 where flags.subtracting([.shift, .control]).isEmpty: move(flags.contains(.shift) ? -1 : 1, in: window)
        case 49 where flags.isEmpty, 36 where flags.isEmpty, 76 where flags.isEmpty: press(in: window)
        case 53: leave(in: window)
        default:
            // The key is sent once more, for whoever has the keyboard now.
            leave(in: window)
            NSApp.postEvent(event, atStart: true)
        }
        return true
    }

    private func press(in window: NSWindow) {
        guard let current, let stop = stops[current], let view = stop.view, view.window === window else { return }
        if let press = stop.press { return press() }
        let middle = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        clicksToCome += 1
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: middle, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                 context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0) else { continue }
            NSApp.postEvent(event, atStart: false)
        }
    }
}

public extension EnvironmentValues {
    /// The Tab order of the screen, where it has one.
    @Entry var tabStops: TabStops?
}

public extension View {
    /// A place for Tab to stop, in the order given. Does nothing on a screen that has no `tabStops`.
    /// `press` is what Space does, where a click in the middle would not do.
    func tabStop(_ id: String, order: Int, label: String, press: (() -> Void)? = nil) -> some View {
        modifier(TabStopMark(id: id, order: order, label: label, press: press))
    }
}

private struct TabStopMark: ViewModifier {
    @Environment(\.tabStops) private var stops
    @Environment(\.isEnabled) private var isEnabled
    let id: String
    let order: Int
    let label: String
    let press: (() -> Void)?

    func body(content: Content) -> some View {
        content
            .background { if let stops, isEnabled { TabStopPlace(stops: stops, id: id, order: order, label: label, press: press) } }
            .overlay {
                if stops?.current == id {
                    RoundedRectangle(cornerRadius: Radius.small + Space.xs, style: .continuous).strokeBorder(Palette.accent, lineWidth: Space.xxs)
                        .padding(-Space.xs)
                        .allowsHitTesting(false)
                }
            }
    }
}

/// Knows where the control is.
private struct TabStopPlace: NSViewRepresentable {
    let stops: TabStops
    let id: String
    let order: Int
    let label: String
    let press: (() -> Void)?

    func makeNSView(context: Context) -> Place { Place() }
    func updateNSView(_ view: Place, context: Context) {
        view.leave = { [stops, id] in stops.remove(id, view: $0) }
        view.arrive = { [stops, id, order, label, press] in stops.add(id, .init(order: order, label: label, press: press, view: $0)) }
        if view.window != nil { view.arrive?(view) }
    }

    final class Place: NSView {
        var arrive: ((NSView) -> Void)?
        var leave: ((NSView) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { leave?(self) } else { arrive?(self) }
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// Something for VoiceOver to say. Silent when it is not running.
@MainActor
public enum Announcement {
    /// What was said last, for the tests and the harness.
    public private(set) static var last = ""

    public static func post(_ text: String, isUrgent: Bool = false) {
        last = text
        #if DEBUG
        if StorePaths.isHarnessLaunch { FileHandle.standardOutput.write(Data(("says: \(text)\n").utf8)) }
        #endif
        guard NSWorkspace.shared.isVoiceOverEnabled, let app = NSApp else { return }
        NSAccessibility.post(element: app.keyWindow ?? app, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: (isUrgent ? NSAccessibilityPriorityLevel.high : .medium).rawValue])
    }
}
