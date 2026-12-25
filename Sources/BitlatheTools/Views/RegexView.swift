import SwiftUI
import BitlatheCore
import BitlatheUI

/// The RegExp Tester: the pattern on top, the text it runs on with its matches marked, and what it found.
struct RegexView: View {
    @Bindable var session: ToolSession
    @State private var editor = EditorController()
    @State private var tab: Tab = .matches
    @State private var result: RegexTool.Result?
    @State private var hoveredMatch: Int?
    @FocusState private var patternFocused: Bool

    enum Tab: String, CaseIterable, Identifiable {
        case matches = "Matches", replace = "Replace", explain = "Explain", cheat = "Syntax"
        var id: String { rawValue }
    }

    private static let flagInfo: [(String, String)] = [
        ("g", "Global: find all matches"), ("i", "Ignore case"), ("m", "Multiline: ^ and $ match at line breaks"),
        ("s", "Dot matches newline"), ("x", "Extended: ignore whitespace, allow comments"), ("u", "Unicode"),
    ]

    private var pattern: Binding<String> { stringBinding("pattern") }
    private var replacement: Binding<String> { stringBinding("replacement") }
    private var engine: Binding<String> { stringBinding("engine") }
    private var hasPattern: Bool { !pattern.wrappedValue.isEmpty }
    /// An empty pattern is where everyone starts, not a mistake.
    private var shownError: ToolError? { hasPattern ? session.settledError : nil }
    private var flags: String { session.option("flags").stringValue }

    private func stringBinding(_ key: String) -> Binding<String> {
        Binding(get: { session.option(key).stringValue }, set: { session.setOption(key, .string($0)) })
    }

    var body: some View {
        VStack(spacing: Space.md) {
            patternBar
                .padding(.horizontal, Space.lg)
            SourceResultLayout(session: session, stacked: session.orientation == .vertical, showsResult: true, initialRatio: 0.5) {
                testCard
            } result: {
                resultsCard
            }
        }
        .task(id: session.runCount) { recompute() }
        .task {
            // The palette that opened the tool gives the keyboard back first, and the window then offers it to the
            // editor, so this asks again until the pattern has it.
            guard !hasPattern else { return }
            for wait in [80, 160, 260, 400] {
                patternFocused = true
                try? await Task.sleep(for: .milliseconds(wait))
                if Task.isCancelled || hasPattern { return }
            }
        }
    }

    private func recompute() {
        var o = RegexTool.Options()
        o.pattern = session.option("pattern").stringValue
        o.flags = flags
        o.engine = session.option("engine").stringValue
        o.replacement = session.option("replacement").stringValue
        result = try? RegexTool.test(session.inputText, options: o)
    }

    // MARK: Pattern bar

    private var patternBar: some View {
        SurfaceCard(.source) {
            VStack(alignment: .leading, spacing: 0) {
                CardHeader("Pattern", surface: .source) {
                    ForEach(Self.flagInfo, id: \.0) { f in flagChip(f.0, help: f.1) }
                    Picker("Engine", selection: engine) {
                        Text("ICU").tag("icu")
                        Text("JavaScript").tag("js")
                    }
                    .labelsHidden()
                    .fixedSize()
                    .padding(.leading, Space.sm)
                    .help("Regex engine: ICU (as in Swift and close to PCRE) or JavaScript")
                    .accessibilityLabel("Regex engine")
                }
                HStack(spacing: Space.xs) {
                    Text("/").foregroundStyle(Palette.subtle).accessibilityHidden(true)
                    TextField("Pattern", text: pattern, prompt: Text(verbatim: "(\\w+)@(\\w+)\\.com"))
                        .textFieldStyle(.plain)
                        .autocorrectionDisabled()
                        .focused($patternFocused)
                        .accessibilityLabel("Regular expression pattern")
                    Text("/" + flags).foregroundStyle(Palette.subtle).accessibilityHidden(true)
                }
                .font(.system(.title3, design: .monospaced))
                .padding(.horizontal, Space.lg)
                .padding(.bottom, Space.lg)
            }
        }
        // An error is about the pattern, so it hangs from the pattern, over what is below rather than pushing it down.
        .overlay(alignment: .bottom) {
            if let error = shownError {
                ErrorNote(error: error, session: session)
                    .fixedSize(horizontal: false, vertical: true)
                    .alignmentGuide(.bottom) { $0[.top] - Space.xs }
            }
        }
        .zIndex(1)
    }

    private func flagChip(_ flag: String, help: String) -> some View {
        let on = flags.contains(flag)
        return Button {
            toggleFlag(flag)
        } label: {
            Text(flag)
                .font(.system(.callout, design: .monospaced).weight(.medium))
                .frame(width: Space.xl, height: Space.xl)
                .background(on ? Color.accentColor.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.small, style: .continuous).strokeBorder(on ? .clear : Palette.edge))
                .foregroundStyle(on ? Color.primary : Palette.subtle)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func toggleFlag(_ f: String) {
        guard f.count == 1 else { return }
        var set = Set(flags)
        if set.contains(Character(f)) { set.remove(Character(f)) } else { set.insert(Character(f)) }
        session.setOption("flags", .string(Self.flagInfo.map(\.0).filter { set.contains(Character($0)) }.joined()))
    }

    // MARK: Test text

    private var testCard: some View {
        SurfaceCard(.source) {
            VStack(spacing: 0) {
                CardHeader("Test text", surface: .source) {
                    if !session.inputText.isEmpty {
                        Button { session.clear(); editor.focus() } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(Palette.subtle).help("Clear (⌘⌫)").accessibilityLabel("Clear")
                    }
                }
                ZStack(alignment: .topLeading) {
                    CodeEditor(text: $session.inputText, language: .plain, placeholder: "Text to test the pattern on",
                               annotations: session.error == nil ? (session.output?.annotations ?? []) : [],
                               config: EditorConfig.current.on(.source), selection: $session.selection,
                               onDrop: { session.load(urls: $0) }, controller: editor)
                    if session.inputText.isEmpty {
                        SampleChips(samples: session.tool.samples) { session.useSample($0) }
                            .padding(.horizontal, Space.lg)
                            .padding(.top, Space.xxl + Space.sm)
                    }
                }
            }
        }
    }

    // MARK: Results

    private var resultsCard: some View {
        SurfaceCard(.result) {
            VStack(spacing: 0) {
                CardHeader(title, surface: .result) {
                    TabPicker(tab: $tab)
                    CopyAnswerButton(session: session) { copy() }
                }
                Group {
                    switch tab {
                    case .matches: matchesTab
                    case .replace: replaceTab
                    case .explain: explainTab
                    case .cheat: cheatTab
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .opacity(shownError == nil || tab == .cheat ? 1 : 0.35)
            }
        }
    }

    private struct TabPicker: View {
        @Binding var tab: Tab
        @Environment(\.compactHeader) private var compact
        var body: some View {
            let picker = Picker("Show", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden().fixedSize()
            if compact { picker.pickerStyle(.menu) } else { picker.pickerStyle(.segmented) }
        }
    }

    private var title: String {
        switch tab {
        case .matches:
            guard let r = result, session.settledError == nil, !session.option("pattern").stringValue.isEmpty else { return "Matches" }
            return r.matches.isEmpty ? "No matches" : "\(r.matches.count.formatted()) match\(r.matches.count == 1 ? "" : "es")"
        case .replace: return "Replaced"
        case .explain: return "Explained"
        case .cheat: return "Syntax"
        }
    }

    private func copy() {
        guard let r = result else { return }
        if tab == .replace, let replaced = r.replaced { Clipboard.copy(replaced) } else { Clipboard.copy(r.matches.map(\.text).joined(separator: "\n")) }
    }

    private func placeholder(_ symbol: String, _ text: String) -> some View {
        VStack(spacing: Space.sm) {
            Image(systemName: symbol).font(.title).foregroundStyle(Palette.subtle).accessibilityHidden(true)
            Text(text).foregroundStyle(Palette.subtle).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Space.lg)
    }

    private var matchesTab: some View {
        Group {
            if let r = result {
                if r.matches.isEmpty {
                    placeholder("magnifyingglass", session.option("pattern").stringValue.isEmpty ? "Type a pattern to see what it finds" : (session.inputText.isEmpty ? "Add some text to test the pattern on" : "Nothing in the text matches"))
                } else {
                    let groupCount = r.matches.map(\.groups.count).max() ?? 0
                    ScrollView(.vertical) {
                        Grid(alignment: .topLeading, horizontalSpacing: Space.lg, verticalSpacing: Space.sm) {
                            GridRow {
                                headerCell("#"); headerCell("Match"); headerCell("Position")
                                ForEach(0..<groupCount, id: \.self) { i in
                                    headerCell(groupTitle(r, i))
                                }
                                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                            }
                            Divider().gridCellColumns(4 + groupCount)
                            ForEach(r.matches.prefix(500)) { m in
                                GridRow {
                                    Text("\(m.index + 1)").foregroundStyle(.secondary)
                                    cell(m.text, color: .yellow)
                                    Text("\(m.range.lowerBound)–\(m.range.upperBound)").foregroundStyle(.secondary)
                                    ForEach(0..<groupCount, id: \.self) { i in
                                        if i < m.groups.count, let t = m.groups[i].text { cell(t, color: .green) }
                                        else { Text("none").foregroundStyle(Palette.subtle) }
                                    }
                                    Button { Clipboard.copy(m.text) } label: { Image(systemName: "doc.on.doc") }
                                        .buttonStyle(.borderless).foregroundStyle(Palette.subtle)
                                        .opacity(hoveredMatch == m.index ? 1 : 0)
                                        .help("Copy this match").accessibilityLabel("Copy match \(m.index + 1)")
                                }
                                .onHover { inside in if inside { hoveredMatch = m.index } else if hoveredMatch == m.index { hoveredMatch = nil } }
                                .contextMenu { Button("Copy match") { Clipboard.copy(m.text) } }
                            }
                        }
                        .font(Typography.mono)
                        .padding(.horizontal, Space.lg)
                        .padding(.bottom, Space.lg)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else {
                placeholder("magnifyingglass", "Type a pattern to see what it finds")
            }
        }
    }

    private func groupTitle(_ r: RegexTool.Result, _ i: Int) -> String {
        if i < r.groupNames.count, let n = r.groupNames[i] { return n }
        return "$\(i + 1)"
    }

    private func headerCell(_ s: String) -> some View {
        Text(s).font(.callout).foregroundStyle(Palette.subtle)
    }

    private func cell(_ s: String, color: Color) -> some View {
        Text(s.isEmpty ? "(empty)" : s)
            .textSelection(.enabled)
            .padding(.horizontal, Space.xs)
            .background(color.opacity(0.22), in: RoundedRectangle(cornerRadius: Space.xs))
    }

    private var replaceTab: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.sm) {
                Text("Replace with").font(.callout).foregroundStyle(Palette.subtle)
                TextField("Replacement", text: replacement, prompt: Text(verbatim: "$1 or ${name}"))
                    .textFieldStyle(.roundedBorder)
                    .font(Typography.mono)
            }
            .padding(.horizontal, Space.lg)
            if let replaced = result?.replaced {
                CodeEditor(text: .constant(replaced), isEditable: false, config: EditorConfig.current.on(.result))
            } else {
                placeholder("arrow.2.squarepath", "Type a replacement to see the result")
            }
        }
    }

    private var explainTab: some View {
        let lines = RegexExplainer.explain(session.option("pattern").stringValue)
        return Group {
            if lines.isEmpty {
                placeholder("text.magnifyingglass", "Type a pattern to have it explained")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            let indent = line.prefix { $0 == " " }.count
                            Text(line.trimmingCharacters(in: .whitespaces))
                                .font(Typography.mono)
                                .textSelection(.enabled)
                                .padding(.leading, CGFloat(indent / 2) * Space.lg)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.horizontal, Space.lg)
                    .padding(.bottom, Space.lg)
                }
            }
        }
    }

    private var cheatTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.md) {
                ForEach(Array(RegexExplainer.cheatSheet.enumerated()), id: \.offset) { _, section in
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(section.0).font(.callout).foregroundStyle(Palette.subtle)
                        ForEach(Array(section.1.enumerated()), id: \.offset) { _, entry in
                            Button { insert(entry.0, section: section.0) } label: {
                                HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                                    Text(entry.0).font(Typography.mono)
                                        .frame(width: Layout.sidebarMin * 0.6, alignment: .leading)
                                    Text(entry.1).font(.callout).foregroundStyle(Palette.subtle)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(.vertical, Space.xxs)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Insert into the pattern")
                        }
                    }
                }
            }
            .padding(.horizontal, Space.lg)
            .padding(.bottom, Space.lg)
        }
    }

    /// Inserts the first token of a cheat-sheet entry (e.g. "\\d \\D" becomes "\\d") into the pattern or replacement.
    private func insert(_ raw: String, section: String) {
        if section == "Flags" { toggleFlag(raw); return }
        var token = raw.components(separatedBy: " ").first ?? raw
        if raw.contains("…") { token = raw.components(separatedBy: " / ").first ?? raw }
        token = token.replacingOccurrences(of: "…", with: "")
        if section == "Replacement" { replacement.wrappedValue += token; tab = .replace; return }
        pattern.wrappedValue += token
    }
}
