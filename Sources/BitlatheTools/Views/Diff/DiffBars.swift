import AppKit
import SwiftUI
import BitlatheCore
import BitlatheUI

// MARK: - The one row over the comparison

/// How the texts differ, the few controls that change how that is shown, and Copy. It is the tool's header too: what the
/// tool is for goes without saying once there are texts in it.
struct DiffBar: View {
    @Bindable var state: DiffState

    var body: some View {
        HStack(spacing: Space.md) {
            switch state.mode {
            case .collecting: collecting
            case .editing: editing
            case .patch:
                patch
                CopyAnswerButton(session: state.session, title: "Copy patch") { state.copyPatch() }
            case .comparing:
                comparing
                CopyAnswerButton(session: state.session, title: "Copy patch") { state.copyPatch() }.tabStop("copy", order: 0, label: "Copy patch")
            }
        }
        .padding(.horizontal, Space.xl)
        .frame(height: Layout.titleHeight)
        .frame(maxWidth: .infinity)
    }

    private func sentence(_ s: String) -> some View {
        Text(s).font(Typography.title).lineLimit(1).truncationMode(.tail).layoutPriority(1)
            .accessibilityAddTraits(.isHeader)
            .accessibilityAddTraits(.updatesFrequently)
    }

    @ViewBuilder private var collecting: some View {
        let none = state.text(.original).isEmpty && state.text(.changed).isEmpty
        sentence(none ? "Add two texts to compare" : "Add the other version to compare")
        Spacer(minLength: Space.sm)
        if none {
            Button("Try an example") { state.setBoth(DiffExample.original, DiffExample.changed) }.buttonStyle(SecondButtonStyle())
            Button("Open two files…") { state.open() }.buttonStyle(SecondButtonStyle()).help("Choose two files, or one after the other (⌘O)")
        }
        FavouriteButton(tool: state.session.tool)
    }

    @ViewBuilder private var patch: some View {
        if let r = state.report {
            sentence(DiffWording.summary(r))
            Spacer(minLength: Space.sm)
            Button("Compare with another…") { state.comparesPatch = true }.buttonStyle(SecondButtonStyle()).help("Hold another text against this patch")
            steps(r, false)
            FavouriteButton(tool: state.session.tool)
        }
    }

    @ViewBuilder private var editing: some View {
        sentence(state.report.map { DiffWording.summary($0) } ?? "")
        Spacer(minLength: Space.sm)
        Button { state.finishEditing() } label: { Text("Done") + Text("  esc").foregroundStyle(Palette.subtle) }
            .buttonStyle(SecondButtonStyle())
            .help("Back to the comparison (Esc)")
            .accessibilityLabel("Done editing")
    }

    @ViewBuilder private var comparing: some View {
        if let r = state.report {
            // From roomy to tight: words become symbols first, the breakdown goes last.
            ViewThatFits(in: .horizontal) {
                row(r, brief: false, icons: false)
                row(r, brief: false, icons: true)
                row(r, brief: true, icons: true)
            }
        } else { Spacer() }
    }

    private func row(_ r: DiffReport, brief: Bool, icons: Bool) -> some View {
        let all = DiffWording.summary(r)
        return HStack(spacing: Space.md) {
            Text(DiffWording.summary(r, brief: brief)).font(Typography.title).fixedSize().accessibilityAddTraits(.isHeader)
                .help(r.footnote ?? all).accessibilityLabel(all).accessibilityAddTraits(.updatesFrequently)
            basis(r, brief)
            Spacer(minLength: 0)
            steps(r, brief)
            if !r.model.isIdentical || state.showsIdenticalText { layouts(icons: icons) }
            options(r).tabStop("options", order: 4, label: "Options and more")
        }
    }

    /// How the texts are being read, and the way to read them differently.
    @ViewBuilder private func basis(_ r: DiffReport, _ brief: Bool) -> some View {
        HStack(spacing: Space.sm) {
            if r.basis == .json {
                if !brief { Text("Compared as JSON").foregroundStyle(Palette.subtle) }
                link(brief ? "As text" : "Compare as text", "Compare the two texts exactly as they are written") { state.session.setOption("granularity", .string("word")) }
            } else if r.bothJSON {
                link(brief ? "As JSON" : "Compare as JSON", "Ignore spacing and the order of keys") { state.session.setOption("granularity", .string("auto")) }
            } else if let key = r.onlyDiffersBy {
                if !brief { Text(key == "ignoreCase" ? "Only capitals differ" : "Only spacing differs").foregroundStyle(Palette.subtle) }
                link(key == "ignoreCase" ? "Ignore case" : "Ignore whitespace", "Count those lines as the same") { state.session.setOption(key, .bool(true)) }
            }
        }
        .font(.callout)
        .fixedSize()
    }

    private func link(_ title: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(.link).help(help)
    }

    @ViewBuilder private func steps(_ r: DiffReport, _ brief: Bool) -> some View {
        if !r.model.isIdentical, state.layout != .paths {
            HStack(spacing: Space.xs) {
                if let i = state.currentBlock {
                    Text("\(i + 1) of \(r.model.blockCount)").font(.callout.monospacedDigit()).foregroundStyle(Palette.subtle).padding(.trailing, Space.xs)
                        .help("Lines that changed together are one stop").accessibilityLabel("Stop \(i + 1) of \(r.model.blockCount)")
                }
                step("chevron.up", "Previous change (⌥↑)", -1)
                step("chevron.down", "Next change (⌥↓)", 1)
            }
            .fixedSize()
        }
    }

    private func step(_ symbol: String, _ title: String, _ by: Int) -> some View {
        Button { state.step(by) } label: { Image(systemName: symbol) }
            .buttonStyle(QuietButtonStyle()).help(title).accessibilityLabel(by < 0 ? "Previous change" : "Next change")
            .tabStop("step \(by)", order: by < 0 ? 1 : 2, label: by < 0 ? "Previous change" : "Next change") { state.step(by) }
    }

    private func layouts(icons: Bool) -> some View {
        ChoiceSegments("Layout", [.init(DiffState.Layout.sideBySide, "Side by side", symbol: icons ? "rectangle.split.2x1" : nil),
                                  .init(DiffState.Layout.unified, "Unified", symbol: icons ? "rectangle" : nil)]
                       + (state.isJSON ? [.init(DiffState.Layout.paths, "Paths", symbol: icons ? "list.bullet" : nil)] : []),
                       selection: Binding(get: { state.layout }, set: { state.choose($0) })).tabStops(order: 3)
    }

    private func flag(_ key: String) -> Binding<Bool> {
        Binding(get: { state.session.option(key).boolValue }, set: { state.session.setOption(key, .bool($0)) })
    }

    private func options(_ r: DiffReport) -> some View {
        QuietMenu("Options and more") {
            if r.bothJSON || r.basis == .json {
                Picker("Compare as", selection: Binding(get: { r.basis == .json }, set: { state.session.setOption("granularity", .string($0 ? "auto" : "word")) })) {
                    Text("JSON").tag(true)
                    Text("Text").tag(false)
                }
            }
            if r.basis == .text {
                Picker("Highlight", selection: Binding(get: { state.settings.granularity }, set: { state.session.setOption("granularity", .string($0)) })) {
                    Text("Words").tag(["auto", "json"].contains(state.settings.granularity) ? state.settings.granularity : "word")
                    Text("Characters").tag("char")
                    Text("Whole lines").tag("line")
                }
            }
            Picker("Unchanged lines", selection: Binding(get: { state.contextLines ?? -1 }, set: { n in
                state.showsAllLines = n < 0
                state.expanded = []
                if n >= 0 { state.session.setOption("context", .int(n)) }
            })) {
                ForEach(Array(Set([0, 3, 10] + [state.contextLines ?? 3])).sorted(), id: \.self) { n in
                    Text(n == 0 ? "Hide all" : "Show \(n) around each change").tag(n)
                }
                Text("Show all").tag(-1)
            }
            Divider()
            if r.basis == .json { Toggle("Ignore array order", isOn: flag("ignoreOrder")) }
            else { Toggle("Ignore whitespace", isOn: flag("ignoreWhitespace")) }
            Toggle("Ignore case", isOn: flag("ignoreCase"))
            Divider()
            Button("Swap sides", systemImage: "arrow.left.arrow.right") { state.swap() }
            Button("Save patch…", systemImage: "square.and.arrow.down") { state.session.saveOutput() }.disabled(state.session.copyPayload == nil)
            FavouriteButton(tool: state.session.tool, inMenu: true)
            Divider()
            Button("Clear both", systemImage: "trash") { state.clearBoth() }
        }
    }
}

// MARK: - The two sides' headers

/// Whose text is whose. What can be done with a side shows while the pointer is over it, or the keyboard is in it.
struct DiffHeaders: View {
    @Bindable var state: DiffState

    /// One column of text has one line over it, not the headers of two.
    private var isOneColumn: Bool { state.mode == .comparing && state.layout != .sideBySide }

    var body: some View {
        Group {
            if isOneColumn { DiffOneHeader(state: state) } else { sides }
        }
        .frame(height: Space.xxl)
        .background(Palette.paneTitle)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.separator).frame(height: 1) }
    }

    private var sides: some View {
        HStack(spacing: 0) {
            DiffSideHeader(state: state, side: .original)
            Rectangle().fill(Palette.separator).frame(width: 1)
            DiffSideHeader(state: state, side: .changed)
        }
        .overlay {
            if !(state.text(.original).isEmpty && state.text(.changed).isEmpty) {
                Button { state.swap() } label: {
                    Image(systemName: "arrow.left.arrow.right").font(.caption)
                        .foregroundStyle(state.hovered == nil ? Palette.subtle : Color.primary)
                        .frame(width: Space.xl, height: Space.xl)
                        .background(Palette.chrome, in: Circle())
                        .overlay(Circle().strokeBorder(Palette.separator))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Swap the two sides").accessibilityLabel("Swap the two sides")
            }
        }
    }
}

/// "Original 8 lines → Changed 9 lines", and at the end, while the pointer is in there, what can be done with either.
private struct DiffOneHeader: View {
    let state: DiffState
    @FocusState private var hasFocus: Bool
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        let showsActions = state.hovered != nil || hasFocus || voiceOver
        HStack(spacing: Space.sm) {
            name(.original)
            Image(systemName: "arrow.right").imageScale(.small).foregroundStyle(Palette.subtle).accessibilityLabel("to")
            name(.changed)
            Spacer(minLength: Space.md)
            HStack(spacing: Space.md) {
                Button("Swap", systemImage: "arrow.left.arrow.right") { state.swap() }.help("Swap the two texts")
                ForEach(DiffSide.allCases, id: \.self) { side in
                    Menu(side.title) {
                        Button("Edit") { state.edit(side) }
                        Button("Paste") { state.paste(into: side) }
                        Button("Open file…") { state.open(into: side) }
                        Divider()
                        DiffSideCommands(state: state, side: side)
                    }
                    .menuStyle(.button).help("What can be done with the \(side.title.lowercased()) text")
                }
            }
            .fixedSize()
            .focused($hasFocus)
            .opacity(showsActions ? 1 : 0.011)      // see DiffSideHeader
            .animation(Motion.animation(), value: showsActions)
        }
        .font(.callout)
        .foregroundStyle(Color.primary)
        .buttonStyle(.borderless)
        .padding(.horizontal, Space.xl)
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder private func name(_ side: DiffSide) -> some View {
        Text(state.title(side)).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
        if let size = state.size(side) { Text(size).foregroundStyle(Palette.subtle).fixedSize() }
    }
}

private struct DiffSideCommands: View {
    let state: DiffState
    let side: DiffSide
    var body: some View {
        let word = side.title.lowercased()
        Button("Copy \(word)") { state.copy(side) }
        if state.isJSON, let r = state.report {
            Button("Copy \(word), formatted") { Clipboard.copy(side == .original ? r.left : r.right) }
        }
        Divider()
        Button("Clear \(word)") { state.clear(side) }
        Button("Clear both") { state.clearBoth() }
    }
}

private extension DiffState {
    /// How long a side is. Not for JSON: the rows there are the formatted text, so the number would contradict them.
    func size(_ side: DiffSide) -> String? {
        guard mode != .comparing || report?.basis == .text else { return nil }
        let known = report.flatMap { $0.basis == .text ? (side == .original ? $0.model.leftCount : $0.model.rightCount) : nil }
        return DiffWording.lines(known ?? DiffEngine.lines(text(side)).count)
    }
}

/// Tells which side the pointer is over, header and text alike. Most of what lies there is AppKit's own views, so it is
/// AppKit that is asked: a tracking area sees the pointer whatever is on top of it.
struct DiffPointer: NSViewRepresentable {
    let onChange: (DiffSide?) -> Void

    func makeNSView(context: Context) -> Tracker { Tracker() }
    func updateNSView(_ view: Tracker, context: Context) { view.onChange = onChange }

    final class Tracker: NSView {
        var onChange: (DiffSide?) -> Void = { _ in }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
        override func mouseMoved(with event: NSEvent) { onChange(convert(event.locationInWindow, from: nil).x < bounds.midX ? .original : .changed) }
        override func mouseExited(with event: NSEvent) { onChange(nil) }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

private struct DiffSideHeader: View {
    @Bindable var state: DiffState
    let side: DiffSide
    @FocusState private var hasFocus: Bool
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    private var showsActions: Bool { state.hovered == side || hasFocus || voiceOver || state.mode == .editing }

    var body: some View {
        let text = state.text(side)
        HStack(spacing: Space.sm) {
            Text(state.title(side)).font(.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                .help(state.name(side).map { "\(side.title): \($0)" } ?? side.title)
            if !text.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.sm) { count; Spacer(minLength: 0); actions(labels: true) }
                    HStack(spacing: Space.sm) { Spacer(minLength: 0); actions(labels: false) }
                }
            } else { Spacer(minLength: 0) }
        }
        .controlSize(.small)
        .buttonStyle(.borderless)
        .padding(.horizontal, Space.xl)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(side.title)
    }

    @ViewBuilder private var count: some View {
        if let size = state.size(side) { Text(size).font(.callout).foregroundStyle(Palette.subtle).fixedSize() }
    }

    private func actions(labels: Bool) -> some View {
        let word = side.title.lowercased()
        return HStack(spacing: Space.md) {
            if state.mode == .comparing {
                button("Edit", "pencil", labels, "Edit the \(word) text (or double-click a line)") { state.edit(side) }
            }
            Menu {
                Button("Paste") { state.paste(into: side) }
                Button("Open file…") { state.open(into: side) }
            } label: {
                look("Replace", "clipboard", labels)
            }
            .menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden).fixedSize()
            .help("Replace the \(word) text").accessibilityLabel("Replace \(word)")
            button("Clear", "xmark", false, "Clear the \(word) text") { state.clear(side) }
            Menu {
                DiffSideCommands(state: state, side: side)
            } label: { look("More", "ellipsis", false) }
                .menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden).fixedSize()
                .help("More for the \(word) text").accessibilityLabel("More for \(word)")
        }
        .fixedSize()
        .focused($hasFocus)
        // All but invisible while they are not wanted, not quite: what is wholly transparent cannot be reached with Tab, by
        // VoiceOver or with a click.
        .opacity(showsActions ? 1 : 0.011)
        .animation(Motion.animation(), value: showsActions)
        // Keeps clear of the swap button on the divider.
        .padding(.trailing, side == .original ? Space.sm : 0)
    }

    private func button(_ title: String, _ symbol: String, _ label: Bool, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { look(title, symbol, label) }.help(help).accessibilityLabel(help)
    }

    private func look(_ title: String, _ symbol: String, _ label: Bool) -> some View {
        HStack(spacing: Space.xs) {
            Image(systemName: symbol).imageScale(.small)
            if label { Text(title) }
        }
        .font(.callout)
        .foregroundStyle(Color.primary)      // the buttons beside the menus would be grey without it
        .frame(minWidth: Space.lg, minHeight: Space.xl)
        .contentShape(Rectangle())
    }
}

// MARK: - Not JSON after all

/// Why two JSON documents are being compared as plain text: which side has the mistake, where, and the way there.
struct DiffMistakes: View {
    let state: DiffState
    let report: DiffReport

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.warning).accessibilityHidden(true)
            Text(DiffWording.mistakes(report)).fontWeight(.medium).fixedSize()
            if report.mistakes.count == 1, let m = report.mistakes.first {
                Text(detail(m.error)).foregroundStyle(Palette.subtle).lineLimit(1).truncationMode(.tail)
                    .help(m.error.hint ?? m.error.message)
            }
            Spacer(minLength: Space.md)
            if report.isLooseJSON {
                Button("Compare as JSON5") { state.session.setOption("granularity", .string("json")) }.help("Allow comments, single quotes and a comma too many")
            }
            ForEach(report.mistakes, id: \.side) { m in
                Button(title(m)) { state.show(m) }.help("Edit \(m.side.title.lowercased()) at the mistake")
            }
        }
        .font(.callout)
        .buttonStyle(.link)
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.sm)
        .background(Palette.warning.opacity(0.1))
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.separator).frame(height: 1) }
        .accessibilityElement(children: .contain)
    }

    private func detail(_ e: ToolError) -> String {
        [e.line.map { "Line \($0)" }, e.message].compactMap { $0 }.joined(separator: ": ")
            + (state.mode == .comparing ? ". Compared as text" : "")
    }

    private func title(_ m: DiffReport.JSONMistake) -> String {
        let line = m.error.line.map { "line \($0)" } ?? "the mistake"
        return report.mistakes.count == 1 ? "Show \(line)" : "\(m.side.title), \(line)"
    }
}

// MARK: - A third text

/// Something was pasted while both sides were full. It is shown over the comparison, with the two places it can go to on
/// their own sides, and nothing is replaced until one is chosen.
struct DiffPastedCard: View {
    let state: DiffState
    let pending: DiffState.Pending
    private static let previewLines = 6

    var body: some View {
        let lines = DiffEngine.lines(pending.text)
        ZStack(alignment: .top) {
            Button { state.pending = nil } label: { Color.black.opacity(0.16).contentShape(Rectangle()) }
                .buttonStyle(.plain).focusable(false).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.md) {
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    Text("Where should this text go?").font(Typography.resultTitle).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: Space.sm)
                    Text([pending.name, DiffWording.lines(lines.count)].compactMap { $0 }.joined(separator: ", ")).font(.callout).foregroundStyle(Palette.subtle).lineLimit(1)
                }
                Text(preview(lines))
                    .font(Typography.mono).lineLimit(Self.previewLines).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.md)
                    .background(Palette.raised, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                    .accessibilityLabel("Pasted text: \(preview(lines))")
                HStack(spacing: Space.md) {
                    choice("Replace original", "←", .original).tabStop("original", order: 0, label: "Replace original") { state.resolvePending(.original) }
                    choice("Replace changed", "→", .changed).tabStop("changed", order: 1, label: "Replace changed") { state.resolvePending(.changed) }
                }
                HStack {
                    Button("Start a new comparison with it") { state.resolvePending(nil) }.buttonStyle(.link)
                        .tabStop("new", order: 2, label: "Start a new comparison with it") { state.resolvePending(nil) }
                    Spacer()
                    Button { state.pending = nil } label: { Text("Leave both as they are") + Text("  esc").foregroundStyle(Palette.subtle) }.buttonStyle(.borderless)
                        .tabStop("leave", order: 3, label: "Leave both as they are") { state.pending = nil }
                }
                .font(.callout)
            }
            .padding(Space.lg)
            .frame(maxWidth: Layout.readable * 0.65)
            .background(DiffTheme.background, in: RoundedRectangle(cornerRadius: Radius.large, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.large, style: .continuous).strokeBorder(Palette.edge))
            .shadow(color: Palette.shadow.opacity(2), radius: Space.lg, y: Space.sm)
            .padding(Space.xl)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .onAppear {
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: "Both sides have text. Left arrow replaces the original, right arrow the changed text, Escape leaves both"])
        }
    }

    private func choice(_ title: String, _ key: String, _ side: DiffSide) -> some View {
        Button { state.resolvePending(side) } label: {
            HStack(spacing: Space.sm) {
                if side == .original { Text(key).foregroundStyle(Palette.subtle).accessibilityHidden(true) }
                Text(title)
                if side == .changed { Text(key).foregroundStyle(Palette.subtle).accessibilityHidden(true) }
            }
            .frame(maxWidth: .infinity)
        }
        .controlSize(.large)
        .help("\(title) with the pasted text (\(key))")
        .accessibilityLabel(title)
    }

    private func preview(_ lines: [String]) -> String {
        lines.prefix(Self.previewLines).map { String($0.prefix(200)) }.joined(separator: "\n") + (lines.count > Self.previewLines ? "…" : "")
    }
}
