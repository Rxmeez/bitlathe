import SwiftUI
import AppKit
import BitlatheUI

/// A window of the app. Each has a model, and so a text, a way back and an undo of its own.
struct MainWindowRoot: View {
    @State private var model: AppModel?

    var body: some View {
        Group {
            if let model { ContentView().environment(model) } else { Palette.editorBackground }
        }
        .onAppear { if model == nil { model = AppModel.forNewWindow() } }
    }
}

extension AppModel {
    private static let inWindows = NSHashTable<AppModel>.weakObjects()

    /// The first window takes the shared model, which may already hold what a link or the Quick Panel put there before
    /// any window was open. Every window after that starts with an empty box.
    static func forNewWindow() -> AppModel {
        let model = inWindows.contains(shared) ? AppModel() : shared
        if let text = leftBehind, model.smartBox.isEmpty { model.smartBox.takeUp(text, isShown: open.isEmpty) }
        leftBehind = nil
        inWindows.add(model)
        return model
    }

    /// What was in the last window that was closed. Kept in memory only.
    private static var leftBehind: String?

    func entered(_ window: NSWindow) {
        self.window = window
        Self.inWindows.add(self)
    }

    /// The window was closed: the next one opens at home, with nowhere to go back to. Its text is not lost: with no window
    /// left the next one has it, and otherwise ⌘Z brings it there.
    func left() {
        if let text = isHome ? smartBox.text : currentSession?.inputText, text.contains(where: { !$0.isWhitespace }) { Self.leftBehind = text }
        window = nil
        Self.inWindows.remove(self)
        if self === Self.shared { windowClosed() }
    }

    /// The model of the window in front, for what comes from outside a window: the menu bar, a link, the Quick Panel.
    static var front: AppModel {
        let open = inWindows.allObjects
        return NSApp?.orderedWindows.lazy.compactMap { w in open.first { $0.window === w } }.first
            ?? open.first { $0.window?.isMiniaturized == true } ?? (open.contains { $0 === shared } ? shared : open.first) ?? shared
    }

    /// Every open window's model, for the harness.
    static var open: [AppModel] { inWindows.allObjects.filter { $0.window != nil }.sorted { ($0.window?.windowNumber ?? 0) < ($1.window?.windowNumber ?? 0) } }
}

/// Tells the model which window it is in.
struct WindowReader: NSViewRepresentable {
    let found: (NSWindow) -> Void

    func makeNSView(context: Context) -> Reader { Reader() }
    func updateNSView(_ view: Reader, context: Context) { view.found = found }

    final class Reader: NSView {
        var found: ((NSWindow) -> Void)? { didSet { tell() } }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); tell() }
        private func tell() { if let window { found?(window) } }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
