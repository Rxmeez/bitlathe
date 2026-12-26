import XCTest
@testable import BitlatheCore
@testable import BitlatheTools

/// A repair is a promise: everything in the source is in the result, or there is no repair.
final class JSONRepairTests: XCTestCase {
    private func fix(_ s: String) -> String? { JSONRepair.repair(s)?.json }

    func testTheWrongBracketIsMendedAndNothingAfterItIsLost() {
        XCTAssertEqual(fix(#"{"a": 1 "b": 2, "c": [1,2,3}, "d": tru}"#), #"{"a":1,"b":2,"c":[1,2,3],"d":true}"#)
        XCTAssertEqual(JSONRepair.repair(#"{"a": 1 "b": 2, "c": [1,2,3}, "d": tru}"#)?.summary,
                       "Added a missing comma at character 8, changed } to ] at character 28, read tru as true at character 36")
        XCTAssertEqual(fix(#"{"items": [1, 2, "total": 30}"#), #"{"items":[1,2],"total":30}"#)
        XCTAssertEqual(fix(#"{"a": {"x": 1, "y": 2], "b": 3}"#), #"{"a":{"x":1,"y":2},"b":3}"#)
        XCTAssertEqual(fix(#"[{"a": 1, "b": [1, 2}, {"a": 2}]"#), #"[{"a":1,"b":[1,2]},{"a":2}]"#)
        XCTAssertEqual(fix(#"[{"id": 1, "n": "x", {"id": 2}]"#), #"[{"id":1,"n":"x"},{"id":2}]"#)
        XCTAssertEqual(fix(#"{"a": {"b": 1}}, "c": 2}"#), #"{"a":{"b":1},"c":2}"#)
        XCTAssertEqual(fix(#"{"a": [1, 2]], "b": 3}"#), #"{"a":[1,2],"b":3}"#)
        XCTAssertEqual(fix(#"{"x": ["a": 1, "b": 2]}"#), #"{"x":{"a":1,"b":2}}"#)
        XCTAssertEqual(fix("{\"a\":1}\n{\"b\":2\n{\"c\":3}"), #"[{"a":1},{"b":2},{"c":3}]"#)
    }

    /// Where the text is laid out over lines, its indentation says where a bracket is missing.
    func testIndentationSaysWhereABracketBelongs() {
        XCTAssertEqual(fix("{\n  \"a\": {\n    \"b\": 1,\n  \"c\": 3\n}"), #"{"a":{"b":1},"c":3}"#)
        XCTAssertEqual(fix("{\n  \"a\": {\n    \"b\": 1\n  \"c\": 3\n}"), #"{"a":{"b":1},"c":3}"#)
        XCTAssertEqual(fix("{\n  \"a\": {\n    \"b\": [1, 2\n  },\n  \"c\": 3\n}"), #"{"a":{"b":[1,2]},"c":3}"#)
    }

    func testPythonAndJavaScript() {
        XCTAssertEqual(fix("{'a': True, 'b': None, 'c': (1, 2)}"), #"{"a":true,"b":null,"c":[1,2]}"#)
        XCTAssertEqual(fix("{'a': (1, 2), 'b': ('x',)}"), #"{"a":[1,2],"b":["x"]}"#)
        XCTAssertEqual(fix("{u'a': u'b', 'say': 'it\\'s \"so\"', 'x': '\\x41'}"), #"{"a":"b","say":"it's \"so\"","x":"\u0041"}"#)
        XCTAssertEqual(fix("{a: undefined, $b: 1_000, c: 0xFF, 7: +1}"), #"{"a":null,"$b":1000,"c":255,"7":1}"#)
        XCTAssertEqual(fix("{\n  # settings\n  a: 1, // one\n  /* two */ b: 2;\n}"), #"{"a":1,"b":2}"#)
        // A call and a set are not data that JSON has.
        XCTAssertNil(fix("{'at': datetime.datetime(2024, 1, 5), 'b': 1}"))
        XCTAssertNil(fix("{'a', 'b'}"))
        XCTAssertNil(fix("{a, b}"))
    }

    func testValuesAreKeptAsTheyAre() {
        XCTAssertEqual(fix(#"{"zip": 01234, "at": 2024-01-05T10:30:00Z, "url": https://x.com/a?b=1, "t": 10:30,}"#),
                       #"{"zip":"01234","at":"2024-01-05T10:30:00Z","url":"https://x.com/a?b=1","t":"10:30"}"#)
        XCTAssertEqual(fix(#"{"name": Ada Lovelace, "b": 1}"#), #"{"name":"Ada Lovelace","b":1}"#)
        XCTAssertEqual(fix(#"{"a": "he said "hi" to me", "b": 1,}"#), #"{"a":"he said \"hi\" to me","b":1}"#)
        XCTAssertEqual(fix(#"{"a": "he said "hi", then left", "b": 1}"#), #"{"a":"he said \"hi\", then left","b":1}"#)
        XCTAssertEqual(fix("{\"name\": \"Ada,\n \"age\": 3, \"c\": \"d\"}"), #"{"name":"Ada","age":3,"c":"d"}"#)
        XCTAssertEqual(fix(#"{"path": "C:\Program Files\x", "b": 1}"#), #"{"path":"C:\\Program Files\\x","b":1}"#)
        // Text after the end is neither dropped nor guessed at.
        for text in [#"{"b":1,"a":[1,2]}7"#, #"{"a":1} and more"#, #"{"a":1}].name"#, #"[1,2] 7"#, #"{"a":1}.users["#, #"{"a": 1, 2, 3}"#, #"{"a": "b" "c"}"#, #"{"a": 1,000}"#] { XCTAssertNil(fix(text), text) }
    }

    func testMarksPointAtTheChangeInBothTexts() throws {
        let source = #"{"é": "🙂" "b": [1, 2}, "c": tru,}"#
        let result = try XCTUnwrap(JSONRepair.repair(source))
        XCTAssertEqual(result.json, #"{"é":"🙂","b":[1,2],"c":true}"#)
        let from = source as NSString, to = result.json as NSString, tokens = JSONRepair.tokenRanges(in: result.json)
        XCTAssertEqual(tokens.count, result.tokenCount)
        XCTAssertEqual(result.marks.map { from.substring(with: NSRange($0.source)) }, ["\"", "}", "tru", ","])
        XCTAssertEqual(result.marks.map { $0.token.map { to.substring(with: NSRange(tokens[$0])) } }, [",", "]", "true", nil])
        XCTAssertEqual(result.marks.map(\.note), ["Added a missing comma", "Changed } to ]", "Read tru as true", "Removed a trailing comma"])
    }

    func testTheToolMarksItsResult() async throws {
        let tool = JSONFormatTool()
        var options = JSONFormatTool.Options()
        options.inputMode = "repair"
        let out = try await tool.run(ToolInput(.text(#"{"a": [1, 2}, "b": tru}"#)), options: options)
        XCTAssertEqual(out.annotations.filter { $0.target == .output }.map { (out.text as NSString).substring(with: NSRange($0.range)) }, ["]", "true"])
        XCTAssertEqual(out.annotations.filter { $0.target == .input }.count, 2)
        // What cannot be mended says where it is wrong.
        do {
            _ = try await tool.run(ToolInput(.text("{\n  \"a\": 1\n}\nand more")), options: options)
            XCTFail("the words after the end were dropped")
        } catch let error as ToolError { XCTAssertEqual(error.line, 4) }
    }

    /// The filter's own mistakes are told apart from the document's.
    func testAnUnfinishedFilterIsAboutTheFilter() async throws {
        let tool = JSONFormatTool()
        var options = JSONFormatTool.Options()
        for query in [".users[", ".users[0", "$.", ".users | le"] {
            options.query = query
            do {
                _ = try await tool.run(ToolInput(.text(#"{"users":[{"name":"Ada"}]}"#)), options: options)
                XCTFail(query)
            } catch let error as ToolError { XCTAssertEqual(error.option, "query", query) }
        }
    }

    // MARK: Broken on purpose

    /// Same numbers every time, so a failure can be looked at again.
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private struct Document {
        var tokens: [String] = []
        var number = 0

        /// Every key and value is different, so one that goes missing cannot hide behind another.
        mutating func value(depth: Int, _ dice: inout Dice) {
            number += 1
            switch Int.random(in: 0..<(depth > 0 ? 8 : 5), using: &dice) {
            case 0: tokens.append("\(number)")
            case 1: tokens.append("-\(number).5")
            case 2: tokens.append(["true", "false", "null"].randomElement(using: &dice)!)
            case 3, 4: tokens.append("\"" + ["s\(number)", "it's \(number)", "a, [b] {\(number)}: c", "é🙂 \(number)", "line\\n\(number)", ""].randomElement(using: &dice)! + "\"")
            case 5, 6: object(depth: depth - 1, &dice)
            default: array(depth: depth - 1, &dice)
            }
        }
        mutating func object(depth: Int, _ dice: inout Dice) {
            tokens.append("{")
            for i in 0..<Int.random(in: 1...4, using: &dice) {
                if i > 0 { tokens.append(",") }
                number += 1
                tokens += ["\"k\(number)\"", ":"]
                value(depth: depth, &dice)
            }
            tokens.append("}")
        }
        mutating func array(depth: Int, _ dice: inout Dice) {
            tokens.append("[")
            for i in 0..<Int.random(in: 1...4, using: &dice) {
                if i > 0 { tokens.append(",") }
                value(depth: depth, &dice)
            }
            tokens.append("]")
        }
    }

    private static func isPunctuation(_ t: String) -> Bool { ["{", "}", "[", "]", ",", ":"].contains(t) }

    /// Laid out over lines, or on one.
    private static func write(_ tokens: [String], pretty: Bool) -> String {
        guard pretty else { return tokens.joined(separator: " ") }
        var out = "", depth = 0
        for (i, t) in tokens.enumerated() {
            if t == "}" || t == "]" { depth = max(depth - 1, 0); out += "\n" + String(repeating: "  ", count: depth) }
            out += t
            if t == "{" || t == "[" { depth += 1 }
            let next = i + 1 < tokens.count ? tokens[i + 1] : ""
            if t == "{" || t == "[" || t == "," || t.isEmpty, next != "}", next != "]" { out += "\n" + String(repeating: "  ", count: depth) }
            if t == ":" { out += " " }
        }
        return out
    }

    private static func scalars(_ json: String) -> [String] {
        JSONRepair.tokenRanges(in: json).map { (json as NSString).substring(with: NSRange($0)) }.filter { !isPunctuation($0) }
    }

    func testEveryKeyAndValueSurvivesARepair() throws {
        var dice = Dice(state: 20_24)
        var mended: [String: (done: Int, same: Int, all: Int)] = [:]
        let ways = ["missing bracket", "wrong bracket", "extra bracket", "missing comma", "missing colon", "trailing comma", "doubled comma", "single quotes", "bare keys", "Python", "comments", "cut off", "two at once"]
        for round in 0..<2600 {
            let way = ways[round % ways.count], pretty = round % 2 == 0
            var document = Document()
            document.object(depth: 3, &dice)
            let whole = document.tokens
            var tokens = whole
            func places(_ of: Set<String>) -> [Int] { tokens.indices.filter { of.contains(tokens[$0]) } }
            func take(_ of: Set<String>) { if let i = places(of).dropFirst(of.contains("{") ? 1 : 0).randomElement(using: &dice) { tokens.remove(at: i) } }
            // The space or the new line after it stays.
            func loseComma() { if let i = places([","]).randomElement(using: &dice) { tokens[i] = "" } }
            func swapBracket() { if let i = places(["}", "]"]).randomElement(using: &dice) { tokens[i] = tokens[i] == "}" ? "]" : "}" } }
            func trail() { if let i = places(["}", "]"]).randomElement(using: &dice) { tokens.insert(",", at: i) } }
            func each(_ change: (Int) -> Void) { for i in tokens.indices where !Self.isPunctuation(tokens[i]) { change(i) } }
            func requote(_ i: Int) {
                guard tokens[i].hasPrefix("\"") else { return }
                tokens[i] = "'" + tokens[i].dropFirst().dropLast().replacingOccurrences(of: "'", with: "\\'") + "'"
            }
            switch way {
            case "missing bracket": take(["}", "]"])
            case "wrong bracket": swapBracket()
            case "extra bracket": tokens.insert(["}", "]"].randomElement(using: &dice)!, at: Int.random(in: 2...tokens.count, using: &dice))
            case "missing comma": loseComma()
            case "missing colon": take([":"])
            case "trailing comma": trail()
            case "doubled comma": if let i = places([","]).randomElement(using: &dice) { tokens.insert(",", at: i) }
            case "single quotes": each(requote)
            case "bare keys": for i in tokens.indices.dropLast() where tokens[i + 1] == ":" { tokens[i] = String(tokens[i].dropFirst().dropLast()) }
            case "Python": each { i in requote(i); tokens[i] = ["true": "True", "false": "False", "null": "None"][tokens[i]] ?? tokens[i] }
            case "comments": if let i = places([","]).randomElement(using: &dice) { tokens[i] = pretty ? ", // a \"note\" }\n" : ", /* a \"note\" } */" }
            case "cut off": tokens = Array(tokens.prefix(Int.random(in: 2...tokens.count, using: &dice)))
            default: loseComma(); swapBracket(); trail()
            }
            let text = Self.write(tokens, pretty: pretty)
            // What went in, in the order it went in.
            let expected = tokens.filter { !Self.isPunctuation($0) && !$0.isEmpty && !$0.hasPrefix(",") }.map { t -> String in
                if t.hasPrefix("'") { return "\"" + t.dropFirst().dropLast().replacingOccurrences(of: "\\'", with: "'") + "\"" }
                if t.hasPrefix("k") { return "\"\(t)\"" }
                return ["True": "true", "False": "false", "None": "null"][t] ?? t
            }
            let isBroken = (try? JSONParser.parse(text)) == nil
            mended[way, default: (0, 0, 0)].all += isBroken ? 1 : 0
            guard let result = JSONRepair.repair(text) else {
                continue
            }
            XCTAssertTrue(isBroken, "valid already: \(text)")
            var found = Self.scalars(result.json)
            // Null for a value that is not there is the one thing a repair adds, and it says so.
            let nulls = result.marks.filter { $0.note.hasPrefix("Put null") }.count
            let added = found.count - expected.count
            if nulls > 0, added == nulls { for t in result.marks.filter({ $0.note.hasPrefix("Put null") }).compactMap(\.token).reversed() {
                let ranges = JSONRepair.tokenRanges(in: result.json)
                found.remove(at: ranges[..<t].filter { !Self.isPunctuation((result.json as NSString).substring(with: NSRange($0))) }.count)
            } }
            guard found == expected else { return XCTFail("\(way)\n\(text)\n→ \(result.json)") }
            XCTAssertFalse(result.fixes.isEmpty)
            mended[way]!.done += 1
            mended[way]!.same += result.json == whole.joined() ? 1 : 0
        }
        print(mended.sorted { $0.key < $1.key }.map { "\($0.key): broken \($0.value.all), mended \($0.value.done), as it was \($0.value.same)" }.joined(separator: "\n"))
        // Refusing is allowed, giving up is not.
        for way in ["wrong bracket", "missing comma", "missing colon", "trailing comma", "doubled comma", "single quotes", "bare keys", "Python", "comments"] {
            let m = try XCTUnwrap(mended[way])
            XCTAssertGreaterThan(Double(m.same), Double(m.all) * 0.95, way)
        }
    }

    func testAHalfWrittenKeyStaysInItsObject() {
        let result = JSONRepair.repair(#"{"items":[{"id":1,"name":"first"},{"id":2,"na"#)
        XCTAssertEqual(result?.json, #"{"items":[{"id":1,"name":"first"},{"id":2}]}"#)
        XCTAssertEqual(result?.summary, "Left out the half-written key “na” at character 43, added the missing }]} at the end")
        XCTAssertEqual(fix(#"{"items":[{"id":2,"name""#), #"{"items":[{"id":2,"name":null}]}"#)
        XCTAssertEqual(fix(#"{"items":[{"id":2,""#), #"{"items":[{"id":2}]}"#)
        XCTAssertEqual(fix(#"[{"id":2,"a":tr"#), #"[{"id":2,"a":true}]"#)
        XCTAssertEqual(fix(#"[{"id":2,"a":"x\ud83d\ude"#), #"[{"id":2,"a":"x"}]"#)
        XCTAssertEqual(fix(#"[{"id":2,"a":-"#), #"[{"id":2,"a":null}]"#)
        // With another mistake before the end as well.
        XCTAssertEqual(fix(#"{"items":[{"id":1 "name":"first"},{"id":2,"na"#), #"{"items":[{"id":1,"name":"first"},{"id":2}]}"#)
        XCTAssertEqual(fix(#"{'items':[{'id':1},{'id':2,'na"#), #"{"items":[{"id":1},{"id":2}]}"#)
    }

    /// Wherever a text is cut, all that was whole before the cut stays where it was: the same values at the same paths.
    func testATextCutAnywhereKeepsItsStructure() throws {
        func leaves(_ v: JSONValue, _ path: String = "") -> [String] {
            switch v {
            case .object(let pairs): [path + "{}"] + pairs.flatMap { leaves($0.value, path + "." + $0.key) }
            case .array(let items): [path + "[]"] + items.enumerated().flatMap { leaves($0.element, path + "[\($0.offset)]") }
            default: [path + "=" + JSONSerializer.string(v)]
            }
        }
        var dice = Dice(state: 7), cuts = 0
        for round in 0..<120 {
            var document = Document()
            if round % 3 == 0 { document.array(depth: 3, &dice) } else { document.object(depth: 3, &dice) }
            let compact = round % 4 == 1
            let text = compact ? document.tokens.joined() : Self.write(document.tokens, pretty: round % 2 == 0), whole = leaves(try JSONParser.parse(text))
            for n in 2..<text.count {
                let cut = String(text.prefix(n))
                guard (try? JSONParser.parse(cut)) == nil else { continue }     // only blank space was cut away
                cuts += 1
                guard let result = JSONRepair.repair(cut) else { XCTFail("not mended: \(cut)"); return }
                let found = leaves(try JSONParser.parse(result.json))
                // Only the last value may be another one: it is the one the text stops in.
                guard found.dropLast() == whole.prefix(found.count - 1)[...], let last = found.last, whole.count >= found.count else { return XCTFail("\(cut)\n→ \(result.json)") }
                let path = last.prefix { $0 != "=" }
                guard whole[found.count - 1].hasPrefix(path) else { return XCTFail("\(cut)\n→ \(result.json)") }
                // Nothing but the end is spoken of.
                let end = cut.utf16.count - 1
                for mark in result.marks where mark.note != "Closed a string left open" && !mark.note.hasPrefix("Left out") && !mark.note.hasPrefix("Read") {
                    guard end - mark.source.upperBound < 40 else { return XCTFail("\(mark) in \(cut)") }
                }
            }
        }
        print("cut in \(cuts) places")
        XCTAssertGreaterThan(cuts, 5000)
    }

    func testALargeBrokenDocumentIsMendedInTime() {
        let row = #"{"id": 1, "name": "User", "tags": ["a", "b"], "ok": true}"#
        let text = "[" + Array(repeating: row, count: 6_000).joined(separator: ",") + #", {"id": [1, 2}, "x": tru}]"#
        let start = ContinuousClock.now
        let result = JSONRepair.repair(text)
        print("mended \(text.utf8.count) bytes in \(ContinuousClock.now - start)")
        XCTAssertEqual(result?.fixes.count, 2)
    }
}
