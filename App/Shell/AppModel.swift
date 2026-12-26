import SwiftUI
import AppKit
import BitlatheCore
import BitlatheUI
import BitlatheTools

/// App-wide state: registry, current selection, per-tool sessions, sidebar data.
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    let registry = ToolRegistry.shared
    let settings = Settings.shared
    /// smartbox: the home screen (one box that works out what you pasted). Selected when no tool is.
    static let homeID = "bitlathe.home"
    let smartBox = SmartBoxModel()
    var isHome: Bool { selectedToolID == Self.homeID }
    func goHome() { selectedToolID = Self.homeID }

    var selectedToolID: String? {
        didSet {
            guard selectedToolID != oldValue else { return }
            screenChanged(from: oldValue)
            emptied = nil
            guard let id = selectedToolID, id != ClipboardMonitor.sidebarID, id != Self.homeID else { return } // clipboard/home: not tools
            settings.lastToolID = id
            Task { try? await DataStore.shared.recordUse(id); await refreshUsage() }
        }
    }
    var searchText = ""
    // pipelines: saved pipelines, registered as tools
    let pipelines = PipelineLibrary.shared
    var favourites: [String] = []
    var frequent: [String] = []
    var recent: [String] = []
    /// Harness launches start without it and do not save it, so one run's choice never shows up in the next.
    var showInspector = Settings.shared.inspectorVisible && !StorePaths.isHarnessLaunch {
        didSet { if !StorePaths.isHarnessLaunch { settings.inspectorVisible = showInspector } }
    }
    /// The sidebar and the inspector together leave a small window too little to work in. The inspector gives way: it
    /// stays wanted, and is back as soon as there is room.
    var hasRoomForInspector = true
    var inspectorIsShown: Bool { showInspector && hasRoomForInspector }
    /// Counts up when the sidebar has to make room, because the inspector was asked for.
    private(set) var sidebarGivesWay = 0

    func toggleInspector() {
        if inspectorIsShown { showInspector = false; return }
        showInspector = true
        if !hasRoomForInspector { sidebarGivesWay += 1 }
    }

    var showPalette = false
    /// What is on the clipboard, when it is something Bitlathe knows: the home page offers it.
    private(set) var clipboardOffer: ClipboardOffer?
    /// The same offer over an empty tool that has no use for it, until it is taken, dismissed or the screen changes.
    private(set) var toolSuggestion: ClipboardOffer?

    // Where the person has been, as in a browser. The screen in front is in neither list.
    private var trail = Trail()
    private var isTravelling = false
    /// Tools opened with what was in the box: emptying one of those empties the box too, so home is the home page.
    private var openedFromBox: Set<String> = []
    /// The tool that was cleared to get here, for as long as nothing else has been started.
    @ObservationIgnored var emptied: ToolSession?
    /// Editors of the screen being left. They stay on screen while it fades, and must not get the keyboard back.
    let outgoingEditors = NSHashTable<EditorTextView>.weakObjects()
    @ObservationIgnored var focusTask: Task<Void, Never>?

    private var sessions: [String: ToolSession] = [:]
    /// -1 so whatever is on the clipboard when the app first opens gets examined once.
    private var lastClipboardChange = -1

    /// The window this belongs to, while it is open.
    @ObservationIgnored weak var window: NSWindow?

    init() {
        ToolCatalog.registerAll(in: registry)
        ScriptsManager.shared.start(registry: registry) // scripts:
        selectedToolID = Self.homeID   // smartbox: always open on the box; tools are one step away
        smartBox.app = self
        Task { await refreshUsage() }
        ClipboardMonitor.shared.start() // clipboard: begins polling only if the user opted in
        Task { await pipelines.bootstrap(model: self) } // pipelines:
        #if DEBUG
        // What the launch asks for is for the first window.
        guard !Self.hasLaunched else { observeFavourites(); return }
        Self.hasLaunched = true
        // Screenshot harness: `open Bitlathe.app --args -BLTool json.format -BLSample 0`
        let defaults = UserDefaults.standard
        // smartbox: `-BLTool home -BLHomeText64 <base64>` opens the box with text (base64 so JSON survives launch args).
        if defaults.string(forKey: "BLTool") == "home" {
            selectedToolID = Self.homeID
            if let b64 = defaults.string(forKey: "BLHomeText64"), let d = Data(base64Encoded: b64), let t = String(data: d, encoding: .utf8) {
                smartBox.paste(t)
                // `-BLHomeQuery '$.user.id'` types into the result's filter bar once the first result is in.
                if let q = defaults.string(forKey: "BLHomeQuery") {
                    Task { try? await Task.sleep(for: .milliseconds(900)); smartBox.resultSession?.setOption("query", .string(q)) }
                }
            }
        }
        if let id = defaults.string(forKey: "BLTool"), let tool = registry.tool(id) {
            selectedToolID = id
            if defaults.object(forKey: "BLSample") != nil {
                let idx = defaults.integer(forKey: "BLSample")
                if tool.samples.indices.contains(idx) { session(for: tool).useSample(tool.samples[idx]) }
            }
            if let sec = defaults.string(forKey: "BLSecondary") { session(for: tool).secondaryText = sec.replacingOccurrences(of: "\\n", with: "\n") }
            if defaults.bool(forKey: "BLInspector") { showInspector = true }
            switch defaults.string(forKey: "BLInspectorTab") { case "history": inspectorTab = 1; case "about": inspectorTab = 2; default: break }
            if defaults.bool(forKey: "BLSeedHistory"), StorePaths.isHarnessLaunch { Self.seedHistory(for: tool) }  // throwaway DB only
            if let path = defaults.string(forKey: "BLInputFile") { session(for: tool).load(urls: [URL(fileURLWithPath: path)]) }
        }
        // clipboard: screenshot harness. Never flips the (privacy-sensitive) setting itself: pass
        // `-bl.clipboardHistoryEnabled YES` too, which lives in the launch-argument domain and is not saved.
        // Seeding only happens against the harness's throwaway database.
        if defaults.bool(forKey: "BLClipboard"), StorePaths.isHarnessLaunch {
            Task { await Self.seedClipboard(); selectedToolID = ClipboardMonitor.sidebarID }
        }
        if let q = defaults.string(forKey: "BLSearch") { searchText = q }
        if defaults.bool(forKey: "BLPalette") { showPalette = true }
        if defaults.bool(forKey: "BLSeedRecents"), StorePaths.isHarnessLaunch { Task { await DebugSteps.seedRecents(self) } }
        DebugSteps.start(self)
        #endif
        observeFavourites()
    }

    #if DEBUG
    private static var hasLaunched = false
    #endif

    private func observeFavourites() {
        NotificationCenter.default.addObserver(forName: .bitlatheFavouritesChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.refreshUsage() }
        }
    }

    func togglePalette() { showPalette.toggle(); if !showPalette { focusEditor() } }
    func closePalette(refocus: Bool = true) { guard showPalette else { return }; showPalette = false; if refocus { focusEditor() } }
    /// Options, history or about.
    var inspectorTab = 0

    #if DEBUG
    // clipboard: seeds representative entries (screenshots only)
    private static func seedClipboard() async {
        try? await DataStore.shared.clearClipboard()
        let apps = ["com.apple.finder", "com.apple.Safari", "com.apple.Terminal", "com.apple.TextEdit"]
        let items: [(String, String)] = [
            ("{\"name\":\"bitlathe\",\"version\":\"1.0.0\",\"tools\":[\"json\",\"jwt\"]}", "json.format"),
            ("550e8400-e29b-41d4-a716-446655440000", "id.generate"),
            ("https://example.com/search?q=swift+concurrency&page=2", "url.parse"),
            ("1700000000", "time.unix"),
            ("*/15 * * * 1-5", "cron.parse"),
        ]
        for (i, item) in items.enumerated() {
            try? await DataStore.shared.addClipboard(content: item.0, toolID: item.1, sourceApp: apps[i % apps.count])
        }
        ClipboardMonitor.shared.bump()
    }
    #endif

    #if DEBUG
    private static func seedHistory(for tool: AnyTool) {
        Task {
            try? await DataStore.shared.clearHistory(toolID: tool.id, includePinned: true)
            let base = tool.samples.map { ($0.input, $0.options) }
            var seeds = base
            if let first = base.first {
                let lines = first.0.split(whereSeparator: \.isLineBreak).map(String.init)
                if lines.count > 2 { seeds.append((lines.dropLast().joined(separator: "\n"), first.1)) }
                seeds.append((String(first.0.prefix(max(8, first.0.count / 2))), first.1))
            }
            let field = tool.optionFields.first { if case .toggle = $0.kind { return true } else if case .picker = $0.kind { return true } else { return false } }
            for (i, seed) in seeds.enumerated() {
                var opts = seed.1
                if i == 1, let f = field {
                    switch f.kind {
                    case .toggle: opts[f.key] = .bool(!f.defaultValue.boolValue)
                    case .picker(let cs): if let c = cs.first(where: { .string($0.value) != f.defaultValue }) { opts[f.key] = .string(c.value) }
                    default: break
                    }
                }
                try? await DataStore.shared.addHistory(toolID: tool.id, input: seed.0, options: opts)
            }
            if let e = try? await DataStore.shared.history(toolID: tool.id, limit: 50).last {
                try? await DataStore.shared.setPinned(e.id, true, title: "Saved example")
            }
        }
    }
    #endif

    var selectedTool: AnyTool? { selectedToolID.flatMap { registry.tool($0) } }

    func session(for tool: AnyTool) -> ToolSession {
        if let s = sessions[tool.id] { return s }
        let s = ToolSession(tool: tool)
        s.openInTool = { [weak self] id, text in self?.open(toolID: id, input: text) }
        sessions[tool.id] = s
        return s
    }

    var currentSession: ToolSession? { selectedTool.map(session(for:)) }

    /// Opens a tool, with text for it if there is any. `secondary` fills the second side of a tool that takes two.
    /// `answer`: a session of the same tool that has already done this. It is taken over as it is, not worked out again.
    func open(toolID: String, input: String? = nil, secondary: String? = nil, options: OptionValues = [:], answer: ToolSession? = nil) {
        guard let tool = registry.tool(toolID) else { return }
        let s = session(for: tool)
        if let answer, s.adopt(answer) {
            openedFromBox.insert(toolID)
            selectedToolID = toolID
            return
        }
        var options = options
        let secondary = secondary ?? ToolSession.takeSecond(from: &options)     // a comparison from the history has it with its options
        for (k, v) in options { s.setOption(k, v) }
        if let input { s.inputText = input }
        if let secondary { s.secondaryText = secondary }
        if isHome, input != nil { openedFromBox.insert(toolID) } else { openedFromBox.remove(toolID) }
        selectedToolID = toolID
    }

    /// A tool chosen by name gets the text in the box along, when it can read it. A request in the box is not a text for it.
    func openWithBoxText(_ tool: AnyTool) {
        let text = smartBox.text
        guard isHome, tool.io.input == .text, !smartBox.isEmpty, smartBox.analysis?.kind != .command else { return open(toolID: tool.id) }
        let isKnown = smartBox.analysis?.actions.contains { $0.tool.id == tool.id } == true
        Task {
            // One that is known but has a mistake goes along too: that is what the tool is wanted for. Waiting ends soon.
            let canRead = isKnown || tool.io.dualInput || text.utf8.count > 200_000 ? true : await Task.detached { (try? await tool.run(text: text)) != nil }.value
            guard isHome, smartBox.text == text else { return }
            if canRead { open(toolID: tool.id, input: text, secondary: tool.io.dualInput ? "" : nil) } else { open(toolID: tool.id) }
        }
    }

    /// A file goes in the box, and two are compared. An image has a screen of its own.
    func openInBox(_ files: [URL]) {
        guard let first = files.first else { return }
        let texts = files.prefix(2).map(TextFile.read)
        if let at = texts.firstIndex(where: { $0?.contains { !$0.isWhitespace } != true }) {
            if at == 0, let image = registry.tool("image.convert"), NSImage(contentsOf: first) != nil {
                open(toolID: image.id)
                return session(for: image).load(urls: [first])
            }
            let isEmpty = texts[at] != nil
            ToastCenter.shared.show("\(files[at].lastPathComponent) is \(isEmpty ? "empty" : "not a text file")", symbol: "doc.questionmark")
        } else if texts.count == 2, let a = texts[0], let b = texts[1] {
            open(toolID: "text.diff", input: a, secondary: b)
        } else if let text = texts[0] {
            smartBox.paste(text)
            focusEditor()
        }
    }

    // MARK: Going back and forward

    /// The Home command. Already there, it does what Esc does: an empty box is the home page.
    func homeCommand() {
        if isHome { smartBox.clear(); focusEditor() } else { goHome() }
    }

    var canGoBack: Bool { !isHome || trail.back.contains(where: isElsewhere) }
    var canGoForward: Bool { trail.forward.contains(where: isElsewhere) }

    /// The previous screen, or at home the text before this one. A tool that was opened first (from a link, say) still has a
    /// way out: home.
    func goBack() {
        if let place = trail.goBack(from: place(of: selectedToolID), where: isElsewhere) { go(to: place) } else if !isHome { goHome() }
    }

    func goForward() {
        if let place = trail.goForward(from: place(of: selectedToolID), where: isElsewhere) { go(to: place) }
    }

    private func go(to place: Trail.Place) {
        isTravelling = true
        defer { isTravelling = false }
        switch place {
        case .screen(let id): selectedToolID = id
        case .text(let text):
            goHome()
            smartBox.bringBack(text)
        }
    }

    private func place(of id: String?) -> Trail.Place {
        id == nil || id == Self.homeID ? (smartBox.isEmpty ? .screen(Self.homeID) : .text(smartBox.text)) : .screen(id ?? "")
    }

    private func isElsewhere(_ place: Trail.Place) -> Bool {
        guard case .screen(let id) = place else { return true }
        return id != selectedToolID && (id == Self.homeID || registry.tool(id) != nil || (id == ClipboardMonitor.sidebarID && settings.clipboardHistoryEnabled))
    }

    /// A whole text went from the box: cleared, or another one pasted in its place.
    func textLeft(_ text: String) { if !isTravelling { trail.left(.text(text)) } }
    func textUndone(_ text: String) { trail.undid(to: text) }

    /// The same answer is on both screens, home and the tool, as we go from one to the other: it stays where it is, and
    /// only the tool's options come or go. This is the tool's session.
    private(set) var sharedAnswer: ToolSession?

    private func answerShared(between old: String?, and new: String?) -> ToolSession? {
        guard old == Self.homeID || new == Self.homeID, let id = old == Self.homeID ? new : old, let session = sessions[id],
              smartBox.screen == .answer, let shown = smartBox.shown?.result, smartBox.shown?.chain == nil, shown.tool.id == id,
              shown.error == nil, session.error == nil, session.inputText == shown.inputText, shown.output != nil, shown.outputText == session.outputText, shown.output?.metadata == session.output?.metadata else { return nil }
        return session
    }

    private func screenChanged(from old: String?) {
        toolSuggestion = nil
        sharedAnswer = answerShared(between: old, and: selectedToolID)
        rememberOutgoingEditors()
        guard !isTravelling, let old else { return }
        trail.left(place(of: old))
    }

    /// The person emptied the tool in front: there is nothing left to show, so back to the box, ready to type.
    func leaveEmptied(_ session: ToolSession) {
        guard selectedToolID == session.tool.id else { return }
        if openedFromBox.remove(session.tool.id) != nil { smartBox.clear() }
        goHome()
        emptied = session
    }

    /// ⌘Z on the home page right after a tool was cleared: back to the tool, with what was in it.
    func returnToEmptied() -> Bool {
        guard let session = emptied else { return false }
        emptied = nil
        guard session.undo() else { return false }
        selectedToolID = session.tool.id
        return true
    }

    func windowClosed() {
        goHome()
        trail = Trail()
    }

    func refreshUsage() async {
        favourites = (try? await DataStore.shared.favourites()) ?? []
        frequent = (try? await DataStore.shared.frequentlyUsed(limit: 6)) ?? []
        recent = (try? await DataStore.shared.recentlyUsed(limit: 6)) ?? []
    }

    // MARK: Sidebar data

    var visibleTools: [AnyTool] {
        let hidden = Set(settings.hiddenTools)
        return registry.tools.filter { !hidden.contains($0.id) }
    }

    var filteredTools: [AnyTool] {
        let q = searchText.trimmed()
        guard !q.isEmpty else { return visibleTools }
        let hidden = Set(settings.hiddenTools)
        return registry.search(q).filter { !hidden.contains($0.id) }
    }

    func tools(in category: ToolCategory) -> [AnyTool] { filteredTools.filter { $0.category == category && $0.kind == .native } }

    // MARK: The clipboard

    /// Reads the clipboard when the window comes forward, if it changed and the settings allow it.
    func detectClipboardIfNeeded() {
        guard settings.detectOnFocus, settings.detectFromClipboard else { clipboardOffer = nil; return }
        let board = Clipboard.board
        guard board.changeCount != lastClipboardChange else { return }
        lastClipboardChange = board.changeCount
        toolSuggestion = nil
        guard let text = board.string(forType: .string), !text.isEmpty, text.utf8.count < DetectionEngine.maxInputBytes else {
            clipboardOffer = nil
            return
        }
        let tools = registry.tools, ignoring = Set(settings.detectionIgnoreList), change = lastClipboardChange
        Task {
            // Off the main thread: a clipboard of a megabyte must not hold up the window coming forward.
            let offer = await Task.detached(priority: .userInitiated) { ClipboardOffer.make(text, tools: tools, ignoring: ignoring) }.value
            guard change == lastClipboardChange else { return }
            clipboardOffer = offer
            // Over a tool, only when it is empty and what was copied is plainly for another one.
            if let offer, let session = currentSession, session.tool.io.input == .text, !session.holdsWork,
               offer.toolID != session.tool.id, session.tool.detect(text.trimmed()) == nil { toolSuggestion = offer }
        }
    }

    /// What was copied while Bitlathe was in front is its own answer: offering that back would be silly.
    func forgetOwnCopy() {
        let change = Clipboard.board.changeCount
        guard lastClipboardChange >= 0, change != lastClipboardChange else { return }
        lastClipboardChange = change
        clipboardOffer = nil
    }

    func takeSuggestion() {
        guard let offer = toolSuggestion else { return }
        open(toolID: offer.toolID, input: offer.text, options: offer.options)
    }

    func dismissSuggestion() { toolSuggestion = nil }

    /// Puts the clipboard in the box, from anywhere: the box says what it is.
    func openClipboardInBox() {
        guard let text = Clipboard.string, !text.trimmed().isEmpty else {
            ToastCenter.shared.show("There is no text on the clipboard", symbol: "doc.on.clipboard")
            return
        }
        goHome()
        smartBox.paste(text)
    }

    /// "Paste and it just works": paste into the current tool, but if detection is confident about a different tool, switch.
    func smartPaste() {
        if isHome, let text = Clipboard.string { smartBox.paste(text); return } // smartbox: the box is already smart
        guard let text = Clipboard.string else { currentSession?.pasteFromClipboard(); return }
        if settings.detectOnPaste {
            let report = DetectionEngine.detect(text, tools: registry.tools, ignoring: Set(settings.detectionIgnoreList))
            if let best = report.best, best.score.confidence >= 0.8, best.tool.id != selectedToolID, !(currentSession.map { $0.tool.detect(text.trimmed()) != nil } ?? false) {
                open(toolID: best.tool.id, input: text, options: best.score.options)
                ToastCenter.shared.show("Opened in \(best.tool.name). ⌘[ goes back.", symbol: best.tool.symbol)
                return
            }
        }
        currentSession?.inputText = text
    }
}
