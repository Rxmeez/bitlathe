import XCTest
@testable import BitlatheCore
@testable import BitlatheTools

/// Text from Windows ends its lines with "\r\n", which Swift takes for one character that is not "\n"; very old files
/// have "\r" alone. Every tool gives the answer it gives for "\n", with the lines ending as they came.
final class LineEndingTests: XCTestCase {
    private static func written(_ s: String, _ end: String) -> String { s.replacingOccurrences(of: "\n", with: end) }
    private static func plain(_ s: String) -> String { s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n") }

    /// These make something new each time, or are about the characters themselves.
    private static let differs: Set<String> = ["hash.generate", "file.checksum", "hex.viewer", "hex.text", "base64.text", "base32.text", "base58.text", "base85.text",
                                               "compress.text", "aes.gcm", "string.inspect", "unicode.escape", "url.encode", "string.escape", "text.backslash",
                                               "quoted.printable", "text.diff", "password.hash", "qr.code", "barcode"]

    func testEveryToolGivesTheSameAnswer() async throws {
        for end in ["\r\n", "\r"] { for tool in ToolCatalog.all where !Self.differs.contains(tool.id) && tool.category != .generate {
            for sample in tool.samples where sample.input.contains("\n") {
                let input = sample.input
                func answer(_ text: String) async -> String {
                    do {
                        let out = try await tool.run(text: text, options: sample.options)
                        var all: [String] = [out.payload.text ?? "", out.whole?.text ?? ""]
                        for f in out.facets { all.append(f.title + ": " + (f.payload.text ?? "")) }
                        for m in out.metadata { all.append("\(m.label): \(m.value)") }
                        return (all + out.warnings).joined(separator: " | ")
                    } catch { return "error: \(error)" }
                }
                let expected = await answer(input), got = await answer(Self.written(input, end))
                XCTAssertTrue(Self.plain(got) == Self.plain(expected), "\(tool.id), \(sample.title)")
            }
        } }
    }

    func testLinesAreSortedAndEndAsBefore() async throws { for end in ["\n", "\r\n", "\r"] {
        func run(_ text: String, _ o: OptionValues) async throws -> String { try await TT.tool("text.lines").run(text: Self.written(text, end), options: o).text }
        do { let got = try await run("pear\napple\npear\nfig", ["operation": .string("sort")]); XCTAssertEqual(got, Self.written("apple\nfig\npear\npear", end)) }
        do { let got = try await run("pear\napple\npear\nfig", ["operation": .string("dedupe")]); XCTAssertEqual(got, Self.written("pear\napple\nfig", end)) }
        do { let got = try await run("b\na\n", ["operation": .string("sort")]); XCTAssertEqual(got, Self.written("a\nb", end)) }
    } }

    func testTheBoxReadsTheSame() throws { for end in ["\r\n", "\r"] {
        let tools = ToolCatalog.all
        for text in ["pear\napple\npear\nfig", "sort these\npear\napple", "a,b\n1,2\n3,4", "{\n  \"a\": 1\n}", "name: x\nitems:\n  - 1\n  - 2", "ERROR one\nINFO two\nERROR three", "Dear Ada,\nthank you.\n\nBest, Bob"] {
            let a = try XCTUnwrap(SmartBox.analyse(text, tools: tools)), b = try XCTUnwrap(SmartBox.analyse(Self.written(text, end), tools: tools))
            XCTAssertTrue(a.formatName == b.formatName); XCTAssertTrue(a.facts == b.facts)
            XCTAssertTrue(a.actions.map(\.key) == b.actions.map(\.key)); XCTAssertTrue(a.actions.map(\.headline) == b.actions.map(\.headline))
            XCTAssertTrue(b.actions.compactMap(\.inputOverride).allSatisfy { !$0.contains("\n") || $0.utf8.contains(0x0D) })
        }
    } }

    /// Cells keep the line breaks they have; Excel writes "\n" there and "\r\n" between the rows.
    func testABreakInACellIsNotARow() async throws {
        let text = "id,note\r\n2,\"a\nb\"\r\n1,c\r\n"
        let json = try await TT.tool("convert.json-csv").run(text: text, options: ["direction": .string("csv2json")]).text
        XCTAssertTrue(json.contains(#""a\nb""#))
        let picked = try await TT.tool("data.pick").run(text: text, options: ["sort": .string("id")]).text
        XCTAssertTrue(picked == "id,note\r\n1,c\r\n2,\"a\nb\"")
    }

    func testPlacesAreThoseInTheText() async throws {
        let text = "one\r\ntwo two\r\nthree"
        struct Marks: DevTool {
            static let id = "x", name = "x", summary = "x", category = ToolCategory.convert, symbol = "x"
            func run(_ input: ToolInput, options: NoOptions) async throws -> ToolOutput {
                let at = (input.text as NSString).range(of: "three").location
                if input.selection == nil { throw ToolError("x", range: at..<(at + 5)) }
                return ToolOutput(text: input.text, annotations: [Annotation(.input, range: at..<(at + 5), style: .match), Annotation(.output, range: at..<(at + 5), style: .match)], isValid: input.selection == 4..<7)
            }
        }
        let at = (text as NSString).range(of: "three").location
        let out = try await AnyTool(Marks.self).run(ToolInput(.text(text), selection: 5..<8), options: [:])
        XCTAssertTrue(out.isValid == true); XCTAssertTrue(out.annotations.map(\.range) == [at..<(at + 5), at..<(at + 5)])
        do { _ = try await AnyTool(Marks.self).run(text: text, options: [:]); XCTFail("no error") } catch let e as ToolError { XCTAssertTrue(e.range == at..<(at + 5)) }
    }

    func testAReturnInAValueStays() throws {
        XCTAssertTrue(try YAMLBridge.serialize(.object([(key: "a", value: .string("x\r\ny"))])).contains(#""x\r\ny""#))
        XCTAssertTrue("a\rb\nc".lines.count == 2); XCTAssertTrue("a\rb".lines == ["a", "b"]); XCTAssertTrue("a\r\nb\n".lines == ["a", "b", ""])
        XCTAssertTrue(LineEnding(of: "a\rb\nc") == nil)
    }

    func testTheSizeIsThatOfTheText() async throws {
        let out = try await TT.run("text.lines", "a\r\nb", ["operation": .string("stats")])
        XCTAssertEqual(TT.meta(out, "Bytes (UTF-8)"), "4"); XCTAssertEqual(TT.meta(out, "Lines"), "2")
    }
}
