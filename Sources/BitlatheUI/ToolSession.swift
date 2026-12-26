import SwiftUI
import AppKit
import BitlatheCore

/// State for one tool screen: input, options, output, debounced execution.
@MainActor
@Observable
public final class ToolSession: Identifiable {
    public let id = UUID()
    public private(set) var tool: AnyTool

    public var inputText = "" { didSet {
        guard inputText != oldValue else { return }
        inputHistory.changed(from: oldValue, to: inputText)
        inputPayloadOverride = nil
        textArrived()
        guard !isBatching else { return }
        followText(from: oldValue)
        scheduleRun()
    } }
    public var secondaryText = "" { didSet {
        guard secondaryText != oldValue else { return }
        secondaryHistory.changed(from: oldValue, to: secondaryText)
        scheduleRun()
    } }
    /// Every change of the two texts, on one trail. They stay for as long as the session does, whatever is on screen.
    @ObservationIgnored public let inputHistory = TextHistory()
    @ObservationIgnored public private(set) lazy var secondaryHistory = TextHistory(sharing: inputHistory.steps)

    /// Takes back the last change of its texts, also with the screen gone. False when there is none.
    public func undo() -> Bool {
        guard inputHistory.steps.canUndo else { return false }
        inputHistory.steps.undo()
        return true
    }
    public func redo() -> Bool {
        guard inputHistory.steps.canRedo else { return false }
        inputHistory.steps.redo()
        return true
    }
    /// Several changes that are one to the person who made them.
    public func asOneStep(_ change: () -> Void) {
        inputHistory.steps.beginUndoGrouping()
        change()
        inputHistory.steps.endUndoGrouping()
    }
    /// Non-text input (image, binary, file). Set by drops/opens; cleared when text is edited.
    public var inputPayloadOverride: ToolPayload? { didSet { if inputPayloadOverride != oldValue { textArrived(); scheduleRun(immediate: true) } } }
    public var inputFileName: String?
    /// Inline message shown in the input pane when a drop or open could not be used.
    public var inputNotice: String?
    public var options: OptionValues { didSet { if options != oldValue, !isBatching { scheduleRun(immediate: true) } } }
    public var selection = NSRange(location: 0, length: 0)

    public private(set) var output: ToolOutput?
    public private(set) var error: ToolError?
    /// The error once it has stood for a moment. Half-typed text is nearly always wrong, so screens show this one:
    /// nothing blinks between keystrokes, and it goes the instant the text is right.
    public private(set) var settledError: ToolError?
    /// The one that is about the text and its options. The filter under a result says what is wrong with the filter.
    var mistake: ToolError? { settledError?.option == "query" ? nil : settledError }
    private var settleTask: Task<Void, Never>?
    public static let settleDelay: Duration = .milliseconds(400)
    public private(set) var isRunning = false
    public private(set) var lastDuration: Duration = .zero
    public private(set) var runCount = 0
    public var selectedFacet: String?
    /// The `selectedFacet` that means "as text", for results that show as a list of facts unless asked.
    public static let asText = "JSON"
    /// Where a long source is opened: above the result, or beside it.
    public var orientation: SplitOrientation {
        didSet { Settings.shared.setSplitOrientation(orientation, for: tool.id) }
    }
    public var showInspector = false

    // MARK: Set by a tool's own screen

    /// What Clear does on a screen that has a way back from it, and what the turn-round command does where there are two texts.
    public var clearAction: (() -> Void)?
    public var swapAction: (() -> Void)?
    /// What else the screen can do, for ⌘K.
    public var commands: (() -> [ToolCommand])?
    /// What the screen keeps for as long as the session lives, such as who shows it now.
    public var screenMemory: AnyObject?

    /// Hook for the app shell: "use output in another tool".
    public var openInTool: ((String, String) -> Void)?

    /// True while several inputs change as one step, so the tool runs once with all of them rather than once with half.
    private var isBatching = false

    /// Set while the tool goes the other way because of the text it was given: what was recognised, and the options as
    /// they were.
    public private(set) var turned: (reason: String, before: OptionValues)?
    /// The person has said which way to go, so the text no longer does. Until the tool is empty again.
    private var choseDirection = false
    /// Off when a session is made for a text, along with the options it needs.
    private let followsText: Bool
    @ObservationIgnored private var runTask: Task<Void, Never>?
    deinit { runTask?.cancel() }
    /// The run is taking long enough to say so. The result of the text before has gone by then: beside the new text it
    /// would pass for the answer to it.
    public private(set) var isSlow = false
    public static let slowDelay: Duration = .milliseconds(600)
    /// Stopped because the screen went, with work left to do.
    private var wasPaused = false
    /// From the start of a run to its end; `isRunning` follows a moment later.
    @ObservationIgnored private var isWorking = false
    /// Bumped by every run and every cancel so a stale "slow run" timer can never show the indicator again.
    private var runGeneration = 0
    /// How long a run may take before the "running" indicator appears.
    public static let progressDelay: Duration = .milliseconds(150)
    private var debounceTask: Task<Void, Never>?
    private var historyTask: Task<Void, Never>?
    public static let debounce: Duration = .milliseconds(120)

    public init(tool: AnyTool, input: String = "", options: OptionValues = [:]) {
        self.tool = tool
        defer {
            inputHistory.write = { [weak self] in self?.inputText = $0 }
            secondaryHistory.write = { [weak self] in self?.secondaryText = $0 }
        }
        self.options = tool.optionFields.defaults.merging(options) { _, new in new }
        self.followsText = input.isEmpty && options.isEmpty
        self.orientation = Settings.shared.storedSplitOrientation(for: tool.id) ?? (Self.isWrittenHere(tool) ? .horizontal : .vertical)
        if !input.isEmpty {
            self.inputText = input
            isWhole = true
            scheduleRun(immediate: true)
        } else if runsWithoutInput {
            scheduleRun(immediate: true)
        }
    }

    /// A page is written while looking at it, so its text opens beside it.
    private static func isWrittenHere(_ tool: AnyTool) -> Bool { ["html.preview", "markdown.preview"].contains(tool.id) }

    /// Tools whose inputs are a single short line (a timestamp, a colour, a CIDR block) get a short input strip
    /// above a tall output instead of a half-empty side-by-side split.
    public nonisolated static func prefersCompactInput(_ tool: AnyTool) -> Bool {
        guard tool.io.input == .text, !tool.io.dualInput, !tool.samples.isEmpty else { return false }
        return tool.samples.allSatisfy { !$0.input.hasNewline && $0.input.count <= 120 }
    }

    public var inputPayload: ToolPayload {
        if let o = inputPayloadOverride { return o }
        return inputText.isEmpty ? .none : .text(inputText)
    }

    public var hasInput: Bool { !inputPayload.isEmpty || tool.io.input == .none }

    /// Some tools have an answer before anything is typed: generators, and a few whose input is optional.
    public var runsWithoutInput: Bool { ToolLayout.runsWithoutInput(tool, options: options) }
    public var layout: ToolLayout { ToolLayout.of(tool, options: options) }
    public var labels: PaneLabels { PaneLabels(self) }

    /// What the source is written in. Tools that read two languages do not say which, but their labels know.
    public var inputLanguage: CodeLanguage {
        if tool.isViewer, let language = output?.language { return language }
        guard tool.io.inputLanguage == .plain else { return tool.io.inputLanguage }
        let name = labels.source
        if name == "Manifests" || name == "Workflow" { return .yaml }
        return CodeLanguage.allCases.first { $0.displayName == name } ?? .plain
    }
    public var outputLanguage: CodeLanguage { output?.language ?? tool.io.outputLanguage }

    public var outputText: String {
        if let f = selectedFacet, let facet = output?.facets.first(where: { $0.title == f }) { return facet.payload.text ?? "" }
        return output?.text ?? ""
    }

    public var currentOutputPayload: ToolPayload? {
        if let f = selectedFacet, let facet = output?.facets.first(where: { $0.title == f }) { return facet.payload }
        return output?.payload
    }

    // MARK: The source

    /// The text came whole (a paste, a file, an example, from home) and has not been typed in since. Then what was made
    /// of it is what to look at.
    public private(set) var isWhole = false
    /// Opened or folded by hand, which goes for as long as this text does.
    private var choseOpen: Bool?
    private var isTyping = false

    /// Whether all of the source is in view, to read or change, rather than folded to a line.
    public var sourceIsOpen: Bool { isReadInPlace || (choseOpen ?? (!isWhole || sourceIsWrong)) }

    /// The options that stand in the row under the title. The inspector shows the others.
    var optionsInRow: Set<String> = []

    /// A log or code is shown as it is, so what is read and what is edited are one text. Not while only a part of it
    /// shows, or it is moved to the left edge.
    var isReadInPlace: Bool {
        tool.isViewer && option("query").stringValue.isEmpty && ["", "all"].contains(option("level").stringValue) && !option("outdent").boolValue
    }

    /// The mistake is in the text rather than in what was asked of it, or there is nothing else to look at. A filter that
    /// matches nothing is no mistake in the text.
    private var sourceIsWrong: Bool {
        guard let mistake, option("query").stringValue.isEmpty else { return false }
        return mistake.location != nil || output == nil
    }

    private func textArrived() {
        isWhole = !isTyping && !inputPayload.isEmpty
        if !isTyping || choseOpen == false { choseOpen = nil }
    }

    public func toggleSource() {
        guard !inputPayload.isEmpty, !isReadInPlace else { return }
        withAnimation(Motion.animation(Motion.normal)) { choseOpen = !sourceIsOpen }
    }

    /// Opens the source at the mistake in it.
    func showMistake() { choseOpen = true }

    public func turnLayout() {
        withAnimation(Motion.animation(Motion.normal)) {
            orientation = orientation == .horizontal ? .vertical : .horizontal
            // It is about an open source, so there should be one to see it by.
            if !inputPayload.isEmpty { choseOpen = true }
        }
    }

    /// Esc: folds a source that was opened to look at. False when there was nothing to fold.
    public func foldSource() -> Bool {
        guard choseOpen == true, output != nil, !isReadInPlace else { return false }
        toggleSource()
        return true
    }

    /// Text from the keyboard, as opposed to `inputText` set from anywhere else. `whole`: it took the place of all there was.
    func type(_ text: String, whole: Bool = false) {
        isTyping = !whole
        inputText = text
        isTyping = false
    }

    // MARK: Running

    public func scheduleRun(immediate: Bool = false) {
        debounceTask?.cancel()
        if immediate {
            run()
        } else {
            debounceTask = Task { [weak self] in
                try? await Task.sleep(for: Self.debounce)
                guard !Task.isCancelled else { return }
                self?.run()
            }
        }
    }

    public func run() {
        runTask?.cancel()
        wasPaused = false
        runGeneration += 1
        let generation = runGeneration
        readGivenID()
        let payload = inputPayload
        guard !payload.isEmpty || runsWithoutInput else {
            output = nil
            setError(nil)
            isRunning = false
            isWorking = false
            isSlow = false
            return
        }
        let input = ToolInput(payload, secondary: tool.io.dualInput ? .text(secondaryText) : nil, fileName: inputFileName,
                              selection: selection.length > 0 ? selection.location..<(selection.location + selection.length) : nil)
        let tool = self.tool
        let options = self.options
        let clock = ContinuousClock()
        isWorking = true
        runTask = Task { [weak self] in
            let slowIndicator = Task { @MainActor [weak self] in
                try? await Task.sleep(for: ToolSession.progressDelay)
                guard !Task.isCancelled, let self, self.runGeneration == generation else { return }
                self.isRunning = true
                try? await Task.sleep(for: ToolSession.slowDelay - ToolSession.progressDelay)
                guard !Task.isCancelled, self.runGeneration == generation else { return }
                withAnimation(Motion.animation()) { self.isSlow = true; self.output = nil; self.setError(nil) }
            }
            let start = clock.now
            let result: Result<ToolOutput, ToolError>
            do {
                let out = try await tool.run(input, options: options)
                result = .success(out)
            } catch let e as ToolError {
                result = .failure(e)
            } catch is CancellationError {
                slowIndicator.cancel()
                return
            } catch {
                result = .failure(ToolError(error.localizedDescription))
            }
            slowIndicator.cancel()
            guard !Task.isCancelled, let self, self.runGeneration == generation else { return }
            self.lastDuration = clock.now - start
            self.isRunning = false
            self.isWorking = false
            self.isSlow = false
            // Counted last: whoever watches the count finds the result already in place.
            defer { self.runCount += 1 }
            switch result {
            case .success(let out):
                withAnimation(Motion.animation()) {
                    self.output = out
                    self.setError(nil)
                }
                if let f = self.selectedFacet, f != Self.asText, !out.facets.contains(where: { $0.title == f }) { self.selectedFacet = nil }
                self.recordHistory(input: input)
            case .failure(let e):
                self.setError(e)
            }
        }
    }

    /// The ID generator reads an ID it is given whatever its mode says. The mode follows, so the screen shows the ID and
    /// calls the answer what it is.
    private func readGivenID() {
        guard tool.id == "id.generate", inputText.utf8.count < 1_000 else { return }
        let id = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard option("mode").stringValue == "generate", id.count >= 20, !id.hasNewline,
              !["uuid5", "uuid3"].contains(option("kind").stringValue) else { return }
        isBatching = true
        options["mode"] = .string("decode")
        isBatching = false
    }

    /// Turns a two-way tool round for text that is already encoded, and back again for the next text.
    private func followText(from old: String) {
        guard followsText else { return }
        if inputText.isEmpty { choseDirection = false }
        guard inputText.isEmpty || TextDirection.isWhole(inputText, after: old), !choseDirection else { return }
        let before = turned?.before ?? options
        let other = TextDirection.other(for: inputText, tool: tool, options: before)
        guard other != nil || turned != nil else { return }
        isBatching = true
        options = before.merging(other?.options ?? [:]) { _, new in new }
        isBatching = false
        selectedFacet = nil
        withAnimation(Motion.animation()) { turned = other.map { ($0.reason, before) } }
    }

    /// The person knows better: back to how it was, for this text and the ones after it.
    public func turnBack() {
        guard let before = turned?.before else { return }
        choseDirection = true
        selectedFacet = nil
        withAnimation(Motion.animation()) { turned = nil }
        options = before
    }

    private func setError(_ new: ToolError?) {
        settleTask?.cancel()
        error = new
        guard let new, settledError == nil else {
            withAnimation(Motion.animation()) { settledError = new }
            return
        }
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: Self.settleDelay)
            guard !Task.isCancelled else { return }
            withAnimation(Motion.animation(Motion.normal)) { self?.settledError = new }
        }
    }

    public func cancel() {
        runGeneration += 1
        runTask?.cancel()
        isRunning = false
        isWorking = false
        isSlow = false
    }

    /// The screen has gone: nobody waits for the answer, so nothing works on it.
    public func pause() {
        guard isWorking else { return }
        cancel()
        wasPaused = true
    }

    /// The screen is back.
    public func resume() { if wasPaused { run() } }

    /// Off for intermediate sessions (the second step of a Smart Box chain), whose input is not something the person typed.
    public var recordsHistory = true

    private func recordHistory(input: ToolInput) {
        guard recordsHistory, Settings.shared.isHistoryEnabled(for: tool.id), case .text(let s) = input.payload else { return }
        historyTask?.cancel()
        let toolID = tool.id
        var opts = options
        if tool.io.dualInput, !secondaryText.isEmpty, secondaryText.utf8.count < Self.longestSecondInHistory { opts[Self.secondInHistory] = .string(secondaryText) }
        let kept = opts
        let tool = tool
        unsaved = {
            guard Self.mayKeep(s, options: kept, of: tool) else { return }
            try? await DataStore.shared.addHistory(toolID: toolID, input: s, options: kept)
        }
        historyTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await self?.saveHistory()
        }
    }

    /// The history is a plain file: a text with a key or a password in it is not written there. A tool made for secrets
    /// keeps no history at all unless it was switched on for it, and then it keeps what it is given.
    nonisolated static func mayKeep(_ input: String, options: OptionValues, of tool: AnyTool) -> Bool {
        guard tool.historyEnabledByDefault else { return true }
        return !SmartBox.looksSecret(input, all: true) && !options.values.contains { SmartBox.looksSecret($0.stringValue ?? "", all: true) }
    }

    /// The latest run, on its way to the history. It waits two seconds, so that half-typed text is not kept.
    private var unsaved: (@Sendable () async -> Void)?

    /// Puts the latest run in the history now: the person is done with it.
    public func saveHistory() async {
        guard let save = unsaved else { return }
        unsaved = nil
        await save()
    }

    /// The second text of a comparison is kept with the options of its history entry: one side alone brings nothing back.
    private static let secondInHistory = "secondText"
    private static let longestSecondInHistory = 512 * 1024

    /// Takes the second text out of options that came from the history.
    public static func takeSecond(from options: inout OptionValues) -> String? { options.removeValue(forKey: secondInHistory)?.stringValue }

    // MARK: Actions

    public func pasteFromClipboard() {
        if tool.io.input == .image, let (d, f) = Clipboard.imageData {
            setInput(.image(d, f), name: "clipboard.\(f.fileExtension)")
        } else if let s = Clipboard.string {
            inputText = s
        } else if let (d, f) = Clipboard.imageData {
            setInput(.image(d, f), name: "clipboard.\(f.fileExtension)")
        }
    }

    public func useSample(_ s: ToolSample) {
        isBatching = true
        if let before = turned?.before { options = before }
        turned = nil
        for (k, v) in s.options { options[k] = v }
        inputNotice = nil
        inputFileName = nil
        inputText = s.input
        isBatching = false
        scheduleRun(immediate: true)
    }

    public func clear() {
        if let clearAction { clearAction(); return }
        inputNotice = nil
        let hasTwo = !inputText.isEmpty && !secondaryText.isEmpty
        if hasTwo { inputHistory.steps.beginUndoGrouping() }
        inputText = ""
        secondaryText = ""
        if hasTwo { inputHistory.steps.endUndoGrouping() }
        inputPayloadOverride = nil
        inputFileName = nil
        output = nil
        setError(nil)
        if runsWithoutInput { scheduleRun(immediate: true) }
    }

    /// What Copy puts on the clipboard. Tools that answer with a list of facts have no text of their own, so it is the
    /// value shown large at the top. Nil while there is an error: the last good result belongs to other text.
    public var copyPayload: ToolPayload? {
        guard error == nil, let output, !output.isNotice, let payload = currentOutputPayload else { return nil }
        if let whole = output.whole, payload == output.payload { return whole }
        // What stands large is what is copied. A tool with a screen of its own shows something else.
        if case .text = payload, ToolViewRegistry.builder(for: tool.id) == nil, let answer, answer.headline != nil { return .text(answer.copyText) }
        if !payload.isEmpty { return payload }
        // A screen of the tool's own does not show that value, so there an empty result is nothing to copy.
        guard ToolViewRegistry.builder(for: tool.id) == nil else { return nil }
        return (answer?.copyText ?? output.headline).map(ToolPayload.text)
    }

    /// Of a list of facts, the one that answers: the same one as on the home page, and never the question again.
    public var answer: SmartBox.Answer? {
        output.flatMap { selectedFacet == nil ? SmartBox.answer($0, tool: tool, input: inputText) : nil }
    }

    public func copyOutput() {
        guard let p = copyPayload else { return }
        // The Copy button says that it is done; that the secrets hidden on screen went along is worth words.
        Clipboard.copy(p, toast: output?.whole == p && tool.id == "env.inspect" ? "Copied, secrets included" : nil)
        copyCount += 1
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: "Copied"])
    }
    /// Goes up with every copy of the result, for the button that ticks.
    public private(set) var copyCount = 0

    public func replaceClipboardWithOutput() {
        guard let p = copyPayload else { return }
        Clipboard.copy(p, toast: "Clipboard replaced")
    }

    /// Puts the result back in as the source. A tool that works both ways turns round at the same time, so the text
    /// you started with comes back out.
    public func swapInputOutput() {
        if let swapAction { swapAction(); return }
        guard error == nil, currentOutputPayload?.isEmpty == false, let p = copyPayload else { return }
        let reversal = labels.reversal ?? [:]
        if case .text(let t) = p {
            isBatching = true
            turned = nil
            for (key, value) in reversal { options[key] = value }
            selectedFacet = nil
            inputNotice = nil
            inputFileName = nil
            inputText = t
            isBatching = false
            scheduleRun(immediate: true)
        } else {
            setInput(p, name: nil)
            output = nil
        }
    }

    /// Takes over what another session of the same tool was given and what came of it, so that the answer is there from the
    /// first frame and is the very same one, also when it is random. False when there is nothing whole to take.
    @discardableResult
    public func adopt(_ other: ToolSession) -> Bool {
        guard other !== self, other.tool.id == tool.id, !tool.io.dualInput, !other.isRunning, other.runCount > 0, other.error == nil, let result = other.output else { return false }
        cancel()
        debounceTask?.cancel()
        isBatching = true
        turned = nil
        inputNotice = nil
        inputFileName = nil
        options = other.options
        inputText = other.inputText
        isBatching = false
        choseOpen = nil
        isWhole = !inputPayload.isEmpty
        selectedFacet = other.selectedFacet
        output = result
        setError(nil)
        lastDuration = other.lastDuration
        runCount += 1
        return true
    }

    /// The tool's page has a row of options under the title.
    public internal(set) var hasOptionRow = false

    /// Runs again for a new result. With a fixed seed the same text would come back, so the seed moves on instead.
    public func again() {
        if let seed = options["seed"]?.intValue, seed != 0 { setOption("seed", .int(seed % 99_999 + 1)) } else { run() }
    }

    public func setInput(_ payload: ToolPayload, name: String?) {
        inputFileName = name
        if case .text(let t) = payload { inputText = t } else {
            inputText = payload.text.map { $0.utf8.count < 2_000_000 ? $0 : "" } ?? ""
            inputPayloadOverride = payload
        }
    }

    /// Loads a dropped/opened file according to what this tool takes: images, raw files, or text.
    public func load(urls: [URL]) {
        guard let url = urls.first else { return }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        // File and binary tools take the file as-is, without reading it into memory.
        if tool.io.input == .file || tool.io.input == .binary {
            inputNotice = nil
            inputText = ""
            inputFileName = name
            inputPayloadOverride = .file(url)
            return
        }
        guard let data = try? Data(contentsOf: url) else {
            inputNotice = "Couldn't read \(name)."
            return
        }
        if urls.count > 1, tool.io.dualInput, let second = try? String(contentsOf: urls[1], encoding: .utf8) {
            secondaryText = second
        }
        let image = ImageFormat.sniff(data)
        if let f = image, f != .svg || tool.io.input == .image {
            if acceptsImages {
                inputNotice = nil
                setInput(.image(data, f), name: name)
            } else {
                inputNotice = "\(tool.name) works with text, not images. Drop a text file instead."
            }
        } else if tool.io.input == .image {
            inputNotice = "\(name) isn't an image Bitlathe can read."
        } else if let s = String(data: data, encoding: .utf8) {
            inputNotice = nil
            inputFileName = name
            inputText = s
        } else {
            inputNotice = "\(name) isn't a text file, so \(tool.name) can't read it."
        }
    }

    /// Image bytes dropped without a file (Safari, screenshots).
    public func loadDroppedImage(_ data: Data) {
        guard let f = ImageFormat.sniff(data) ?? (NSImage(data: data) != nil ? .png : nil) else { return }
        if acceptsImages {
            inputNotice = nil
            setInput(.image(data, f), name: "dropped.\(f.fileExtension)")
        } else {
            inputNotice = "\(tool.name) works with text, not images."
        }
    }

    public func openFile() {
        let urls = FilePanels.open(types: tool.io.input == .image ? [.image] : [.data], multiple: tool.io.dualInput)
        if !urls.isEmpty { load(urls: urls) }
    }

    public func saveOutput() {
        guard let p = copyPayload, let data = p.data else { return }
        let ext: String = switch p {
        case .image(_, let f): f.fileExtension
        case .text: Self.fileExtension(for: outputLanguage)
        default: "bin"
        }
        let base = output?.suggestedFileName ?? (inputFileName.map { ($0 as NSString).deletingPathExtension + "-output" } ?? "output")
        FilePanels.save(data, suggestedName: base.contains(".") && output?.suggestedFileName != nil ? base : "\(base).\(ext)")
    }

    public static func fileExtension(for lang: CodeLanguage) -> String {
        switch lang {
        case .plain: "txt"
        case .javascript: "js"
        case .typescript: "ts"
        case .markdown: "md"
        case .python: "py"
        case .rust: "rs"
        case .kotlin: "kt"
        case .csharp: "cs"
        case .ruby: "rb"
        case .shell: "sh"
        case .log: "log"
        case .dotenv: "env"
        case .regex: "txt"
        case .hex: "txt"
        case .graphql: "graphql"
        default: lang.rawValue
        }
    }

    public func setOption(_ key: String, _ value: OptionValue) {
        // Back to making IDs: the one that was being read is done with.
        if tool.id == "id.generate", key == "mode", value.stringValue == "generate", !inputText.isEmpty {
            isBatching = true
            inputText = ""
            isBatching = false
        }
        if key == "mode" { choseDirection = !inputText.isEmpty; turned = nil }
        options[key] = value
    }
    public func option(_ key: String) -> OptionValue { options[key] ?? tool.optionFields.first { $0.key == key }?.defaultValue ?? .string("") }
}

/// Something a tool's own screen can do, offered by the palette.
public struct ToolCommand {
    public let id, title, symbol, keywords: String
    public let shortcut: String?
    public let perform: @MainActor () -> Void
    public init(_ id: String, _ title: String, symbol: String, shortcut: String? = nil, keywords: String = "", perform: @escaping @MainActor () -> Void) {
        self.id = id; self.title = title; self.symbol = symbol; self.shortcut = shortcut; self.keywords = keywords; self.perform = perform
    }
}

/// A view that draws its own text and lets people select it. ⌘C copies that selection before anything else.
@MainActor
public protocol DrawnTextSelection: AnyObject {
    var selectedText: String? { get }
}

extension ToolOutput {
    /// The one value worth showing large (and copying) when a tool answers with facts rather than text.
    public var headline: String? {
        if !text.isEmpty { return text }
        if let first = facets.first?.payload.text, !first.isEmpty { return first }
        return metadata.first { !$0.value.isEmpty && !$0.isHeading }?.value
    }
}

extension MetaRow {
    /// Tools write a section heading as a row with no value and a label like "── Palette".
    public var isHeading: Bool { value.isEmpty && label.hasPrefix("──") }
}
