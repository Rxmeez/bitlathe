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

        for set in ["tune", "held", "blind", "what"] where only.isEmpty || only == set {
            let cases = try Self.corpus(corpusPath).filter { $0.set == set }
            var toolRight = 0, allRight = 0, listed = 0, wanted = 0, byRules = 0, rulesRight = 0, asked = 0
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
                let query = set == "what" ? SmartBox.Advisor.identifyQuery(for: c.text, analysis: .notUnderstood, tools: tools)
                                          : SmartBox.Advisor.query(for: c.text, analysis: everything ? .notUnderstood : real ?? .notUnderstood, tools: tools)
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
                let outcome = await helper.ask(query, timeout: 20)
                times.append(seconds(sent))
                if env["BL_ADVISOR_TRACE"] == "1", !quiet { print("EVAL   \(name) → \(outcome)"); fflush(stdout) }
                guard case .reply(let reply) = outcome else { lines.append("\(set) NO REPLY   \(name): \(outcome)"); continue }
                if set == "what" {
                    let guess = SmartBox.Advisor.identification(fromReply: reply, query: query, tools: tools)
                    if let guess, !Set(guess.actions.map(\.tool.id)).isDisjoint(with: c.tools) { toolRight += 1; allRight += 1 }
                    lines.append("what: \(guess?.label ?? "nil") → \(guess?.actions.map(\.tool.id).joined(separator: ", ") ?? "-")   \(name.prefix(60))   \(guess == nil ? reply : "")")
                    continue
                }
                let action = SmartBox.Advisor.action(fromReply: reply, query: query, tools: tools)
                let id = action?.tool.id ?? "none"
                guard c.tools.contains(id) else { lines.append("\(set) WRONG TOOL \(name): \(reply), wanted \(c.tools.joined(separator: "/"))"); continue }
                toolRight += 1
                var wrong = c.options.filter { key, values in
                    !values.contains((action?.options[key] ?? action?.tool.optionFields.first { $0.key == key }?.defaultValue)?.stringValue ?? "")
                }.map { "\($0.0)≠\($0.1.joined(separator: "/"))" }
                if let data = c.data, let action {
                    if data == "open" ? !action.opensTool : action.inputOverride != data { wrong.append("data “\(action.inputOverride ?? "none")”") }
                } else if let action, action.opensTool, action.inputOverride == nil { wrong.append("found no data") }
                // The pick is only good if the tool can do it.
                if wrong.isEmpty, let action, !action.opensTool, let input = action.inputOverride {
                    do { _ = try await action.tool.run(ToolInput(.text(input), secondary: action.secondaryInput.map { .text($0) }), options: action.options) } catch {
                        // Showing where the mistake is, is the answer to "why won't this parse".
                        if action.tool.id != "json.format" { wrong.append("the tool failed: \((error as? ToolError)?.message ?? "\(error)")") }
                    }
                }
                if wrong.isEmpty { allRight += 1 } else { lines.append("\(set) DETAILS    \(name): \(id) \(wrong.joined(separator: ", "))   \(reply)") }
            }
            let n = asked
            lines.append("== \(set): shortlist recall \(listed)/\(wanted)" + (dry ? "" : ", right tool \(toolRight)/\(n) (\(percent(toolRight, n))), and right options and data \(allRight)/\(n) (\(percent(allRight, n)))")
                         + (set == "what" ? "" : "; of \(cases.count) lines the rules answer \(byRules), \(rulesRight) rightly" + (dry ? "" : "; rules and model together \(rulesRight + toolRight)/\(cases.count) (\(percent(rulesRight + toolRight, cases.count)))")))
        }
        if !dry { await helper.stop() }
        let shown = quiet ? lines.filter { $0.hasPrefix("==") } : lines
        print("EVAL " + shown.joined(separator: "\nEVAL "))
        print("EVAL building a query: median \(ms(building, 0.5)) ms, worst \(ms(building, 1)) ms")
        if !times.isEmpty { print("EVAL model latency over \(times.count): median \(ms(times, 0.5)) ms, 90% \(ms(times, 0.9)) ms, worst \(ms(times, 1)) ms, first \(Int(times[0] * 1000)) ms") }
    }

    private func seconds(_ start: ContinuousClock.Instant) -> Double {
        let d = (ContinuousClock.now - start).components
        return Double(d.seconds) + Double(d.attoseconds) / 1e18
    }
    private func percent(_ a: Int, _ b: Int) -> String { b == 0 ? "-" : "\(Int((Double(a) / Double(b) * 100).rounded())) %" }
    private func ms(_ v: [Double], _ q: Double) -> Int { v.isEmpty ? 0 : Int(v.sorted()[min(v.count - 1, Int(Double(v.count) * q))] * 1000) }
}
