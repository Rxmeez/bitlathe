import SwiftUI
import BitlatheCore
import BitlatheUI

/// Something the app does wherever you are. The menus and ⌘K are both made from these, so that a command cannot be in one
/// and missing, or have another shortcut, in the other.
struct AppCommand: Identifiable {
    enum ID: String, CaseIterable {
        case newPipeline, importPipeline, home, back, forward, clipboardInBox, clipboardHistory, scratchpad
        case inspector, sidebar, zoomIn, zoomOut, actualSize, welcome, help
    }

    struct Keys {
        let key: Character
        var modifiers: EventModifiers = .command

        /// As the menus write it: "⌥⌘N".
        var label: String {
            let signs: [(EventModifiers, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
            return signs.filter { modifiers.contains($0.0) }.map(\.1).joined() + key.uppercased()
        }
    }

    let id: ID
    /// As a menu writes it: "New Pipeline".
    let title: String
    let symbol: String
    var keys: Keys?
    /// Other words for it, for ⌘K.
    var words = ""
    var isEnabled = true
    let perform: @MainActor () -> Void

    /// Outside the menus only the first word has a capital.
    var sentenceTitle: String {
        title.split(separator: " ").enumerated().map { $0.offset == 0 || $0.element == "Bitlathe" ? String($0.element) : $0.element.lowercased() }.joined(separator: " ")
    }

    @MainActor
    static func make(_ id: ID, _ model: AppModel, _ openWindow: OpenWindowAction) -> AppCommand {
        switch id {
        case .newPipeline:
            AppCommand(id: id, title: "New Pipeline", symbol: "plus", keys: Keys(key: "n", modifiers: [.command, .option]), words: "create make chain steps workflow") { model.pipelines.create() }
        case .importPipeline:
            AppCommand(id: id, title: "Import Pipeline…", symbol: "square.and.arrow.down", words: "open load file") { model.pipelines.importPipeline() }
        case .home:
            AppCommand(id: id, title: "Home", symbol: "house", keys: Keys(key: "h", modifiers: [.command, .shift]), words: "smart box start") { model.homeCommand() }
        case .back:
            AppCommand(id: id, title: "Back", symbol: "chevron.left", keys: Keys(key: "["), words: "previous last", isEnabled: model.canGoBack) { model.goBack() }
        case .forward:
            AppCommand(id: id, title: "Forward", symbol: "chevron.right", keys: Keys(key: "]"), words: "next", isEnabled: model.canGoForward) { model.goForward() }
        case .clipboardInBox:
            AppCommand(id: id, title: "Open Clipboard in the Box", symbol: "doc.on.clipboard", keys: Keys(key: "d", modifiers: [.command, .shift]), words: "paste detect") { model.openClipboardInBox() }
        case .clipboardHistory:
            AppCommand(id: id, title: "Clipboard History", symbol: "list.clipboard", words: "copied pasteboard recent", isEnabled: model.settings.clipboardHistoryEnabled) { model.selectedToolID = ClipboardMonitor.sidebarID }
        case .scratchpad:
            AppCommand(id: id, title: "Scratchpad", symbol: "square.and.pencil", keys: Keys(key: "p", modifiers: [.command, .option]), words: "notes editor window") { openWindow(id: ScratchpadWindow.id) }
        case .inspector:
            AppCommand(id: id, title: model.showInspector ? "Hide Options and History" : "Show Options and History", symbol: "sidebar.trailing", keys: Keys(key: "i", modifiers: [.command, .option]),
                       words: "inspector toggle", isEnabled: model.inspectable) { model.showInspector.toggle() }
        case .sidebar:
            // The View menu has this from the system, with the same key.
            AppCommand(id: id, title: "Toggle Sidebar", symbol: "sidebar.leading", keys: Keys(key: "s", modifiers: [.command, .control]), words: "show hide tools list") {
                NSApp.sendAction(#selector(NSSplitViewController.toggleSidebar(_:)), to: nil, from: nil)
            }
        case .zoomIn:
            AppCommand(id: id, title: "Zoom In", symbol: "plus.magnifyingglass", keys: Keys(key: "+"), words: "larger bigger text size") { Settings.shared.zoomIn() }
        case .zoomOut:
            AppCommand(id: id, title: "Zoom Out", symbol: "minus.magnifyingglass", keys: Keys(key: "-"), words: "smaller text size") { Settings.shared.zoomOut() }
        case .actualSize:
            AppCommand(id: id, title: "Actual Size", symbol: "1.magnifyingglass", keys: Keys(key: "0"), words: "zoom reset normal text") { Settings.shared.resetZoom() }
        case .welcome:
            AppCommand(id: id, title: "Show Welcome…", symbol: "hand.wave", words: "onboarding introduction tour") { OnboardingController.shared.isPresented = true }
        case .help:
            AppCommand(id: id, title: "Bitlathe Help", symbol: "questionmark.circle", words: "manual documentation readme") {
                if let u = URL(string: "https://github.com/bitlathe/bitlathe#readme") { NSWorkspace.shared.open(u) }
            }
        }
    }
}

/// A command as a menu item.
struct CommandItem: View {
    let command: AppCommand
    init(_ id: AppCommand.ID, _ model: AppModel, _ openWindow: OpenWindowAction) { command = .make(id, model, openWindow) }

    var body: some View {
        Button(command.title) { command.perform() }
            .keyboardShortcut(command.keys.map { KeyboardShortcut(KeyEquivalent($0.key), modifiers: $0.modifiers) })
            .disabled(!command.isEnabled)
    }
}
