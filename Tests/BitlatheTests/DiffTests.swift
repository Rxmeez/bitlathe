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
        XCTAssertEqual(DiffEngine.words("f(x)])"), ["f", "(", "x", ")", "]", ")"], "a bracket is a bracket, whatever is next to it")
        XCTAssertEqual(DiffEngine.words("19.99, 1.2.3 a.b"), ["19.99", ",", " ", "1", ".", "2", ".", "3", " ", "a", ".", "b"])
        XCTAssertEqual(DiffEngine.words("10.0.0.1").joined(), "10.0.0.1")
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
        XCTAssertEqual(described, ["changed $.a", "changed $.b[2]", "added $.c.f", "removed $.e", "added $.g"])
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

    private enum Applier: CaseIterable { case patch, git }

    /// Applies a patch with the system's `patch` or with git and returns the result: the only real proof that it is valid.
    /// The patch has to call its file "f".
    private func apply(_ patch: String, to a: String, with applier: Applier = .patch, file: StaticString = #filePath, line: UInt = #line) throws -> Data {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("diff-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let target = dir.appendingPathComponent("f"), diff = dir.appendingPathComponent("p")
        try Data(a.utf8).write(to: target)
        try Data(patch.utf8).write(to: diff)
        let p = Process()
        switch applier {
        case .patch:
            p.executableURL = URL(fileURLWithPath: "/usr/bin/patch")
            p.arguments = ["--binary", "-s", "-i", diff.path, target.path]
        case .git:
            p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            p.arguments = ["-c", "core.autocrlf=false", "apply", "--whitespace=nowarn", diff.path]
            p.currentDirectoryURL = dir
            p.environment = ["GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_SYSTEM": "/dev/null", "HOME": dir.path, "PATH": "/usr/bin:/bin"]
        }
        let out = Pipe(); p.standardOutput = out; p.standardError = out
        try p.run()
        let said = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0, "\(applier) refused: \(String(decoding: said, as: UTF8.self))\n\(patch)", file: file, line: line)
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
            ("a\nb\n", "a\nb"),                           // only the last newline goes, or comes
            ("a\nb", "a\nb\n"),
            ("a\nb\nc\n", "a\nB\nc"),                     // an edit, and only one side ends with a newline
            ("a\nb\nc", "a\nB\nc\n"),
            ("", "x\ny\n"),                               // an empty side is numbered 0
            ("a\r\nb\r\nc\r\n", "a\r\nX\r\nc\r\n"),    // Windows line endings
            ("a\r\nb\r\nc\r\n", "a\nb\nc\n"),          // from Windows to Unix, and back
            ("a\nb\nc\n", "a\r\nX\r\nc\r\n"),
            ("a\r\nb\nc\r\n", "a\nb\nc\r\n"),          // a file with both
            ("a\n\n\nb\n", "a\n\n\n\nb\n"),
            ("--- x\n+++ y\n", "--- x\n+++ z\n"),
            (long.joined(separator: "\n") + "\n", edited.joined(separator: "\n") + "\n"),
        ]
        for (a, b) in cases {
            for context in [0, 1, 3] {
                let u = DiffEngine.unified(a, b, nameA: "f", nameB: "f", context: context)
                // git refuses patches without context, and one that fills an empty file it takes for a new one.
                for applier in Applier.allCases where applier == .patch || (context == 3 && !a.isEmpty) {
                    XCTAssertEqual(try apply(u, to: a, with: applier), Data(b.utf8), "\(applier), context \(context), \(a.debugDescription) to \(b.debugDescription)")
                }
            }
        }
    }

    func testMissingNewlineIsSaidOnlyOfTheSideThatLacksIt() {
        let gone = "\\ No newline at end of file\n"
        XCTAssertEqual(DiffEngine.unified("a\nb\n", "a\nb"), "--- a\n+++ b\n@@ -1,2 +1,2 @@\n a\n-b\n+b\n" + gone)
        XCTAssertEqual(DiffEngine.unified("a\nb", "a\nb\n"), "--- a\n+++ b\n@@ -1,2 +1,2 @@\n a\n-b\n" + gone + "+b\n")
        XCTAssertEqual(DiffEngine.unified("a\nb", "x\nb"), "--- a\n+++ b\n@@ -1,2 +1,2 @@\n-a\n+x\n b\n" + gone)
    }

    func testPatchIgnoringWhitespaceKeepsTheOriginalsLineEndings() throws {
        let u = DiffEngine.unified("a\r\nb\r\nc\r\n", "a\nX\nc\n", nameA: "f", nameB: "f", ignoreWhitespace: true)
        XCTAssertEqual(try apply(u, to: "a\r\nb\r\nc\r\n"), Data("a\r\nX\r\nc\r\n".utf8))
        XCTAssertEqual(DiffEngine.unified("a\r\nb\r\n", "a\nb", ignoreWhitespace: true), "", "line endings are whitespace")
    }

    func testRandomPatchesApply() throws {
        var rng = TT.SplitMix64(seed: 99)
        for n in 0..<60 {
            func text() -> String {
                let lines = (0..<Int.random(in: 1...20, using: &rng)).map { _ in ["a", "b", "", "  c", "}"][Int.random(in: 0..<5, using: &rng)] + (Int.random(in: 0..<5, using: &rng) == 0 ? "\r\n" : "\n") }
                return Bool.random(using: &rng) ? lines.joined() : String(lines.joined().dropLast())
            }
            let a = text(), b = text()
            guard a != b, !a.isEmpty, !b.isEmpty else { continue }
            let u = DiffEngine.unified(a, b, nameA: "f", nameB: "f")
            XCTAssertEqual(try apply(u, to: a, with: n % 2 == 0 ? .patch : .git), Data(b.utf8), "\(a.debugDescription) to \(b.debugDescription)")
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
        XCTAssertEqual(DiffWording.summary(r), "3 lines changed: 1 added, 1 edited, 1 removed")
        XCTAssertEqual(DiffWording.summary(report("a\n", "a\nb\nc\n")), "2 lines added")
    }

    func testEditedLineIsPairedWithTheLineItCameFrom() {
        let r = report("  timeout: 30\n", "# how long to wait\n  timeout: 45\n")
        guard case .change(_, let pairs)? = r.model.parts.first else { return XCTFail("no change") }
        XCTAssertEqual(pairs.map(\.kind), [.added, .edited])
        XCTAssertEqual(pairs[1].left?.segs?.filter(\.changed).map(\.text), ["30"])
        XCTAssertEqual(pairs[1].right?.segs?.filter(\.changed).map(\.text), ["45"])
    }

    /// Every row that is not the same on both sides counts once, as what it looks like.
    func testSummaryAddsUpToTheRowsOnScreen() {
        var rng = TT.SplitMix64(seed: 5)
        for _ in 0..<200 {
            func text() -> String { (0..<Int.random(in: 1...14, using: &rng)).map { _ in ["a: 1", "a: 2", "", "x y z", "}"][Int.random(in: 0..<5, using: &rng)] }.joined(separator: "\n") }
            let m = report(text(), text()).model
            let rows = DiffLayout.build(m, unified: false, context: nil, expanded: []).rows.count { $0.kind != .equal }
            XCTAssertEqual(m.changed, rows)
        }
        XCTAssertEqual(DiffWording.summary(report("a: 1\nb: 2", "a: 3\nb: 4")), "2 lines edited")
        XCTAssertEqual(DiffWording.summary(report("a: 1\nb\nc", "a: 3\nb"), brief: true), "2 lines changed")
    }

    // MARK: Marks

    /// What is marked on each side of the first changed row.
    private func marks(_ a: String, _ b: String, _ change: (inout DiffSettings) -> Void = { _ in }) -> [[String]] {
        guard case .change(_, let pairs)? = report(a, b, change).model.parts.first(where: { if case .change = $0 { true } else { false } }), let p = pairs.first else { return [] }
        return [p.left, p.right].map { $0?.segs?.filter(\.changed).map(\.text) ?? [] }
    }

    func testTheValueOfASettingIsAlwaysMarked() {
        XCTAssertEqual(marks("host: localhost", "host: api.example.com"), [["localhost"], ["api.example.com"]])
        XCTAssertEqual(marks("DEBUG=1", "DEBUG=off"), [["1"], ["off"]])
        XCTAssertEqual(marks(#"  "name": "Ada","#, #"  "name": "Grace Hopper","#), [["Ada"], ["Grace Hopper"]])
        XCTAssertEqual(marks("see http://a.b", "ftp://c"), [[], []], "a URL is not a setting")
    }

    func testPunctuationThatStayedIsNotMarked() {
        XCTAssertEqual(marks("return sum([x for x in xs])", "return sum([y for y in xs if y])").flatMap { $0 }.filter { $0.contains("]") || $0.contains(")") }, [])
        XCTAssertEqual(marks(#"print("total", total)"#, #"print(f"total {total}")"#).flatMap { $0 }.filter { $0.hasSuffix(")") }, [])
    }

    func testMarksDoNotJoinAcrossASpace() {
        XCTAssertEqual(marks("GET /users 200 27ms", "GET /users 500 29ms"), [["200", "27ms"], ["500", "29ms"]])
        XCTAssertEqual(marks("hello world", "hello there world"), [[], ["there"]])
    }

    func testMarkedPartsRebuildTheLine() {
        var rng = TT.SplitMix64(seed: 21)
        for _ in 0..<300 {
            func line() -> String { "k: " + (0..<Int.random(in: 1...8, using: &rng)).map { _ in ["a", " ", "])", "1.5", ", ", "b(c)"][Int.random(in: 0..<6, using: &rng)] }.joined() }
            let a = line(), b = line()
            guard a != b, case .change(_, let pairs)? = report(a, b).model.parts.first else { continue }
            for (cell, text) in [(pairs[0].left, a), (pairs[0].right, b)] { if let segs = cell?.segs { XCTAssertEqual(segs.map(\.text).joined(), text) } }
        }
    }

    func testUnrelatedLinesShareARowAndCountOnce() {
        let r = report("alpha\n", "zebra crossing\n")
        guard case .change(_, let pairs)? = r.model.parts.first else { return XCTFail("no change") }
        XCTAssertEqual(pairs.map(\.kind), [.replaced])
        XCTAssertEqual(DiffWording.summary(r), "1 line edited")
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
        XCTAssertEqual(DiffWording.summary(r), "2 values changed: 1 added, 1 edited", "the comma after 2 is not a change")

        XCTAssertEqual(report(mini, "not json").basis, .text)
        XCTAssertEqual(report(mini, "not json").mistakes, [], "a text that never was JSON is no mistake")
        XCTAssertEqual(report(mini, "not json") { $0.granularity = "json" }.mistakes.map(\.side), [.changed])
        XCTAssertEqual(report("1", "2").basis, .text, "a lone number is text")
        let asText = report(mini, pretty) { $0.granularity = "word" }
        XCTAssertEqual(asText.basis, .text)
        XCTAssertTrue(asText.bothJSON)
    }

    func testBrokenJSONSaysWhichSideAndWhere() {
        let good = "{\n  \"a\": 1,\n  \"b\": 2\n}", bad = "{\n  \"a\": 1\n  \"b\": 2\n}"
        let r = report(good, bad)
        XCTAssertEqual(r.basis, .text)
        XCTAssertFalse(r.model.isIdentical, "the texts are still compared")
        XCTAssertEqual(r.mistakes.map(\.side), [.changed])
        XCTAssertEqual(r.mistakes.first?.error.line, 3)
        XCTAssertEqual(DiffWording.mistakes(r), "Changed is not valid JSON")
        XCTAssertFalse(r.isLooseJSON)
        XCTAssertTrue(report(good, "{a: 1, b: 2,}").isLooseJSON, "it can be read as JSON5")
        XCTAssertEqual(report("[1] first", "[2] second").mistakes, [], "log lines are not JSON")
    }

    func testJSONNumbersStayAsWritten() {
        let r = report(#"{"a":1.0,"b":1,"c":2,"d":1e3}"#, #"{"a":1.0,"b":1.0,"c":3,"d":1000}"#)
        XCTAssertEqual(r.jsonChanges.map(\.path), ["$.c"])
        XCTAssertTrue(r.left.contains("\"b\": 1,") && r.right.contains("\"b\": 1.0,"), r.right)
        XCTAssertTrue(r.left.contains("1e3") && r.right.contains("1000"))
        XCTAssertEqual(DiffWording.summary(r), "1 value edited")
        XCTAssertEqual(r.model.changed, 1, "1 and 1.0 are the same, on screen too")
    }

    func testJSONPathsPointIntoTheChangedText() throws {
        let a = try JSONParser.parse(#"[{"id":1,"mail":"a"},{"id":2,"mail":"b"},{"id":3,"mail":"c"}]"#)
        let b = try JSONParser.parse(#"[{"id":0,"mail":"z"},{"id":1,"mail":"a"},{"id":2,"mail":"B"}]"#)
        let changes = DiffEngine.jsonDiff(a, b)
        XCTAssertEqual(changes.map { "\($0.kind.rawValue) \($0.path) \($0.oldPath ?? "")" }, ["added $[0] ", "changed $[2].mail $[1].mail", "removed $[2] "])
    }

    func testCodeIsRecognisedAndProseIsNot() {
        XCTAssertEqual(DiffSyntax.guess("host: a\nport: 1", ""), .yaml)
        XCTAssertEqual(DiffSyntax.guess("SELECT a FROM b\nWHERE c = 1", ""), .sql)
        XCTAssertNotEqual(DiffSyntax.guess("func a() {\n  return 1\n}\nlet x = 2;", ""), .plain)
        XCTAssertEqual(DiffSyntax.guess("Dear all,\nif you can, return the class list for me.", ""), .plain)
        XCTAssertEqual(DiffSyntax.guess("anything", "", names: ["a.py"]), .python)
    }

    func testJSONArrayOrderCanBeIgnored() {
        XCTAssertFalse(report("[1,2,3]", "[3,1,2]").model.isIdentical)
        let r = report("[1,2,3]", "[3,1,2]") { $0.ignoreOrder = true }
        XCTAssertTrue(r.model.isIdentical)
        XCTAssertEqual(DiffWording.identical(r), "The same JSON, ignoring key order, spacing and array order")
    }

    /// The function went below `main`: that is one change, and not eight.
    func testABlockThatMovedIsSaidToHaveMoved() {
        let head = "import os\nimport sys\n\n", load = "def load(path):\n    with open(path) as f:\n        return f.read()\n\n", main = "def main():\n    data = load(sys.argv[1])\n    print(len(data))\n    return 0\n\n"
        let end = "if __name__ == '__main__':\n    main()\n"
        let r = report(head + load + main + end, head + main + load + end)
        XCTAssertEqual(DiffWording.summary(r), "4 lines moved")
        let pairs = r.model.parts.flatMap { part -> [DiffPair] in if case .change(_, let p) = part { p } else { [] } }
        XCTAssertEqual(pairs.compactMap(\.left?.move), (0..<4).map { .init(line: 9, index: $0, count: 4) })
        XCTAssertEqual(pairs.compactMap(\.right?.move), (0..<4).map { .init(line: 4, index: $0, count: 4) })
        XCTAssertFalse(pairs.contains { $0.left != nil && $0.right != nil }, "a moved line faces nothing")

        // Something else changed as well, right where the block was.
        let more = report(head + load + main + end, head + "VERSION = 3\n\n" + main.replacingOccurrences(of: "return 0", with: "return 1") + load + end)
        XCTAssertEqual(DiffWording.summary(more), "6 lines changed: 2 added, 1 edited, 3 moved")

        // Too short, or there more than once.
        XCTAssertEqual(report("a\nb\n}\n}\nx\ny\nz\nw", "x\ny\nz\nw\na\nb\n}\n}").model.moved, 0)
        XCTAssertEqual(report(load + load + "x\ny\nz\nu\nv\nw\nq\nr\n1\n2", "x\ny\nz\nu\nv\nw\nq\nr\n1\n2\n" + load + load).model.moved, 0)
    }

    func testRowsRebuildBothTextsWhenBlocksMove() {
        var g = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let blocks = (0..<Int.random(in: 2...7, using: &g)).map { b in (0..<Int.random(in: 1...6, using: &g)).map { "block \(b) has a line called number \($0)" } + (Bool.random(using: &g) ? [""] : []) }
            let a = blocks.flatMap { $0 }, b = blocks.shuffled(using: &g).flatMap { $0 }.filter { _ in Int.random(in: 0..<12, using: &g) > 0 }
            let m = DiffComputer.model(a, b, rules: .init(), highlight: "word")
            let pairs = m.parts.flatMap { part -> [DiffPair] in switch part { case .equal(let p), .change(_, let p): p; default: [] } }
            XCTAssertEqual(pairs.compactMap(\.left?.text), a); XCTAssertEqual(pairs.compactMap(\.right?.text), b)
            for c in pairs.compactMap(\.left) { if let v = c.move { XCTAssertEqual(b[v.line - 1 + v.index], c.text) } }
            for c in pairs.compactMap(\.right) { if let v = c.move { XCTAssertEqual(a[v.line - 1 + v.index], c.text) } }
            XCTAssertEqual(pairs.count { $0.left?.move != nil }, m.moved)
        }
    }

    /// Written by git 2 itself: an edit, a new file, a deleted one, a rename with a change, a mode, a binary file and a name with an accent.
    func testAPatchIsReadFileByFile() throws {
        let patch = """
        diff --git a/app.py b/app.py
        index 83db48f..bf2a9c1 100644
        --- a/app.py
        +++ b/app.py
        @@ -1,3 +1,4 @@
         import os
        -DEBUG = True
        +DEBUG = False
        +PORT = 8080
         print("x")
        @@ -40,2 +41,2 @@ def main():
        --- a comment
        +++ b comment

        \\ No newline at end of file
        diff --git a/new file.txt b/new file.txt
        new file mode 100644
        index 0000000..ce01362
        --- /dev/null
        +++ b/new file.txt\t
        @@ -0,0 +1 @@
        +hello
        diff --git a/gone.txt b/gone.txt
        deleted file mode 100644
        --- a/gone.txt
        +++ /dev/null
        @@ -1,2 +0,0 @@
        -a
        -b
        diff --git a/old.go b/new.go
        similarity index 90%
        rename from old.go
        rename to new.go
        diff --git a/run.sh b/run.sh
        old mode 100644
        new mode 100755
        diff --git "a/caf\\303\\251.png" "b/caf\\303\\251.png"
        Binary files "a/caf\\303\\251.png" and "b/caf\\303\\251.png" differ
        --\u{20}
        2.39.0
        """
        let files = try XCTUnwrap(PatchFile.read(patch))
        XCTAssertEqual(files.map(\.name), ["app.py", "new file.txt", "gone.txt", "new.go", "run.sh", "café.png"])
        XCTAssertEqual(files.map(\.note), [nil, "New file", "Deleted", "Renamed from old.go. Nothing else changed", "Mode 100644 → 100755", "Not text"])
        XCTAssertEqual(files.map { [$0.added, $0.removed] }, [[3, 2], [1, 0], [0, 2], [0, 0], [0, 0], [0, 0]])
        let r = try XCTUnwrap(DiffComputer.patch(patch))
        XCTAssertEqual(DiffWording.summary(r), "6 files changed: 4 lines added, 4 removed")
        let rows = DiffLayout.build(r.model, unified: false, context: nil, expanded: []).rows
        let edited = try XCTUnwrap(rows.first { $0.kind == .edited })
        XCTAssertEqual(edited.left?.segs, [.init(text: "DEBUG = ", changed: false), .init(text: "True", changed: true)])
        XCTAssertEqual(rows.compactMap { if case .gap(let s) = $0.kind { s } else { nil } }, ["36 lines not in the patch   def main():"])
        XCTAssertEqual(rows.last { $0.right?.text == "+ b comment" || $0.right?.text == "++ b comment" }?.right?.no, 41)
        XCTAssertNil(PatchFile.read("diff --cc a\n--- a/a\n+++ b/a\n@@@ -1,1 -1,1 +1,1 @@@\n- a\n -b\n++c"))
        let merge = "diff --combined a\nnew file mode 100644\n--- a/a\n+++ b/a\n@@@ -1,1 -1,1 +1,1 @@@\n- a"
        XCTAssertFalse(PatchView.reads(merge.replacingOccurrences(of: "--combined", with: "--git a/a b/a\ndiff --cc")), "what cannot be read stays text, never an empty view")
        XCTAssertNotNil(DiffTool.detect("diff --git a/x b/y\nsimilarity index 100%\nrename from x\nrename to y"))
        XCTAssertEqual(PatchFile.read("--- old.txt\t2024-05-01 10:00:00\n+++ new.txt\t2024-05-02\n@@ -1 +1 @@\n-a\r\n+b\r\n")?.first?.name, "new.txt")
    }

    @MainActor
    func testAPatchAloneShowsItselfAndAnotherTextStillCompares() async throws {
        let patch = "--- a\n+++ b\n@@ -1 +1 @@\n-x\n+y\n"
        let alone = try await AnyTool(DiffTool.self).run(ToolInput(.text(patch)), options: ["surface": .bool(true)])
        XCTAssertEqual(alone.text, patch, "what Copy gives is the patch")
        let state = DiffState(session: ToolSession(tool: AnyTool(DiffTool.self)))
        state.set(.original, patch)
        state.report = DiffComputer.patch(patch)
        XCTAssertEqual(state.mode, .patch)
        state.comparesPatch = true
        XCTAssertEqual(state.mode, .collecting)
        state.set(.changed, patch + "z")
        XCTAssertEqual(state.mode, .comparing)
    }

    /// "é" and "e" with an accent after it are the same to Swift and not to a file: `patch` refused what the tool wrote.
    func testDifferencesNobodyCanSeeAreFoundAndNamed() async throws {
        let cases: [(String, String, String)] = [
            ("caf\u{E9}\nx", "cafe\u{301}\nx", "“\u{E9}” (U+00E9) in Original is “e\u{301}” (U+0065 + U+0301) in Changed"),
            ("a\u{200B}b", "ab", "Original has a zero-width space (U+200B)"),
            ("a b", "a\u{A0}b", "A space in Original is a no-break space (U+00A0) in Changed"),
            ("\tif", "    if", "A tab in Original is 4 spaces in Changed"),
            ("p\u{430}y", "pay", "“\u{430}” (U+0430) in Original is “a” (U+0061) in Changed"),
            ("a ", "a", "Original has a space at the end"),
            ("a\n  b\nc", "a\n    b\nc ", "Changed has 2 more spaces at the start of line 2 and a space at the end of line 3"),
            ("if x\n\tgo\n\tgo on", "if x\n\t\tgo\n\t\tgo on", "Changed has one more tab at the start of lines 2 and 3"),
            ("a b\nx", "a  b\nx ", "Changed has one more space in line 1 and a space at the end of line 2"),
            ("a \nx", "a\n x", "Original has a space at the end of line 1. Changed has a space at the start of line 2"),
        ]
        for (a, b, note) in cases {
            let r = report(a, b)
            XCTAssertFalse(r.model.isIdentical, note)
            XCTAssertEqual(r.unseen, note)
            XCTAssertEqual(DiffEngine.unified(a, b).isEmpty, false, note)
            XCTAssertNil(report(a, b) { $0.ignoreWhitespace = true }.onlyDiffersBy)
        }
        XCTAssertNil(report("one", "two").unseen)
        XCTAssertNil(report("{\"a\": \"\u{E9}\"}", "{\"a\": \"\u{E9}\"}").unseen)
        XCTAssertEqual(report("{\"a\": \"\u{E9}\"}", "{\"a\": \"e\u{301}\"}") { $0.granularity = "json" }.jsonChanges.count, 1)
        XCTAssertNotEqual(DiffSettings(a: "\u{E9}", b: ""), DiffSettings(a: "e\u{301}", b: ""), "the screen has to compare again")
        // Written by the tool, applied by `patch`: every byte of the second text, in the order it was typed.
        XCTAssertEqual(Array(DiffEngine.unified("\u{E9}\n", "e\u{301}\n").utf8), Array("--- a\n+++ b\n@@ -1,1 +1,1 @@\n-\u{E9}\n+e\u{301}\n".utf8))
        let words = try await AnyTool(DiffTool.self).run(ToolInput(.text("a\u{E9}"), secondary: .text("ae\u{301}")), options: ["granularity": .string("word")])
        XCTAssertEqual(words.warnings, ["“\u{E9}” (U+00E9) in the first is “e\u{301}” (U+0065 + U+0301) in the second"])
        let spaces = try await AnyTool(DiffTool.self).run(ToolInput(.text("a  b"), secondary: .text("a b")), options: ["granularity": .string("word"), "ignoreWhitespace": .bool(true)])
        XCTAssertEqual(spaces.text, "No differences")
    }

    func testIdenticalSaysUnderWhichRules() {
        XCTAssertEqual(DiffWording.identical(report("a", "a")), "Every character matches")
        XCTAssertEqual(DiffWording.identical(report("a  b", "a b") { $0.ignoreWhitespace = true }), "Every line matches, ignoring whitespace")
        let r = report("a\r\nb\r\n", "a\nb")
        XCTAssertTrue(r.model.isIdentical)
        XCTAssertEqual(r.footnote, "Original has Windows (CRLF) line endings, Changed has Unix (LF). Only Original ends with a new line")
        XCTAssertEqual(DiffWording.identicalTitle(r), "Only the line endings differ")
        XCTAssertEqual(DiffWording.identicalTitle(report("a\n", "a")), "Only the new line at the end differs")
        XCTAssertEqual(DiffWording.identicalTitle(report("a", "a")), "Identical")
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
        XCTAssertTrue(j.text.hasPrefix("--- Original (formatted)\t\n+++ Changed (formatted)\t\n@@ -1,3 +1,3 @@\n {\n-  \"a\": 1"), j.text)
    }

    func testNothingToCopyWhenNothingDiffers() async throws {
        let tool = TT.tool("text.diff")
        let on: OptionValues = ["surface": .bool(true), "granularity": .string("auto")]
        for (a, b) in [("same", "same"), (#"{"a":1,"b":2}"#, #"{"b":2.0,"a":1}"#)] {
            let out = try await tool.run(ToolInput(.text(a), secondary: .text(b)), options: on)
            XCTAssertTrue(out.payload.isEmpty, out.text)
        }
        let endings = try await tool.run(ToolInput(.text("a\r\n"), secondary: .text("a\n")), options: on)
        XCTAssertEqual(endings.text, "--- Original\n+++ Changed\n@@ -1,1 +1,1 @@\n-a\r\n+a\n", "line endings are a difference a patch can carry")
        XCTAssertEqual(DiffPreview.lineText("hello world", "hello there world"), "- hello world\n+ hello there world")
        XCTAssertNil(DiffPreview.lineText("a\nb", "a"))
    }

    @MainActor
    func testThePointerShowsTheSideItIsOver() {
        let v = DiffPointer.Tracker(frame: NSRect(x: 0, y: 0, width: 400, height: 100))
        var seen: [DiffSide?] = []
        v.onChange = { seen.append($0) }
        for x in [100.0, 300.0] {
            v.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: NSPoint(x: x, y: 50), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
        }
        XCTAssertEqual(seen, [.original, .changed])
        XCTAssertNil(v.hitTest(NSPoint(x: 10, y: 10)), "clicks go to what is under it")
    }

    // MARK: Undo

    @MainActor
    func testClearingBothSidesCanBeUndoneWithoutTheScreen() {
        let session = ToolSession(tool: TT.tool("text.diff"))
        var state: DiffState? = DiffState(session: session)
        state?.adoptSession()
        state?.setBoth("one", "two")
        session.clear()
        XCTAssertEqual(session.inputText + session.secondaryText, "")
        state?.leave()
        state = nil
        XCTAssertEqual(session.bringBack?(), true)
        XCTAssertEqual([session.inputText, session.secondaryText], ["one", "two"])
        XCTAssertNil(session.clearAction)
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
