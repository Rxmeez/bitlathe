import SwiftUI
import AppKit
import BitlatheCore
import BitlatheUI

// MARK: - Items

/// One selectable row in the palette. `perform` does exactly what the row says.
struct PaletteItem: Identifiable {
    let id: String
    let title: String
    var subtitle: String?
    let symbol: String
    var shortcut: String?
    /// Somebody's own text rather than a name: shown monospaced.
    var isText = false
    /// A theme's colours, shown on its row.
    var theme: Theme?
    /// Shows what choosing the row would do, for as long as it is the selected one.
    var preview: (@MainActor () -> Void)?
    /// Query used to bold matched characters in `title`.
    var highlight = ""
    let perform: @MainActor () -> Void

    var spoken: String { [title, subtitle, shortcut.map { "Shortcut \($0)" }].compactMap { $0 }.joined(separator: ", ") }
}

struct PaletteSection: Identifiable {
    let title: String
    let items: [PaletteItem]
    var id: String { title }
}

private enum PaletteMetrics {
    static let width: CGFloat = 640
    static let listMaxHeight: CGFloat = 396
    static let rowHeight: CGFloat = 36
    static let iconWidth: CGFloat = 24
    static let topFraction: CGFloat = 0.14
    static let dim: Double = 0.18
    static let shadow: Double = 0.28
    static let maxRecentTools = 5
    static let maxRecentInputs = 4
    static let maxTools = 30
    static let nearMissScore = 50
}

// MARK: - Overlay

/// Attach point: `.overlay { CommandPaletteOverlay() }` on the window content.
struct CommandPaletteOverlay: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            if model.showPalette {
                GeometryReader { geo in
                    ZStack(alignment: .top) {
                        Palette.dim(PaletteMetrics.dim)
                            .contentShape(Rectangle())
                            .onTapGesture { model.closePalette() }
                            .accessibilityHidden(true)
                        CommandPalette()
                            .padding(.top, geo.size.height * PaletteMetrics.topFraction)
                    }
                }
                .transition(.opacity)
                .zIndex(1)
            }
        }
        .animation(Motion.animation(Motion.fast), value: model.showPalette)
        // Closed any way but by choosing: what was only being looked at goes.
        .onChange(of: model.showPalette) { if !model.showPalette { ThemeSwitch.show() } }
    }
}

struct CommandPalette: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    @State private var query = ""
    @State private var selection = 0
    /// Worked out when the query changes, not on every redraw: moving the selection must cost nothing.
    @State private var sections: [PaletteSection] = []
    @State private var recentInputs: [HistoryEntry] = []
    /// Where the pointer was when the list last changed. Rows that slide under a still pointer do not take the selection.
    @State private var pointer = NSEvent.mouseLocation
    @FocusState private var fieldFocused: Bool

    private var flat: [PaletteItem] { sections.flatMap(\.items) }

    var body: some View {
        let flat = self.flat
        VStack(spacing: 0) {
            searchField
            Divider()
            results(flat)
            Divider()
            hints(flat)
        }
        .frame(width: PaletteMetrics.width)
        // Solid, not a material: over the dimmed window a material turns a muddy grey in light mode.
        .background(Palette.chrome, in: RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.panel, style: .continuous).strokeBorder(Palette.separator))
        .shadow(color: Palette.shadow(PaletteMetrics.shadow), radius: Space.xl, y: Space.md)
        .background(quickPickButtons(flat))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Search or ask")
        .onAppear {
            sections = buildSections()
            fieldFocused = true
        }
        .task {
            #if DEBUG
            if let q = UserDefaults.standard.string(forKey: "BLPaletteQuery") { query = q }
            #endif
            // One row per text: the same input run through two tools is still one thing to pick up again.
            recentInputs = (try? await DataStore.shared.latestInputs(limit: 20)) ?? []
            sections = buildSections()
        }
        .onChange(of: query) {
            pointer = NSEvent.mouseLocation
            let new = buildSections(), items = new.flatMap(\.items)
            sections = new
            // Among all the themes it starts from the one in use, so that looking begins where the person is.
            selection = items.first?.preview == nil ? 0 : items.firstIndex { $0.preview != nil && $0.subtitle == Self.inUse && Self.names($0, query) } ?? 0
        }
        // At once when moving through the rows; after a pause while typing, or each letter could show another theme.
        .onChange(of: selection) { if NSApp.currentEvent?.type != .keyDown || Self.isArrow(NSApp.currentEvent) { showSelected() } }
        .task(id: query) {
            guard (try? await Task.sleep(for: .milliseconds(250))) != nil else { return }
            showSelected()
        }
        .onExitCommand { model.closePalette() }
    }

    // MARK: Search field

    private var searchField: some View {
        HStack(spacing: Space.md) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Palette.subtle)
                .frame(width: PaletteMetrics.iconWidth)
                .accessibilityHidden(true)
            TextField("", text: $query)
                .textFieldStyle(.plain)
                .focused($fieldFocused)
                .accessibilityLabel("Find a tool, or say what you want")
                // Drawn here, because the system's own prompt is too faint to read (about 2:1).
                .background(alignment: .leading) {
                    if query.isEmpty { Text("Find a tool, or say what you want").foregroundStyle(Palette.subtle).accessibilityHidden(true) }
                }
                .onSubmit { runSelected() }
                .onKeyPress(.downArrow) { move(1); return .handled }
                .onKeyPress(.upArrow) { move(-1); return .handled }
                .onKeyPress(.escape) { model.closePalette(); return .handled }
            if !query.isEmpty {
                Button { query = ""; fieldFocused = true } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.subtle) }
                    .buttonStyle(.plain)
                    .help("Clear")
                    .accessibilityLabel("Clear search")
            }
        }
        .font(.title3)
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.lg)
    }

    // MARK: Results

    private func results(_ flat: [PaletteItem]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                // A plain VStack: the list is small, and LazyVStack reused stale rows (wrong selection) when the
                // query changed but a row's identity stayed the same.
                let indexOf = Dictionary(flat.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(sections) { section in
                        Text(section.title)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Palette.subtle)
                            .padding(.horizontal, Space.sm)
                            .padding(.top, Space.md)
                            .padding(.bottom, Space.xs)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(section.items) { item in
                            let index = indexOf[item.id] ?? 0
                            PaletteRow(item: item, selected: index == selection)
                                .id(item.id)
                                .onTapGesture { run(item) }
                                .onHover { inside in
                                    guard inside, NSEvent.mouseLocation != pointer else { return }
                                    pointer = NSEvent.mouseLocation
                                    selection = index
                                }
                        }
                    }
                }
                .padding(.horizontal, Space.sm)
                .padding(.bottom, Space.sm)
            }
            .frame(maxHeight: PaletteMetrics.listMaxHeight)
            .fixedSize(horizontal: false, vertical: true)
            .onChange(of: selection) { _, new in
                // The first row brings its heading into view with it.
                if new == 0, let first = sections.first { proxy.scrollTo(first.id, anchor: .top) }
                if flat.indices.contains(new) { proxy.scrollTo(flat[new].id) }
            }
        }
    }

    /// What Return does to the selected row, in words.
    private func hints(_ flat: [PaletteItem]) -> some View {
        HStack(spacing: Space.lg) {
            hint("↩", flat.indices.contains(selection) && flat[selection].id.hasPrefix("ask:") && flat[selection].id != "ask:box" ? "Show the answer" : flat.indices.contains(selection) && flat[selection].preview != nil ? "Use" : "Open")
            hint("↑↓", "Move")
            hint("esc", "Close")
            Spacer()
        }
        .font(.caption)
        .foregroundStyle(Palette.subtle)
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.sm)
        .accessibilityHidden(true)
    }

    private func hint(_ keys: String, _ label: String) -> some View {
        HStack(spacing: Space.xs) { ShellKeyCap(keys); Text(label) }
    }

    /// ⌘1 to ⌘9 pick a row. They also keep the box's own ⌘1 to ⌘6 from acting behind the palette.
    private func quickPickButtons(_ flat: [PaletteItem]) -> some View {
        ZStack {
            ForEach(0..<9, id: \.self) { i in
                Button("Run result \(i + 1)") { if flat.indices.contains(i) { run(flat[i]) } }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
            }
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Behaviour

    private func move(_ delta: Int) {
        let count = flat.count
        guard count > 0 else { return }
        pointer = NSEvent.mouseLocation
        selection = (selection + delta + count) % count
        Announcement.post(flat[selection].spoken)
    }

    private func runSelected() {
        let items = flat
        if items.indices.contains(selection) { run(items[selection]) }
    }

    private static let inUse = "In use"
    private static func isArrow(_ event: NSEvent?) -> Bool { event.map { [125, 126].contains($0.keyCode) } ?? false }

    private func showSelected() {
        let items = flat
        if items.indices.contains(selection), let preview = items[selection].preview { preview() } else { ThemeSwitch.show() }
    }

    private func run(_ item: PaletteItem) {
        // It is on screen already: chosen before the palette goes, so that nothing changes back in between.
        if item.preview != nil { item.perform(); model.closePalette(); return }
        model.closePalette(refocus: false)
        // Let the palette finish dismissing before the action (file panels, tool switch) takes over.
        Task { @MainActor in
            item.perform()
            model.focusEditor()
        }
    }

    // MARK: Data

    /// Nothing typed: what you used last, what you can do here, what you worked on. Typed: the answer if it is a request,
    /// then tools, actions and earlier inputs. Never an empty list: the box takes anything.
    private func buildSections() -> [PaletteSection] {
        let q = query.trimmed()
        let actions = matchingActions(q)
        let inputs = matchingInputs(q)
        var out: [PaletteSection] = []

        guard !q.isEmpty else {
            var ids: [String] = []
            for id in model.recent + model.frequent where !ids.contains(id) && id != model.selectedToolID { ids.append(id) }
            var tools = ids.compactMap { model.registry.tool($0) }
            let isNew = tools.isEmpty
            if isNew { tools = ["json.format", "text.diff", "time.unix", "id.generate", "regex.test"].compactMap { model.registry.tool($0) } }
            add(isNew ? "Tools to start with" : "Recent tools", tools.prefix(PaletteMetrics.maxRecentTools).map { toolItem($0, q: "") }, to: &out)
            add("Actions", actions.map(\.item), to: &out)
            add("Recent inputs", inputs, to: &out)
            return out
        }

        // Tools you use often get a small nudge among equally good matches.
        let usage = Dictionary(model.frequent.enumerated().map { ($1, max(10 - $0 * 2, 2)) }, uniquingKeysWith: max)
        let hidden = Set(model.settings.hiddenTools)
        let hits = ToolFinder.find(q, in: model.registry.tools.filter { !hidden.contains($0.id) }, limit: PaletteMetrics.maxTools, boost: usage)
        let tools = hits.map(\.tool)
        // Letters are only marked where they are what was found. "compare" is not in "Text Diff".
        let toolItems = hits.map { toolItem($0.tool, q: $0.match == .purpose ? "" : q) }
        let isGuess = hits.first?.match == .typo
        let request = requestItem(q)
        // One word that starts a tool's name ("hex", "password") is more likely the tool than the request.
        let namesTool = !q.contains(" ") && tools.first?.name.lowercased().hasPrefix(q.lowercased()) == true
        if let request, !namesTool { add("Answer", [request], to: &out) }
        // An action named outright ("settings", "back") goes above tools that only mention the word.
        // Where both are guesses the app's own few names are the safer one: "setings".
        let actionFirst = isGuess ? !actions.isEmpty : Double(actions.first?.score ?? 0) > (hits.first?.score ?? 0) + 200
        if actionFirst { addActions(actions, q, to: &out) }
        add(isGuess ? "Perhaps you mean" : "Tools", toolItems, to: &out)
        if let request, namesTool { add("Answer", [request], to: &out) }
        if !actionFirst { addActions(actions, q, to: &out) }
        add("Recent inputs", inputs, to: &out)
        if request == nil, out.isEmpty || q.contains(" ") {
            add(out.isEmpty ? "No tool or action is called that" : "Or", [boxItem(q)], to: &out)
        }
        return out
    }

    /// Themes stand together, in the order they have in Settings: a list to walk through, and not one that is sorted by letters.
    private func addActions(_ actions: [(score: Int, item: PaletteItem)], _ q: String, to out: inout [PaletteSection]) {
        let looks = actions.filter { $0.item.preview != nil }, others = actions.filter { $0.item.preview == nil }
        let order = Dictionary(uniqueKeysWithValues: lookItems.enumerated().map { ($1.0.id, $0) })
        let inOrder = looks.map(\.item).sorted { (Self.names($0, q) ? 0 : 1, order[$0.id] ?? 0) < (Self.names($1, q) ? 0 : 1, order[$1.id] ?? 0) }
        let isFirst = (looks.map(\.score).max() ?? 0) >= (others.map(\.score).max() ?? 0)
        if isFirst { add("Look", inOrder, to: &out) }
        add("Actions", others.map(\.item), to: &out)
        if !isFirst { add("Look", inOrder, to: &out) }
    }

    /// "dark" is in "Dark appearance", and only among the other words for "Light appearance".
    private static func names(_ item: PaletteItem, _ q: String) -> Bool { item.title.localizedCaseInsensitiveContains(q.trimmed()) }

    private func add(_ title: String, _ items: [PaletteItem], to out: inout [PaletteSection]) {
        if !items.isEmpty { out.append(PaletteSection(title: title, items: items)) }
    }

    /// "2 uuids", "sha256 hello": something the box understands as a request. Data and prose are not requests.
    private func requestItem(_ q: String) -> PaletteItem? {
        guard let analysis = SmartBox.analyse(q, tools: model.registry.tools, ignoring: Set(model.settings.detectionIgnoreList)),
              // A request that brings nothing to work on opens its tool, which stands in the list below.
              analysis.kind == .command, let action = analysis.actions.first, !action.opensTool || action.inputOverride != nil else { return nil }
        let title = action.headline ?? [action.title, action.detail].compactMap { $0 }.joined(separator: ", ")
        return PaletteItem(id: "ask:\(q)", title: title, subtitle: action.tool.name, symbol: action.tool.symbol) { [model] in
            model.goHome()
            model.smartBox.paste(q)
        }
    }

    private func boxItem(_ q: String) -> PaletteItem {
        PaletteItem(id: "ask:box", title: "Put “\(q)” in the box", symbol: "text.cursor") { [model] in
            model.goHome()
            model.smartBox.paste(q)
        }
    }

    private func matchingActions(_ q: String) -> [(score: Int, item: PaletteItem)] {
        let all = actionItems(isSearching: !q.isEmpty)
        guard !q.isEmpty else { return all.map { (0, $0.0) } }
        let found = all.compactMap { item, keywords -> (score: Int, item: PaletteItem)? in
            guard let score = Fuzzy.score(query: q, in: item.title, secondary: keywords) else { return nil }
            var item = item
            item.highlight = q
            return (score, item)
        }
        if !found.isEmpty { return found.sorted { $0.score > $1.score } }
        // "setings": below everything that was found as it was typed, so it scores less than any of that.
        return all.filter { ToolFinder.isNear(q, $0.0.title) }.map { (PaletteMetrics.nearMissScore, $0.0) }
    }

    private func matchingInputs(_ q: String) -> [PaletteItem] {
        var out: [PaletteItem] = []
        for entry in recentInputs {
            guard let tool = model.registry.tool(entry.toolID) else { continue }
            let line = TextPreview.line(entry.input)
            if line.isEmpty { continue }
            let words = DataWords.of(tool)
            let hidden = TextPreview.isSecret(entry.input, tool: tool)
            // A secret is found by what it is, never by its letters: matching would show what they are.
            let hay = hidden ? "\(words.noun) \(tool.name)" : "\(line) \(words.noun) \(tool.name)"
            guard q.isEmpty || hay.localizedCaseInsensitiveContains(q) else { continue }
            out.append(PaletteItem(id: "input:\(entry.id)", title: hidden ? "\(words.noun), hidden" : line, subtitle: tool.name,
                                   symbol: hidden ? "lock.fill" : tool.symbol, isText: !hidden, highlight: hidden ? "" : q) { [model] in
                model.open(toolID: entry.toolID, input: entry.input, options: entry.options)
            })
            if out.count >= PaletteMetrics.maxRecentInputs { break }
        }
        return out
    }

    private func toolItem(_ tool: AnyTool, q: String) -> PaletteItem {
        PaletteItem(id: "tool:\(tool.id)", title: tool.name, subtitle: tool.summary, symbol: tool.symbol, highlight: q) { [model] in
            model.openWithBoxText(tool)
        }
    }

    /// Actions that can actually run right now; each paired with extra search keywords.
    private func actionItems(isSearching: Bool) -> [(PaletteItem, String)] {
        var list: [(PaletteItem, String)] = []
        func action(_ id: String, _ title: String, _ symbol: String, _ shortcut: String?, _ keywords: String, _ perform: @escaping @MainActor () -> Void) {
            list.append((PaletteItem(id: "act:" + id, title: title, symbol: symbol, shortcut: shortcut, perform: perform), keywords))
        }
        let model = self.model, box = model.smartBox, open = openSettings
        if model.isHome {
            if box.canAccept {
                action("copy", "Copy answer", "doc.on.doc", "⌘↩", "clipboard result output") { box.copy() }
                action("swap", "Use answer as input", "arrow.up.to.line", "⇧⌘↩", "replace swap output") { box.replace() }
            }
            if let current = box.current { action("tool", "Open in \((current.then?.tool ?? current.tool).name)", "arrow.up.forward.square", "⌥↩", "full tool screen") { box.openTool() } }
            if !box.isEmpty { action("clear", "Clear the box", "xmark.circle", "esc", "reset empty home") { box.clear() } }
        } else if let session = model.currentSession {
            for c in session.commands?() ?? [] { action(c.id, c.title, c.symbol, c.shortcut, c.keywords, c.perform) }
            if session.copyPayload != nil {
                action("copy", "Copy result", "doc.on.doc", "⇧⌘C", "clipboard output") { session.copyOutput() }
                if session.tool.io.input == .text, session.tool.io.output == .text, !session.tool.io.dualInput {
                    action("swap", "Swap input and output", "arrow.up.arrow.down", "⇧⌘S", "exchange") { session.swapInputOutput() }
                }
                action("save", "Save result…", "square.and.arrow.down", "⌘S", "export file output") { session.saveOutput() }
            }
            if session.tool.io.input != .none { action("open", "Open file…", "folder", "⌘O", "load import") { session.openFile() } }
            if session.holdsWork, session.tool.io.input != .none { action("clear", "Clear", "xmark.circle", "⌘⌫", "reset empty") { session.clear() } }
        }
        // The rest is in the menus too. Before anything is typed only what leads somewhere from here is listed.
        let near: [AppCommand.ID] = [.back, .forward, .inspector] + (model.isHome ? [] : [.home])
        for id in AppCommand.ID.allCases where isSearching || near.contains(id) {
            let command = AppCommand.make(id, model, openWindow)
            guard command.isEnabled else { continue }
            if id == .clipboardInBox, model.clipboardOffer != nil { continue }      // below, and named after what is on it
            action(id.rawValue, command.sentenceTitle, command.symbol, command.keys?.label, command.words, command.perform)
        }
        if let offer = model.clipboardOffer {
            action("clipboard", offer.title, "doc.on.clipboard", "⇧⌘D", "paste detect clipboard") { model.openClipboardInBox() }
        }
        if isSearching { list += lookItems }
        action("settings", "Settings…", "gearshape", "⌘,", "preferences") { open() }
        return list
    }

    /// Every theme, and light or dark. Each shows itself while it is selected.
    private var lookItems: [(PaletteItem, String)] {
        let settings = Settings.shared
        let themes = Theme.all.map { theme in
            (PaletteItem(id: "theme:" + theme.id, title: "\(theme.name) theme", subtitle: theme.id == settings.theme ? Self.inUse : nil, symbol: "paintpalette", theme: theme,
                         preview: { ThemeSwitch.show(theme: theme.id) }) { ThemeSwitch.choose(theme: theme.id) }, "themes colours colors scheme look skin")
        }
        let sides = AppearanceMode.allCases.map { side in
            let (title, symbol) = switch side {
            case .system: ("Follow the system’s appearance", "circle.lefthalf.filled")
            case .light: ("Light appearance", "sun.max")
            case .dark: ("Dark appearance", "moon")
            }
            return (PaletteItem(id: "look:" + side.rawValue, title: title, subtitle: side == settings.appearance ? Self.inUse : nil, symbol: symbol,
                                preview: { ThemeSwitch.show(appearance: side) }) { ThemeSwitch.choose(side) }, "dark light mode night day theme look")
        }
        return themes + sides
    }
}

// MARK: - Row

private struct PaletteRow: View {
    let item: PaletteItem
    let selected: Bool

    var body: some View {
        HStack(spacing: Space.md) {
            Image(systemName: item.symbol)
                .foregroundStyle(selected ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(Palette.subtle))
                .frame(width: PaletteMetrics.iconWidth)
                .accessibilityHidden(true)
            Text(highlighted)
                .font(item.isText ? Typography.captionMono : .body)
                .lineLimit(1)
                .layoutPriority(item.isText ? 0 : 1)
            if let sub = item.subtitle {
                Text(sub)
                    .font(.callout)
                    .foregroundStyle(Palette.subtle)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: item.isText, vertical: false)   // beside a long text, the tool's name stays whole
            }
            Spacer(minLength: Space.sm)
            if let theme = item.theme { ThemeDots(theme) }
            if let shortcut = item.shortcut { ShellKeyCap(shortcut) }
            if selected, item.shortcut == nil, item.theme == nil { ShellKeyCap("↩") }
        }
        .padding(.horizontal, Space.sm)
        .frame(height: PaletteMetrics.rowHeight)
        .background(selected ? AnyShapeStyle(Palette.accent.opacity(0.14)) : AnyShapeStyle(.clear),
                    in: RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))
        .contrastEdge(Radius.medium, if: selected)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.spoken)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(item.preview == nil ? "Press Return to open" : "Press Return to use")
    }

    private var highlighted: AttributedString {
        let chars = Array(item.title)
        let hits = Set(item.highlight.isEmpty ? [] : Fuzzy.matchIndices(query: item.highlight, in: item.title).filter { $0 < chars.count })
        var out = AttributedString()
        for (i, ch) in chars.enumerated() {
            var piece = AttributedString(String(ch))
            if hits.contains(i) { piece.inlinePresentationIntent = .stronglyEmphasized }
            out.append(piece)
        }
        return out
    }
}
