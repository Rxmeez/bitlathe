import XCTest
@testable import BitlatheTools
@testable import BitlatheCore

/// Input that was read as something else than it says. Dates come from Python's zoneinfo, mail headers from its email.header.
final class ReadingRightTests: XCTestCase {
    func testNumbersWrittenElsewhere() throws {
        for (written, plain) in [("1.000,5 MB", "1000.5 MB"), ("1,000.5", "1000.5"), ("1,5 GB", "1.5 GB"), ("1,500", "1500"), ("0,125", "0.125"), ("1.500", "1.500"), ("1.000.000", "1000000"), ("1 000 000,5 B", "1000000.5 B"),
                                 ("1\u{202F}000", "1000"), ("1'000'000.25", "1000000.25"), ("12,34,567", "1234567"), ("5 ft 3,5 in", "5 ft 3.5 in"), ("5 ft 100 in", "5 ft 100 in"), ("1_000", "1000"), ("26.2 miles", "26.2 miles")] {
            XCTAssertEqual(try WrittenNumber.normalised(written), plain, written)
        }
        XCTAssertThrowsError(try WrittenNumber.normalised("1.2,3.4"))
        XCTAssertThrowsError(try WrittenNumber.normalised("1.2.3"))
    }

    func testByteSizesKeepEveryDigit() async throws {
        func row(_ text: String, _ label: String, to: String = "") async throws -> String? { try await T.run(ByteSizeTool.self, text, ["to": .string(to)]).metadata.first { $0.label == label }?.copyText }
        try await AEq(try await row("9007199254740993 bytes", "Bytes"), "9007199254740993")
        try await AEq(try await row("9007199254740993", "Bits"), "72057594037927944")
        try await AEq(try await row("1.000,5 MB", "Bytes"), "1000500000")
        try await AEq(try await row("1,5 GB", "MB"), "1500")
        XCTAssertEqual(UnitConverterTool.iso(seconds: 1.5), "PT1.5S")
        XCTAssertEqual(UnitConverterTool.iso(seconds: 90_061.001), "P1DT1H1M1.001S")
        XCTAssertEqual(UnitConverterTool.iso(seconds: 59.9999), "PT1M")
        XCTAssertEqual(UnitConverterTool.iso(seconds: 86_400), "P1D")
    }

    func testEncodedWordsInAnyCharset() async throws {
        func decode(_ s: String) async throws -> ToolOutput { try await T.run(QuotedPrintableTool.self, s, ["mode": .string("decode")]) }
        for (header, text) in [("=?ISO-8859-1?Q?=E9?=", "é"), ("=?iso-8859-1*fr?q?=E9t=E9?=", "été"), ("=?koi8-r?B?8NLJ18XU?=", "Привет"), ("=?iso-2022-jp?B?GyRCRnxLXBsoQg==?=", "日本"), ("=?utf-8?Q?a=3D41=5Fb_c?=", "a=41_b c"),
                               ("Re: =?utf-8?Q?caf=C3?=\n =?utf-8?Q?=A9?= x", "Re: café x"), ("=?windows-1252?Q?=93a=94?=", "“a”"), ("Content-Type: text/plain; charset=iso-8859-2\n\n=B3=\nx", "Content-Type: text/plain; charset=iso-8859-2\n\nłx")] {
            let out = try await decode(header)
            XCTAssertEqual(out.text, text)
            XCTAssertEqual(out.warnings, [])
        }
        let guessed = try await decode("caf=E9 =80")
        XCTAssertEqual(guessed.text, "café €")
        XCTAssertEqual(guessed.warnings.count, 1)
        let unknown = try await decode("=?foo?Q?=E9?=")
        XCTAssertEqual(unknown.text, "=?foo?Q?=E9?=")
        XCTAssertEqual(unknown.warnings.count, 1)
    }

    func testAccentsInPDF417AndAztec() async throws {
        for symbology in ["pdf417", "aztec"] {
            for (text, warnings) in [("é ü ß", 0), ("日本é", 1)] {
                let made = try await T.run(BarcodeTool.self, text, ["symbology": .string(symbology)])
                XCTAssertEqual(made.warnings.count, warnings)
                let png = try XCTUnwrap(made.payload.data)
                try await AEq(try await QRCodeTool.read(png).text, text)
            }
        }
        let lower = try await T.run(BarcodeTool.self, "abc", ["symbology": .string("code39")])
        XCTAssertEqual(lower.warnings, ["Code 39 has capital letters only, so a reader will give ABC"])
    }

    private func runs(_ expr: String, _ from: String, _ n: Int, _ zone: String = "Europe/London") throws -> [String] {
        let iso = ISO8601DateFormatter()
        return try CronExpression.parse(expr).next(count: n, after: XCTUnwrap(iso.date(from: from)), zone: XCTUnwrap(TimeZone(identifier: zone))).map { iso.string(from: $0) }
    }

    func testCronThroughAClockChange() throws {
        // 25 October 2026, 02:00 BST becomes 01:00 GMT: the hour from 01:00 comes twice.
        XCTAssertEqual(try runs("*/30 * * * *", "2026-10-24T23:59:00Z", 5), ["2026-10-25T00:00:00Z", "2026-10-25T00:30:00Z", "2026-10-25T01:00:00Z", "2026-10-25T01:30:00Z", "2026-10-25T02:00:00Z"])
        XCTAssertEqual(try runs("30 1 * * *", "2026-10-24T12:00:00Z", 2), ["2026-10-25T00:30:00Z", "2026-10-26T01:30:00Z"])
        XCTAssertEqual(try runs("30 1 * * *", "2026-10-25T00:45:00Z", 1), ["2026-10-26T01:30:00Z"])
        XCTAssertEqual(try runs("0 * * * *", "2026-03-28T23:30:00Z", 3), ["2026-03-29T00:00:00Z", "2026-03-29T01:00:00Z", "2026-03-29T02:00:00Z"])
        // Lord Howe Island moves by half an hour.
        XCTAssertEqual(try runs("0 * * * *", "2026-04-04T13:30:00Z", 3, "Australia/Lord_Howe"), ["2026-04-04T14:00:00Z", "2026-04-04T15:30:00Z", "2026-04-04T16:30:00Z"])
        let london = try XCTUnwrap(TimeZone(identifier: "Europe/London")), iso = ISO8601DateFormatter()
        let from = try XCTUnwrap(iso.date(from: "2026-03-20T00:00:00Z")), to = iso.date(from: "2026-04-20T00:00:00Z")
        XCTAssertEqual(try CronExpression.parse("30 1 * * *").clockNotes(after: from, until: to, zone: london), ["Clocks go forward on 29 March 2026 and leave out 01:30. Some cron programs skip that run, others start it right after."])
        XCTAssertEqual(try CronExpression.parse("30 3 * * *").clockNotes(after: from, until: to, zone: london), [])
    }

    func testCronSaysWhatCannotRun() async throws {
        for (expr, said) in [("0 0 31 2 *", "This never runs. February has no 31st."), ("0 0 31 4,6 *", "This never runs. April and June have no 31st."), ("0 0 0 30 2 ? *", "This never runs. February has no 30th.")] {
            let out = try await T.run(CronTool.self, expr)
            XCTAssertEqual(out.text, "Never")
            XCTAssertEqual(out.warnings, [said])
        }
        // With a weekday too, either is enough.
        XCTAssertEqual(try runs("0 0 31 2 1", "2026-01-31T12:00:00Z", 1), ["2026-02-02T00:00:00Z"])
        XCTAssertEqual(try runs("0 0 29 2 *", "2026-01-31T12:00:00Z", 1), ["2028-02-29T00:00:00Z"])
        // */2 is a star to cron, so both have to fit: odd days that are Mondays.
        XCTAssertEqual(try runs("0 0 */2 * 1", "2026-06-01T12:00:00Z", 2, "UTC"), ["2026-06-15T00:00:00Z", "2026-06-29T00:00:00Z"])
    }

    func testSixFieldsSayHowTheyWereRead() async throws {
        for (expr, words) in [("*/5 * * * * *", "Every 5 seconds."), ("0 */5 * * * *", "Every 5 minutes."), ("15 * * * * *", "Every minute, at second 15."), ("*/10 5 * * * *", "At minute 5 past every hour, every 10 seconds of that minute.")] {
            let out = try await T.run(CronTool.self, expr)
            XCTAssertEqual(out.metadata.first { $0.label == "Description" }?.value, words)
            XCTAssertEqual(out.metadata.first { $0.label == "Fields" }?.value.hasPrefix("second "), true)
            XCTAssertEqual(out.warnings, ["Six fields are read with seconds first. With a year last instead, choose EventBridge."])
        }
        let aws = try await T.run(CronTool.self, "0 12 * * ? *")
        XCTAssertEqual(aws.metadata.first { $0.label == "Syntax" }?.value, "AWS EventBridge")
    }

    func testAWrongDigitIsNamed() async throws {
        let e = await T.error(NumberBaseTool.self, "129", ["inputBase": .string("8")])
        XCTAssertEqual(e?.message, "\"9\" is not a valid digit in base 8")
        let long = await T.error(NumberBaseTool.self, "77777777777777777777777", ["inputBase": .string("8")])
        XCTAssertEqual(long?.message.contains("too large"), true)
    }

    func testANumberThatIsNoStatus() async throws {
        let ssh = try await T.run(HTTPReferenceTool.self, "22")
        XCTAssertEqual(ssh.metadata.first?.value, "SSH, SFTP and SCP")
        let none = await T.error(HTTPReferenceTool.self, "22", ["scope": .string("status")])
        XCTAssertNotNil(none)
        XCTAssertTrue(HTTPReferenceTool.search("40").count > 5)
    }
}
