import Foundation
import BitlatheCore

public struct DiffTool: DevTool {
    public static let id = "text.diff"
    public static let seesLineEndings = true
    public static let name = "Text Diff"
    public static let summary = "See what changed between two texts, or two JSON documents"
    public static let category = ToolCategory.inspect
    public static let symbol = "arrow.left.and.right.text.vertical"
    public static let keywords = ["diff", "compare", "difference", "patch", "unified", "json diff", "merge", "changes"]
    public static let io = ToolIO(input: .text, output: .text, acceptsFiles: true, dualInput: true, inputLanguage: .plain, outputLanguage: .diff)
    public static let samples = [ToolSample("Config change", "server:\n  host: localhost\n  port: 8080\n  debug: true\nfeatures:\n  - auth\n  - search")]
    public static let optionFields: [OptionField] = [
        .segmented("granularity", "Compare", [.init("auto", "Automatic"), .init("line", "Lines"), .init("word", "Words"), .init("char", "Characters"), .init("json", "JSON")], default: "line",
                   help: "Automatic compares JSON by structure and anything else line by line"),
        .toggle("ignoreWhitespace", "Ignore whitespace"),
        .toggle("ignoreCase", "Ignore case"),
        .toggle("ignoreOrder", "Ignore array order", visibleWhen: ("granularity", ["json", "auto"])),
        .stepper("context", "Context", min: 0, max: 20, default: 3, visibleWhen: ("granularity", ["line", "auto"]), advanced: true),
    ]
    public struct Options: ToolOptions {
        public var granularity = "line"
        public var ignoreWhitespace = false
        public var ignoreCase = false
        public var ignoreOrder = false
        public var context = 3
        /// Set by the app's comparison screen, never offered as an option: the output is always the patch for what is on
        /// screen, whatever is highlighted, and there is none until both sides have text.
        public var surface = false
        /// What the second text is called in a patch, when it came from a file.
        public var secondName = ""
        public init() {}
    }
    public init() {}

    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        var out = try compare(input, options)
        out.isNotice = out.text == Self.same
        return out
    }

    private static let same = "No differences"

    private func compare(_ input: ToolInput, _ options: Options) throws -> ToolOutput {
        let a = input.text
        let b = input.secondary?.text ?? ""
        guard !a.isEmpty || !b.isEmpty else { throw ToolError.emptyInput }
        // A patch by itself is the answer already. Compared with nothing, every line of it would count as removed.
        if a.isEmpty || b.isEmpty, options.surface, Self.detect(a + b) != nil, PatchFile.read(a + b) != nil { return ToolOutput(text: a + b, language: .diff) }
        if b.isEmpty, !options.surface, Self.detect(a) != nil {
            if let files = PatchFile.read(a) {
                let rows = [MetaRow("Files", "\(files.count)"), MetaRow("Added", "\(files.reduce(0) { $0 + $1.added })", style: .success), MetaRow("Removed", "\(files.reduce(0) { $0 + $1.removed })", style: .danger)]
                return ToolOutput(text: a, language: .diff, metadata: rows + (files.count > 1 || files[0].note != nil ? files.map { f in
                    MetaRow(f.name, [f.note, "+\(f.added) −\(f.removed)"].compactMap { $0 }.joined(separator: ", "))
                } : []))
            }
            let changed = a.split(whereSeparator: \.isLineBreak).filter { ($0.hasPrefix("+") && !$0.hasPrefix("+++ ")) || ($0.hasPrefix("-") && !$0.hasPrefix("--- ")) }
            let files = a.lines.count { $0.hasPrefix("+++ ") }, added = changed.count { $0.hasPrefix("+") }
            return ToolOutput(text: a, language: .diff, metadata: [MetaRow("Files", "\(files)"), MetaRow("Added", "\(added)", style: .success), MetaRow("Removed", "\(changed.count - added)", style: .danger)])
        }
        if options.surface || options.granularity == "auto" { return patch(input, a, b, options) }
        if options.granularity == "json" {
            let ja = try JSONParser.parse(a.isEmpty ? "null" : a, options: .json5)
            let jb = try JSONParser.parse(b.isEmpty ? "null" : b, options: .json5)
            let changes = DiffEngine.jsonDiff(ja, jb, ignoreOrder: options.ignoreOrder)
            let rows = changes.map { c -> MetaRow in
                let style: MetaRow.Style = switch c.kind {
                case .added: .success
                case .removed: .danger
                case .typeChanged: .warning
                default: .plain
                }
                let value: String = switch c.kind {
                case .added: "+ \(c.after ?? "")"
                case .removed: "− \(c.before ?? "")"
                case .moved: c.before ?? ""
                default: "\(c.before ?? "") → \(c.after ?? "")"
                }
                return MetaRow("\(c.kind.rawValue)  \(c.path)", value, style: style)
            }
            let text = changes.isEmpty ? Self.same : changes.map { c in
                switch c.kind {
                case .added: "+ \(c.path) = \(c.after ?? "")"
                case .removed: "- \(c.path) = \(c.before ?? "")"
                case .moved: "~ \(c.path): \(c.before ?? "")"
                default: "~ \(c.path): \(c.before ?? "") → \(c.after ?? "")"
                }
            }.joined(separator: "\n")
            let summary = [MetaRow("Changes", "\(changes.count)"), MetaRow("Added", "\(changes.filter { $0.kind == .added }.count)"), MetaRow("Removed", "\(changes.filter { $0.kind == .removed }.count)"), MetaRow("Changed", "\(changes.filter { $0.kind == .changed || $0.kind == .typeChanged }.count)")]
            return ToolOutput(text: text, language: .diff, metadata: summary + rows, isValid: changes.isEmpty ? true : nil)
        }
        let rules = DiffEngine.LineRules(ignoreWhitespace: options.ignoreWhitespace, ignoreCase: options.ignoreCase)
        func norm(_ s: String) -> String {
            var t = s
            if options.ignoreWhitespace, !t.isEmpty, t.allSatisfy(\.isWhitespace) { return t.contains(where: \.isNewline) ? "\n" : " " }
            if options.ignoreWhitespace { t = t.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression).replacingOccurrences(of: " *\n *", with: "\n", options: .regularExpression) }
            if options.ignoreCase { t = t.lowercased() }
            return t
        }
        switch options.granularity {
        case "word", "char":
            func tokens(_ s: String) -> [String] {
                let all = options.granularity == "word" ? DiffEngine.words(s) : DiffEngine.characters(s)
                guard options.ignoreWhitespace else { return all }
                // Two spaces are the same as one, so a run of them is one piece.
                return all.reduce(into: []) { out, t in
                    if t.allSatisfy(\.isWhitespace), out.last?.allSatisfy(\.isWhitespace) == true { out[out.count - 1] += t } else { out.append(t) }
                }
            }
            let ta = tokens(a), tb = tokens(b)
            let edits = DiffEngine.diff(ta.map(norm), tb.map(norm))
            var out = ""
            var annotationsA: [Annotation] = []
            var offsetA = 0
            var added = 0, removed = 0
            for e in edits {
                let tokA = e.oldIndex.map { ta[$0] }
                let tokB = e.newIndex.map { tb[$0] }
                switch e.op {
                case .equal: out += tokA ?? ""; offsetA += (tokA ?? "").utf16.count
                case .delete:
                    let t = tokA ?? ""
                    out += "[-\(t)-]"
                    annotationsA.append(Annotation(.input, range: offsetA..<(offsetA + t.utf16.count), style: .removed))
                    offsetA += t.utf16.count
                    removed += 1
                case .insert: out += "{+\(tokB ?? "")+}"; added += 1
                }
            }
            let rows = [MetaRow("Inserted", "\(added) \(options.granularity == "word" ? "words" : "characters")", style: .success), MetaRow("Deleted", "\(removed)", style: .danger)]
            return ToolOutput(text: added + removed == 0 ? Self.same : out, language: .plain, metadata: rows, annotations: annotationsA, warnings: unseen(a, b, options), isValid: added + removed == 0 ? true : nil)
        default:
            let unified = DiffEngine.unified(a, b, nameA: input.fileName ?? "Input A", nameB: "Input B", context: options.context, ignoreWhitespace: options.ignoreWhitespace, ignoreCase: options.ignoreCase)
            let la = DiffEngine.lines(a), lb = DiffEngine.lines(b)
            let edits = DiffEngine.lineEdits(la, lb, rules: rules)
            let added = edits.count { $0.op == .insert }, removed = edits.count { $0.op == .delete }
            let rows = [MetaRow("Lines", "\(la.count) → \(lb.count)"), MetaRow("Added", "\(added)", style: .success), MetaRow("Removed", "\(removed)", style: .danger)]
            var annotations: [Annotation] = []
            for e in edits where e.op == .delete {
                if let i = e.oldIndex {
                    let start = a.utf16Offset(line: i + 1)
                    annotations.append(Annotation(.input, range: start..<(start + la[i].utf16.count), style: .removed))
                }
            }
            return ToolOutput(text: unified.isEmpty ? Self.same : unified, language: .diff, metadata: rows, annotations: annotations, warnings: unseen(a, b, options), isValid: unified.isEmpty ? true : nil)
        }
    }

    /// The unified patch for "auto" and for the app's comparison screen. JSON is compared formatted, so that patch applies
    /// to the formatted text; the file names in it say so.
    private func patch(_ input: ToolInput, _ a: String, _ b: String, _ options: Options) -> ToolOutput {
        if options.surface, a.isEmpty || b.isEmpty { return .empty }
        var nameA = input.fileName ?? "Original", nameB = options.secondName.isEmpty ? "Changed" : options.secondName
        var ta = a, tb = b, isSameJSON = false
        if let json = DiffBasis.json(a, b, granularity: options.granularity, ignoreOrder: options.ignoreOrder) {
            (ta, tb) = (json.a, json.b)
            isSameJSON = json.changes.isEmpty
            nameA += " (formatted)"; nameB += " (formatted)"
        }
        // How many lines the screen shows around a change is not the patch's business: with none, `git apply` refuses it.
        var text = DiffEngine.unified(ta, tb, nameA: nameA, nameB: nameB, context: options.surface ? max(options.context, 3) : options.context,
                                      ignoreWhitespace: options.ignoreWhitespace, ignoreCase: options.ignoreCase)
        if isSameJSON { text = "" }       // 1.0 and 1
        // The screen has its own words for "identical", and then there is nothing to copy.
        if options.surface { return ToolOutput(text: text, language: .diff) }
        return ToolOutput(text: text.isEmpty ? Self.same : text, language: .diff, warnings: unseen(ta, tb, options), isValid: text.isEmpty ? true : nil)
    }

    /// Differences a reader would look for in vain.
    private func unseen(_ a: String, _ b: String, _ options: Options) -> [String] {
        let la = DiffEngine.rawLines(a), lb = DiffEngine.rawLines(b), rules = DiffEngine.LineRules(ignoreWhitespace: options.ignoreWhitespace)
        let ta = la.map { rules.key($0.text) }, tb = lb.map { rules.key($0.text) }
        return [UnseenDifferences.note(UnseenDifferences.pairs(DiffEngine.diff(ta, tb), ta, tb), names: ("the first", "the second")),
                options.ignoreWhitespace ? nil : DiffComputer.footnote(la, lb, names: ("The first", "the second"))].compactMap { $0 }
    }

    public static func detect(_ s: String) -> DetectionScore? {
        // A unified-diff header is very specific; it must outrank YAML, which also starts with "---".
        let isUnified = (s.hasPrefix("--- ") || s.hasPrefix("diff --git ")) && s.contains("\n+++ ") && s.contains("\n@@")
        // A file that was only renamed, or is no text, has none of that.
        let isGit = s.hasPrefix("diff --git ") && s.contains(/\n(?:rename from |copy from |new file mode |deleted file mode |old mode |Binary files )/)
        return isUnified || isGit ? DetectionScore(0.9, "Unified diff") : nil
    }
}

/// Whether two texts are compared as JSON, decided in one place so the screen and the copied patch always agree.
enum DiffBasis {
    static func json(_ a: String, _ b: String, granularity: String, ignoreOrder: Bool) -> (a: String, b: String, changes: [DiffEngine.JSONChange])? {
        switch granularity {
        case "auto": DiffEngine.comparableJSON(a, b, lenient: false, ignoreOrder: ignoreOrder)
        case "json": DiffEngine.comparableJSON(a, b, lenient: true, ignoreOrder: ignoreOrder)
        default: nil
        }
    }

    /// Which sides were meant to be JSON and are not. Asked for JSON, that is any side that cannot be read; otherwise it is
    /// the one that starts like JSON opposite real JSON. `isLoose`: read leniently, both could be compared as JSON.
    static func mistakes(_ a: String, _ b: String, granularity: String) -> (mistakes: [DiffReport.JSONMistake], isLoose: Bool) {
        guard granularity == "auto" || granularity == "json" else { return ([], false) }
        func startsLikeJSON(_ s: String) -> Bool { s.utf8.first { ![0x20, 0x09, 0x0A, 0x0D].contains($0) }.map { $0 == 0x7B || $0 == 0x5B } ?? false }
        if granularity == "auto", !startsLikeJSON(a) || !startsLikeJSON(b) { return ([], false) }
        func error(_ s: String, _ options: JSONParser.Options) -> ToolError? {
            do { _ = try JSONParser.parse(s, options: options); return nil } catch { return error as? ToolError }
        }
        let options: JSONParser.Options = granularity == "json" ? .json5 : .strict
        let found = [(DiffSide.original, a), (.changed, b)].compactMap { side, s in error(s, options).map { DiffReport.JSONMistake(side: side, error: $0) } }
        if granularity == "auto", found.count != 1 { return ([], false) }
        return (found, granularity == "auto" && found.allSatisfy { error($0.side == .original ? a : b, .json5) == nil })
    }
}
