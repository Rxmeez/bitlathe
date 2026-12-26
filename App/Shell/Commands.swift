import SwiftUI
import BitlatheCore
import BitlatheUI

struct AppModelFocusKey: FocusedValueKey { typealias Value = AppModel }

extension FocusedValues {
    var appModel: AppModel? {
        get { self[AppModelFocusKey.self] }
        set { self[AppModelFocusKey.self] = newValue }
    }
}

struct BitlatheCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    /// The window in front has its own model when it was opened with "Open in new window".
    @FocusedValue(\.appModel) private var focused
    private var model: AppModel { focused ?? .front }
    @FocusedValue(\.toolSession) private var session
    @FocusedValue(\.scratchpad) private var scratchpad // scratchpad: ⌘K / ⌘⇧P open the tool picker there
    @FocusedValue(\.smartBox) private var smartBox // smartbox: Copy/Clear/Swap act on the box when it is in front

    var body: some Commands {
        CommandGroup(replacing: .pasteboard) {
            Button("Cut") { NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil) }.keyboardShortcut("x")
            Button("Copy") { NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil) }.keyboardShortcut("c")
            Button("Paste") { NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil) }.keyboardShortcut("v")
            Button("Select All") { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }.keyboardShortcut("a")
            Divider()
            Button("Smart Paste") { model.smartPaste() }.keyboardShortcut("v", modifiers: [.command, .option])
            Divider()
            // ⌘E shows the source here, so the selection is looked for without a key.
            Menu("Find") {
                Button("Find…") { find(.showFindInterface) }.keyboardShortcut("f")
                Button("Find Next") { find(.nextMatch) }.keyboardShortcut("g")
                Button("Find Previous") { find(.previousMatch) }.keyboardShortcut("g", modifiers: [.command, .shift])
                Button("Use Selection for Find") { find(.setSearchString) }
            }
        }
        // pipelines:
        CommandGroup(after: .newItem) {
            item(.newPipeline)
            item(.importPipeline)
        }
        CommandMenu("Go") {
            item(.home)
            item(.back)
            item(.forward)
            Divider()
            Button("Search or Ask…") { search() }.keyboardShortcut("k")
            item(.clipboardInBox)
        }
        // At home these act on the answer; in a tool, on its result.
        CommandMenu("Tool") {
            Button(atHome ? "Copy Answer" : "Copy Result") { if let smartBox { smartBox.copy() } else { session?.copyOutput() } }
                .keyboardShortcut("c", modifiers: [.command, .shift]).disabled(!hasResult)
            Button(atHome ? "Replace Clipboard with Answer" : "Replace Clipboard with Result") { session?.replaceClipboardWithOutput() }
                .keyboardShortcut("v", modifiers: [.command, .shift]).disabled(!hasResult)
            Button(atHome ? "Use Answer as Source" : "Use Result as Source") { if let smartBox { smartBox.replace() } else { session?.swapInputOutput() } }
                .keyboardShortcut("s", modifiers: [.command, .shift]).disabled(!hasResult)
            Button("Clear") { if let smartBox { smartBox.clear() } else { session?.clear() } }
                .keyboardShortcut(.delete, modifiers: .command).disabled(atHome ? smartBox?.text.isEmpty == true : session?.holdsWork != true)
            Divider()
            Button("Open File…") { openFile() }.keyboardShortcut("o").disabled(session == nil && smartBox == nil)
            Button(atHome ? "Save Answer…" : "Save Result…") { session?.saveOutput() }.keyboardShortcut("s").disabled(!hasResult)
            Divider()
            Button("Run Again") { session?.again() }.keyboardShortcut("r").disabled(session == nil)
            // At home the box takes this key before the menu does.
            Button("Show Source") { if let smartBox { smartBox.toggleSource() } else { session?.toggleSource() } }.keyboardShortcut("e").disabled(session == nil && smartBox == nil)
            Button("Source Beside Result") { session?.turnLayout() }
                .keyboardShortcut("l", modifiers: [.command, .option]).disabled(session?.layout != .convert || atHome)
        }
        CommandGroup(after: .sidebar) {
            item(.inspector)
            Divider()
            item(.zoomIn)
            item(.zoomOut)
            item(.actualSize)
        }
        CommandGroup(replacing: .help) {
            item(.welcome)
            item(.help)
        }
    }

    /// One of the commands ⌘K has as well.
    private func item(_ id: AppCommand.ID) -> CommandItem { CommandItem(id, model, openWindow) }

    private var atHome: Bool { smartBox != nil }
    private var hasResult: Bool { smartBox.map(\.canAccept) ?? (session?.copyPayload != nil) }

    private func find(_ action: NSTextFinder.Action) { TextFinding.perform(action, in: NSApp.keyWindow) }

    private func search() {
        if let scratchpad { scratchpad.openPicker() } else { model.togglePalette() }
    }

    /// At home the file goes in the box, which works out what it is.
    private func openFile() {
        guard let smartBox else { session?.openFile(); return }
        guard let url = FilePanels.open().first else { return }
        if let text = try? String(contentsOf: url, encoding: .utf8) {
            smartBox.paste(text)
        } else {
            ToastCenter.shared.show("\(url.lastPathComponent) is not a text file", symbol: "doc.questionmark")
        }
    }
}
