import XCTest
@testable import BitlatheCore
@testable import BitlatheTools

/// Runs scripts/advisor-corpus.txt against the real on-device model, through the app's own query, helper and checks.
/// Skipped unless BL_ADVISOR_EVAL is the path of a `bl-advisor`; use scripts/eval-advisor.sh.
final class AdvisorEvalTests: XCTestCase {
    struct Case { let set: String, tools: [String], options: [(String, [String])], data: String?, text: String }

    static func corpus(_ path: String) throws -> [Case] {
        try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") && !$0.isEmpty }.map { line in
            let f = line.split(separator: "|", maxSplits: 4, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard f.count == 5 else { throw ToolError("Bad corpus line: \(line)") }
            let unescape = { (s: String) in s.replacingOccurrences(of: "\\n", with: "\n") }
            let options = f[2].split(separator: " ").map { o -> (String, [String]) in
                let kv = o.split(separator: "=", maxSplits: 1).map(String.init)
                return (kv[0], kv[1].split(separator: ",").map(String.init))
            }
            return Case(set: f[0], tools: f[1].split(separator: ",").map(String.init), options: options, data: f[3].isEmpty ? nil : unescape(f[3]), text: unescape(f[4]))
        }
    }

    func testAdvisorEval() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["BL_ADVISOR_EVAL"], let corpusPath = env["BL_ADVISOR_CORPUS"] else { throw XCTSkip("set BL_ADVISOR_EVAL (scripts/eval-advisor.sh)") }
        let only = env["BL_ADVISOR_SET"] ?? "", quiet = env["BL_ADVISOR_QUIET"] == "1", dry = env["BL_ADVISOR_DRY"] == "1", everything = env["BL_ADVISOR_ALL"] == "1"
        let tools = ToolCatalog.all
        let helper = SmartBox.Advisor.Helper(executable: URL(fileURLWithPath: path))
        if !dry { await helper.prewarm(); try await Task.sleep(for: .seconds(3)) }
        var times: [Double] = [], building: [Double] = [], lines: [String] = []

        for set in ["tune", "quiet", "held", "blind", "quietblind", "fresh", "freshquiet", "what"] where only.isEmpty || only == set {
            let cases = try Self.corpus(corpusPath).filter { $0.set == set }
            var toolRight = 0, allRight = 0, listed = 0, wanted = 0, byRules = 0, rulesRight = 0, asked = 0, answers = 0, answersRight = 0, suggested = 0, suggestedRight = 0
            for c in cases {
                let name = c.text.replacingOccurrences(of: "\n", with: "⏎").prefix(90)
                let real = SmartBox.analyse(c.text, tools: tools)
                // As in the app: the model is only asked when the rules are not sure, or passed over a request above data.
                if set != "what", let real, real.certainty != .unsure, !everything,
                   real.kind == .command || SmartBox.Advisor.query(for: c.text, analysis: real, tools: tools) == nil {
                    byRules += 1
                    let id = real.actions.first?.tool.id ?? "none"
                    if c.tools.contains(id) { rulesRight += 1 } else { lines.append("\(set) RULES SAY  \(name): \(id) (\(real.formatName), \(real.confidence)), wanted \(c.tools.joined(separator: "/"))") }
                    continue
                }
                asked += 1
                let start = ContinuousClock.now
                let analysis = everything ? .notUnderstood : real ?? .notUnderstood
                let query = set == "what" ? SmartBox.Advisor.identifyQuery(for: c.text, analysis: .notUnderstood, tools: tools)
                                          : SmartBox.Advisor.query(for: c.text, analysis: analysis, tools: tools)
                building.append(seconds(start))
                guard let query else {
                    if c.tools == ["none"] { toolRight += 1; allRight += 1 } else { wanted += 1; lines.append("\(set) NOT ASKED  \(name)") }
                    continue
                }
                if c.tools != ["none"] {
                    wanted += 1
                    if !Set(c.tools).isDisjoint(with: query.shortlist) { listed += 1 } else { lines.append("\(set) NOT LISTED \(name) ← \(query.shortlist.joined(separator: " "))") }
                }
                if let dump = env["BL_ADVISOR_DUMP"] {
                    if !FileManager.default.fileExists(atPath: dump) { FileManager.default.createFile(atPath: dump, contents: nil) }
                    let file = try FileHandle(forWritingTo: URL(fileURLWithPath: dump))
                    try file.seekToEnd(); try file.write(contentsOf: query.requestLine(id: String(times.count + building.count))); try file.close()
                }
                if dry { continue }
                // People pause between questions; back to back, each would also wait for the next session to warm up.
                if let pause = env["BL_ADVISOR_PAUSE"].flatMap(Int.init) { try await Task.sleep(for: .milliseconds(pause)) }
                let sent = ContinuousClock.now
                if set == "what" {
                    guard case .reply(let reply) = await helper.ask(query, timeout: 20) else { lines.append("what NO REPLY   \(name)"); continue }
                    times.append(seconds(sent))
                    let guess = SmartBox.Advisor.identification(fromReply: reply, query: query)
                    if guess != nil { toolRight += 1; allRight += 1 }
                    lines.append("what: \(guess ?? "nil, from \(reply)")   ← \(name.prefix(60))")
                    continue
                }
                // As in the app: a pick is tried first, and one that does not work is never seen. The time is the whole
                // of it, with any second question.
                var replies: [String] = []
                let picked = await SmartBox.Advisor.pick(for: query, in: c.text, analysis: analysis, tools: tools) { query in
                    guard case .reply(let reply) = await helper.ask(query, timeout: 20) else { replies.append("no reply"); return nil }
                    replies.append(reply)
                    return reply
                }
                times.append(seconds(sent))
                let action = picked?.action
                // Beside recognised data a pick is never more than a suggestion.
                let isAnswer = picked?.isAnswer == true && analysis.kind == .words
                if let action {
                    let right = c.tools.contains(action.tool.id)
                    if isAnswer { answers += 1; if right { answersRight += 1 } else { lines.append("\(set) WRONG ANSWER \(name): \(action.tool.id)") } }
                    else { suggested += 1; if right { suggestedRight += 1 } }
                    if env["BL_ADVISOR_TRACE"] == "1", right, !isAnswer { lines.append("\(set) SUGGESTED  \(name): \(action.tool.id), left \(SmartBox.Advisor.leftOver(of: query.request, body: "", by: action))") }
                }
                let reply = replies.joined(separator: ", then ")
                if env["BL_ADVISOR_TRACE"] == "1", !quiet { print("EVAL   \(Int(times.last! * 1000)) ms \(query.prompt.count) \(name) → \(reply)"); fflush(stdout) }
                let id = action?.tool.id ?? "none"
                guard c.tools.contains(id) else { lines.append("\(set) WRONG TOOL \(name): \(reply), wanted \(c.tools.joined(separator: "/"))"); continue }
                toolRight += 1
                var wrong = c.options.filter { key, values in
                    !values.contains((action?.options[key] ?? action?.tool.optionFields.first { $0.key == key }?.defaultValue)?.stringValue ?? "")
                }.map { "\($0.0)≠\($0.1.joined(separator: "/"))" }
                if let data = c.data, let action {
                    if data == "open" ? !action.opensTool : action.inputOverride != data { wrong.append("data “\(action.inputOverride ?? "none")”") }
                } else if let action, action.opensTool, action.inputOverride == nil { wrong.append("found no data") }
                if wrong.isEmpty { allRight += 1 } else { lines.append("\(set) DETAILS    \(name): \(id) \(wrong.joined(separator: ", "))   \(reply)") }
            }
            let n = asked
            lines.append("== \(set): shortlist recall \(listed)/\(wanted)" + (dry ? "" : ", right tool \(toolRight)/\(n) (\(percent(toolRight, n))), and right options and data \(allRight)/\(n) (\(percent(allRight, n)))")
                         + (set == "what" || dry ? "" : "; shown as the answer \(answers), of them right \(answersRight); shown as the first suggestion \(suggested), of them right \(suggestedRight)")
                         + (set == "what" ? "" : "; of \(cases.count) lines the rules answer \(byRules), \(rulesRight) rightly" + (dry ? "" : "; rules and model together \(rulesRight + toolRight)/\(cases.count) (\(percent(rulesRight + toolRight, cases.count)))")))
        }
        if !dry { await helper.stop() }
        let shown = quiet ? lines.filter { $0.hasPrefix("==") } : lines
        print("EVAL " + shown.joined(separator: "\nEVAL "))
        print("EVAL building a query: median \(ms(building, 0.5)) ms, worst \(ms(building, 1)) ms")
        if !times.isEmpty { print("EVAL model latency over \(times.count): median \(ms(times, 0.5)) ms, 90% \(ms(times, 0.9)) ms, worst \(ms(times, 1)) ms, first \(Int(times[0] * 1000)) ms") }
    }

    /// What the screen says for each line of a file, without the model: scripts/eval-advisor.sh show:<file>
    func testShow() async throws {
        guard let path = ProcessInfo.processInfo.environment["BL_SHOW"] else { throw XCTSkip("scripts/eval-advisor.sh show:<file>") }
        let tools = ToolCatalog.all
        for t in try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n").map({ $0.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\t", with: "\t") }) {
            guard let rules = SmartBox.analyse(t, tools: tools) else { continue }
            let s = await SmartBox.Advisor.withSuggestions(rules, for: t, tools: tools)
            if ProcessInfo.processInfo.environment["BL_ADVISOR_TRACE"] == "1" {
                let query = SmartBox.Advisor.query(for: t, analysis: rules, tools: tools)
                print("EVAL   heard: \(SmartBox.Advisor.reading(of: t, tools: tools)?.request ?? "nothing"); shortlist: \((query?.shortlist ?? []).map { id in "\(id) \(SmartBox.Advisor.strength(of: id, in: t)) \(query?.named[id]?.mapValues(\.stringValue) ?? [:])" }.joined(separator: ", "))")
            }
            let rows = s.actions.prefix(3).map { $0.key + ($0.unmet.map { " {NOT DONE: \($0)}" } ?? "") + ($0.reason == "Works on any text" ? "*" : "") }.joined(separator: " | ")
            print("EVAL \(s.kind) \(t.prefix(80).replacingOccurrences(of: "\n", with: "⏎")) => \(s.refusal.map { "[\($0.title)] " } ?? "")\(rows)")
        }
    }

    /// Rules and model together, as the screen would show it. Every line of a set, whoever answers it.
    func testWholeSystem() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["BL_WHOLE_EVAL"], let corpusPath = env["BL_ADVISOR_CORPUS"], let set = env["BL_ADVISOR_SET"] else { throw XCTSkip("scripts/eval-advisor.sh whole:<set>") }
        let tools = ToolCatalog.all, useModel = env["BL_WHOLE_MODEL"] != "0", trace = env["BL_ADVISOR_TRACE"] == "1"
        let helper = SmartBox.Advisor.Helper(executable: URL(fileURLWithPath: path))
        if useModel { await helper.prewarm(); try await Task.sleep(for: .seconds(3)) }
        var lines: [String] = [], waits: [Double] = []
        var kinds: [String: (Int, Int)] = [:]
        var n = 0, first = 0, among = 0, missed = 0, wrong = 0, others = 0, othersQuiet = 0

        for c in try Self.corpus(corpusPath) where c.set == set {
            let name = c.text.replacingOccurrences(of: "\n", with: "⏎").prefix(90)
            guard let rules = SmartBox.analyse(c.text, tools: tools) else { continue }
            let screen = await SmartBox.Advisor.withSuggestions(rules, for: c.text, tools: tools)
            var actions = screen.actions, answer: SmartBox.Action? = rules.kind == .words ? nil : screen.actions.first, refusal = screen.refusal
            if refusal == nil, useModel, rules.kind != .command, let query = SmartBox.Advisor.query(for: c.text, analysis: rules, tools: tools) {
                try await Task.sleep(for: .milliseconds(350))
                let sent = ContinuousClock.now
                let pick = await SmartBox.Advisor.pick(for: query, in: c.text, analysis: rules, tools: tools) { query in
                    guard case .reply(let reply) = await helper.ask(query, timeout: 6) else { return nil }
                    return reply
                }
                waits.append(seconds(sent))
                if let pick {
                    if rules.kind == .data { actions = SmartBox.Advisor.beside(actions, with: pick.action, isFresh: true) }
                    else if pick.isAnswer { answer = pick.action }
                    else { actions = SmartBox.Advisor.choices(actions, with: pick.action, request: query.request) }
                } else if let refused = Optional(SmartBox.Advisor.withNoTool(screen, for: c.text, tools: tools)), refused.refusal != nil { refusal = refused.refusal; actions = refused.actions }
            }
            func isRight(_ a: SmartBox.Action) -> Bool {
                guard c.tools.contains(a.tool.id) || a.then.map({ c.tools.contains($0.tool.id) }) == true else { return false }
                // What works on any text would work on the words of the request here, not on its data.
                if rules.kind == .words, a.inputOverride == nil, !a.opensTool, a.tool.io.input != .none { return false }
                // A tool that ran on the request as well as on the data has not answered it.
                if let data = c.data, data != "suggest", data != "unmet", !a.opensTool, a.tool.io.input != .none, (a.inputOverride ?? c.text).trimmingCharacters(in: .whitespacesAndNewlines) != data { return false }
                return c.options.allSatisfy { key, values in values.contains((a.options[key] ?? a.tool.optionFields.first { $0.key == key }?.defaultValue)?.stringValue ?? "") }
            }
            let shown = actions.prefix(3).map { $0.key + ($0.unmet.map { " (not done: \($0))" } ?? "") }.joined(separator: ", ")
            // Three kinds with a rule of their own; every line is printed, because only reading the outputs settles it.
            if c.data == "cannot" || c.tools == ["quiet"] || c.data == "unmet" {
                let told = refusal.map { "[\($0.title)] " } ?? "", lead = answer.map { "answer \($0.key)\($0.unmet.map { " (not done: \($0))" } ?? "") on “\(($0.inputOverride ?? "").prefix(30))”" } ?? shown
                let isGood = switch c.data ?? "" {
                case "cannot": refusal != nil && answer == nil
                case "unmet": answer.map { $0.unmet != nil && isRight($0) } ?? actions.prefix(3).contains { isRight($0) && $0.unmet != nil }
                default: refusal == nil && answer == nil && actions.first.map { $0.reason.hasPrefix("Works on") || c.text.count < 3 } ?? true
                }
                kinds[c.data ?? "quiet", default: (0, 0)].0 += 1
                if isGood { kinds[c.data ?? "quiet"]!.1 += 1 }
                lines.append("\(isGood ? "ok   " : "CHECK") \(c.data ?? "quiet") \(name): \(told)\(lead)")
                continue
            }
            if c.tools == ["none"] {
                others += 1
                if let answer { lines.append("WRONG ANSWER \(name): \(answer.key)") } else { othersQuiet += 1 }
                continue
            }
            n += 1
            if let answer, c.data != "suggest", isRight(answer) { first += 1; if trace { lines.append("RIGHT        \(name): \(answer.key) on “\((answer.inputOverride ?? "").prefix(40))”") }; continue }
            if answer == nil || answer?.unmet != nil, let hit = actions.prefix(3).first(where: isRight) {
                among += 1
                if trace { lines.append("SUGGESTED    \(name): \(shown)") }
                if c.data == "suggest", hit.unmet == nil { lines.append("NOT SAID     \(name): \(shown)") }
                continue
            }
            // An answer that says itself what it did not do misleads nobody, but it is no help either: it counts as unanswered.
            if let answer, answer.unmet == nil { wrong += 1; lines.append("WRONG ANSWER \(name): \(answer.key) on “\((answer.inputOverride ?? "").prefix(30))”; \(shown)") } else { missed += 1; lines.append("UNANSWERED   \(name): \(shown)") }
        }
        if useModel { await helper.stop() }
        for (kind, count) in kinds.sorted(by: { $0.key < $1.key }) { lines.append("== \(kind): \(count.1) of \(count.0)") }
        lines.append("== whole \(set)\(useModel ? "" : ", without the model"): of \(n) requests, right first \(first) (\(percent(first, n))), right among the first three \(among) (\(percent(among, n))), unanswered \(missed) (\(percent(missed, n))), confidently wrong \(wrong) (\(percent(wrong, n))); of \(others) no tool can do, \(othersQuiet) not answered")
        print("EVAL " + lines.joined(separator: "\nEVAL "))
        if !waits.isEmpty { print("EVAL the model was asked \(waits.count) times: median \(ms(waits, 0.5)) ms, 90% \(ms(waits, 0.9)) ms, worst \(ms(waits, 1)) ms") }
    }

    private func seconds(_ start: ContinuousClock.Instant) -> Double {
        let d = (ContinuousClock.now - start).components
        return Double(d.seconds) + Double(d.attoseconds) / 1e18
    }
    private func percent(_ a: Int, _ b: Int) -> String { b == 0 ? "-" : "\(Int((Double(a) / Double(b) * 100).rounded())) %" }
    private func ms(_ v: [Double], _ q: Double) -> Int { v.isEmpty ? 0 : Int(v.sorted()[min(v.count - 1, Int(Double(v.count) * q))] * 1000) }
}
