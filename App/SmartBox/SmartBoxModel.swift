import SwiftUI
import AppKit
import Observation
import BitlatheCore
import BitlatheUI

/// State behind the Smart Box: the text in the box, what it was recognised as, the ranked actions, and the tool
/// session that runs the chosen action. Accepting a result (copy, replace, open) teaches the ranking.
@MainActor
@Observable
final class SmartBoxModel {
    /// What the window shows. `waiting` is the short, calm moment while someone is still typing: the field is up, and
    /// nothing is claimed about the text yet.
    enum Screen: Equatable { case home, waiting, answer, unsure }

    /// The answer on screen. It changes only when the next one has something to show, so switching between answers
    /// never passes through an empty pane.
    struct Shown {
        let action: SmartBox.Action
        let session: ToolSession?
        let chain: ToolSession?
        var result: ToolSession? { chain ?? session }
    }

    /// The box. Every change re-analyses; typing waits a little longer than pasting.
    var text = "" {
        didSet {
            guard text != oldValue else { return }
            textChanged(from: oldValue)
        }
    }
    private(set) var analysis: SmartBox.Analysis?
    private(set) var selected = 0
    /// The person picked an action themselves, so a later re-analysis keeps it rather than jumping back to the top.
    private(set) var userChose = false
    /// Runs the chosen action (the first step of a chain).
    private(set) var session: ToolSession?
    /// Second step of a chained action; its input is the first step's output.
    private(set) var chainSession: ToolSession?
    private(set) var shown: Shown?
    private(set) var learned: SmartBox.Learned = [:]
    private(set) var recent: [HistoryEntry] = []
    /// Text before the last Replace, for Undo.
    private(set) var replacedFrom: String?
    private var replacedText: String?

    // MARK: State of the screen

    /// True while the on-device model is being asked which tool a request in words means.
    private(set) var isAskingModel = false
    /// The model is quick, as a rule: for a moment the choices hold back, so they are not shown only to be replaced.
    private(set) var holdsChoices = false
    /// What the model thinks unrecognised text is ("Server log"). A guess, and shown as one.
    private(set) var modelLabel: String?
    /// The highlighted row on the "not sure" screen.
    private(set) var highlighted = 0
    /// The person said the guess was wrong, so the choices show even though there is an answer.
    private(set) var isReconsidering = false
    /// The person is working on the source, so it is shown in full. Pasting folds it away again.
    private(set) var isEditingSource = false
    /// The text was typed into an empty box rather than pasted: it stays in view above its answer as it grows.
    private(set) var isTyped = false
    /// The filter under a JSON result is open.
    var showsFilter = false
    /// What was just copied, for the tick on the button that did it. -1 is the whole answer, otherwise a row.
    private(set) var copiedRow: Int?
    static let wholeAnswer = -1

    /// Replaces the editor's text as one step that ⌘Z can undo. Set by the view while there is an editor.
    @ObservationIgnored var replaceInEditor: ((String) -> Bool)?

    weak var app: AppModel?
    @ObservationIgnored private var analyseTask: Task<Void, Never>?
    @ObservationIgnored private var adviseTask: Task<Void, Never>?
    @ObservationIgnored private var revealTask: Task<Void, Never>?
    @ObservationIgnored private var copiedTask: Task<Void, Never>?
    /// The text `analysis` is about. Behind `text` while a change is being looked at.
    @ObservationIgnored private var analysedText = ""
    /// Runs each session had finished when it was given its latest input: a result is current once there are more.
    @ObservationIgnored private var awaited: [ObjectIdentifier: Int] = [:]
    /// ⌘↩ pressed before the answer to the latest text was in: done as soon as it is.
    @ObservationIgnored private var pending: Accept?
    @ObservationIgnored private var arrivesByPaste = false
    @ObservationIgnored private var modelIsReady = false
    @ObservationIgnored private var movedHighlight = false
    /// The model's own pick is showing as the answer.
    private var showsModelPick = false

    private enum Accept { case copy, replace, open }

    var current: SmartBox.Action? {
        guard let a = analysis, a.actions.indices.contains(selected) else { return nil }
        return a.actions[selected]
    }

    var screen: Screen {
        if isEmpty { return .home }
        guard let analysis else { return .waiting }
        if isReconsidering || (analysis.certainty == .unsure && !userChose && !showsModelPick) { return .unsure }
        return shown == nil ? .waiting : .answer
    }

    /// Worth a quiet "Not right?": a guess of ours, or of the on-device model, that the person has not confirmed.
    var isGuess: Bool { !userChose && (showsModelPick || analysis?.certainty == .likely) }

    /// The answer is the source itself, tidied, and the source came in one piece: show the document once.
    var showsInPlace: Bool { !isTyped && shown?.action.formatsInPlace == true }

    /// The session whose output is the final result (the second step for chains).
    var resultSession: ToolSession? { chainSession ?? session }
    var resultText: String { resultSession.map { AnswerShape.copyText($0, wants: current?.answerFact) } ?? "" }
    private var resultImage: ToolPayload? {
        guard case .image(let data, let format)? = resultSession?.currentOutputPayload, format != .svg, error == nil else { return nil }
        return .image(data, format)
    }
    var canAccept: Bool { screen == .answer && error == nil && (!resultText.isEmpty || resultImage != nil) }
    /// Stops at the first visible character: this is asked on every redraw, and the box may hold megabytes.
    var isEmpty: Bool { !text.contains { !$0.isWhitespace } }
    var error: ToolError? { session?.error ?? chainSession?.error }

    init() {
        Task { await reloadMemory() }
        // Asking starts a process, so find out before it is needed: the "not sure" screen then knows from its first
        // frame whether to keep a place for the model's suggestion.
        Task { [weak self] in
            let ready = await ModelAdvisor.status() == .available
            self?.modelIsReady = ready
        }
    }

    // MARK: Text

    private func textChanged(from old: String) {
        if text != replacedText { replacedFrom = nil }
        pending = nil
        let pasted = arrivesByPaste
        arrivesByPaste = false
        let change = abs(text.utf8.count - old.utf8.count)
        let wasEmpty = !old.contains { !$0.isWhitespace }
        // Text that appears all at once in an empty box (a paste from the menu, a drop, undoing a clear) is a paste.
        let arrived = pasted || (wasEmpty && change > 4)
        if arrived {
            isTyped = false
            isEditingSource = false
        } else if change <= 4 {
            if wasEmpty { isTyped = true }
            isEditingSource = true
        }
        // Whatever this turns out to be, the model is ready by the time it is known. Without one this does nothing.
        if wasEmpty, !isEmpty, modelIsReady { ModelAdvisor.prewarm() }
        scheduleAnalysis(typing: !arrived && change <= 4)
    }

    /// Puts text in the box through the editor when there is one, so ⌘Z brings back what was there.
    private func setText(_ new: String) {
        guard new != text else { return }
        arrivesByPaste = true
        if replaceInEditor?(new) != true { text = new }
        arrivesByPaste = false
    }

    // MARK: Analysis

    private func scheduleAnalysis(typing: Bool = false) {
        analyseTask?.cancel()
        adviseTask?.cancel()
        let snapshot = text
        if isEmpty {
            reset()
            return
        }
        let tools = ToolRegistry.shared.tools
        let ignoring = Set(Settings.shared.detectionIgnoreList)
        let learned = self.learned
        analyseTask = Task { [weak self] in
            if typing { try? await Task.sleep(for: .milliseconds(60)) }
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .userInitiated) {
                SmartBox.analyse(snapshot, tools: tools, ignoring: ignoring, learned: learned)
            }.value
            guard !Task.isCancelled, let self, self.text == snapshot else { return }
            if typing, let pause = self.pause(before: result) {
                try? await Task.sleep(for: pause)
                guard !Task.isCancelled, self.text == snapshot else { return }
            }
            self.apply(result, of: snapshot)
        }
    }

    /// Half a request often looks like something else ("3" on the way to "3 uuid v7" is a number, "sha" is a word).
    /// While someone types, a change of mind waits for a pause; until then the screen keeps what it had.
    private func pause(before result: SmartBox.Analysis?) -> Duration? {
        guard let result, result.formatKey != analysis?.formatKey else { return nil }
        switch result.kind {
        case .command: return nil
        case .data: return .milliseconds(240)
        case .words: return screen == .unsure ? nil : .milliseconds(420)
        }
    }

    private func reset() {
        analysis = nil; analysedText = ""; selected = 0; userChose = false
        session = nil; chainSession = nil; shown = nil; awaited = [:]
        revealTask?.cancel()
        stopAsking(); modelLabel = nil; pending = nil
        isReconsidering = false; isEditingSource = false; isTyped = false; showsModelPick = false
        showsFilter = false; highlighted = 0; movedHighlight = false; copiedRow = nil
    }

    private func apply(_ result: SmartBox.Analysis?, of snapshot: String) {
        let previousKey = current?.key
        let previousFormat = analysis?.formatKey
        analysis = result
        analysedText = snapshot
        showsModelPick = false
        modelLabel = nil
        guard let result else { dropSessions(); return }
        if result.formatKey != previousFormat { userChose = false; isReconsidering = false; highlighted = 0; movedHighlight = false }
        highlighted = min(highlighted, max(0, result.actions.count - 1))
        if userChose, let key = previousKey, let i = result.actions.firstIndex(where: { $0.key == key }) {
            selected = i
        } else {
            selected = 0
        }
        if result.certainty == .unsure, !userChose {
            dropSessions()       // nothing is run, or remembered, on a guess
            pending = nil
            askModel(about: result)
        } else if !userChose, let query = overlookedRequest(in: snapshot, result) {
            dropSessions()       // the source stays up; an answer to something else would only have to be taken back
            askModelFirst(query, about: result)
        } else {
            stopAsking()
            runCurrent(keepSession: current?.key == previousKey)
        }
    }

    private func dropSessions() {
        session = nil; chainSession = nil; shown = nil; awaited = [:]
        revealTask?.cancel()
    }

    private var mayAskModel: Bool { modelIsReady && Settings.shared.useOnDeviceModel }

    private func stopAsking() { isAskingModel = false; holdsChoices = false }

    /// The person has started to use the choices on screen. From then on nothing of the model's changes them.
    private var isInUse: Bool { userChose || movedHighlight || isReconsidering }

    /// A request in words that the rules did not understand: the on-device model (when there is one, and the setting
    /// is on) names the tool. Its pick is checked and tried out of sight. If it works it becomes the answer, marked as a
    /// guess; if it only opens a tool, it is pointed out among the choices; otherwise nothing changes.
    /// Pasted text that nobody can put a name to gets a guess at what it is instead.
    private func askModel(about result: SmartBox.Analysis) {
        adviseTask?.cancel()
        stopAsking()
        let snapshot = text, tools = ToolRegistry.shared.tools
        guard mayAskModel else { return }
        let request = SmartBox.Advisor.query(for: snapshot, analysis: result, tools: tools)
        let identify = isTyped || request != nil ? nil : SmartBox.Advisor.identifyQuery(for: snapshot, analysis: result, tools: tools)
        guard request != nil || identify != nil else { return }
        isAskingModel = request != nil
        holdsChoices = isAskingModel
        adviseTask = Task { [weak self] in
            // One more moment, so a pause in the middle of a sentence does not set the model to work.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            if let request {
                let slow = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(1400))
                    guard !Task.isCancelled else { return }
                    withAnimation(Motion.animation(Motion.normal)) { self?.holdsChoices = false }
                }
                let pick = await Self.pick(for: request, in: snapshot, about: result, tools: tools, timeout: 6)
                slow.cancel()
                guard !Task.isCancelled, let self, self.text == snapshot else { return }
                withAnimation(Motion.animation(Motion.normal)) {
                    self.stopAsking()
                    if let pick { self.show(pick, about: result) }
                }
            } else if let identify, let reply = await ModelAdvisor.ask(identify), !Task.isCancelled, let self, self.text == snapshot,
                      let label = SmartBox.Advisor.identification(fromReply: reply, query: identify), self.screen == .unsure, !self.isReconsidering {
                withAnimation(Motion.animation(Motion.normal)) { self.modelLabel = label }
            }
        }
    }

    /// The model's pick for a request, if it has one and the tool really does something with it.
    private static func pick(for query: SmartBox.Advisor.Query, in snapshot: String, about result: SmartBox.Analysis, tools: [AnyTool], timeout: TimeInterval) async -> SmartBox.Action? {
        let deadline = Date().addingTimeInterval(timeout)
        return await SmartBox.Advisor.pick(for: query, in: snapshot, analysis: result, tools: tools) { query in
            let left = deadline.timeIntervalSinceNow
            return left > 0.2 ? await ModelAdvisor.ask(query, timeout: left) : nil
        }
    }

    /// Data with a request beside it that the rules passed over (they saw the JSON, not "my cluster wants yaml").
    private func overlookedRequest(in snapshot: String, _ result: SmartBox.Analysis) -> SmartBox.Advisor.Query? {
        guard mayAskModel, result.kind == .data else { return nil }
        return SmartBox.Advisor.query(for: snapshot, analysis: result, tools: ToolRegistry.shared.tools)
    }

    /// Asks before answering. No reply in time, or no better idea, and the rules' own answer is shown.
    private func askModelFirst(_ query: SmartBox.Advisor.Query, about result: SmartBox.Analysis) {
        adviseTask?.cancel()
        stopAsking()
        let snapshot = text
        adviseTask = Task { [weak self] in
            let pick = await Self.pick(for: query, in: snapshot, about: result, tools: ToolRegistry.shared.tools, timeout: 2.5)
            guard !Task.isCancelled, let self, self.text == snapshot, !self.userChose else { return }
            withAnimation(Motion.animation(Motion.normal)) {
                if pick.map({ self.show($0, about: result) }) != true { self.runCurrent(keepSession: false) }
            }
        }
    }

    /// False when the pick changes nothing.
    @discardableResult
    private func show(_ pick: SmartBox.Action, about result: SmartBox.Analysis) -> Bool {
        guard var a = analysis, a.formatKey == result.formatKey, !isInUse else { return false }
        // The rules had the same idea about data they are sure of: then it is their answer, not a guess.
        if a.kind == .data, let first = a.actions.first, first.tool.id == pick.tool.id, pick.options.allSatisfy({ first.options[$0.key] == $0.value }) { return false }
        if pick.opensTool {
            // Nothing that can be read already moves: the tool is pointed out where it is, or joins at the end.
            if a.kind == .data { return false }
            if !a.actions.contains(where: { $0.tool.id == pick.tool.id }) { a.actions = a.actions.prefix(SmartMetrics.maxActionsWithShortcuts - 1) + [pick] }
            analysis = a
            highlighted = a.actions.firstIndex { $0.tool.id == pick.tool.id } ?? 0
            modelLabel = pick.title
            return true
        }
        var pick = pick
        pick.learned = learned[a.formatKey]?[pick.key] ?? 0
        a.actions.removeAll { $0.key == pick.key }
        a.actions.insert(pick, at: 0)
        analysis = a
        selected = 0
        highlighted = 0
        showsModelPick = true
        runCurrent(keepSession: false)
        return true
    }

    func choose(_ index: Int) {
        guard let a = analysis, a.actions.indices.contains(index) else { return }
        let onChoices = screen == .unsure
        // Return, pressed while the choices are not on screen yet, is not a choice.
        if onChoices, holdsChoices { return }
        guard index != selected || onChoices else { return }
        adviseTask?.cancel()
        stopAsking()
        selected = index
        userChose = true
        isReconsidering = false
        // From the choices, one key is enough: a tool that needs its own screen opens at once.
        if onChoices, a.actions[index].opensTool { runCurrent(keepSession: false); openTool(); return }
        if session != nil, shown?.action.key == a.actions[index].key { return }
        runCurrent(keepSession: false)
    }

    func moveHighlight(_ step: Int) {
        guard let count = analysis?.actions.prefix(SmartMetrics.maxActionsWithShortcuts).count, count > 0 else { return }
        movedHighlight = true
        holdsChoices = false
        highlighted = min(max(highlighted + step, 0), count - 1)
    }

    func highlight(_ index: Int) { highlighted = index }

    /// "Not right?": back to the choices for this text.
    func reconsider() {
        highlighted = 0
        movedHighlight = true
        isReconsidering = true
    }

    private func runCurrent(keepSession: Bool) {
        guard let action = current else { dropSessions(); return }
        if action.opensTool {
            dropSessions()
            shown = Shown(action: action, session: nil, chain: nil)
            return
        }
        let input = action.inputOverride ?? text
        if keepSession, let s = session, s.tool.id == action.tool.id {
            // Different data (a paste over the old text, not an edit to it): a filter written for the old data
            // would silently hide the new one, so it goes.
            let filtered = [s, chainSession].compactMap { $0 }.filter { !$0.option("query").stringValue.isEmpty }
            if !filtered.isEmpty, abs(input.count - s.inputText.count) > max(16, s.inputText.count / 5) {
                filtered.forEach { $0.setOption("query", .string("")) }
            }
            feed(s, input)              // same action, new text: the session debounces and re-runs
        } else {
            let s = ToolSession(tool: action.tool, input: input, options: action.options)
            if let second = action.secondaryInput { s.secondaryText = second }
            session = s
            awaited = [:]
            follow(s)
        }
        if let step = action.then, let first = session {
            if chainSession?.tool.id != step.tool.id { startChain(step, input: first.outputText) } else { feed(chainSession, first.outputText) }
        } else {
            chainSession = nil
        }
        settle()
        // A slow tool: after a moment the screen moves on and says it is working.
        revealTask?.cancel()
        revealTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            self?.settle(evenIfRunning: true)
        }
    }

    private func feed(_ s: ToolSession?, _ input: String) {
        guard let s, s.inputText != input else { return }
        awaited[ObjectIdentifier(s)] = s.runCount
        s.inputText = input
    }

    private func startChain(_ step: SmartBox.Step, input: String) {
        let s = ToolSession(tool: step.tool, input: input, options: step.options)
        s.recordsHistory = false
        chainSession = s
        follow(s)
    }

    /// Follows a step's output: feeds a chain's second step, offers a chain when the output is itself data, and puts
    /// the answer on screen once it is whole.
    private func follow(_ s: ToolSession) {
        withObservationTracking { _ = s.output; _ = s.error; _ = s.runCount } onChange: { [weak self, weak s] in
            Task { @MainActor in
                guard let self, let s, self.session === s || self.chainSession === s else { return }
                if self.session === s { self.firstStepChanged(s) }
                self.settle()
                self.follow(s)
            }
        }
    }

    private func hasFinished(_ s: ToolSession) -> Bool { s.runCount > (awaited[ObjectIdentifier(s)] ?? 0) }

    /// The result on hand answers the text in the box.
    private var isCurrent: Bool {
        guard analysedText == text, let session, hasFinished(session) else { return false }
        return session.error != nil || chainSession.map(hasFinished) ?? true
    }

    private func settle(evenIfRunning: Bool = false) {
        guard let action = current, let session, evenIfRunning || isCurrent else { return }
        if shown?.session !== session || shown?.chain !== chainSession || shown?.action.key != action.key {
            withAnimation(Motion.animation()) { shown = Shown(action: action, session: session, chain: chainSession) }
        }
        if isCurrent, let waiting = pending {
            pending = nil
            perform(waiting)
        }
    }

    private func firstStepChanged(_ s: ToolSession) {
        guard let action = current, var a = analysis, hasFinished(s) else { return }
        if action.then != nil {
            feed(chainSession, s.outputText)
            return
        }
        // Base64 that hides JSON and the like: put "decode → format" first unless the person prefers otherwise.
        guard !userChose, !showsModelPick, selected == 0,
              var chain = SmartBox.chain(after: action, output: s.outputText, tools: ToolRegistry.shared.tools),
              !a.actions.contains(where: { $0.key == chain.key }) else { return }
        let counts = learned[a.formatKey] ?? [:]
        chain.learned = counts[chain.key] ?? 0
        guard chain.learned >= (counts[action.key] ?? 0) else {
            a.actions.insert(chain, at: 1)
            analysis = a
            return
        }
        a.actions.insert(chain, at: 0)
        analysis = a
        selected = 0
        if let step = chain.then { startChain(step, input: s.outputText) }
    }

    // MARK: Accepting a result

    /// Copies the answer. Pressed before the answer to the latest text is in, it waits for that one, so a quick
    /// ⌘↩ never copies the result of half a request.
    func copy() { accept(.copy) }

    /// Makes the answer the new text in the box.
    func replace() { accept(.replace) }

    func openTool() {
        // Opening does not need the result, only for the choice to be about this text.
        if analysedText == text { perform(.open) } else { accept(.open) }
    }

    private func accept(_ what: Accept) {
        guard !isEmpty else { return }
        if isCurrent || (analysedText == text && session == nil) { perform(what) } else { pending = what }
    }

    private func perform(_ what: Accept) {
        switch what {
        case .copy:
            guard canAccept else { return }
            if let image = resultImage { Clipboard.copy(image, toast: nil) } else { Clipboard.copy(resultText, toast: nil) }
            markCopied(Self.wholeAnswer)
            learn()
        case .replace:
            guard canAccept, !resultText.isEmpty else { return }
            learn()
            let previous = text, result = resultText
            userChose = false
            replacedText = result
            setText(result)
            replacedFrom = previous
            ToastCenter.shared.show("The result is now the text. ⌘Z undoes it", symbol: "arrow.uturn.backward")
        case .open: openCurrent()
        }
    }

    /// One value out of several.
    func copyValue(_ value: String) {
        Clipboard.copy(value, toast: nil)
        learn()
    }

    private func markCopied(_ row: Int) {
        copiedRow = row
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: "Copied"])
        copiedTask?.cancel()
        copiedTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            self?.copiedRow = nil
        }
    }

    func undoReplace() {
        guard let previous = replacedFrom else { return }
        replacedFrom = nil
        setText(previous)
    }

    private func openCurrent() {
        guard let action = current, let app else { return }
        learn()
        if let step = action.then, let first = session {
            app.open(toolID: step.tool.id, input: first.outputText, options: step.options)
            return
        }
        app.open(toolID: action.tool.id, input: action.inputOverride ?? (action.opensTool ? nil : text), secondary: action.secondaryInput,
                 options: action.options)
    }

    func clear() {
        setText("")
        Task { await refreshRecent() }
    }

    func paste(_ s: String) {
        userChose = false
        isReconsidering = false
        setText(s)
    }

    /// Shows the source in full, to read or change it, or folds it away again.
    func toggleSource() {
        guard screen != .home else { return }
        if shown?.action.formatsInPlace == true { isTyped = false }
        isEditingSource.toggle()
    }

    func editSource() { if !isEmpty { isEditingSource = true } }

    /// Counts the accepted action for this kind of data, so it ranks higher next time.
    private func learn() {
        guard let a = analysis, let action = current, a.kind != .words || !action.opensTool else { return }
        learned[a.formatKey, default: [:]][action.key, default: 0] += 1
        let format = a.formatKey, key = action.key
        Task {
            try? await DataStore.shared.recordChoice(format: format, action: key)
            await refreshRecent()
        }
    }

    // MARK: Memory

    func reloadMemory() async {
        let loaded = (try? await DataStore.shared.choices()) ?? [:]
        let changed = loaded != learned
        learned = loaded
        // Text that arrived before the memory loaded (launch, Quick Panel hand-off) is re-ranked with it.
        if changed, !isEmpty { scheduleAnalysis() }
        await refreshRecent()
    }

    func refreshRecent() async {
        recent = (try? await DataStore.shared.latestInputs(limit: 4)) ?? []
    }

    func forgetLearning() async {
        try? await DataStore.shared.clearChoices()
        learned = [:]
        scheduleAnalysis()
    }

    /// The most common choice for the formats used most, for "Your usual" on the empty screen.
    var usual: [String] {
        let tools = Dictionary(ToolRegistry.shared.tools.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return learned
            .compactMap { format, actions -> (String, String, Int)? in
                guard !format.hasPrefix("command"), format != "words", let top = actions.max(by: { $0.value < $1.value }),
                      let formatTool = tools[format] else { return nil }
                let line: String
                if let action = SmartBox.action(fromKey: top.key, tools: tools) {
                    // Same tool, other mode: "JSON Formatter · Minify". Another tool: "JSON Formatter → YAML ⇄ JSON".
                    line = action.tool.id == format
                        ? [action.title, action.detail].compactMap { $0 }.joined(separator: " · ")
                        : "\(formatTool.name) → \(action.title)"
                } else if top.key.contains(">"), let next = top.key.split(separator: ">").last.flatMap({ tools[String($0)] }) {
                    line = "\(formatTool.name) → \(next.name)"
                } else {
                    line = formatTool.name
                }
                return (format, line, top.value)
            }
            // Ties by name: dictionary order changes between launches, and the line must not shuffle.
            .sorted { $0.2 != $1.2 ? $0.2 > $1.2 : $0.1 < $1.1 }
            .prefix(3)
            .map(\.1)
    }

    var inputLanguage: CodeLanguage {
        guard let a = analysis, a.kind == .data, let tool = a.actions.first?.tool else { return .plain }
        return tool.io.inputLanguage
    }
}

// MARK: - Focus plumbing (menu commands act on the Smart Box when it is in front)

struct SmartBoxFocusKey: FocusedValueKey { typealias Value = SmartBoxModel }

extension FocusedValues {
    var smartBox: SmartBoxModel? {
        get { self[SmartBoxFocusKey.self] }
        set { self[SmartBoxFocusKey.self] = newValue }
    }
}
