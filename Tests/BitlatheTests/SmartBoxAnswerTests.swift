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
            ("colour contrast between #777 and #fff", "4.48:1", "4.48:1"),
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

    /// A status code's name is the answer, and what it means comes with it.
    func testStatusCodes() async throws {
        for (text, name, meaning) in [("what does a 502 mean", "502 Bad Gateway", "Invalid response from an upstream server."), ("404 Not Found", "404 Not Found", "No resource at this URI.")] {
            let s = try await shown(text)
            XCTAssertEqual(s.copy, name)
            XCTAssertEqual(s.rows.first { $0.label == "Meaning" }?.value, meaning)
        }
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
            "number.base": [("255", [:], "0xFF"), ("0xff", [:], "255")],
            "color.convert": [("#fff", [:], "rgb(255, 255, 255)"), ("teal", [:], "#008080")],
            "chmod.calc": [("755", [:], "rwxr-xr-x"), ("u=rwx,go=rx", [:], "755")],
            "cidr.calc": [("10.0.0.0/30", [:], "10.0.0.0 – 10.0.0.3"), ("8.8.8.8", [:], "Public"), ("::1", [:], "Loopback (::1)")],
            "mime.lookup": [(".json", [:], "application/json"), ("application/json", [:], ".json")],
            "cron.parse": [("0 * * * *", [:], nil)],
            "semver.compare": [("1.0.0\n2.0.0\n1.5.0", [:], "2.0.0"), ("^1.2.0", ["mode": .string("range")], nil)],
            "useragent.parse": [("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15", [:], nil)],
            "id.generate": [("0190163d-8694-739b-aea5-966c26f8ad91", ["mode": .string("decode")], nil), ("2ed6657d-e927-568b-95e1-2665a8aea6a2", ["mode": .string("decode")], nil)],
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
        XCTAssertEqual(wait.title, "Days until 25 december 2099")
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
