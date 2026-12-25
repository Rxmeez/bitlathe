import XCTest
import BitlatheTools
@testable import BitlatheCore

/// Tools are found by what they are for, and past a typing mistake.
final class ToolFinderTests: XCTestCase {
    private let tools = ToolCatalog.all
    private func ids(_ q: String) -> [String] { ToolFinder.find(q, in: tools).map(\.tool.id) }

    // MARK: By purpose

    func testToolsAreFoundByWhatTheyAreFor() {
        let asked: [(String, String)] = [
            ("compare two texts", "text.diff"), ("compare two json files", "text.diff"), ("difference between files", "text.diff"), ("compare versions", "semver.compare"),
            ("when does my token expire", "jwt.debug"), ("scan with phone", "qr.code"), ("sort lines", "text.lines"), ("remove duplicate lines", "text.lines"),
            ("what does this cron mean", "cron.parse"), ("spreadsheet to json", "convert.json-csv"), ("count words", "string.inspect"), ("shrink svg", "svg.optimize"),
            ("unix permissions", "chmod.calc"), ("new password", "random.string"), ("make json smaller", "json.format"), ("tidy up json", "json.format"), ("pretty sql", "sql.format"),
        ]
        for (q, id) in asked { XCTAssertEqual(ids(q).first, id, "\(q) → \(ids(q).prefix(3))") }
        XCTAssertEqual(ids("compare two te").first, "text.diff", "while it is still being typed")
    }

    /// The table that says what a tool is for is the one the box shows its model, so every line in it has to lead here too.
    func testEveryToolIsFoundByItsOwnDescription() {
        for tool in tools {
            guard let entry = SmartBox.Advisor.vocabulary[tool.id] else { continue }
            XCTAssertTrue(ToolFinder.byPurpose(entry.about, in: tools).prefix(3).contains { $0.tool.id == tool.id }, "\(tool.id): \(entry.about)")
        }
    }

    func testProseIsNoToolSearch() {
        for s in ["good morning", "hello", "buy milk", "the dog sat on the mat", "zzqqxxww", "see you tomorrow at noon"] {
            XCTAssertFalse(SmartBox.analyse(s, tools: tools)?.actions.contains(where: \.opensTool) ?? false, s)
        }
        XCTAssertEqual(ids("buy milk"), [])
    }

    // MARK: In the box

    func testTheBoxOpensTheDiffForTwoTextsToCome() throws {
        for s in ["compare two texts", "compare two json files", "Compare two files", "diff two texts", "difference between two texts", "can you compare two texts", "show the difference between two files", "compare texts"] {
            let analysis = try XCTUnwrap(SmartBox.analyse(s, tools: tools), s)
            XCTAssertEqual(analysis.kind, .command, s)
            let action = try XCTUnwrap(analysis.actions.first, s)
            XCTAssertEqual(action.tool.id, "text.diff", s)
            XCTAssertTrue(action.opensTool && action.inputOverride == nil && action.secondaryInput == nil, s)
        }
        XCTAssertEqual(SmartBox.analyse("compare two json files", tools: tools)?.actions.first?.headline, "Compare two JSON documents")
        for s in ["difference", "compare apples and oranges", "what changed", "compare notes with Ann", "the difference between two people"] {
            XCTAssertNotEqual(SmartBox.analyse(s, tools: tools)?.kind, .command, s)
        }
    }

    func testTheBoxOffersToolsByPurpose() {
        for (s, id) in [("compare two versions", "semver.compare"), ("scan with my phone", "qr.code"), ("shrink an svg", "svg.optimize")] {
            XCTAssertEqual(SmartBox.analyse(s, tools: tools)?.actions.first?.tool.id, id, s)
        }
    }

    // MARK: Typing mistakes

    func testSlipsOfTheFinger() {
        for (q, id) in [("regx", "regex.test"), ("jsn", "json.format"), ("hsah", "hash.generate"), ("uiud", "id.generate"), ("markdwon", "markdown.preview"), ("timset", "time.unix"),
                        ("comapre two texts", "text.diff"), ("compare two tetxs", "text.diff"), ("bas64", "base64.text"), ("pasword", "random.string"), ("cronn", "cron.parse"), ("yalm", "yaml.format")] {
            XCTAssertTrue(ids(q).prefix(3).contains(id), "\(q) → \(ids(q).prefix(5))")
        }
        XCTAssertTrue(ToolFinder.isNear("setings", "Settings…"))
        XCTAssertFalse(ToolFinder.isNear("hash", "Settings…"))
    }

    /// Every word of every tool's name and keywords, each with a letter left out, doubled, swapped and wrong.
    func testEveryToolIsFoundPastAnySlip() {
        var missed: [String] = [], tried = 0
        for tool in tools {
            let words = Set(SmartBox.Advisor.tokens(([tool.name] + tool.keywords).joined(separator: " "))).filter { $0.count >= 5 && $0.allSatisfy(\.isLetter) }
            for word in words.sorted() {
                let letters = Array(word), at = letters.count / 2
                var left = letters, twice = letters, swapped = letters, wrong = letters
                left.remove(at: at); twice.insert(letters[at], at: at); swapped.swapAt(at, at - 1); wrong[at] = letters[at] == "q" ? "x" : "q"
                for slip in [left, twice, swapped, wrong].map({ String($0) }) where slip != word {
                    tried += 1
                    if !ToolFinder.find(slip, in: tools).contains(where: { $0.tool.id == tool.id }) { missed.append("\(slip) (\(word), \(tool.id))") }
                }
            }
        }
        print("slips tried \(tried), missed \(missed.count): \(missed.prefix(20))")
        XCTAssertGreaterThan(tried, 1000)
        // The rest are real words themselves, or as near to a word of another tool.
        XCTAssertLessThan(Double(missed.count) / Double(tried), 0.01)
    }

    /// What was typed right is never pushed down by a guess, for any beginning of any word of any tool.
    func testNoGuessAboveWhatWasTyped() {
        let words = Set(tools.flatMap { SmartBox.Advisor.tokens(([$0.name] + $0.keywords).joined(separator: " ")) })
        for word in words {
            for n in Set([2, 3, 4, word.count]) where n <= word.count {
                let q = String(word.prefix(n)), hits = ToolFinder.find(q, in: tools)
                XCTAssertEqual(hits.map(\.match), hits.map(\.match).sorted(), q)
                XCTAssertNotEqual(hits.first?.match, .typo, "“\(q)” is the start of “\(word)”")
                XCTAssertFalse(hits.contains { $0.match == .typo }, "“\(q)” was typed right, so there is nothing to guess")
                XCTAssertEqual(Set(hits.map(\.tool.id)).count, hits.count, q)
            }
        }
    }

    func testSearchingStaysFast() {
        _ = ToolFinder.find("json", in: tools)
        let time = ContinuousClock().measure { for q in ["regx", "comapre two texts", "markdwon", "zzqqxxww"] { _ = ToolFinder.find(q, in: tools) } }
        print("four guesses took \(time)")
        XCTAssertLessThan(time, .milliseconds(400))
    }
}
