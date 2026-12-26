import XCTest
@testable import BitlatheCore
@testable import BitlatheTools

/// Several things asked for at once, small questions about numbers and days, and dates that can be read in two ways.
final class SmartBoxQuestionsTests: XCTestCase {
    private let tools = ToolCatalog.all

    private func answer(_ text: String) async throws -> (copy: String, action: SmartBox.Action, output: ToolOutput) {
        let a = try XCTUnwrap(SmartBox.analyse(text, tools: tools), text)
        XCTAssertNotEqual(a.certainty, .unsure, text)
        let action = try XCTUnwrap(a.actions.first, text), input = action.inputOverride ?? text
        let out = try await action.tool.run(text: input, options: action.options)
        XCTAssertFalse(SmartBox.contradicts(action, out), text)
        return (SmartBox.answer(out, tool: action.tool, input: input, wants: action.answerFact)?.copyText ?? out.text, action, out)
    }
    private func check(_ cases: [(String, String)], file: StaticString = #filePath, line: UInt = #line) async throws {
        for (text, copy) in cases { let got = try await answer(text).copy; XCTAssertEqual(got, copy, text, file: file, line: line) }
    }

    func testSeveralUnits() async throws {
        try await check([
            ("5 miles in km and metres", "Kilometres: 8.0467\nMetres: 8046.72"), ("100 celsius in fahrenheit and kelvin", "Fahrenheit: 212\nKelvin: 373.15"),
            ("90 minutes in hours and seconds", "Hours: 1.5\nSeconds: 5400"), ("1.5 gb in mb, kb and bytes", "MB: 1500\nKB: 1500000\nBytes: 1500000000"), ("how many mb and kb in 3 gb", "MB: 3000\nKB: 3000000"),
            // Too small to be shown unless it is asked for.
            ("5'10\" in cm and m", "Centimetres: 177.8\nMetres: 1.778"), ("2 hours and 15 minutes in minutes", "135"), ("5 mm in cm and km", "Centimetres: 0.5\nKilometres: 0.000005"), ("1 kb in mb and gb", "MB: 0.001\nGB: 0.000001"),
            ("24px in rem and pt", "rem (base 16): 1.5rem\npt: 18pt"), ("100 mbps in mb/s and kbps", "MB/s: 12.5\nKbit/s: 100000"),
            // One amount said in two units.
            ("90 minutes in hours and minutes", "1 hour 30 minutes"), ("180 cm in feet and inches", "5 ft 10.87 in"), ("70 kg in stone and pounds", "11 st 0.32 lb"), ("2 hours in hours and minutes", "2 hours"),
        ])
    }

    func testSeveralColoursAndHashes() async throws {
        try await check([
            ("#ff8800 in rgb and hsl", "RGB: rgb(255, 136, 0)\nHSL: hsl(32 100% 50%)"), ("tomato in hex, rgb", "HEX: #FF6347\nRGB: rgb(255, 99, 71)"),
            ("hex to rgb #ff8800", "rgb(255, 136, 0)"), ("rgb to hex rgb(255, 136, 0)", "#FF8800"),
            ("md5 and sha1 of hello", "MD5: 5d41402abc4b2a76b9719d911017c592\nSHA-1: aaf4c61ddcc5e8a2dabede0f3b482cd9aea9434d"),
            ("md5, sha1 and crc32 of \"hello\"", "MD5: 5d41402abc4b2a76b9719d911017c592\nSHA-1: aaf4c61ddcc5e8a2dabede0f3b482cd9aea9434d\nCRC32: 3610a686"),
        ])
    }

    /// Where only a part could be answered, nothing is.
    func testHalfAnAnswerIsNone() {
        for text in ["sha256 and base64 of hello", "bcrypt and md5 of hello", "25 and 30 in hex", "red and blue in hex", "17% of 240 and 300", "is 7 and 11 prime", "2026 in roman numerals and hex", "3pm in london and 4pm in tokyo", "uppercase and lowercase of hello", "100 usd in eur and gbp"] {
            let a = SmartBox.analyse(text, tools: tools)
            XCTAssertFalse(a?.kind == .command, "\(text) → \(a?.actions.first?.headline ?? "")")
        }
    }

    func testSeveralPlaces() async throws {
        let s = try await answer("2027-01-15T12:00:00Z in tokyo and san francisco")
        XCTAssertEqual(s.action.headline, "2027-01-15T12:00:00Z in Tokyo and San Francisco")
        let lines = s.copy.split(separator: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].hasPrefix("Tokyo: ") && lines[0].contains("21:00"), s.copy)
        XCTAssertTrue(lines[1].hasPrefix("San Francisco: ") && lines[1].contains("04:00"), s.copy)
        let from = try await answer("3pm london in tokyo, paris and new york")
        XCTAssertEqual(from.action.headline, "3pm London in Tokyo, Paris and New York")
        XCTAssertEqual(from.copy.split(separator: "\n").count, 3)
        XCTAssertTrue(from.copy.contains("Paris: ") && from.copy.contains("16:00"), from.copy)
    }

    func testNumbers() async throws {
        try await check([
            ("is 7919 a prime number", "Yes, 7,919 is a prime number"), ("is 7921 prime?", "No, 7,921 is not a prime number"), ("is 1 prime", "No, 1 is not a prime number"), ("is 2 prime", "Yes, 2 is a prime number"),
            ("prime factors of 360", "2³ × 3² × 5"), ("factorise 1001", "7 × 11 × 13"), ("factors of 28", "1, 2, 4, 7, 14, 28"), ("what are the divisors of 1", "1"), ("next prime after 100", "101"), ("largest prime below 100", "97"),
        ])
        for n: UInt64 in [2, 3, 97, 7919, 999_983, 2_147_483_647, 18_446_744_073_709_551_557] { XCTAssertTrue(NumberFacts.isPrime(n), "\(n)") }
        // Numbers that pass weaker tests: Carmichael numbers, and a strong pseudoprime to the first four primes.
        for n: UInt64 in [0, 1, 4, 561, 1105, 41041, 825_265, 3_215_031_751, 18_446_744_073_709_551_615] { XCTAssertFalse(NumberFacts.isPrime(n), "\(n)") }
        for n: UInt64 in 2...3000 {
            let f = try XCTUnwrap(NumberFacts.primeFactors(n))
            XCTAssertEqual(f.reduce(UInt64(1)) { t, p in (0..<p.power).reduce(t) { a, _ in a * p.prime } }, n)
            XCTAssertEqual(f.count == 1 && f[0].power == 1, NumberFacts.isPrime(n), "\(n)")
        }
        // Two primes above the ones that are tried: said to be too hard, not said wrongly.
        XCTAssertNil(NumberFacts.primeFactors(4_294_967_291 * 4_294_967_279))
        XCTAssertNil(NumberFacts.rows(for: "is the prime minister 50"))
    }

    func testANumberByItself() async throws {
        func facts(_ s: String) async throws -> [String: String] {
            let a = try await answer(s)
            XCTAssertEqual(a.action.tool.id, "math.calc", s)
            XCTAssertTrue(a.action.asksForSeveral, s)
            return Dictionary(uniqueKeysWithValues: a.output.metadata.map { ($0.label, $0.value) })
        }
        let prime = try await facts("7919"), pi = try await facts("3.14159"), part = try await facts("0.375"), minus = try await facts("-42"), big = try await facts("1,000,001")
        XCTAssertEqual(prime["Prime factors"], "None, it is a prime number")
        XCTAssertEqual(prime["In words"], "seven thousand nine hundred and nineteen")
        XCTAssertEqual(prime["Hex"], "0x1EEF")
        XCTAssertEqual(pi["To 2 decimals"], "3.14"); XCTAssertEqual(pi["Close to"], "355/113"); XCTAssertEqual(pi["As a percentage"], "314.159%")
        XCTAssertEqual(part["As a fraction"], "3/8"); XCTAssertNil(part["Close to"])
        XCTAssertEqual(minus["Hex"], "-0x2A"); XCTAssertNil(minus["Square root"])
        XCTAssertEqual(big["In words"], "one million and one"); XCTAssertEqual(big["Square root"], "1,000.0005")
        // Codes, cards and accounts are not numbers to work with.
        for s in ["0123", "4242424242424242", "175928847299117063", "1.2.3"] { XCTAssertNil(NumberFacts.plain(s), s) }
    }

    func testDaysInAMonth() async throws {
        try await check([
            ("last day of february 2028", "Tuesday, 29 February 2028"), ("last day of february 2100", "Sunday, 28 February 2100"), ("what day is the last day of april 2027", "Friday, 30 April 2027"),
            ("last friday of march 2027", "Friday, 26 March 2027"), ("the third monday in september 2027", "Monday, 20 September 2027"), ("what day is the second tuesday of may 2027", "Tuesday, 11 May 2027"),
            ("first working day of may 2027", "Monday, 3 May 2027"), ("3 days after the last friday of march 2027", "Monday, 29 March 2027"), ("last day of 2027", "Friday, 31 December 2027"),
            ("how many days in february 2028", "29"), ("how many days in february 2027", "28"), ("how many days in 2028", "366"), ("how many working days in march 2027", "23"),
            ("how many seconds in a leap year", "31622400"), ("how many hours in a leap year", "8784"),
        ])
        // No fifth Friday, no answer about another one.
        XCTAssertEqual(SmartBox.analyse("fifth friday of february 2027", tools: tools)?.certainty, .unsure)
        // Without a year it is the next one there is.
        var cal = Calendar(identifier: .gregorian); cal.timeZone = .gmt
        let now = try Date("2026-12-25T12:00:00Z", strategy: .iso8601), march = SmartBox.Moment.Place(kind: .weekday(6), nth: -1, month: 3)
        XCTAssertEqual(march.date(in: cal, now: now)?.formatted(.iso8601), "2027-03-26T00:00:00Z")
        XCTAssertEqual(SmartBox.Moment.Place(kind: .any, nth: -1, shift: 2).date(in: cal, now: now)?.formatted(.iso8601), "2027-02-28T00:00:00Z")
    }

    func testClocksAsTheyAreReadOut() async throws {
        try await check([
            ("quarter past 3", "03:15"), ("quarter past 3pm", "15:15"), ("a quarter past 3pm", "15:15"), ("quarter to 9", "08:45"), ("half past six", "06:30"), ("20 past 4", "04:20"), ("10 minutes to 5", "04:50"), ("quarter to 12am", "23:45"),
            ("30 minutes after quarter past 3", "03:45"), ("half past 6 plus 2 hours", "08:30"),
        ])
    }

    func testWorkingDays() async throws {
        try await check([
            ("3 business days after 2026-12-30", "Monday, 4 January 2027"), ("10 working days before 15 march 2027", "Monday, 1 March 2027"), ("1 business day after 2027-01-02", "Monday, 4 January 2027"),
            ("next working day after 2027-01-01", "Monday, 4 January 2027"), ("2026-12-30 plus 3 business days", "Monday, 4 January 2027"),
            ("how many working days between 1 february 2027 and 26 february 2027", "20"), ("how many business days between 2 january 2027 and 3 january 2027", "0"),
        ])
        // Nobody should have to guess what was left out.
        for text in ["3 business days after 2026-12-30", "how many working days between 1 february 2027 and 26 february 2027", "how many working days in march 2027", "first working day of may 2027"] {
            let s = try await answer(text)
            XCTAssertTrue(s.action.correction?.lowercased().contains("weekends left out") == true, text)
        }
    }

    // MARK: 03/04/2026

    func testDatesWithSlashes() async throws {
        for (region, first, second) in [("en_GB", "3 April 2026", "4 March 2026"), ("en_US", "4 March 2026", "3 April 2026"), ("de_DE", "3 April 2026", "4 March 2026")] {
            try await SlashedDate.$region.withValue(Locale(identifier: region)) {
                for text in ["03/04/2026", "3 days after 03/04/2026", "what day is 03/04/2026"] {
                    let a = try XCTUnwrap(SmartBox.analyse(text, tools: tools))
                    XCTAssertEqual(a.actions.first?.correction, "Read as \(first)", "\(region) \(text)")
                    XCTAssertEqual(a.actions.dropFirst().first?.title, second, "\(region) \(text)")
                    XCTAssertEqual(a.actions.dropFirst().first?.correction, "Read as \(second)", "\(region) \(text)")
                    XCTAssertEqual(Set(a.actions.map(\.key)).count, a.actions.count)
                }
                let s = try await answer("03/04/2026"), sum = try await answer("3 days after 03/04/2026")
                XCTAssertTrue(s.copy.hasSuffix(first), s.copy)
                let timed = try await answer("03/04/2026 14:30")
                XCTAssertTrue(timed.output.metadata.contains { $0.label == "ISO 8601 (local)" && $0.value.hasPrefix(region == "en_US" ? "2026-03-04T14:30" : "2026-04-03T14:30") }, "\(region): \(timed.output.metadata)")
                XCTAssertTrue(sum.copy.hasSuffix(region == "en_US" ? "7 March 2026" : "6 April 2026"), sum.copy)
                // Only one of the two is a date, or both are the same day: nothing to say.
                for text in ["days until 25/12/2030", "days until 12/25/2030", "days until 05/05/2030"] {
                    let a = try XCTUnwrap(SmartBox.analyse(text, tools: tools))
                    XCTAssertNil(a.actions.first?.correction, text)
                    XCTAssertEqual(a.actions.count, 1, text)
                }
            }
        }
        for (text, said) in [("3/4/2026", "4 March 2026"), ("03/04/2026 14:30", "4 March 2026"), ("03/04/2026 at 3pm", "4 March 2026"), ("03-04-2026", "4 March 2026"), ("31/12/2026", nil), ("12/31/2026", nil)] as [(String, String?)] {
            try SlashedDate.$region.withValue(Locale(identifier: "en_GB")) {
                let a = try XCTUnwrap(SmartBox.analyse(text, tools: tools))
                XCTAssertNotEqual(a.certainty, .unsure, text)
                XCTAssertEqual(a.actions.dropFirst().first?.title, said, text)
                XCTAssertEqual(a.actions.first?.correction == nil, said == nil, text)
            }
        }
        XCTAssertNil(SlashedDate.read("31/02/2026"))
        XCTAssertNil(SlashedDate.read("03/04/2026", monthFirst: false).flatMap { $0.day.month == 4 ? nil : $0 })
        XCTAssertEqual(SlashedDate.read("03.04.2026", monthFirst: true)?.day.month, 4)
        XCTAssertTrue(SlashedDate.ambiguous(in: "see /files/03/04/2026/a").isEmpty)
    }

    // MARK: The answer is about what was asked

    func testAContradictionIsSeen() async throws {
        let base = try XCTUnwrap(tools.first { $0.id == "number.base" }), units = try XCTUnwrap(tools.first { $0.id == "convert.units" }), time = try XCTUnwrap(tools.first { $0.id == "time.unix" })
        func seen(_ tool: AnyTool, _ input: String, _ options: OptionValues, _ title: String, ran: String? = nil, fact: String? = nil) async throws -> Bool {
            var a = try XCTUnwrap(SmartBox.requested(tool, options, input: input, title: "", headline: title, reason: ""))
            a.answerFact = fact
            return SmartBox.contradicts(a, try await tool.run(text: ran ?? input, options: options))
        }
        // What the box once said: 255, read as hex.
        for (tool, input, options, title, ran, fact, wrong): (AnyTool, String, OptionValues, String, String?, String?, Bool) in [
            (base, "255", ["inputBase": .string("16")], "255 in binary", nil, nil, true), (base, "255", ["inputBase": .string("16")], "Hex 255 in binary", nil, nil, false), (base, "255", [:], "255 in binary", nil, "Binary", false),
            (base, "255", [:], "255 in binary", "256", nil, true), (base, "255", [:], "255 in base 7", nil, "Base 7", true),
            (units, "5 miles", ["to": .string("km")], "5 miles in km", nil, "Kilometres", false), (units, "5 miles", ["to": .string("km")], "5 miles in km", "6 miles", nil, true), (units, "5 miles", ["to": .string("km")], "5 miles in kg", nil, "Kilograms", true),
            (time, "1700000000", [:], "1700000000 in London", nil, nil, false), (time, "1700000000", [:], "1700000000 in London", "1700000001", nil, true),
        ] {
            let found = try await seen(tool, input, options, title, ran: ran, fact: fact)
            XCTAssertEqual(found, wrong, "\(title) \(ran ?? "") \(fact ?? "")")
        }
    }
}
