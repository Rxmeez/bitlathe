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
    /// `completing`: half a request, and ways to finish it.
    enum Screen: Equatable { case home, waiting, completing, answer, unsure }

    /// The answer on screen. It changes only when the next one has something to show, so switching between answers
    /// never passes through an empty pane.
    struct Shown {
        let action: SmartBox.Action
        let session: ToolSession?
        let chain: ToolSession?
        var result: ToolSession? { chain ?? session }
        @MainActor var error: ToolError? { SmartBoxModel.mistake(in: session) ?? SmartBoxModel.mistake(in: chain) }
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
    // MARK: State of the screen

    /// True while the on-device model is being asked which tool a request in words means.
    private(set) var isAskingModel = false
    /// What the model thinks unrecognised text is ("Server log"). A guess, and shown as one.
    private(set) var modelLabel: String?
    /// The highlighted row on the "not sure" screen.
    private(set) var highlighted = 0
    /// The person said the guess was wrong, so the choices show even though there is an answer.
    private(set) var isReconsidering = false
    /// The person is working on the source, so it is shown in full. Pasting folds it away again.
    private(set) var isEditingSource = false
    /// The formatted text was clicked into and changed. From then on it is the text in the box, and stays as it is
    /// written: nothing is formatted under the caret.
    private(set) var isEditedInPlace = false
    /// The text was typed into an empty box rather than pasted: it stays in view above its answer as it grows.
    private(set) var isTyped = false
    /// Ways to finish the request being typed.
    private(set) var completions: [SmartBox.Completion] = []
    /// The completion the arrow keys are on. Nil until they are used: Return must not pick what nobody pointed at.
    private(set) var completionAt: Int?
    /// What would close the JSON or XML being typed ("}]"). While there is something to close, it is unfinished and not wrong.
    private(set) var stillToClose: String?
    /// Someone was typing a moment ago. What is wrong with the text now may be mended by the next key.
    private(set) var isTypingNow = false
    /// The answer to this text is a document long or wide enough to want the whole window. Decided once for a text, so
    /// going from one answer to another, filtering, or mending it never moves the title sideways.
    private var wantsWindow: Bool?
    var needsWindow: Bool { wantsWindow ?? false }
    /// Text just arrived whole in an empty box, and its answer is a moment away.
    private var isLanding = false
    /// The filter under a JSON result is open.
    var showsFilter = false
    /// What was just copied, for the tick on the button that did it. -1 is the whole answer, otherwise a row.
    private(set) var copiedRow: Int?
    static let wholeAnswer = -1

    /// Replaces the editor's text as one step that ⌘Z can undo. Set by the view while there is an editor.
    @ObservationIgnored var replaceInEditor: ((String) -> Bool)?
    /// The formatted document on screen, when it can be edited where it stands.
    @ObservationIgnored let document = EditorController()
    /// Whose closures these are.
    @ObservationIgnored weak var editorOnScreen: EditorController?
    /// The editor is undoing or redoing the change it is reporting.
    @ObservationIgnored var isUndoing: (() -> Bool)?

    weak var app: AppModel?
    @ObservationIgnored private var analyseTask: Task<Void, Never>?
    @ObservationIgnored private var adviseTask: Task<Void, Never>?
    @ObservationIgnored private var revealTask: Task<Void, Never>?
    @ObservationIgnored private var copiedTask: Task<Void, Never>?
    @ObservationIgnored private var restTask: Task<Void, Never>?
    @ObservationIgnored private var landTask: Task<Void, Never>?
    /// The options and the second step the running sessions were started with, to tell whether they still fit.
    @ObservationIgnored private var given: (options: OptionValues, then: SmartBox.Step?) = ([:], nil)
    /// Answers whose text was cleared or replaced. Undoing that brings back the very answer, not new random values.
    @ObservationIgnored private var kept: [Kept] = []
    /// The text `analysis` is about. Behind `text` while a change is being looked at.
    @ObservationIgnored private var analysedText = ""
    /// Runs each session had finished when it was given its latest input: a result is current once there are more.
    @ObservationIgnored private var awaited: [ObjectIdentifier: Int] = [:]
    /// ⌘↩ pressed before the answer to the latest text was in: done as soon as it is.
    @ObservationIgnored private var pending: Accept?
    @ObservationIgnored private var arrivesByPaste = false
    /// The caret and the scroll position of the document when someone began to write in it.
    @ObservationIgnored private var leftAt: (selection: [NSRange], top: CGFloat)?
    /// The text is changing only because the formatted document takes the place of what was pasted.
    @ObservationIgnored private var isAdopting = false
    @ObservationIgnored private var modelIsReady = false
    @ObservationIgnored private var movedHighlight = false
    /// The model's own pick is showing as the answer.
    private var showsModelPick = false

    private enum Accept { case copy, replace, open }

    private struct Kept {
        let text: String, analysis: SmartBox.Analysis?, selected: Int, userChose: Bool, showsModelPick: Bool, isTyped: Bool
        let session: ToolSession?, chain: ToolSession?, shown: Shown, given: (options: OptionValues, then: SmartBox.Step?)
    }

    var current: SmartBox.Action? {
        guard let a = analysis, a.actions.indices.contains(selected) else { return nil }
        return a.actions[selected]
    }

    var screen: Screen {
        if isEmpty { return .home }
        // What was pasted lies in the field for the blink it takes to know it, and the answer comes straight from there.
        if isLanding, shown == nil, analysis?.kind != .words { return .home }
        guard let analysis else { return .waiting }
        if stillToClose != nil { return .waiting }
        if isReconsidering { return .unsure }
        if analysis.certainty == .unsure, !userChose, !showsModelPick { return completions.isEmpty ? .unsure : .completing }
        return shown == nil ? .waiting : .answer
    }

    /// Worth a quiet "Not right?": a guess of ours, or of the on-device model, that the person has not confirmed.
    var isGuess: Bool { !userChose && (showsModelPick || analysis?.certainty == .likely) }

    /// The answer is the source itself, tidied, and the source came in one piece: show the document once.
    var showsInPlace: Bool { !isTyped && shown?.action.formatsInPlace == true }

    /// The session whose output is the final result (the second step for chains).
    var resultSession: ToolSession? { chainSession ?? session }
    var resultText: String { resultSession.map { AnswerShape.copyText($0, wants: current?.answerFact) } ?? "" }
    /// Only a part of the document shows.
    var isFiltering: Bool { shown?.result?.option("query").stringValue.isEmpty == false }
    /// The text in the box fills the body as it is, in place of the document made from it.
    var showsText: Bool { showsInPlace && (isEditingSource && !(isEditedInPlace && isFiltering) || mistake != nil) }
    /// What shows is what someone is writing, and that is what Copy copies.
    var showsEdited: Bool { isEditedInPlace && showsText }
    /// The formatted document can be typed into: all of it is there, and it belongs to the text in the box.
    var canEditInPlace: Bool {
        guard screen == .answer, showsInPlace, !showsText, !isFiltering, isCurrent, let result = shown?.result, result.error == nil, result.selectedFacet == nil,
              case .text(let text)? = result.output?.payload else { return false }
        return !text.isEmpty
    }
    private var resultImage: ToolPayload? {
        guard case .image(let data, let format)? = resultSession?.currentOutputPayload, format != .svg, error == nil else { return nil }
        return .image(data, format)
    }
    var canAccept: Bool { screen == .answer && (showsEdited || error == nil && (!resultText.isEmpty || resultImage != nil)) }
    /// Stops at the first visible character: this is asked on every redraw, and the box may hold megabytes.
    var isEmpty: Bool { !text.contains { !$0.isWhitespace } }
    var error: ToolError? { Self.mistake(in: session) ?? Self.mistake(in: chainSession) }
    /// What is wrong with the text. A filter that is not finished yet is the filter line's own business, and the last
    /// result stays up while it is written.
    static func mistake(in session: ToolSession?) -> ToolError? { session?.error.flatMap { $0.option == "query" ? nil : $0 } }
    /// The error on screen, once it is worth showing: not while the text is still being typed.
    var mistake: ToolError? { isTypingNow ? nil : shown?.error }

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
        pending = nil
        copiedRow = nil
        let pasted = arrivesByPaste
        arrivesByPaste = false
        if isAdopting { return }
        let change = abs(text.utf8.count - old.utf8.count)
        let wasEmpty = !old.contains { !$0.isWhitespace }
        if change > 4 || isEmpty { keep(old) }
        if isUndoing?() == true, restore() { return }
        // Text that appears all at once in an empty box (a paste from the menu, a drop, undoing a clear) is a paste.
        let arrived = pasted || (wasEmpty && change > 4)
        if arrived {
            wantsWindow = nil
            isTyped = false
            isEditingSource = false
            isEditedInPlace = false
        } else if change <= 4 {
            if wasEmpty { isTyped = true }
            isEditingSource = true
            // Going on typing is a new request, no longer the old one looked at again.
            if analysis?.kind == .words { isReconsidering = false }
        }
        noteTyping(!arrived && change <= 4)
        if arrived, wasEmpty, !isEmpty { land() }
        // Whatever this turns out to be, the model is ready by the time it is known. Without one this does nothing.
        if wasEmpty, !isEmpty, modelIsReady { ModelAdvisor.prewarm() }
        scheduleAnalysis(typing: !arrived && change <= 4)
    }

    private func land() {
        landTask?.cancel()
        isLanding = true
        landTask = Task { [weak self] in
            try? await Task.sleep(for: SmartMetrics.landingTime)
            guard !Task.isCancelled else { return }
            self?.isLanding = false
        }
    }

    private func noteTyping(_ typing: Bool) {
        restTask?.cancel()
        isTypingNow = typing && !isEmpty
        guard isTypingNow else { return }
        restTask = Task { [weak self] in
            try? await Task.sleep(for: SmartMetrics.typingPause)
            guard !Task.isCancelled else { return }
            withAnimation(Motion.animation(Motion.normal)) { self?.isTypingNow = false }
        }
    }

    /// Remembers the answer to a text that is about to go.
    private func keep(_ old: String) {
        guard let shown, analysedText == old, error == nil, stillToClose == nil, old.utf8.count < 1_000_000,
              session.map(hasFinished) ?? true, chainSession.map(hasFinished) ?? true else { return }
        kept.removeAll { $0.text == old }
        kept.append(Kept(text: old, analysis: analysis, selected: selected, userChose: userChose, showsModelPick: showsModelPick, isTyped: isTyped,
                         session: session, chain: chainSession, shown: shown, given: given))
        if kept.count > 4 { kept.removeFirst() }
    }

    /// Puts a remembered answer back. False when there is none for the text in the box.
    private func restore() -> Bool {
        guard let old = kept.last(where: { $0.text == text }) else { return false }
        // Back from changes made in the document: it shows where it was left.
        let place = isEditedInPlace ? leftAt : nil
        defer { document.startsAt = place }
        analyseTask?.cancel(); adviseTask?.cancel(); revealTask?.cancel()
        reset()
        analysis = old.analysis; analysedText = text; selected = old.selected; userChose = old.userChose
        showsModelPick = old.showsModelPick; isTyped = old.isTyped; isEditingSource = old.isTyped
        session = old.session; chainSession = old.chain; given = old.given
        shown = old.shown
        wantsWindow = (old.chain ?? old.session).map { AnswerColumn.wantsWindow($0, source: text) }
        return true
    }

    /// The formatted document becomes the text in the box, and the editor takes its place with the caret where it was. The
    /// next key does the rest. Undoing goes back to the text as it was pasted, and so to its document.
    func editInPlace() -> Bool {
        guard canEditInPlace, let editor = editorOnScreen, let formatted = shown?.result?.outputText else { return false }
        let isPlaced = document.isFocused
        let caret = isPlaced ? document.selectedRanges : [NSRange(location: (formatted as NSString).length, length: 0)]
        let top = document.scrollTop
        leftAt = isPlaced ? (caret, top) : nil
        keep(text)
        if formatted != text {
            isAdopting = true
            let isDone = replaceInEditor?(formatted) == true
            isAdopting = false
            guard isDone else { return false }
        }
        isEditedInPlace = true
        isEditingSource = true
        editor.scrollTop = top
        editor.setSelectedRanges(caret)
        editor.focus()
        // The first key scrolls to its caret, by a guess while the text is still being laid out. It was in sight already.
        if isPlaced { DispatchQueue.main.async { editor.scrollTop = top } }
        return true
    }

    /// The way past a mistake that the tool offers ("Repair").
    func apply(_ fix: ToolError.Fix) {
        isEditedInPlace = false
        isEditingSource = false
        shown?.session?.setOption(fix.option, fix.value)
    }

    /// Puts text in the box through the editor when there is one, so ⌘Z brings back what was there.
    /// `typed`: it completes what someone is typing, so it stays a line being typed.
    private func setText(_ new: String, typed: Bool = false) {
        guard new != text else { return }
        arrivesByPaste = true
        defer { if typed { isTyped = true; isEditingSource = true } }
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
        let isTyped = self.isTyped
        analyseTask = Task { [weak self] in
            if typing { try? await Task.sleep(for: .milliseconds(60)) }
            guard !Task.isCancelled else { return }
            let (result, unfinished, completions) = await Task.detached(priority: .userInitiated) {
                let result = SmartBox.analyse(snapshot, tools: tools, ignoring: ignoring, learned: learned)
                // Only for what is typed. A paste is whole, so something missing from it is a mistake.
                guard isTyped, result?.kind != .command else { return (result, String?.none, [SmartBox.Completion]()) }
                return (result, SmartBox.stillToClose(snapshot), result?.kind == .words ? SmartBox.completions(for: snapshot, tools: tools) : [])
            }.value
            guard !Task.isCancelled, let self, self.text == snapshot else { return }
            if typing, unfinished == nil, let pause = self.pause(before: result, hasCompletions: !completions.isEmpty) {
                // The list on screen finishes a request that is no longer the one being typed.
                if self.screen == .completing { self.completions = []; self.analysis = nil }
                try? await Task.sleep(for: pause)
                guard !Task.isCancelled, self.text == snapshot else { return }
            }
            self.apply(result, of: snapshot, unfinished: unfinished, completions: completions)
        }
    }

    /// Half a request often looks like something else ("3" on the way to "3 uuid v7" is a number, "sha" is a word).
    /// While someone types, a change of mind waits for a pause; until then the screen keeps what it had.
    private func pause(before result: SmartBox.Analysis?, hasCompletions: Bool) -> Duration? {
        if hasCompletions, screen != .answer { return nil }     // a list to choose from claims nothing
        guard let result, result.formatKey != analysis?.formatKey || screen == .completing else { return nil }
        switch result.kind {
        case .command: return nil
        case .data: return .milliseconds(240)
        case .words: return screen == .unsure ? nil : .milliseconds(420)
        }
    }

    private func reset() {
        analysis = nil; analysedText = ""; selected = 0; userChose = false
        completions = []; completionAt = nil; stillToClose = nil
        session = nil; chainSession = nil; shown = nil; awaited = [:]
        revealTask?.cancel()
        isAskingModel = false; modelLabel = nil; pending = nil
        isReconsidering = false; isEditingSource = false; isEditedInPlace = false; isTyped = false; showsModelPick = false
        showsFilter = false; highlighted = 0; movedHighlight = false; copiedRow = nil
        restTask?.cancel(); isTypingNow = false
        landTask?.cancel(); isLanding = false
        wantsWindow = nil; document.startsAt = nil
    }

    private func apply(_ result: SmartBox.Analysis?, of snapshot: String, unfinished: String?, completions: [SmartBox.Completion]) {
        if isEditedInPlace, goOnEditing(result, of: snapshot) { return }
        isEditedInPlace = false
        let previousKey = current?.key
        let previousFormat = analysis?.formatKey
        analysis = result
        analysedText = snapshot
        showsModelPick = false
        modelLabel = nil
        stillToClose = unfinished
        if completions.map(\.text) != self.completions.map(\.text) { completionAt = nil }
        self.completions = completions
        guard let result else { dropSessions(); return }
        if result.formatKey != previousFormat { userChose = false; isReconsidering = false; highlighted = 0; movedHighlight = false }
        highlighted = min(highlighted, max(0, result.actions.count - 1))
        if userChose, let key = previousKey, let i = result.actions.firstIndex(where: { $0.key == key }) {
            selected = i
        } else {
            selected = 0
        }
        if unfinished != nil {
            dropSessions()       // half a document has no answer yet, and no mistake either
            isAskingModel = false
        } else if result.certainty == .unsure, !userChose {
            dropSessions()       // nothing is run, or remembered, on a guess
            pending = nil
            if completions.isEmpty { askModel(about: result) } else { isAskingModel = false }
        } else if !userChose, let query = overlookedRequest(in: snapshot, result) {
            dropSessions()       // the source stays up; an answer to something else would only have to be taken back
            askModelFirst(query, about: result)
        } else {
            isAskingModel = false
            runCurrent(keepSession: current?.key == previousKey)
        }
    }

    /// Someone is at work in a document. It stays what it was, with the same things to do with it, however broken it is for
    /// the moment; only a request written under it ("to yaml") makes it something else.
    private func goOnEditing(_ result: SmartBox.Analysis?, of snapshot: String) -> Bool {
        guard var a = analysis, let action = current, result?.kind != .command else { return false }
        analysedText = snapshot
        isAskingModel = false
        // The document was mended, or read as JSON5. What came out of that is plain JSON, and new mistakes in it are to be
        // shown, not mended behind someone's back.
        let read = session?.option("inputMode").stringValue ?? ""
        if !read.isEmpty, read != "json" {
            guard let result, let i = result.actions.firstIndex(where: { $0.tool.id == action.tool.id && $0.formatsInPlace && $0.options["inputMode"] == nil }) else { return false }
            analysis = result
            selected = i
            userChose = true
            runCurrent(keepSession: false)
            return true
        }
        if let result { a.isSensitive = result.isSensitive }
        analysis = a
        runCurrent(keepSession: true)
        return true
    }

    private func dropSessions() {
        session = nil; chainSession = nil; shown = nil; awaited = [:]
        revealTask?.cancel()
    }

    private var mayAskModel: Bool { modelIsReady && Settings.shared.useOnDeviceModel }

    /// A request in words that the rules did not understand: the on-device model (when there is one, and the setting
    /// is on) names the tool. Its pick is checked. If it can run, it becomes the answer, marked as a guess; if it only
    /// opens a tool, it takes the place kept for it at the top of the choices.
    /// Pasted text that is no request, or for which the model has no tool, gets a guess at what it is instead.
    private func askModel(about result: SmartBox.Analysis) {
        adviseTask?.cancel()
        isAskingModel = false
        let snapshot = text, tools = ToolRegistry.shared.tools
        guard mayAskModel else { return }
        let request = SmartBox.Advisor.query(for: snapshot, analysis: result, tools: tools)
        let identify = isTyped ? nil : SmartBox.Advisor.identifyQuery(for: snapshot, analysis: result, tools: tools)
        guard request != nil || identify != nil else { return }
        isAskingModel = request != nil
        adviseTask = Task { [weak self] in
            // One more moment, so a pause in the middle of a sentence does not set the model to work.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            if let request {
                let reply = await ModelAdvisor.ask(request)
                guard !Task.isCancelled, let self, self.text == snapshot else { return }
                let done = withAnimation(Motion.animation(Motion.normal)) { self.modelReplied(reply, to: request, about: result) }
                if done { return }
            }
            guard let identify, let reply = await ModelAdvisor.ask(identify), !Task.isCancelled, let self, self.text == snapshot,
                  let guess = SmartBox.Advisor.identification(fromReply: reply, query: identify, tools: tools) else { return }
            withAnimation(Motion.animation(Motion.normal)) { self.modelIdentified(guess) }
        }
    }

    /// Data with a request above it that the rules passed over (they saw the JSON, not "my cluster wants yaml").
    private func overlookedRequest(in snapshot: String, _ result: SmartBox.Analysis) -> SmartBox.Advisor.Query? {
        guard mayAskModel, result.kind == .data else { return nil }
        return SmartBox.Advisor.query(for: snapshot, analysis: result, tools: ToolRegistry.shared.tools)
    }

    /// Asks before answering. No reply in time, or no better idea, and the rules' own answer is shown.
    private func askModelFirst(_ query: SmartBox.Advisor.Query, about result: SmartBox.Analysis) {
        adviseTask?.cancel()
        isAskingModel = false
        let snapshot = text
        adviseTask = Task { [weak self] in
            let reply = await ModelAdvisor.ask(query, timeout: 2.5)
            guard !Task.isCancelled, let self, self.text == snapshot, !self.userChose else { return }
            withAnimation(Motion.animation(Motion.normal)) {
                if !self.modelReplied(reply, to: query, about: result) { self.runCurrent(keepSession: false) }
            }
        }
    }

    /// Nothing on screen moves for a guess: the words by the title change, the row the model would use is highlighted
    /// where it is, and tools that are not on offer yet join at the end.
    private func modelIdentified(_ guess: (label: String, actions: [SmartBox.Action])) {
        guard var a = analysis, screen == .unsure, !isReconsidering else { return }
        modelLabel = guess.label
        for action in guess.actions where a.actions.count < SmartMetrics.maxActionsWithShortcuts && !a.actions.contains(where: { $0.tool.id == action.tool.id }) {
            a.actions.append(action)
        }
        analysis = a
        if !movedHighlight, let best = guess.actions.first, let i = a.actions.firstIndex(where: { $0.tool.id == best.tool.id }) { highlighted = i }
    }

    /// False when the model had no usable idea.
    @discardableResult
    private func modelReplied(_ reply: String?, to query: SmartBox.Advisor.Query, about result: SmartBox.Analysis) -> Bool {
        isAskingModel = false
        guard let reply, var pick = SmartBox.Advisor.action(fromReply: reply, query: query, tools: ToolRegistry.shared.tools),
              var a = analysis, a.formatKey == result.formatKey else { return false }
        // The rules had the same idea about data they are sure of: then it is their answer, not a guess.
        if a.kind == .data, let first = a.actions.first, first.tool.id == pick.tool.id, pick.options.allSatisfy({ first.options[$0.key] == $0.value }) { return false }
        pick.learned = learned[a.formatKey]?[pick.key] ?? 0
        let chosen = current?.key
        let pointedAt = a.actions.indices.contains(highlighted) ? a.actions[highlighted].key : nil
        a.actions.removeAll { $0.key == pick.key }
        a.actions.insert(pick, at: 0)
        analysis = a
        func index(of key: String?) -> Int { a.actions.firstIndex { $0.key == key } ?? 0 }
        if userChose {
            selected = index(of: chosen)         // already decided: the suggestion only joins the row
        } else {
            selected = 0
            highlighted = movedHighlight ? index(of: pointedAt) : 0
            guard a.certainty != .unsure || (!movedHighlight && !pick.opensTool) else { return true }
            showsModelPick = true
            runCurrent(keepSession: false)
        }
        return true
    }

    func choose(_ index: Int) {
        guard let a = analysis, a.actions.indices.contains(index) else { return }
        let onChoices = screen == .unsure
        guard index != selected || onChoices else { return }
        adviseTask?.cancel()
        isAskingModel = false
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
        highlighted = min(max(highlighted + step, 0), count - 1)
    }

    // MARK: Completions

    func moveCompletion(_ step: Int) {
        guard !completions.isEmpty else { return }
        guard let at = completionAt else { completionAt = step > 0 ? 0 : nil; return }
        completionAt = at + step < 0 ? nil : min(at + step, completions.count - 1)
    }

    /// Finishes the request: the pointed-at way, or the first.
    func complete(_ index: Int? = nil) {
        let at = index ?? completionAt ?? 0
        guard completions.indices.contains(at) else { return }
        if let tool = completions[at].opens { app?.open(toolID: tool); return }
        setText(completions[at].text, typed: true)
    }

    /// "Not a request": what can be done with these words as a text.
    func treatAsText() {
        highlighted = 0
        isReconsidering = true
    }

    /// "Not right?": back to the choices for this text.
    func reconsider() {
        highlighted = 0
        movedHighlight = true
        isReconsidering = true
    }

    private func runCurrent(keepSession: Bool) {
        guard let action = current else { dropSessions(); return }
        if action.opensTool, !action.isComparison {
            dropSessions()
            shown = Shown(action: action, session: nil, chain: nil)
            return
        }
        let input = action.inputOverride ?? text
        if keepSession, let s = session, s.tool.id == action.tool.id, given.options == action.options, !kept.contains(where: { $0.session === s }) {
            // Different data (a paste over the old text, not an edit to it): a filter written for the old data
            // would silently hide the new one, so it goes.
            let filtered = [s, chainSession].compactMap { $0 }.filter { !$0.option("query").stringValue.isEmpty }
            if !filtered.isEmpty, abs(input.count - s.inputText.count) > max(16, s.inputText.count / 5) {
                filtered.forEach { $0.setOption("query", .string("")) }
            }
            feed(s, input, second: action.secondaryInput)              // same action, new text: the session debounces and re-runs
        } else {
            // What was set by hand (an indent of 4) holds for the next text too; a filter does not.
            var options = action.options
            if keepSession, let s = session, s.tool.id == action.tool.id, given.options == action.options {
                options = s.options
                options["query"] = action.options["query"]
            }
            let s = action.isComparison ? ToolSession(comparison: action) : ToolSession(tool: action.tool, input: input, options: options)
            if let second = action.secondaryInput { s.secondaryText = second }
            session = s
            awaited = [:]
            follow(s)
        }
        if let step = action.then, let first = session {
            if chainSession?.tool.id != step.tool.id || given.then != step || kept.contains(where: { $0.chain === chainSession }) {
                startChain(step, input: hasFinished(first) ? first.outputText : "")
            } else if hasFinished(first) {
                feed(chainSession, first.outputText)
            }
        } else {
            chainSession = nil
        }
        given = (action.options, action.then)
        settle()
        // A slow tool: after a moment the screen moves on and says it is working.
        revealTask?.cancel()
        revealTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            self?.settle(evenIfRunning: true)
        }
    }

    private func feed(_ s: ToolSession?, _ input: String, second: String? = nil) {
        guard let s, s.inputText != input || second.map({ $0 != s.secondaryText }) == true else { return }
        // A run on the old text that ends now must not pass for the answer to the new one.
        s.cancel()
        awaited[ObjectIdentifier(s)] = s.runCount
        s.inputText = input
        if let second { s.secondaryText = second }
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
        if isCurrent, wantsWindow == nil { wantsWindow = AnswerColumn.wantsWindow(chainSession ?? session, source: text) }
        if isCurrent, let shown, shown.session === session, shown.chain === chainSession, shown.action.key == action.key, shown.action != action {
            // The same thing done to other text: the title names that text ("SHA-256 of “hello”"), so it goes with it.
            self.shown = Shown(action: action, session: session, chain: chainSession)
        } else if shown?.session !== session || shown?.chain !== chainSession || shown?.action.key != action.key {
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
        if let step = chain.then { startChain(step, input: s.outputText); given.then = step }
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
        isTypingNow = false          // asking for the answer: what is wrong shows now
        if stillToClose != nil, analysedText == text { stillToClose = nil; runCurrent(keepSession: false) }
        if what == .copy, showsEdited { perform(what); return }
        if isCurrent || (analysedText == text && session == nil) { perform(what) } else { pending = what }
    }

    private func perform(_ what: Accept) {
        switch what {
        case .copy:
            guard canAccept else { return }
            if showsEdited { Clipboard.copy(text, toast: nil) } else if let image = resultImage { Clipboard.copy(image, toast: nil) } else { Clipboard.copy(resultText, toast: nil) }
            markCopied(Self.wholeAnswer)
            learn()
        case .replace:
            guard canAccept, error == nil, !resultText.isEmpty else { return }
            learn()
            // Already tidy: replacing it by itself would only leave a step in ⌘Z that seems to do nothing.
            guard resultText != text else {
                ToastCenter.shared.show("The result is the same as the text", symbol: "equal")
                return
            }
            userChose = false
            setText(resultText)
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

    private func openCurrent() {
        guard let action = current, let app else { return }
        learn()
        if let step = action.then, let first = session {
            app.open(toolID: step.tool.id, input: first.outputText, options: step.options)
            return
        }
        app.open(toolID: action.tool.id, input: action.inputOverride ?? (action.opensTool ? nil : text), secondary: action.secondaryInput,
                 options: action.screenOptions)
    }

    func clear() {
        // Straight into the history, so the home page has it from its first frame and its list does not jump later.
        let done = isCurrent ? session : nil
        setText("")
        Task {
            await done?.saveHistory()
            await refreshRecent()
        }
    }

    func paste(_ s: String) {
        guard s.contains(where: { !$0.isWhitespace }) else {
            ToastCenter.shared.show("There is only blank space on the clipboard", symbol: "doc.on.clipboard")
            return
        }
        userChose = false
        isReconsidering = false
        setText(s)
    }

    /// Shows the source in full, to read or change it, or folds it away again.
    func toggleSource() {
        guard screen != .home else { return }
        if shown?.action.formatsInPlace == true { isTyped = false }
        if isEditedInPlace {
            // What was written is now the source, and its document shows. There is none while it has a mistake.
            guard error == nil else { return }
            isEditedInPlace = false
        }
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
