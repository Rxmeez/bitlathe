import SwiftUI
import AppKit
import Observation
import BitlatheCore
import BitlatheUI
import BitlatheTools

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
        /// The text it answers, for a title that is not to repeat it.
        var request = ""
        var result: ToolSession? { chain ?? session }
        @MainActor var error: ToolError? { SmartBoxModel.mistake(in: session) ?? SmartBoxModel.mistake(in: chain) }
    }

    /// The box. Every change re-analyses; typing waits a little longer than pasting.
    var text = "" {
        didSet {
            guard text != oldValue else { return }
            history.changed(from: oldValue, to: text)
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
    /// The model is quick, as a rule: for a moment the choices hold back, so they are not shown only to be replaced.
    private(set) var holdsChoices = false
    /// What the model thinks unrecognised text is ("Server log"). A guess, and shown as one.
    private(set) var modelLabel: String?
    /// The highlighted row on the "not sure" screen. `lateRow` is the one under the list.
    private(set) var highlighted = 0
    static let lateRow = -1
    /// The choices came up before the model had answered. Its answer has a place of its own under them, so that no row, and
    /// no number beside one, moves or changes under a finger about to press it.
    private(set) var late: Late?
    enum Late: Equatable { case asking, found(SmartBox.Action), nothing }
    /// The person said the guess was wrong, so the choices show even though there is an answer.
    private(set) var isReconsidering = false
    /// The person is working on the source, so it is shown in full. Pasting folds it away again.
    private(set) var isEditingSource = false
    /// The formatted text was clicked into and changed. From then on it is the text in the box, and stays as it is
    /// written: nothing is formatted under the caret.
    private(set) var isEditedInPlace = false
    /// Where Tab goes from the answer.
    @ObservationIgnored let tabStops = TabStops()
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
    /// Goes up with every copy of the whole answer, for the tint over what went.
    private(set) var copies = 0

    /// Replaces the editor's text as one step that ⌘Z can undo. Set by the view while there is an editor.
    @ObservationIgnored var replaceInEditor: ((String) -> Bool)?
    /// The formatted document on screen, when it can be edited where it stands.
    @ObservationIgnored let document = EditorController()
    /// Whose closures these are.
    @ObservationIgnored weak var editorOnScreen: EditorController?
    /// The steps of the text, which outlast a visit to a tool.
    @ObservationIgnored let history = TextHistory()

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
    /// The new text finishes what was being typed.
    @ObservationIgnored private var isCompleting = false
    /// Going back to an earlier text.
    @ObservationIgnored private var isReturning = false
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

    /// The first line of an .env file that was pasted, with the secret in it hidden. Nil when none is there to hide.
    var maskedFirstLine: String? {
        guard screen == .answer, !isTyped, shown?.action.tool.id == EnvInspectTool.id else { return nil }
        if maskedLine?.text != text { maskedLine = (text, EnvInspectTool.maskedFirstLine(of: text)) }
        return maskedLine?.line
    }
    /// Asked for several times in every redraw.
    @ObservationIgnored private var maskedLine: (text: String, line: String?)?

    /// The answer is the source itself, tidied, and the source came in one piece: show the document once.
    var showsInPlace: Bool { !isTyped && shown?.action.formatsInPlace == true }

    /// The session whose output is the final result (the second step for chains).
    var resultSession: ToolSession? { chainSession ?? session }
    var resultText: String { resultSession.map { AnswerShape.copyText($0, wants: current?.answerFact) } ?? "" }
    /// Only a part of the document shows.
    var isFiltering: Bool {
        guard let result = shown?.result else { return false }
        // The errors of a log are not the log: typed into, they would take its place.
        return !result.option("query").stringValue.isEmpty || result.tool.id == "log.view" && result.option("level").stringValue != "all"
    }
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
    /// The answer to the latest text is on its way, and Copy waits for it. The button stays as it is for that moment.
    var isComing: Bool { screen == .answer && mistake == nil && !isCurrent && shown.map { $0.result?.outputText.isEmpty == false } == true }
    /// Stops at the first visible character: this is asked on every redraw, and the box may hold megabytes.
    var isEmpty: Bool { !text.contains { !$0.isWhitespace } }
    var error: ToolError? { Self.mistake(in: session) ?? Self.mistake(in: chainSession) }
    /// What is wrong with the text. A filter that is not finished yet is the filter line's own business, and the last
    /// result stays up while it is written.
    static func mistake(in session: ToolSession?) -> ToolError? { session?.error.flatMap { $0.option == "query" ? nil : $0 } }
    /// The error on screen, once it is worth showing: not while the text is still being typed.
    var mistake: ToolError? { isTypingNow ? nil : shown?.error }

    /// The first text of each kind takes a few times as long as the next, while patterns are compiled and formatters
    /// loaded. That is done before there is one.
    private static let warmUp: Void = {
        Task.detached(priority: .utility) {
            let tools = await ToolRegistry.shared.tools
            for sample in [#"{"a":1,"b":[true]}"#, "select id from t where a = 1", "name,qty\nwidget,2\ngear,5", "<a><b>1</b></a>", "a: 1\nb:\n  - 2", "1700000000", "some words and no more"] {
                guard let first = SmartBox.analyse(sample, tools: tools)?.actions.first, !first.opensTool else { continue }
                _ = try? await first.tool.run(text: first.inputOverride ?? sample, options: first.options)
            }
        }
    }()

    init() {
        history.write = { [weak self] in self?.text = $0 }
        _ = Self.warmUp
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
        if history.isUndoing { app?.textUndone(text) } else if !old.isEmpty, !wasEmpty, !isCompleting, pasted || isEmpty && change > 4 { app?.textLeft(old) }
        if history.isUndoing || isReturning, restore() { return }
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
        wantsWindow = (old.chain ?? old.session).map { PageColumn.wantsWindow($0, source: text) }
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
        isCompleting = typed
        defer { if typed { isTyped = true; isEditingSource = true } }
        if replaceInEditor?(new) != true { text = new }
        arrivesByPaste = false
        isCompleting = false
    }

    /// The text of a window that was closed: in the box, or one ⌘Z away.
    func takeUp(_ old: String, isShown: Bool) {
        if isShown { setText(old) } else { history.changed(from: old, to: "") }
    }

    /// Back to a text that was here before, and to its answer as it was.
    func bringBack(_ old: String) {
        userChose = false
        isReconsidering = false
        isReturning = true
        setText(old)
        isReturning = false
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
                var result = SmartBox.analyse(snapshot, tools: tools, ignoring: ignoring, learned: learned)
                if let r = result { result = await SmartBox.Advisor.withSuggestions(r, for: snapshot, tools: tools.filter { !ignoring.contains($0.id) }) }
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
        stopAsking(); late = nil; modelLabel = nil; pending = nil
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
        late = nil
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
            stopAsking()
        } else if result.certainty == .unsure, !userChose {
            dropSessions()       // nothing is run, or remembered, on a guess
            pending = nil
            // Ways to finish the request are on screen: it is not whole yet, and a guess would take them away.
            if completions.isEmpty, result.refusal == nil { askModel(about: result) } else { stopAsking() }
            if completions.isEmpty, !mayAskModel { showNoTool(for: snapshot) }
        } else if !userChose, let query = overlookedRequest(in: snapshot, result) {
            // What is known is shown at once. The model may only add to it.
            stopAsking()
            runCurrent(keepSession: current?.key == previousKey)
            askBeside(query, about: result)
        } else {
            stopAsking()
            runCurrent(keepSession: current?.key == previousKey)
        }
    }

    /// Someone is at work in a document. It stays what it was, with the same things to do with it, however broken it is for
    /// the moment; only a request written under it ("to yaml") makes it something else.
    private func goOnEditing(_ result: SmartBox.Analysis?, of snapshot: String) -> Bool {
        guard var a = analysis, let action = current, result?.kind != .command else { return false }
        analysedText = snapshot
        stopAsking()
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

    private func stopAsking() { isAskingModel = false; holdsChoices = false }

    /// The person has started to use the choices on screen. From then on nothing of the model's changes them.
    private var isInUse: Bool { userChose || movedHighlight || isReconsidering }

    /// A request in words that the rules did not understand: the on-device model (when there is one, and the setting
    /// is on) names the tool. Its pick is checked and tried out of sight. It leads the choices, or, when every word of the
    /// request is accounted for, becomes the answer, marked as a guess; when it does not work nothing changes.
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
                    // Nine picks in ten are in by now, and lead the list from the start. Nobody waits longer for the tenth.
                    try? await Task.sleep(for: .milliseconds(2000))
                    guard !Task.isCancelled else { return }
                    withAnimation(Motion.animation(Motion.normal)) {
                        self?.holdsChoices = false
                        self?.late = .asking
                    }
                }
                let (pick, isDone) = await Self.answer(to: request, in: snapshot, about: result, tools: tools, timeout: 6)
                slow.cancel()
                guard !Task.isCancelled, let self, self.text == snapshot else { return }
                withAnimation(Motion.animation(Motion.normal)) {
                    self.stopAsking()
                    if pick == nil, isDone { self.showNoTool(for: snapshot) }
                    if self.late != nil { self.showLate(pick?.action, for: request.request) } else if let pick { self.show(pick, for: request.request, about: result) }
                }
            } else if let identify, let reply = await ModelAdvisor.ask(identify), !Task.isCancelled, let self, self.text == snapshot,
                      let label = SmartBox.Advisor.identification(fromReply: reply, query: identify), self.screen == .unsure, !self.isReconsidering {
                withAnimation(Motion.animation(Motion.normal)) { self.modelLabel = label }
            }
        }
    }

    /// The pick, and whether the model has spoken at all. One that never answered has not said that there is no tool.
    private static func answer(to query: SmartBox.Advisor.Query, in snapshot: String, about result: SmartBox.Analysis, tools: [AnyTool], timeout: TimeInterval) async -> (pick: SmartBox.Advisor.Pick?, isDone: Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        var hasReply = false
        let pick = await SmartBox.Advisor.pick(for: query, in: snapshot, analysis: result, tools: tools) { query in
            let left = deadline.timeIntervalSinceNow
            let reply = left > 0.2 ? await ModelAdvisor.ask(query, timeout: left) : nil
            hasReply = reply != nil
            return reply
        }
        return (pick, hasReply)
    }

    /// Nothing here does what was asked: said in the title. Choices that are already on screen stay where they are.
    private func showNoTool(for snapshot: String) {
        guard let a = analysis, !isInUse else { return }
        let refused = SmartBox.Advisor.withNoTool(a, for: snapshot, tools: ToolRegistry.shared.tools)
        guard refused.refusal != nil else { return }
        if late == nil { analysis = refused } else { analysis?.refusal = refused.refusal }
    }

    /// The model's pick for a request, if it has one and the tool really does something with it.
    private static func pick(for query: SmartBox.Advisor.Query, in snapshot: String, about result: SmartBox.Analysis, tools: [AnyTool], timeout: TimeInterval) async -> SmartBox.Advisor.Pick? {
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

    /// Recognised data keeps its answer. The model's idea about the words beside it joins the other things to do:
    /// first among them while the answer has only just come up, and at the end once someone may be reading.
    private func askBeside(_ query: SmartBox.Advisor.Query, about result: SmartBox.Analysis) {
        adviseTask?.cancel()
        let snapshot = text, start = Date()
        adviseTask = Task { [weak self] in
            guard let pick = await Self.pick(for: query, in: snapshot, about: result, tools: ToolRegistry.shared.tools, timeout: 6)?.action,
                  !Task.isCancelled, let self, self.text == snapshot, var a = self.analysis, a.formatKey == result.formatKey, !self.isReconsidering,
                  self.selected == 0 else { return }
            let isFresh = Date().timeIntervalSince(start) < SmartBox.Advisor.freshFor && !self.userChose
            a.actions = SmartBox.Advisor.beside(a.actions, with: pick, isFresh: isFresh, limit: SmartMetrics.maxActionsWithShortcuts)
            withAnimation(Motion.animation(Motion.normal)) { self.analysis = a }
        }
    }

    /// Text that is a request and nothing else. A pick that accounts for all of it becomes the answer; any other leads the choices.
    private func show(_ pick: SmartBox.Advisor.Pick, for request: String, about result: SmartBox.Analysis) {
        guard var a = analysis, a.formatKey == result.formatKey, !isInUse else { return }
        var action = pick.action
        action.learned = learned[a.formatKey]?[action.key] ?? 0
        if pick.isAnswer { a.actions = [action] + a.actions.filter { $0.tool.id != action.tool.id } }
        else { a.actions = SmartBox.Advisor.choices(a.actions, with: action, request: request, limit: SmartMetrics.maxActionsWithShortcuts) }
        analysis = a
        selected = 0
        highlighted = 0
        guard pick.isAnswer else { return }
        showsModelPick = true
        runCurrent(keepSession: false)
    }

    /// The choices are being read already. The pick takes the place kept for it, or marks the row that offers the same.
    private func showLate(_ pick: SmartBox.Action?, for request: String) {
        guard let pick, screen == .unsure else { late = .nothing; return }
        // The place above the list is for a pick that would have led it.
        if let actions = analysis?.actions, SmartBox.Advisor.choices(actions, with: pick, request: request).first?.key != pick.key { late = .nothing; return }
        if analysis?.actions.prefix(SmartMetrics.maxActionsWithShortcuts).contains(where: { $0.key == pick.key && $0.inputOverride == pick.inputOverride }) == true { late = .nothing } else { late = .found(pick) }
    }

    private var latePick: SmartBox.Action? { if case .found(let action)? = late { action } else { nil } }

    func choose(_ index: Int) {
        if index == Self.lateRow, let pick = latePick {
            late = nil
            analysis?.actions.removeAll { $0.key == pick.key }
            analysis?.actions.insert(pick, at: 0)
            choose(0)
            return
        }
        guard let a = analysis, a.actions.indices.contains(index) else { return }
        let onChoices = screen == .unsure
        // Return, pressed while the choices are not on screen yet, is not a choice.
        if onChoices, holdsChoices { return }
        // Over the original nothing is chosen, so the one that was brings its answer back.
        if index == selected, !onChoices, showsText, !showsEdited, mistake == nil { toggleSource() }
        guard index != selected || onChoices else { return }
        adviseTask?.cancel()
        stopAsking()
        // One that needs its own screen opens there at once, with this text in it. What shows here is here on the way back.
        if a.actions[index].opensTool, !a.actions[index].isComparison { open(a.actions[index]); return }
        copiedRow = nil
        selected = index
        userChose = true
        isReconsidering = false
        if session != nil, shown?.action.key == a.actions[index].key { return }
        runCurrent(keepSession: false)
    }

    func moveHighlight(_ step: Int) {
        guard let count = analysis?.actions.prefix(SmartMetrics.maxActionsWithShortcuts).count, count > 0 else { return }
        movedHighlight = true
        holdsChoices = false
        let at = (highlighted == Self.lateRow ? count : highlighted) + step
        highlighted = at >= count && latePick != nil ? Self.lateRow : min(max(at, 0), count - 1)
        if let action = highlighted == Self.lateRow ? latePick : analysis?.actions[highlighted] { Announcement.post(ChoiceText.spoken(action)) }
    }

    // MARK: Completions

    func moveCompletion(_ step: Int) {
        guard !completions.isEmpty else { return }
        guard let at = completionAt else { completionAt = step > 0 ? 0 : nil; sayCompletion(); return }
        completionAt = at + step < 0 ? nil : min(at + step, completions.count - 1)
        sayCompletion()
    }

    private func sayCompletion() {
        if let at = completionAt { Announcement.post("\(completions[at].text), gives \(completions[at].gives)") }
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

    /// "Not right?": the choices for this text, without the one that was not right.
    func reconsider() {
        if var a = analysis, let rejected = current {
            a.actions = SmartBox.otherChoices(for: text, in: a, rejecting: rejected, tools: ToolRegistry.shared.tools)
            analysis = a
            selected = 0
        }
        adviseTask?.cancel()
        late = nil
        showsModelPick = false
        highlighted = 0
        movedHighlight = true
        isReconsidering = true
    }

    private func runCurrent(keepSession: Bool) {
        guard let action = current else { dropSessions(); return }
        if action.opensTool, !action.isComparison {
            dropSessions()
            shown = Shown(action: action, session: nil, chain: nil, request: text)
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
            feed(s, input, second: action.secondaryInput)              // same action, new text
        } else {
            // What was set by hand (an indent of 4) holds for the next text too; a filter does not.
            var options = action.options
            if keepSession, let s = session, s.tool.id == action.tool.id, given.options == action.options {
                options = s.options
                options["query"] = action.options["query"]
            }
            let s = action.isComparison ? ToolSession(comparison: action) : ToolSession(tool: action.tool, input: input, options: options)
            if let second = action.secondaryInput { s.secondaryText = second }
            if action.tool.id == SmartBox.wishesID { s.recordsHistory = false }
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
        // Waiting for more is for what is being typed. A paste is whole.
        if !isTypingNow { s.scheduleRun(immediate: true) }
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
        // The result is about something else than its title says. Better no answer than that one.
        if isCurrent, !userChose, let output = session.output, session.error == nil, SmartBox.contradicts(action, output) { reconsider(); return }
        if isCurrent, wantsWindow == nil { wantsWindow = PageColumn.wantsWindow(chainSession ?? session, source: text) }
        if isCurrent, let shown, shown.session === session, shown.chain === chainSession, shown.action.key == action.key, shown.action != action || shown.request != text {
            // The same thing done to other text: the title names that text ("SHA-256 of “hello”"), so it goes with it.
            self.shown = Shown(action: action, session: session, chain: chainSession, request: text)
        } else if shown?.session !== session || shown?.chain !== chainSession || shown?.action.key != action.key {
            withAnimation(Motion.animation(Motion.leave)) { shown = Shown(action: action, session: session, chain: chainSession, request: text) }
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
        if row == Self.wholeAnswer { copies += 1 }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: "Copied"])
        copiedTask?.cancel()
        copiedTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            self?.copiedRow = nil
        }
    }

    private func openCurrent() { if let current { open(current) } }

    private func open(_ action: SmartBox.Action) {
        guard let app else { return }
        learn(action)
        let isShown = action.key == current?.key
        if let step = action.then, let first = session, isShown {
            app.open(toolID: step.tool.id, input: first.outputText, options: step.options, answer: isCurrent ? chainSession : nil)
            return
        }
        // Several answers in one have no screen of their own: the tool of the first opens.
        if action.tool.id == SmartBox.wishesID {
            if let id = action.options[SmartBox.opensKey]?.stringValue { app.open(toolID: id, input: nil) }
            return
        }
        // An earlier comparison would stand where the two texts are to go.
        if action.awaitsTwoTexts { app.open(toolID: action.tool.id, input: "", secondary: ""); return }
        app.open(toolID: action.tool.id, input: action.inputOverride ?? (action.opensTool ? nil : text), secondary: action.secondaryInput ?? (action.tool.io.dualInput ? "" : nil),
                 options: action.screenOptions, answer: isShown && isCurrent && !action.isComparison ? session : nil)
    }

    /// Away from home, and back: an answer nobody waits for is not worked on.
    func pause() { session?.pause(); chainSession?.pause() }
    func resume() { session?.resume(); chainSession?.resume() }

    func clear() {
        // Straight into the history, so the home page has it from its first frame and its list does not jump later.
        let done = isCurrent ? session : nil
        setText("")
        Task {
            await done?.saveHistory()
            await refreshRecent()
        }
    }

    /// "compare two texts" is on screen, so what is pasted is the first of them. False when it is not.
    func pasteToCompare(_ s: String) -> Bool {
        guard screen == .answer, let app, let action = shown?.action, action.awaitsTwoTexts, action.key == current?.key, analysedText == text else { return false }
        app.open(toolID: action.tool.id, input: s, secondary: "")
        app.focusEditor()
        return true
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
    private func learn() { if let current { learn(current) } }

    private func learn(_ action: SmartBox.Action) {
        guard let a = analysis, a.kind != .words || !action.opensTool else { return }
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
        if tool.isViewer, let language = session?.output?.language { return language }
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
