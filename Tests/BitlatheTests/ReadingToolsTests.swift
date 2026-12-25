import AppKit
import XCTest
@testable import BitlatheCore
@testable import BitlatheTools
@testable import BitlatheUI

/// Things that are pasted to be read: tables, logs, code, and the verdict of a check.
final class ReadingToolsTests: XCTestCase {
    private let tools = ToolCatalog.all
    private let log = """
    2026-01-05T07:11:01.004Z INFO  [api] listening on :8080
    2026-01-05T07:11:02.123Z ERROR [api] timeout after 3000ms
        at fetchItems (/app/items.js:42:11)
    2026-01-05T07:11:03.410Z WARN  [db] slow query 812ms, no error
    2026-01-05T07:11:04.001Z INFO  [api] 200 12ms
    """

    private func first(_ text: String) throws -> SmartBox.Action { try XCTUnwrap(SmartBox.analyse(text, tools: tools)?.actions.first, text) }

    // MARK: Tables

    func testATableCopiesItsDataAndNotTheDrawing() async throws {
        let csv = "name,age\nBob,4\nAlice,30\nCy,127"
        let plain = try await CSVViewerTool().run(ToolInput(text: csv), options: .init())
        XCTAssertEqual(plain.whole?.text, csv)
        var o = CSVViewerTool.Options()
        o.sort = "-age"
        let sorted = try await CSVViewerTool().run(ToolInput(text: csv), options: o)
        XCTAssertEqual(sorted.whole?.text, "name,age\nCy,127\nAlice,30\nBob,4", "numbers, not letters, and as seen")
        o.sort = "size"
        do { _ = try await CSVViewerTool().run(ToolInput(text: csv), options: o); XCTFail("there is no such column") } catch {}
    }

    // MARK: Checks

    func testACheckSaysYesOrNo() async throws {
        for (id, good, bad, name) in [("json.format", "{\"a\":1}", "{\"a\":1", "JSON"), ("yaml.format", "a: 1", "a: 1\n b: [", "YAML"),
                                      ("toml.format", "a = 1", "a = ", "TOML"), ("xml.format", "<a/>", "<a><b></a>", "XML")] {
            let tool = try XCTUnwrap(tools.first { $0.id == id })
            let options: OptionValues = ["mode": .string("validate")]
            let output = try await tool.run(ToolInput(text: good), options: tool.optionFields.defaults.merging(options) { $1 })
            let yes = try XCTUnwrap(SmartBox.verdict(tool, options: options, output: output, failed: false), id)
            XCTAssertTrue(yes.isGood); XCTAssertEqual(yes.title, "Valid \(name)")
            var failed = false
            do { failed = try await tool.run(ToolInput(text: bad), options: tool.optionFields.defaults.merging(options) { $1 }).isValid == false } catch { failed = true }
            XCTAssertTrue(failed, id)
            XCTAssertEqual(SmartBox.verdict(tool, options: options, output: nil, failed: true)?.title, "Not valid \(name)")
            XCTAssertNil(SmartBox.verdict(tool, options: [:], output: output, failed: false), "nobody asked")
        }
    }

    func testAskedToCheckBrokenYAMLItSaysWhatIsWrongWithIt() throws {
        let a = try first("validate yaml\na: 1\nb:\n  - x\n - y")
        XCTAssertEqual(a.tool.id, "yaml.format")
        XCTAssertEqual(a.options["mode"]?.stringValue, "validate")
    }

    // MARK: Logs

    func testALogIsReadAndItsErrorsAreOneChoiceAway() async throws {
        let actions = try XCTUnwrap(SmartBox.analyse(log, tools: tools)).actions
        XCTAssertEqual(actions.first?.headline, "Log")
        XCTAssertEqual(actions.prefix(3).map(\.title), ["Log Viewer", "Errors", "Warnings"])
        let all = try await LogViewerTool().run(ToolInput(text: log), options: .init())
        XCTAssertEqual(all.text, log)
        XCTAssertEqual(all.metadata.map(\.value), ["1", "1"])
        var o = LogViewerTool.Options()
        o.level = "errors"
        let errors = try await LogViewerTool().run(ToolInput(text: log), options: o)
        XCTAssertEqual(errors.text.split(separator: "\n").count, 2, "the trace belongs to its error")
        o = .init(); o.query = "slow"
        let found = try await LogViewerTool().run(ToolInput(text: log), options: o)
        XCTAssertTrue(found.text.contains("812ms") && !found.text.contains("ERROR"))
    }

    func testAChoiceOfErrorsIsNotRememberedForTheNextLog() throws {
        let learned: SmartBox.Learned = ["log.view": ["log.view|level=errors": 9]]
        let a = try XCTUnwrap(SmartBox.analyse(log, tools: tools, learned: learned)?.actions.first)
        XCTAssertNil(a.options["level"])
    }

    func testLevelsAreMarksAndNotWords() {
        let lines: [(String, LogText.Level?)] = [
            ("10:00 ERROR x", .error), ("[error] x", .error), ("level=warn msg=x", .warning), ("{\"level\":\"error\"}", .error), ("fatal: not a git repository", .error),
            ("ValueError: bad", .error), ("2026-01-01 10:00:00 INFO no error found", .info), ("the error was mine", nil), ("0 warnings", nil),
            ("1.2.3.4 - - [10/Oct/2023:13:55:36 +0000] \"GET / HTTP/1.1\" 500 12", .error), ("1.2.3.4 - - [10/Oct/2023:13:55:36 +0000] \"GET / HTTP/1.1\" 200 512", nil),
        ]
        for (line, level) in lines { XCTAssertEqual(LogText.level(of: line[...]), level, line) }
    }

    func testAnAloneTraceIsNamedAndJSONInALineIsStillLiftedOut() throws {
        XCTAssertEqual(try first("Traceback (most recent call last):\n  File \"app.py\", line 10, in <module>\nValueError: bad").headline, "Stack trace")
        XCTAssertEqual(try first("2026-01-01 10:00:00 INFO payload={\"a\":1}").tool.id, "json.format")
        let mostly = (0..<8).map { "2026-01-01 10:00:0\($0) INFO started \($0)" } + ["2026-01-01 10:00:09 INFO {\"a\":1}"]
        XCTAssertEqual(try first(mostly.joined(separator: "\n")).tool.id, "log.view", "one line with JSON does not make the others disappear")
    }

    // MARK: Code

    func testCodeIsNamedAndLeftAsItIs() async throws {
        let swift = "    func a() -> Int {\n        return 1\n    }"
        let a = try first(swift)
        XCTAssertEqual(a.headline, "Swift code")
        XCTAssertTrue(a.formatsInPlace)
        let plain = try await CodeViewerTool().run(ToolInput(text: swift), options: .init())
        XCTAssertEqual(plain.text, swift); XCTAssertEqual(plain.language, .swift)
        var o = CodeViewerTool.Options()
        o.outdent = true
        let out = try await CodeViewerTool().run(ToolInput(text: swift), options: o)
        XCTAssertEqual(out.text, "func a() -> Int {\n    return 1\n}")
    }

    func testTheModelIsNotAskedAboutTheFirstLineOfCode() throws {
        let python = "def add(a, b):\n    \"\"\"Adds two numbers.\"\"\"\n    return a + b\n\nprint(add(1, 2))"
        for text in [python, log] {
            let analysis = try XCTUnwrap(SmartBox.analyse(text, tools: tools))
            XCTAssertNil(SmartBox.Advisor.query(for: text, analysis: analysis, tools: tools))
        }
    }

    // MARK: Colours

    private func token(_ word: String, in text: String, _ language: CodeLanguage) -> Highlighter.Token? {
        Highlighter.Token(rawValue: Highlighter.tokens(in: text, language: language)[(text as NSString).range(of: word).location])
    }

    func testWordsInCommentsAndStringsAreNotKeywords() {
        let swift = "let a = \"for // you\" // let it be\n#if DEBUG\nfoo(a)"
        XCTAssertEqual(token("let a", in: swift, .swift), .keyword)
        XCTAssertEqual(token("for", in: swift, .swift), .string)
        XCTAssertEqual(token("// you", in: swift, .swift), .string)
        XCTAssertEqual(token("let it", in: swift, .swift), .comment)
        XCTAssertNotEqual(token("#if", in: swift, .swift), .comment, "# starts no comment in Swift")
        XCTAssertEqual(token("# for", in: "a = 1 # for you", .python), .comment)
        XCTAssertEqual(token("ERROR", in: log, .log), .error)
        XCTAssertEqual(token("WARN", in: log, .log), .warning)
        XCTAssertNotEqual(token("error", in: log, .log), .error)
    }

    /// Only what is on screen is coloured in a very long text. In one long line that may start inside a string.
    func testAPartOfALongTextHasTheColoursOfTheWhole() {
        let row = "{\"name\":\"a, \\\"b\\\": 12\",\"n\":12,\"ok\":true},"
        for text in [String(repeating: row, count: 3000), String(repeating: row + "\n", count: 3000)] {
            let ns = text as NSString, all = Highlighter.tokens(in: text, language: .json)
            for at in [0, 40_001, 40_013, 60_500, ns.length - 600] {
                let seen = NSRange(location: at, length: 500), range = Highlighter.whole(seen, in: ns, language: .json)
                XCTAssertTrue(range.location <= seen.location && NSMaxRange(range) >= NSMaxRange(seen) && range.length < 20_000)
                var painted = [UInt8](repeating: 0xFF, count: ns.length)
                for run in Highlighter.runs(in: ns.substring(with: range), language: .json) { for k in run.range { painted[range.location + k] = run.token.rawValue } }
                for k in at..<at + 500 { XCTAssertEqual(Highlighter.Token(rawValue: painted[k]), Highlighter.Token(rawValue: all[k]), "at \(k)") }
            }
        }
    }

    func testTheHexViewEndsWithItsLastLine() async throws {
        let out = try await HexViewerTool().run(ToolInput(text: "hello"), options: .init())
        XCTAssertFalse(out.text.hasSuffix("\n"))
        XCTAssertFalse(out.metadata.contains { $0.value.contains("%") })
    }
}

final class CodeLanguageTests: XCTestCase {
    /// This app is a good sample of Swift: naming any of it as another language is a wrong answer given calmly.
    func testOurOwnSourcesAreSwift() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        var wrong: [String] = [], unnamed: [String] = []
        for file in files {
            let name = Detect.otherLanguage(try String(contentsOf: file, encoding: .utf8))
            if name == nil { unnamed.append(file.lastPathComponent) } else if name != "Swift" { wrong.append("\(file.lastPathComponent): \(name ?? "")") }
        }
        XCTAssertGreaterThan(files.count, 100)
        XCTAssertTrue(wrong.isEmpty, wrong.joined(separator: ", "))
        XCTAssertLessThan(unnamed.count, files.count / 20, unnamed.joined(separator: ", "))
    }
}

/// The same things on their tools' own screens.
final class ReadingScreensTests: XCTestCase {
    private let log = "2026-01-05T07:11:01.004Z INFO  [api] listening\n2026-01-05T07:11:02.123Z ERROR [api] timeout\n2026-01-05T07:11:03.410Z WARN  [db] slow query"

    @MainActor
    private func settled(_ id: String, _ text: String, _ options: OptionValues = [:]) async throws -> ToolSession {
        let s = ToolSession(tool: TT.tool(id))
        for (key, value) in options { s.setOption(key, value) }
        s.inputText = text
        for _ in 0..<300 where s.output == nil { try await Task.sleep(for: .milliseconds(10)) }
        return s
    }

    @MainActor
    func testALogIsEditedWhereItStandsUnlessOnlyAPartOfItShows() async throws {
        let whole = try await settled("log.view", log)
        XCTAssertEqual(whole.layout, .document)
        XCTAssertTrue(whole.sourceIsOpen, "what is read is what is edited")
        whole.toggleSource()
        XCTAssertTrue(whole.sourceIsOpen, "there is no other text to turn to")
        XCTAssertEqual(whole.inputLanguage, .log, "in its colours")
        for options in [["level": .string("errors")], ["query": .string("slow")]] as [OptionValues] {
            let part = try await settled("log.view", log, options)
            XCTAssertFalse(part.isReadInPlace, "a change to a part has no place in the whole")
        }
        let code = try await settled("code.view", "struct A {\n    let b: Int\n}")
        XCTAssertTrue(code.isReadInPlace)
        XCTAssertEqual(code.inputLanguage, .swift)
        XCTAssertEqual(code.labels.result, "Swift code", "as on the home page")
    }

    @MainActor
    func testATableIsAsWideAsItsTextAndAPageStaysInTheColumn() async throws {
        let short = try await settled("csv.viewer", "a,b\n1,2")
        XCTAssertFalse(PageColumn.wantsWindow(short, source: short.inputText))
        let long = "a,b\n" + String(repeating: "1,2\n", count: 60)
        let table = try await settled("csv.viewer", long)
        XCTAssertTrue(PageColumn.wantsWindow(table, source: long))
        let page = try await settled("markdown.preview", "# A\n" + String(repeating: "text\n\n", count: 60))
        XCTAssertFalse(PageColumn.wantsWindow(page, source: page.inputText))
    }
}
