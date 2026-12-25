import XCTest
@testable import BitlatheCore
@testable import BitlatheTools

final class CalculatorTests: XCTestCase {
    private let tools = ToolCatalog.all

    func testSums() throws {
        for (sum, answer) in [
            ("17% of 240", "40.8"), ("(12+8)*3/4", "15"), ("2^16", "65,536"), ("sqrt 144", "12"), ("240 + 20%", "288"), ("240 - 20%", "192"), ("20% off 80", "64"), ("2^3^2", "512"), ("-2^2", "-4"), ("2^-1", "0.5"),
            ("0.1 + 0.2", "0.3"), ("1/3", "0.333333333333"), ("10 % 3", "1"), ("7 mod 4", "3"), ("5!", "120"), ("0xFF + 1", "256"), ("0b1010 * 2", "20"), ("0xFF & 0b1010", "10"), ("1 << 10", "1,024"), ("1,000 * 3", "3,000"),
            ("$12.50 * 4", "$50"), ("12 times 12", "144"), ("144 divided by 12", "12"), ("3 to the power of 4", "81"), ("9 squared", "81"), ("square root of 2", "1.41421356237"), ("2pi", nil), ("2 * pi", "6.28318530718"),
            ("12345678901234567890 * 10", "123,456,789,012,345,678,900"), ("5% + 3%", "0.08"), ("1.10 * 1.10", "1.21"),
        ] as [(String, String?)] {
            if let answer { XCTAssertEqual(try Calculator.evaluate(sum).text, answer, sum) } else { XCTAssertThrowsError(try Calculator.evaluate(sum), sum) }
        }
        XCTAssertEqual(try Calculator.evaluate("2^16").plain, "65536")
    }

    func testOddInputIsAnErrorAndNeverACrash() {
        for s in ["", " ", "+", "1/0", "0/0", "5 % 0", "1 +", "(1", "1)", "()", "1 2", "9^9^9^9", "171!", "(-1)!", "1.5!", "sqrt(-1)", "ln 0", "1 << 100", "1 << -1", "0xFFFFFFFFFFFFFFFF << 1", "1.2.3", "1,2", "0x", "0b2", "1e999", "asin(2)", "$1 + £1",
                  String(repeating: "(", count: 400), String(repeating: "-", count: 400) + "1", "0^-1", "NSExpression", "FUNCTION(1, 'x')", "%", "20% of", "of 5", "1 & 1.5", "٣ + ٤", "9223372036854775807 & -1.5"] {
            XCTAssertThrowsError(try Calculator.evaluate(s), s)
        }
        // Whatever comes, no trap.
        var seed = SeededGenerator(seed: 7)
        let pieces = ["1", "0", "9", ".", ",", "e", "%", "of", " ", "(", ")", "^", "!", "-", "+", "*", "/", "<<", ">>", "&", "|", "0x", "f", "sqrt", "99999999999", "x", "mod", "$", "pi", "off", "1e308", "-", "0.0000001"]
        for _ in 0..<20_000 {
            let s = (0..<Int.random(in: 1...9, using: &seed)).map { _ in pieces.randomElement(using: &seed) ?? "" }.joined()
            if let r = try? Calculator.evaluate(s) { _ = r.text; _ = r.plain; _ = r.wholeNumber }
            _ = Calculator.looksLikeSum(s); _ = Quantity.request(s); _ = Quantity.amount(s)
        }
    }

    private func tool(_ s: String) -> String? {
        guard let a = SmartBox.analyse(s, tools: tools), a.kind != .words else { return nil }
        return a.actions.first?.tool.id
    }

    func testSumsAreRecognisedWithoutBeingAskedFor() {
        for s in ["17% of 240", "(12+8)*3/4", "2^16", "sqrt 144", "240 + 20%", "0xff + 1", "12 * 12", "what is 5 * 8", "what's 15% of 80?", "how much is 3 + 4", "calculate 144/12", "12+30=", "100 - 37"] { XCTAssertEqual(tool(s), "math.calc", s) }
    }

    func testOtherThingsAreNotSums() {
        for s in ["2024-01-02", "555-1234", "555-123-4567", "+44 20 7946 0958", "1.2.3", "10.0.0.1", "10-20", "10 - 20", "2019-2024", "3/4", "24/7", "10/12/2026", "50%", "1920x1080", "4/4 time", "1/2 cup of sugar", "about 3/4 of them came",
                  "100%20done", "-5", "+5", "1 | 2 | 3", "a >> b", "page 3-4", "9/11", "#1 + #2", "C++", "v1.2-3", "12:30-13:45", "192.168.0.0/16", "1,234", "3.14", "2-1", "50/50", "120/80", "07-08"] {
            XCTAssertNotEqual(tool(s), "math.calc", s)
        }
    }

    func testUnitsInWords() async throws {
        for (s, headline, copy) in [
            ("72f in celsius", "22.22 °C", "22.22"), ("100 celsius to fahrenheit", "212 °F", "212"), ("-40 c in f", "-40 °F", "-40"), ("26.2 miles to km", "42.16 km", nil), ("how many seconds in a fortnight", "1,209,600 seconds", "1209600"),
            ("150 pounds to kg", "68.0389 kg", "68.0389"), ("miles to km", "1.6093 km", "1.6093"), ("5 ft 10 in in cm", "177.8 cm", "177.8"), ("how many km in 10 miles", "16.0934 km", "16.0934"), ("60 mph in km/h", "96.5606 km/h", "96.5606"),
        ] as [(String, String, String?)] {
            let a = try XCTUnwrap(SmartBox.analyse(s, tools: tools)?.actions.first, s)
            XCTAssertEqual(a.tool.id, "convert.units", s)
            let input = a.inputOverride ?? s
            let out = try await a.tool.run(text: input, options: a.options)
            let answer = SmartBox.answer(out, tool: a.tool, input: input, wants: a.answerFact)
            if s.hasPrefix("26.2") { XCTAssertTrue(answer?.headline?.hasPrefix("42.16") == true, answer?.headline ?? "") } else { XCTAssertEqual(answer?.headline, headline, s) }
            if let copy { XCTAssertEqual(answer?.copyText, copy, s) }
        }
        for s in ["5 m", "10 in", "in", "to go", "miles to go", "a pound of flesh", "3 c"] { XCTAssertNotEqual(tool(s), "convert.units", s) }
    }

    func testRomanNumeralsLeapYearsAndAges() async throws {
        XCTAssertEqual(Roman.write(2026), "MMXXVI"); XCTAssertEqual(Roman.read("MCMXCIV"), 1994)
        for n in 1...3999 { XCTAssertEqual(Roman.write(n).flatMap(Roman.read), n) }
        for s in ["IIII", "IC", "", "MMMM", "ABC", "VX"] { XCTAssertNil(Roman.read(s), s) }
        XCTAssertNil(Roman.write(0)); XCTAssertNil(Roman.write(4000))
        func answer(_ s: String) async throws -> (String?, String?) {
            let a = try XCTUnwrap(SmartBox.analyse(s, tools: tools)?.actions.first, s)
            let input = a.inputOverride ?? s
            let out = try await a.tool.run(text: input, options: a.options)
            let found = SmartBox.answer(out, tool: a.tool, input: input, wants: a.answerFact)
            return (found?.headline, found?.copyText)
        }
        var got = try await answer("2026 in roman numerals"); XCTAssertEqual(got.0, "MMXXVI")
        got = try await answer("what is MCMXCIV"); XCTAssertEqual(got.0, "1,994"); XCTAssertEqual(got.1, "1994")
        got = try await answer("XIV in roman numerals to a number"); XCTAssertEqual(got.0, "14")
        got = try await answer("is 2028 a leap year"); XCTAssertEqual(got.0, "Yes, 2028 is a leap year")
        got = try await answer("is 1900 a leap year?"); XCTAssertEqual(got.0, "No, 1900 is not a leap year")
        let now = Date(timeIntervalSince1970: 1_800_000_000)      // 15 January 2027
        let rows = try XCTUnwrap(Almanac.rows(for: "age from 1990-05-17", now: now))
        XCTAssertEqual(rows.first?.value, "36 years"); XCTAssertEqual(rows.first?.copyText, "36")
        XCTAssertNil(Almanac.rows(for: "age from 2990-05-17", now: now)); XCTAssertNil(Almanac.rows(for: "age from 1990-02-31", now: now))
        got = try await answer("how old is someone born 17 may 1990"); XCTAssertTrue(got.0?.hasSuffix("years") == true, got.0 ?? "")
    }

    func testReadableNumbers() async throws {
        XCTAssertEqual(Readable.number(90_061_001_000.000015), "90,061,001,000")
        XCTAssertEqual(Readable.number(0.00048828125), "0.0004883"); XCTAssertEqual(Readable.number(1430.5115), "1,430.51"); XCTAssertEqual(Readable.plain(1430.5115), "1430.51")
        XCTAssertEqual(Readable.duration(5400), "1 hour 30 minutes"); XCTAssertEqual(Readable.duration(0.25), "0.25 seconds"); XCTAssertEqual(Readable.duration(366 * 86_400), "366 days")
        let units = try XCTUnwrap(tools.first { $0.id == "convert.units" }), bytes = try XCTUnwrap(tools.first { $0.id == "convert.bytesize" })
        let d = try await units.run(text: "90061001 ms", options: [:])
        XCTAssertEqual(d.metadata.first { $0.label == "Microseconds" }?.value, "90,061,001,000 microseconds")
        let b = try await bytes.run(text: "3 bytes", options: [:])
        XCTAssertFalse(b.metadata.contains { $0.value.hasPrefix("0 ") }, "\(b.metadata)")
        // Far too large for an Int: an answer or an error, not a trap.
        for s in ["99999999999999999999 days", "99999999999999999999999 PB", String(repeating: "9", count: 38) + " B"] { _ = try? await units.run(text: s, options: [:]); _ = try? await bytes.run(text: s, options: [:]) }
    }
}
