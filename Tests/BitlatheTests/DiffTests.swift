import XCTest
import BitlatheCore
import BitlatheUI
@testable import BitlatheTools

final class DiffTests: XCTestCase {
    private func lcsLength(_ a: [String], _ b: [String]) -> Int {
        var dp = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0..<a.count { for j in 0..<b.count { dp[i + 1][j + 1] = a[i] == b[j] ? dp[i][j] + 1 : max(dp[i][j + 1], dp[i + 1][j]) } }
        return dp[a.count][b.count]
    }

    /// Replays an edit script and checks it rebuilds both inputs with consistent indices.
    private func assertValid(_ edits: [DiffEngine.Edit<String>], _ a: [String], _ b: [String], file: StaticString = #filePath, line: UInt = #line) {
        var rebuiltA: [String] = [], rebuiltB: [String] = []
        var lastOld = -1, lastNew = -1
        for e in edits {
            switch e.op {
            case .equal:
                rebuiltA.append(e.token); rebuiltB.append(e.token)
                XCTAssertEqual(a[e.oldIndex!], e.token, file: file, line: line); XCTAssertEqual(b[e.newIndex!], e.token, file: file, line: line)
            case .delete: rebuiltA.append(e.token); XCTAssertEqual(a[e.oldIndex!], e.token, file: file, line: line)
            case .insert: rebuiltB.append(e.token); XCTAssertEqual(b[e.newIndex!], e.token, file: file, line: line)
            }
            if let o = e.oldIndex { XCTAssertGreaterThan(o, lastOld, "old indices increase", file: file, line: line); lastOld = o }
            if let n = e.newIndex { XCTAssertGreaterThan(n, lastNew, "new indices increase", file: file, line: line); lastNew = n }
        }
        XCTAssertEqual(rebuiltA, a, file: file, line: line)
        XCTAssertEqual(rebuiltB, b, file: file, line: line)
    }

    func testClassicMyersPaperExample() {
        // Myers 1986: A = ABCABBA, B = CBABAC has shortest edit script of length 5.
        let a = "ABCABBA".map(String.init), b = "CBABAC".map(String.init)
        let edits = DiffEngine.diff(a, b)
        assertValid(edits, a, b)
        XCTAssertEqual(edits.filter { $0.op != .equal }.count, 5)
    }

    func testSmallCases() {
        for (a, b, d) in [("", "", 0), ("abc", "", 3), ("", "abc", 3), ("abc", "abc", 0), ("abc", "abd", 2), ("abc", "xbz", 4), ("kitten", "sitting", 5), ("aaaa", "aa", 2), ("abcdef", "fedcba", 10)] {
            let ta = b.isEmpty && a.isEmpty ? [] : a.map(String.init), tb = b.map(String.init)
            let edits = DiffEngine.diff(a.map(String.init), tb)
            _ = ta
            assertValid(edits, a.map(String.init), tb)
            XCTAssertEqual(edits.filter { $0.op != .equal }.count, d, "\(a) -> \(b)")
        }
    }

    func testRandomisedMinimality() {
        var rng = TT.SplitMix64(seed: 20260101)
        for _ in 0..<300 {
            let n = Int.random(in: 0...25, using: &rng), m = Int.random(in: 0...25, using: &rng)
            let alphabet = Int.random(in: 1...4, using: &rng)
            let a = (0..<n).map { _ in String(Int.random(in: 0..<alphabet, using: &rng)) }
            let b = (0..<m).map { _ in String(Int.random(in: 0..<alphabet, using: &rng)) }
            let edits = DiffEngine.diff(a, b)
            assertValid(edits, a, b)
            XCTAssertEqual(edits.filter { $0.op != .equal }.count, n + m - 2 * lcsLength(a, b), "a=\(a) b=\(b)")
        }
    }

    func testLargeInputWithScatteredChanges() {
        // 20,000 lines, 40 single-line edits spread across the file, including the very first and last lines.
        var rng = TT.SplitMix64(seed: 7)
        let a = (0..<20_000).map { "line \($0) \(UInt32.random(in: 0..<1000, using: &rng))" }
        var b = a
        var changed = Set<Int>([0, 19_999])
        while changed.count < 40 { changed.insert(Int.random(in: 0..<20_000, using: &rng)) }
        for i in changed { b[i] = "CHANGED " + b[i] }
        let start = Date()
        let edits = DiffEngine.diff(a, b)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5, "large diff must stay fast")
        assertValid(edits, a, b)
        XCTAssertEqual(edits.filter { $0.op != .equal }.count, 80, "40 replaced lines = 40 deletes + 40 inserts, not a whole-file rewrite")
    }

    func testLargeInsertAndDelete() {
        let a = (0..<5_000).map { "row \($0)" }
        var b = a
        b.removeSubrange(1_000..<1_050)
        b.insert(contentsOf: (0..<30).map { "new \($0)" }, at: 3_000)
        b[0] = "first changed"
        b[b.count - 1] = "last changed"
        let edits = DiffEngine.diff(a, b)
        assertValid(edits, a, b)
        XCTAssertEqual(edits.filter { $0.op != .equal }.count, 50 + 30 + 4)
    }

    func testTokenisers() {
        XCTAssertEqual(DiffEngine.lines("a\nb\n"), ["a", "b"])
        XCTAssertEqual(DiffEngine.lines("a\r\nb"), ["a", "b"])
        XCTAssertEqual(DiffEngine.lines("a\n\nb"), ["a", "", "b"])
        XCTAssertEqual(DiffEngine.words("foo bar_baz, qux"), ["foo", " ", "bar_baz", ",", " ", "qux"])
        XCTAssertEqual(DiffEngine.characters("héy"), ["h", "é", "y"])
    }

    func testUnifiedFormat() {
        let a = "one\ntwo\nthree\nfour\nfive\nsix\nseven\neight\nnine\nten\n"
        let b = "one\ntwo\nthree\nFOUR\nfive\nsix\nseven\neight\nnine\nten\n"
        let u = DiffEngine.unified(a, b, nameA: "a.txt", nameB: "b.txt", context: 2)
        XCTAssertEqual(u, "--- a.txt\n+++ b.txt\n@@ -2,5 +2,5 @@\n two\n three\n-four\n+FOUR\n five\n six\n")
        XCTAssertEqual(DiffEngine.unified(a, a), "")
        // Ignore flags.
        XCTAssertEqual(DiffEngine.unified("Hello  World\n", "hello world\n", ignoreWhitespace: true, ignoreCase: true), "")
        XCTAssertNotEqual(DiffEngine.unified("Hello\n", "hello\n"), "")
    }

    func testUnifiedHunkSplitting() {
        let a = (1...40).map(String.init).joined(separator: "\n") + "\n"
        var lines = (1...40).map(String.init)
        lines[1] = "two"; lines[37] = "thirty-eight"
        let u = DiffEngine.unified(a, lines.joined(separator: "\n") + "\n", context: 3)
        XCTAssertEqual(u.components(separatedBy: "\n@@").count, 3, "two distant changes produce two hunks (matches `diff -U3`)")
        XCTAssertTrue(u.contains("@@ -1,5 +1,5 @@"))
        XCTAssertTrue(u.contains("@@ -35,6 +35,6 @@"))
    }

    func testJSONStructuralDiff() throws {
        let a = try JSONParser.parse(#"{"a":1,"b":[1,2,3],"c":{"d":"x"},"e":true}"#)
        let b = try JSONParser.parse(#"{"a":2,"b":[1,2,4],"c":{"d":"x","f":null},"g":1}"#)
        let described = Set(DiffEngine.jsonDiff(a, b).map { "\($0.kind.rawValue) \($0.path)" })
        XCTAssertEqual(described, ["changed $.a", "removed $.b[2]", "added $.b[2]", "added $.c.f", "removed $.e", "added $.g"])
        XCTAssertTrue(DiffEngine.jsonDiff(a, a).isEmpty)
        let t = DiffEngine.jsonDiff(try JSONParser.parse(#"{"a":1}"#), try JSONParser.parse(#"{"a":"1"}"#))
        XCTAssertEqual(t.first?.kind, .typeChanged)
    }

    func testJSONArrayRemovalFollowedByEqualElement() throws {
        // Regression: [1,2,3] -> [1,3] used to report no change because the pending delete was dropped.
        let changes = DiffEngine.jsonDiff(try JSONParser.parse("[1,2,3]"), try JSONParser.parse("[1,3]"))
        XCTAssertEqual(changes.map { "\($0.kind.rawValue) \($0.path) \($0.before ?? "")" }, ["removed $[1] 2"])
        let objs = DiffEngine.jsonDiff(try JSONParser.parse(#"{"l":[{"id":1},{"id":2},{"id":3}]}"#), try JSONParser.parse(#"{"l":[{"id":1},{"id":3}]}"#))
        XCTAssertEqual(objs.map { "\($0.kind.rawValue) \($0.path)" }, ["removed $.l[1]"])
    }

    func testToolModes() async throws {
        let tool = TT.tool("text.diff")
        let line = try await tool.run(ToolInput(.text("a\nb\nc"), secondary: .text("a\nB\nc")), options: [:])
        XCTAssertEqual(TT.meta(line, "Added"), "1"); XCTAssertEqual(TT.meta(line, "Removed"), "1")
        XCTAssertTrue(line.text.contains("-b") && line.text.contains("+B"))
        let same = try await tool.run(ToolInput(.text("same"), secondary: .text("same")), options: [:])
        XCTAssertEqual(same.text, "No differences"); XCTAssertEqual(same.isValid, true)
        let word = try await tool.run(ToolInput(.text("the quick fox"), secondary: .text("the slow fox")), options: ["granularity": .string("word")])
        XCTAssertEqual(word.text, "the [-quick-]{+slow+} fox")
        let chr = try await tool.run(ToolInput(.text("cat"), secondary: .text("cut")), options: ["granularity": .string("char")])
        XCTAssertEqual(chr.text, "c[-a-]{+u+}t")
        let json = try await tool.run(ToolInput(.text(#"{"a":1,"b":2}"#), secondary: .text(#"{"b":3}"#)), options: ["granularity": .string("json")])
        XCTAssertEqual(TT.meta(json, "Changes"), "2")
        let ic = try await tool.run(ToolInput(.text("Hello"), secondary: .text("hello")), options: ["ignoreCase": .bool(true)])
        XCTAssertEqual(ic.text, "No differences")
    }

    // MARK: Patches

    /// Applies a patch with the system's `patch` and returns the result: the only real proof that it is valid.
    private func apply(_ patch: String, to a: String, file: StaticString = #filePath, line: UInt = #line) throws -> Data {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("diff-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let target = dir.appendingPathComponent("f"), diff = dir.appendingPathComponent("p")
        try Data(a.utf8).write(to: target)
        try Data(patch.utf8).write(to: diff)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/patch")
        p.arguments = ["--binary", "-s", "-i", diff.path, target.path]
        let out = Pipe(); p.standardOutput = out; p.standardError = out
        try p.run()
        let said = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0, "patch refused: \(String(decoding: said, as: UTF8.self))\n\(patch)", file: file, line: line)
        return (try? Data(contentsOf: target)) ?? Data()
    }

    func testPatchAppliesAndRebuildsTheChangedText() throws {
        let long = (1...60).map { "line \($0)" }
        var edited = long
        edited[1] = "second"; edited.remove(at: 30); edited.insert(contentsOf: ["new a", "", "new b"], at: 50); edited[0] = "FIRST"
        let cases: [(String, String)] = [
            ("a\nb\nc\n", "a\nB\nc\n"),
            ("a\nb\nc", "a\nB\nc"),                      // neither ends with a newline
            ("a\nb", "a\nb\nc"),                          // lines after a last line without a newline
            ("a\nb", "a\nb\nc\n"),
            ("a\nb\nc\n", "a\nb\n"),
            ("", "x\ny\n"),                               // an empty side is numbered 0
            ("a\r\nb\r\nc\r\n", "a\r\nX\r\nc\r\n"),    // Windows line endings
            ("a\n\n\nb\n", "a\n\n\n\nb\n"),
            ("--- x\n+++ y\n", "--- x\n+++ z\n"),
            (long.joined(separator: "\n") + "\n", edited.joined(separator: "\n") + "\n"),
        ]
        for (a, b) in cases {
            for context in [0, 1, 3] {
                let u = DiffEngine.unified(a, b, context: context)
                XCTAssertEqual(try apply(u, to: a), Data(b.utf8), "context \(context), \(a.debugDescription) to \(b.debugDescription)")
            }
        }
    }

    func testPatchKeepsTheOriginalsLineEndings() throws {
        let u = DiffEngine.unified("a\r\nb\r\nc\r\n", "a\nX\nc\n")
        XCTAssertEqual(try apply(u, to: "a\r\nb\r\nc\r\n"), Data("a\r\nX\r\nc\r\n".utf8))
        XCTAssertEqual(DiffEngine.unified("a\r\nb\r\n", "a\nb"), "", "line endings alone are not a changed line")
    }

    func testRandomPatchesApply() throws {
        var rng = TT.SplitMix64(seed: 99)
        for _ in 0..<40 {
            func text() -> String { (0..<Int.random(in: 1...20, using: &rng)).map { _ in ["a", "b", "", "  c", "}"][Int.random(in: 0..<5, using: &rng)] }.joined(separator: "\n") + (Bool.random(using: &rng) ? "\n" : "") }
            let a = text(), b = text()
            guard DiffEngine.lines(a) != DiffEngine.lines(b) else { continue }
            let got = String(decoding: try apply(DiffEngine.unified(a, b), to: a), as: UTF8.self)
            XCTAssertEqual(DiffEngine.lines(got), DiffEngine.lines(b), "\(a.debugDescription) to \(b.debugDescription)")
        }
    }

    func testLinesOfWindowsText() {
        XCTAssertEqual(DiffEngine.lines("a\r\nb\r\n"), ["a", "b"], "no phantom empty line after a final CRLF")
        XCTAssertEqual(DiffEngine.lines(""), [])
        XCTAssertEqual(DiffEngine.lines("\n"), [""])
    }

    func testInsertedFunctionIsMarkedWhole() {
        let a = ["func a() {", "  x", "}", "", "func c() {", "  z", "}"]
        let b = ["func a() {", "  x", "}", "", "func b() {", "  y", "}", "", "func c() {", "  z", "}"]
        let edits = DiffEngine.lineEdits(a, b)
        assertValid(edits, a, b)
        XCTAssertEqual(edits.filter { $0.op == .insert }.map(\.token), ["func b() {", "  y", "}", ""])
    }

    func testLineEditsStayValidAfterSliding() {
        var rng = TT.SplitMix64(seed: 5)
        for _ in 0..<400 {
            func text() -> [String] { (0..<Int.random(in: 0...16, using: &rng)).map { _ in ["a", "", " b"][Int.random(in: 0..<3, using: &rng)] } }
            let a = text(), b = text()
            let edits = DiffEngine.lineEdits(a, b)
            assertValid(edits, a, b)
            XCTAssertEqual(edits.count { $0.op != .equal }, DiffEngine.diff(a, b).count { $0.op != .equal })
        }
    }

    // MARK: The screen's model

    private func report(_ a: String, _ b: String, _ change: (inout DiffSettings) -> Void = { _ in }) -> DiffReport {
        var s = DiffSettings(a: a, b: b)
        change(&s)
        return DiffComputer.compute(s)
    }

    func testSummarySentence() {
        let r = report("host: localhost\nport: 1\ndebug: true\nend\n", "host: example.com\nport: 1\nend\nmore\n")
        XCTAssertEqual(DiffWording.summary(r), "3 changes: 1 line added, 1 edited, 1 removed")
        XCTAssertEqual(DiffWording.summary(report("a\n", "a\nb\nc\n")), "1 change: 2 lines added")
    }

    func testEditedLineIsPairedWithTheLineItCameFrom() {
        let r = report("  timeout: 30\n", "# how long to wait\n  timeout: 45\n")
        guard case .change(_, let pairs)? = r.model.parts.first else { return XCTFail("no change") }
        XCTAssertEqual(pairs.map(\.kind), [.added, .edited])
        XCTAssertEqual(pairs[1].left?.segs?.filter(\.changed).map(\.text), ["30"])
        XCTAssertEqual(pairs[1].right?.segs?.filter(\.changed).map(\.text), ["45"])
    }

    func testUnrelatedLinesShareARowWithoutCountingAsEdited() {
        let r = report("alpha\n", "zebra crossing\n")
        guard case .change(_, let pairs)? = r.model.parts.first else { return XCTFail("no change") }
        XCTAssertEqual(pairs.map(\.kind), [.replaced])
        XCTAssertEqual(DiffWording.summary(r), "1 change: 1 line added, 1 removed")
    }

    func testRowsRebuildBothTexts() {
        var rng = TT.SplitMix64(seed: 11)
        for _ in 0..<200 {
            func text() -> String { (0..<Int.random(in: 1...14, using: &rng)).map { _ in ["a b", "a c", "", "x", "}"][Int.random(in: 0..<5, using: &rng)] }.joined(separator: "\n") }
            let a = text(), b = text()
            let m = report(a, b).model
            for unified in [true, false] {
                let rows = DiffLayout.build(m, unified: unified, context: nil, expanded: []).rows
                XCTAssertEqual(rows.compactMap { $0.left?.text }, DiffEngine.lines(a))
                XCTAssertEqual(rows.compactMap { $0.right?.text }, DiffEngine.lines(b))
                XCTAssertEqual(rows.compactMap { $0.left?.no }, DiffEngine.lines(a).indices.map { $0 + 1 })
            }
        }
    }

    func testJSONIsComparedByStructure() {
        let mini = #"{"b":1,"a":{"x":[1,2]},"id":9007199254740993}"#
        let pretty = "{\n    \"a\": { \"x\": [1, 2] },\n    \"id\": 9007199254740993,\n    \"b\": 1.0\n}\n"
        let same = report(mini, pretty)
        XCTAssertEqual(same.basis, .json)
        XCTAssertTrue(same.model.isIdentical)
        XCTAssertEqual(DiffWording.identical(same), "The same JSON, ignoring key order and spacing")

        let r = report(mini, pretty.replacingOccurrences(of: "[1, 2]", with: "[1, 2, 3]").replacingOccurrences(of: "993", with: "992"))
        XCTAssertEqual(Set(r.jsonChanges.map(\.path)), ["$.a.x[2]", "$.id"], "large ids differ even where doubles cannot tell")
        XCTAssertEqual(DiffWording.summary(r), "2 changes: 1 value added, 1 edited", "the comma after 2 is not a change")

        XCTAssertEqual(report(mini, "not json").basis, .text)
        XCTAssertNil(report(mini, "not json").jsonProblem)
        XCTAssertNotNil(report(mini, "not json") { $0.granularity = "json" }.jsonProblem)
        XCTAssertEqual(report("1", "2").basis, .text, "a lone number is text")
        let asText = report(mini, pretty) { $0.granularity = "word" }
        XCTAssertEqual(asText.basis, .text)
        XCTAssertTrue(asText.bothJSON)
    }

    func testJSONArrayOrderCanBeIgnored() {
        XCTAssertFalse(report("[1,2,3]", "[3,1,2]").model.isIdentical)
        let r = report("[1,2,3]", "[3,1,2]") { $0.ignoreOrder = true }
        XCTAssertTrue(r.model.isIdentical)
        XCTAssertEqual(DiffWording.identical(r), "The same JSON, ignoring key order, spacing and array order")
    }

    func testIdenticalSaysUnderWhichRules() {
        XCTAssertEqual(DiffWording.identical(report("a", "a")), "Every character matches")
        XCTAssertEqual(DiffWording.identical(report("a  b", "a b") { $0.ignoreWhitespace = true }), "Every line matches, ignoring whitespace")
        let r = report("a\r\nb\r\n", "a\nb")
        XCTAssertTrue(r.model.isIdentical)
        XCTAssertEqual(r.footnote, "Original has Windows (CRLF) line endings, Changed has Unix (LF). Only Original ends with a new line")
        XCTAssertEqual(report("a  b\nc", "a b\nc").onlyDiffersBy, "ignoreWhitespace")
        XCTAssertEqual(report("A\nc", "a\nc").onlyDiffersBy, "ignoreCase")
        XCTAssertNil(report("A\nc", "b\nc").onlyDiffersBy)
    }

    func testFoldsHideOnlyWhatIsWorthHiding() {
        let a = (1...40).map { "l\($0)" }
        var b = a
        b[19] = "l20 changed"
        let m = report(a.joined(separator: "\n"), b.joined(separator: "\n")).model
        let l = DiffLayout.build(m, unified: false, context: 3, expanded: [])
        XCTAssertEqual(l.rows.filter(\.isFold).map(\.kind), [.fold(part: 0, count: 16), .fold(part: 2, count: 17)])
        XCTAssertEqual(l.blocks, [4..<5])
        XCTAssertEqual(DiffLayout.build(m, unified: false, context: 3, expanded: [0]).rows.filter(\.isFold).count, 1)
        XCTAssertFalse(DiffLayout.build(m, unified: false, context: 17, expanded: []).rows.contains(where: \.isFold))
    }

    @MainActor
    func testLongLinesTabsAndControlCharacters() {
        let m = DiffMeasure(font: .monospacedSystemFont(ofSize: 13, weight: .regular), width: 200, tabWidth: 4)
        let words = String(repeating: "word ", count: 40)
        let l = DiffShownLine(DiffCell(no: 1, text: words), m)
        XCTAssertGreaterThan(l.starts.count, 1)
        XCTAssertEqual((0..<l.starts.count).map { l.text.substring(with: l.range(of: $0)) }.joined(), words)
        XCTAssertEqual(DiffShownLine.height(of: DiffCell(no: 1, text: words), m), l.starts.count)
        let tab = DiffShownLine(DiffCell(no: 1, text: "a\tb\u{0}"), m)
        XCTAssertEqual(tab.text as String, "a   b\u{2400}")
        XCTAssertEqual(tab.original(4), 2, "selecting from b copies from b, not from inside the tab")
        let ghost = DiffShownLine(DiffCell(no: 1, text: "a \t", segs: [.init(text: "a", changed: false), .init(text: " \t", changed: true)]), m)
        XCTAssertEqual(ghost.text as String, "a·→ ")
        XCTAssertGreaterThan(DiffShownLine(DiffCell(no: 1, text: String(repeating: "漢字", count: 60)), m).starts.count, 1)
    }

    func testMarksMoveWithTyping() {
        let marks = [Annotation(.input, range: 0..<3, style: .removed), Annotation(.input, range: 8..<11, style: .removed)]
        XCTAssertEqual(DiffMarks.moved(marks, from: "one two three", to: "one xtwo three").map(\.range), [0..<3, 9..<12])
        let r = report("a one b\nc", "a two b\nc")
        XCTAssertEqual(DiffMarks.annotations(r, .original).map(\.range), [2..<5])
    }

    func testAppSurfaceOutputIsThePatchOnScreen() async throws {
        let tool = TT.tool("text.diff")
        let on: OptionValues = ["surface": .bool(true), "granularity": .string("auto")]
        let half = try await tool.run(ToolInput(.text("a"), secondary: .text("")), options: on)
        XCTAssertTrue(half.payload.isEmpty, "one side is not a comparison")
        var words = on
        words["granularity"] = .string("word")
        let p = try await tool.run(ToolInput(.text("a b\n"), secondary: .text("a c\n")), options: words)
        XCTAssertEqual(p.text, "--- Original\n+++ Changed\n@@ -1,1 +1,1 @@\n-a b\n+a c\n")
        let j = try await tool.run(ToolInput(.text(#"{"a":1}"#), secondary: .text(#"{"a":2}"#)), options: on)
        XCTAssertTrue(j.text.hasPrefix("--- Original (formatted)\n+++ Changed (formatted)\n@@ -1,3 +1,3 @@\n {\n-  \"a\": 1"), j.text)
    }

    // MARK: The drawn comparison: mouse, selection, position

    /// A comparison in a window that is never shown.
    @MainActor
    private func canvas(_ a: String, _ b: String, unified: Bool = false, width: CGFloat = 900, height: CGFloat = 300) -> (DiffCanvasView, NSWindow) {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled], backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        let v = DiffCanvasView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        w.contentView = v
        v.layoutSubtreeIfNeeded()
        v.document.show(report(a, b), unified: unified, context: 3, expanded: [], config: .current)
        v.layoutSubtreeIfNeeded()
        return (v, w)
    }

    @MainActor
    private func mouse(_ type: NSEvent.EventType, _ v: DiffCanvasView, x: CGFloat, y: CGFloat, clicks: Int = 1) -> NSEvent {
        let p = v.document.convert(NSPoint(x: x, y: y), to: nil)
        return NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: v.window?.windowNumber ?? 0,
                                  context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!   // swiftlint:disable:this force_unwrapping
    }

    @MainActor
    func testDoubleClickEditsThatLineOfThatSide() {
        let (v, w) = canvas("a\nb\nc", "a\nB\nnew\nc")
        defer { w.close() }
        var edited: [String] = []
        v.document.actions.edit = { edited.append("\($0) \($1)") }
        let row = v.document.blockMarks[0].rect
        v.document.mouseDown(with: mouse(.leftMouseDown, v, x: 100, y: row.minY + 5, clicks: 2))
        v.document.mouseDown(with: mouse(.leftMouseDown, v, x: 600, y: row.maxY - 5, clicks: 2))
        v.document.mouseDown(with: mouse(.leftMouseDown, v, x: 100, y: row.maxY - 5, clicks: 2))
        XCTAssertEqual(edited, ["original 2", "changed 3"], "a filler row has no line to edit")
    }

    @MainActor
    func testDraggingSelectsOneSideOnly() {
        let (v, w) = canvas("one\ntwo\nthree", "one\ntwo point five\nthree")
        defer { w.close() }
        let row = v.document.blockMarks[0].rect
        v.document.mouseDown(with: mouse(.leftMouseDown, v, x: 890, y: row.minY - 5))
        v.document.mouseDragged(with: mouse(.leftMouseDragged, v, x: 890, y: row.minY + 5))
        XCTAssertEqual(v.document.selectedText, "\ntwo point five")
        v.document.mouseDown(with: mouse(.leftMouseDown, v, x: 1, y: 1))
        v.document.selectAll(nil)
        XCTAssertEqual(v.document.selectedText, "one\ntwo\nthree")
    }

    @MainActor
    func testSelectAllIncludesFoldedLines() {
        let a = (1...50).map { "l\($0)" }.joined(separator: "\n")
        let (v, w) = canvas(a, a.replacingOccurrences(of: "l25", with: "l25 x"))
        defer { w.close() }
        v.document.selectAll(nil)
        XCTAssertEqual(v.document.selectedText, a)
        XCTAssertEqual((v.document.accessibilityChildren() ?? []).count, 9, "two folds and seven lines")
    }

    @MainActor
    func testNarrowWindowWrapsBothSidesTogether() {
        let long = String(repeating: "word ", count: 60)
        let (v, w) = canvas("a\n\(long)\nz", "a\n\(long)more\nz")
        defer { w.close() }
        let wide = v.document.blockMarks[0].rect.height
        v.setFrameSize(NSSize(width: 500, height: 300))
        v.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(v.document.blockMarks[0].rect.height, wide * 1.5)
    }

    // MARK: State: where texts go

    @MainActor
    func testFilesFillTheEmptySideThenAsk() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("diff-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func file(_ name: String, _ data: Data) throws -> URL { let u = dir.appendingPathComponent(name); try data.write(to: u); return u }
        let one = try file("one.txt", Data("1".utf8)), two = try file("two.txt", Data("2".utf8)), bin = try file("x.bin", Data([0, 159, 1, 0]))
        let wide = try file("wide.txt", "ü".data(using: .utf16) ?? Data())
        let s = DiffState(session: ToolSession(tool: TT.tool("text.diff")))
        s.adoptSession()
        XCTAssertEqual(s.session.option("granularity").stringValue, "auto")
        s.session.setOption("granularity", .string("line")); s.adoptSession()
        XCTAssertEqual(s.session.option("granularity").stringValue, "line", "a choice is not overridden")

        XCTAssertEqual(s.nextSide, .original)
        s.load([bin], into: nil)
        XCTAssertEqual(s.notice[.original], "x.bin is not a text file")
        s.load([one], into: nil)
        XCTAssertEqual(s.nextSide, .changed)
        XCTAssertEqual(s.title(.original), "one.txt")
        s.load([two], into: nil)
        XCTAssertEqual(s.mode, .comparing)
        XCTAssertEqual(s.title(.changed), "two.txt")
        s.load([wide], into: nil)
        XCTAssertEqual(s.pending?.text, "ü")
        XCTAssertEqual([s.text(.original), s.text(.changed)], ["1", "2"], "nothing is overwritten without asking")
        s.resolvePending(.changed)
        XCTAssertEqual(s.text(.changed), "ü")
        s.swap()
        XCTAssertEqual([s.text(.original), s.title(.original), s.title(.changed)], ["ü", "wide.txt", "one.txt"])
        s.clearBoth()
        XCTAssertEqual(s.mode, .collecting)
        for expected in ["ü", "1", "1"] { XCTAssertTrue(s.undo()); XCTAssertEqual(s.text(.original), expected) }
        XCTAssertEqual(s.text(.changed), "2")
        s.load([two, one], into: nil)
        XCTAssertEqual([s.text(.original), s.text(.changed)], ["2", "1"])
    }

    @MainActor
    func testTypingNeverTurnsIntoTheComparisonByItself() {
        let s = DiffState(session: ToolSession(tool: TT.tool("text.diff")))
        s.set(.original, "abc")
        s.typed(.changed, "a")
        XCTAssertEqual(s.mode, .editing)
        XCTAssertFalse(s.undo(), "typing is undone by the editor")
        s.isEditing = false
        XCTAssertEqual(s.mode, .comparing)
        s.edit(.original)
        XCTAssertEqual(s.mode, .editing)
    }
}
