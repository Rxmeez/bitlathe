import XCTest
@testable import BitlatheCore
@testable import BitlatheTools

/// What is shown large, and what ⌘↩ copies, for a request or a paste: the one thing that was asked for.
final class SmartBoxAnswerTests: XCTestCase {
    private let tools = ToolCatalog.all

    private struct Shown { var tool = "", title = "", headline: String?, copy = "", rows: [MetaRow] = [], more: [MetaRow] = [], kind = SmartBox.Kind.words }

    /// Runs the box's first action, as the home page does.
    private func shown(_ text: String) async throws -> Shown {
        let a = try XCTUnwrap(SmartBox.analyse(text, tools: tools), text)
        let action = try XCTUnwrap(a.actions.first, text)
        let input = action.inputOverride ?? text
        let out = try await action.tool.run(text: input, options: action.options)
        let answer = SmartBox.answer(out, tool: action.tool, input: input, wants: action.answerFact)
        return Shown(tool: action.tool.id, title: action.headline ?? "", headline: answer?.headline, copy: answer?.copyText ?? out.text, rows: answer?.rows ?? out.metadata, more: answer?.more ?? [], kind: a.kind)
    }

    private func check(_ cases: [(String, String, String)], file: StaticString = #filePath, line: UInt = #line) async {
        for (text, headline, copy) in cases {
            do {
                let s = try await shown(text)
                XCTAssertEqual(s.headline, headline, "\(text) [\(s.tool), \(s.title)]", file: file, line: line)
                XCTAssertEqual(s.copy, copy, "\(text) [\(s.tool)]", file: file, line: line)
            } catch { XCTFail("\(text): \(error)", file: file, line: line) }
        }
    }

    func testRequests() async {
        await check([
            // Colours
            ("#3366ff in rgb", "rgb(51, 102, 255)", "rgb(51, 102, 255)"),
            ("convert teal to hsl", "hsl(180 100% 25.1%)", "hsl(180 100% 25.1%)"),
            ("rgb(51, 102, 255) to hex", "#3366FF", "#3366FF"),
            ("colour contrast between #777 and #fff", "4.48:1, fails AA except for large text", "4.48:1"),
            // Permissions
            ("chmod 755 meaning", "Owner can read, write and run. Group and others can read and run.", "Owner can read, write and run. Group and others can read and run."),
            // Networks
            ("cidr range of 10.0.0.0/22", "10.0.0.0 – 10.0.3.255", "10.0.0.0 - 10.0.3.255"),
            ("how many ips in 10.0.0.0/22", "1,024", "1024"),
            ("how many hosts in 10.0.0.0/22", "1,022", "1022"),
            ("netmask of 10.0.0.0/22", "255.255.252.0", "255.255.252.0"),
            ("is 10.0.0.5 in 10.0.0.0/22", "10.0.0.5 is inside 10.0.0.0/22", "10.0.0.5 is inside 10.0.0.0/22"),
            // Schedules
            ("cron for every weekday at 7:30am", "30 7 * * 1-5", "30 7 * * 1-5"),
            ("what does */15 9-17 * * 1-5 mean", "Every 15 minutes between 09:00 and 17:59, Monday through Friday.", "Every 15 minutes between 09:00 and 17:59, Monday through Friday."),
            // Sizes, lengths of time, CSS
            ("1.5 gb in mb", "1,500 MB", "1500"),
            ("90 minutes in seconds", "5,400 seconds", "5400"),
            ("16px in rem", "1rem", "1rem"),
            ("how many days between 1 jan 2027 and 1 mar 2027", "59 days", "59"),
            // Text
            ("how many words in \"the quick brown fox\"", "4", "4"),
            ("how many characters in \"the quick brown fox\"", "19", "19"),
            ("how many letters in \"the quick brown fox\"", "16", "16"),
            // Bases
            ("0xDEADBEEF in decimal", "3,735,928,559", "3735928559"),
            ("255 in hex", "0xFF", "0xFF"),
            ("43690 in binary", "0b1010 1010 1010 1010", "0b1010101010101010"),
            // Dates
            ("what day is 25 december 2027", "Saturday", "Saturday"),
            ("unix time for 1 jan 2027 in utc", "1798761600", "1798761600"),
            // HTTP, files, versions
            ("mime type of .json", "application/json", "application/json"),
            ("which is newer 1.9.0 or 1.10.0", "1.10.0 is newer", "1.10.0"),
            ("does 1.5.0 satisfy ^1.2.0", "Yes, 1.5.0 satisfies ^1.2.0", "Yes, 1.5.0 satisfies ^1.2.0"),
            ("next minor version after 1.2.3", "1.3.0", "1.3.0"),
        ])
    }

    /// Counted from the moment that was named, never from now.
    func testDateSums() async {
        await check([
            ("2 hours after 3:45pm", "17:45", "17:45"), ("30 minutes before 9:15am", "08:45", "08:45"), ("3:45pm + 2 hours", "17:45", "17:45"), ("9:15am minus 1h 30m", "07:45", "07:45"),
            ("add 45 minutes to 11:30", "12:15", "12:15"), ("subtract 20 minutes from noon", "11:40", "11:40"), ("an hour and a half before 6pm", "16:30", "16:30"), ("2 hours after 3:45pm in new york", "17:45", "17:45"),
            ("3 days after 2026-12-30", "Saturday, 2 January 2027", "Saturday, 2 January 2027"), ("2026-12-30 + 3 days", "Saturday, 2 January 2027", "Saturday, 2 January 2027"),
            ("what day is 3 days after 2026-12-30", "Saturday, 2 January 2027", "Saturday, 2 January 2027"), ("1 month after 31 january 2027", "Sunday, 28 February 2027", "Sunday, 28 February 2027"),
            ("1 day after 30 december 2026", "Thursday, 31 December 2026", "Thursday, 31 December 2026"), ("1.5 years before 1 july 2027", "Thursday, 1 January 2026", "Thursday, 1 January 2026"),
            ("how many hours between 9am and 5:30pm", "8.5 hours", "8.5"), ("how long is it from 10pm to 6am", "8 hours", "8 hours"), ("how many hours between 9am and 5pm on monday", "8 hours", "8"),
            ("how many months between 1 march 2027 and 1 december 2028", "21 months", "21"), ("25 december to 3 january how many days", "9 days", "9"), ("days from 1 march 2027 until 3 march 2027", "2 days", "2"),
        ])
        do {
            // The clocks go forward in London on 28 March 2027 at one: two hours on is half past three, a day on the same hour.
            let across = try await shown("2 hours after 00:30 on 28 march 2027 in london"), day = try await shown("1 day after 9am on 27 march 2027 in london")
            XCTAssertEqual(across.rows.first { $0.label == "Time" }?.value, "03:30")
            XCTAssertEqual(day.headline?.contains("28 March 2027 at 09:00"), true, day.headline ?? "")
            let stamp = try await shown("unix 1700000000 in new york")
            XCTAssertEqual(stamp.headline?.contains("14 November 2023 at 17:13:20"), true, stamp.headline ?? "")
            // Another day than it started on: the day is part of the answer.
            let late = try await shown("3 hours after 11pm")
            XCTAssertEqual(late.headline?.contains("02:00"), true, late.headline ?? "")
            XCTAssertNotEqual(late.headline, "02:00")
        } catch { XCTFail("\(error)") }
    }

    func testEverydaySums() async {
        await check([
            ("split 128.50 between 3 people", "42.83 each", "42.83"), ("split 100 three ways", "33.33 each", "33.33"), ("15% tip on 48", "7.20", "7.20"), ("add a 15% tip to £48", "£55.20", "55.20"),
            ("add vat to 100", "120", "120"), ("remove vat from 120", "100", "100"), ("how much vat is in 120", "20", "20"), ("tax 8% on 45", "3.60", "3.60"),
            ("average of 3, 4 and 8", "5", "5"), ("total of 1,200, 300", "1,500", "1500"), ("sum of 1 to 100", "5,050", "5050"), ("add 3 to 5", "8", "8"), ("3\n4\n8\naverage", "5", "5"),
            ("total the qty column: name,qty\napple,3\npear,4", "7", "7"), ("sum the amount column\nname,amount\na,\"$1,200.50\"\nb,$3\nc,n/a", "$1,203.50", "1203.50"), ("name,2024\na,3\nb,4\ntotal the 2024 column", "7", "7"),
            ("20 usd to eur", "This needs today's exchange rate, and Bitlathe works offline", "This needs today's exchange rate, and Bitlathe works offline"),
            ("100 pounds in kg", "45.3592 kg", "45.3592"),
        ])
    }

    func testChance() async throws {
        for (text, range) in [("random number between 1 and 100", 1...100), ("roll a dice", 1...6), ("roll 2d6", 2...12), ("random number from 5 to 5", 5...5), ("pick a number between -3 and -1", -3 ... -1)] {
            for _ in 0..<20 {
                let s = try await shown(text)
                XCTAssertEqual(s.tool, "random.number", text)
                XCTAssertTrue(Int(s.copy).map(range.contains) ?? false, "\(text): \(s.copy)")
            }
        }
        let coin = try await shown("flip a coin"), five = try await shown("5 unique random numbers between 1 and 5")
        XCTAssertTrue(["Heads", "Tails"].contains(coin.copy))
        XCTAssertEqual(five.copy.split(separator: "\n").compactMap { Int($0) }.sorted(), [1, 2, 3, 4, 5])
    }

    /// Whatever was said has to be used, or nothing is answered.
    func testNothingIsLeftOut() {
        for text in ["2 hours after lunch", "3 business hours after 2026-12-30", "how long until friday in london and new york", "how many hours between 9am and 5pm in tokyo", "30 february 2027 plus 2 days",
                     "vat on 100 in france", "add 10% vat at 20% to 50", "random number between 1 and 10 and 50", "average of 3, 4 and x", "split 100 between 0", "total sales by region: region,sales\neu,3\nus,4", "1.5 months after 1 jan 2027"] {
            let a = SmartBox.analyse(text, tools: tools)
            XCTAssertFalse(a?.kind == .command, "\(text) → \(a?.actions.first?.headline ?? "")")
        }
        // The check itself: a rule that drops a number, a time, a day or a place is caught, and one that uses them is not.
        let tool = tools.first { $0.id == "time.unix" }
        func rule(_ keeps: @escaping (String) -> String) -> (String) -> SmartBox.Understood {
            { t in (SmartBox.requested(tool, [:], input: keeps(t), title: "", headline: "", reason: "").map { .init(name: "x", actions: [$0]) }, nil) }
        }
        for text in ["2 hours after 3:45pm", "report for monday", "weather in tokyo", "3 days after 2026-12-30"] {
            let careless = rule { _ in "now" }, careful = rule { $0 }
            XCTAssertTrue(SmartBox.leavesSomethingOut(text, careless(text), reading: careless), text)
            XCTAssertFalse(SmartBox.leavesSomethingOut(text, careful(text), reading: careful), text)
        }
        func picked(_ input: String) -> SmartBox.Action { SmartBox.requested(tool, [:], input: input, title: "", headline: "", reason: "")! }   // swiftlint:disable:this force_unwrapping
        XCTAssertTrue(SmartBox.leavesNumbersOut("3 days after 2026-12-30", picked("2026-12-30")))
        XCTAssertFalse(SmartBox.leavesNumbersOut("when was 1700000000", picked("1700000000")))
    }

    /// A status code's name is the answer, and what it means comes with it.
    func testStatusCodes() async throws {
        for (text, name, meaning) in [("what does a 502 mean", "502 Bad Gateway", "Invalid response from an upstream server."), ("404 Not Found", "404 Not Found", "No resource at this URI.")] {
            let s = try await shown(text)
            XCTAssertEqual(s.copy, name)
            XCTAssertEqual(s.rows.first { $0.label == "Meaning" }?.value, meaning)
        }
    }

    /// Two bases in one question are both wanted. The second was once taken for the base the number is written in, and 255
    /// in binary and hex came out as 597.
    func testSeveralBases() async throws {
        let cases: [(String, [String])] = [
            ("what is 255 in binary and hex", ["Binary: 0b11111111", "Hex: 0xFF"]), ("255 to binary and hex", ["Binary: 0b11111111", "Hex: 0xFF"]),
            ("show 100 in hex and binary", ["Hex: 0x64", "Binary: 0b1100100"]), ("convert 64 to hex, octal and binary", ["Hex: 0x40", "Octal: 0o100", "Binary: 0b1000000"]),
            ("100 in hex, and in binary", ["Hex: 0x64", "Binary: 0b1100100"]), ("100 in hex binary", ["Hex: 0x64", "Binary: 0b1100100"]), ("100 hex and binary", ["Hex: 0x64", "Binary: 0b1100100"]),
            ("hex and binary of 100", ["Hex: 0x64", "Binary: 0b1100100"]), ("binary, octal and hex for 8", ["Binary: 0b1000", "Octal: 0o10", "Hex: 0x8"]), ("what is the hex value of 100 and the binary", ["Hex: 0x64", "Binary: 0b1100100"]),
            ("0x1F in decimal and binary", ["Decimal: 31", "Binary: 0b11111"]), ("ff in decimal and binary", ["Decimal: 255", "Binary: 0b11111111"]), ("convert 1010 from binary to hex and decimal", ["Hex: 0xA", "Decimal: 10"]),
            ("binary 1010 in hex and decimal", ["Hex: 0xA", "Decimal: 10"]), ("255 in hex and base 7", ["Hex: 0xFF", "Base 7: 513"]),
        ]
        for (text, lines) in cases {
            let s = try await shown(text)
            XCTAssertEqual(s.copy, lines.joined(separator: "\n"), text)
            XCTAssertNil(s.headline, text)
            XCTAssertEqual(s.rows.count, lines.count, text)
            XCTAssertEqual(SmartBox.analyse(text, tools: tools)?.actions.first?.asksForSeveral, true, text)
        }
        // One base is one answer, and the title says how the digits were read where that is not plain.
        for (text, answer, title) in [("show 100 in hex", "0x64", "100 in hex"), ("binary 1010 to decimal", "10", "Binary 1010 in decimal"), ("ff hex", "255", "Hex ff in decimal"), ("100 in base 7", "202", "100 in base 7"), ("in decimal hex ff", "255", "Hex ff in decimal")] {
            let s = try await shown(text)
            XCTAssertEqual(s.copy, answer, text)
            XCTAssertEqual(SmartBox.analyse(text, tools: tools)?.actions.first?.headline, title, text)
        }
        // What can be read in two ways is not answered.
        for text in ["hex of 101 in binary", "101 in hex to binary"] { let s = try? await shown(text); XCTAssertNotEqual(s?.kind, .command, "\(text): \(String(describing: s))") }
    }

    func testPastes() async {
        await check([
            ("#3366ff", "rgb(51, 102, 255)", "rgb(51, 102, 255)"),
            ("rgb(51, 102, 255)", "#3366FF", "#3366FF"),
            ("0xDEADBEEF", "3,735,928,559", "3735928559"),
            ("MMXXVI", "2,026", "2026"),
            ("rwxr-xr-x", "755", "755"),
            ("chmod 644 notes.txt", "rw-r--r--", "rw-r--r--"),
            ("10.0.0.0/22", "10.0.0.0 – 10.0.3.255", "10.0.0.0 - 10.0.3.255"),
            ("192.168.1.4", "Private (RFC 1918)", "Private (RFC 1918)"),
            ("30 7 * * 1-5", "At 07:30, Monday through Friday.", "At 07:30, Monday through Friday."),
            ("1.5 GB", "1,500,000,000 bytes", "1500000000"),
            ("90 min", "1 hour 30 minutes", "1 hour 30 minutes"),
            ("24px", "1.5rem", "1.5rem"),
            ("72 °F", "22.22 °C", "22.22"),
            ("(12+8)*3/4", "15", "15"),
        ])
    }

    /// Every entry of the table names facts its tool returns.
    func testEveryEntry() async throws {
        let key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl me@example.com"
        let cases: [String: [(input: String, options: OptionValues, headline: String?)]] = [
            "time.unix": [("1700000000", ["timeZone": .string("UTC")], nil)],
            "convert.bytesize": [("1.5 GB", [:], "1,500,000,000 bytes"), ("1073741824", [:], "1.07 GB")],
            "convert.units": [("90 min", [:], "1 hour 30 minutes"), ("100 Mbps", [:], "12.5 MB/s")],
            "math.calc": [("17% of 240", [:], "40.8")],
            "random.number": [("", ["kind": .string("dice"), "count": .int(2)], nil)],
            "number.base": [("255", [:], "0xFF"), ("0xff", [:], "255")],
            "color.convert": [("#fff", [:], "rgb(255, 255, 255)"), ("teal", [:], "#008080")],
            "chmod.calc": [("755", [:], "rwxr-xr-x"), ("u=rwx,go=rx", [:], "755")],
            "cidr.calc": [("10.0.0.0/30", [:], "10.0.0.0 – 10.0.0.3"), ("8.8.8.8", [:], "Public"), ("::1", [:], "IPv6 loopback address (::1)"), ("2001:db8::1", [:], "IPv6 address for documentation (2001:db8::/32)")],
            "mime.lookup": [(".json", [:], "application/json"), ("application/json", [:], ".json")],
            "cron.parse": [("0 * * * *", [:], nil)],
            "semver.compare": [("1.0.0\n2.0.0\n1.5.0", [:], "2.0.0"), ("^1.2.0", ["mode": .string("range")], nil)],
            "useragent.parse": [("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15", [:], nil)],
            "id.generate": [("0190163d-8694-739b-aea5-966c26f8ad91", ["mode": .string("decode")], nil), ("2ed6657d-e927-568b-95e1-2665a8aea6a2", ["mode": .string("decode")], nil)],
            "http.reference": [("HTTP/1.1 301 Moved Permanently\nServer: nginx", [:], "301 Moved Permanently")],
            "password.hash": [], "cert.x509": [], "url.parse": [("https://example.com/a?b=1", [:], nil)], "string.inspect": [("hello", [:], nil)],
        ]
        XCTAssertEqual(Set(cases.keys), Set(SmartBox.picks.keys), "Every tool in the table has a case here")
        let byID = Dictionary(uniqueKeysWithValues: tools.map { ($0.id, $0) })
        for (id, list) in cases {
            for c in list {
                let tool = try XCTUnwrap(byID[id])
                let out = try await tool.run(text: c.input, options: c.options)
                let answer = try XCTUnwrap(SmartBox.answer(out, tool: tool, input: c.input), "\(id): \(c.input)")
                XCTAssertFalse(answer.copyText.isEmpty, "\(id): \(c.input)")
                if let headline = c.headline { XCTAssertEqual(answer.headline, headline, "\(id): \(c.input)") }
                else if ["url.parse", "string.inspect"].contains(id) { XCTAssertNil(answer.headline); XCTAssertTrue(answer.copyText.contains("\n")) }
                else { XCTAssertNotNil(answer.headline, "\(id): \(c.input)") }
            }
        }
        let ssh = try XCTUnwrap(byID["ssh.fingerprint"])
        let out = try await ssh.run(text: key, options: [:])
        // The fingerprint is the tool's text, so it is the answer without an entry in the table; the art is only a fact.
        XCTAssertNil(SmartBox.answer(out, tool: ssh, input: key))
        XCTAssertNotNil(out.text.wholeMatch(of: /SHA256:[A-Za-z0-9+\/]{43}/), out.text)
    }

    func testTitleHeadlineAndCopyAgree() async throws {
        let wait = try await shown("days until 25 december 2099")
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: .now), to: Calendar.current.date(from: DateComponents(year: 2099, month: 12, day: 25))!).day!
        XCTAssertEqual(wait.title, "Days until 25 December 2099")
        XCTAssertEqual(wait.headline, "\(Readable.whole(days)) days")
        XCTAssertEqual(wait.copy, String(days))

        let week = try await shown("what week number is it")
        XCTAssertTrue(week.headline?.hasPrefix("Week ") == true, week.headline ?? "")
        XCTAssertEqual(week.copy, String(Calendar(identifier: .iso8601).component(.weekOfYear, from: .now)))

        let wrong = try await shown("whats wrong with this json {\"a\": 1,}")
        XCTAssertEqual(wrong.tool, "json.format")
        let reason = SmartBox.analyse("whats wrong with this json {\"a\": 1,}", tools: tools)?.actions.first?.reason
        XCTAssertEqual(reason, "Removed a trailing comma at character 8")
    }

    func testFewRowsForARequest() async throws {
        let words = try await shown("how many words in \"a b c d\"")
        XCTAssertEqual(words.rows.first?.label, "Words")
        XCTAssertTrue(words.rows.contains { $0.label == "Letters" && $0.value == "4" }, "the same number, but another fact")
        let now = try await shown("what time is it in tokyo")
        XCTAssertLessThanOrEqual(now.rows.count, 6)
        XCTAssertNotNil(now.headline?.wholeMatch(of: /\d\d:\d\d/), now.headline ?? "")
        XCTAssertTrue(now.rows.contains { $0.label.hasPrefix("Local (") })
        let london = try await shown("15:00 utc in new york")
        XCTAssertTrue(["10:00", "11:00"].contains(london.headline), london.headline ?? "")
        XCTAssertFalse(now.rows.contains { ["Interpreted as", "Relative", "Julian day"].contains($0.label) }, "\(now.rows.map(\.label))")
        XCTAssertTrue(now.more.contains { $0.label == "Julian day" })
        let palette = try await shown("tints of #3D7BFF")
        XCTAssertNil(palette.headline)
        XCTAssertTrue(palette.more.isEmpty)
        XCTAssertTrue(palette.copy.contains("--"), palette.copy)
    }
}
