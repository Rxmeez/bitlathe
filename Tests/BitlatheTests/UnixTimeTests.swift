import XCTest
import BitlatheCore
@testable import BitlatheTools

final class UnixTimeTests: XCTestCase {
    /// Read as seconds, a millisecond timestamp lies 50,000 years ahead: more nanoseconds than an Int64 holds.
    func testMillisecondsReadAsSecondsDoNotCrash() async throws {
        let out = try await TT.run("time.unix", "1700000000000", ["unit": .string("s")])
        XCTAssertEqual(TT.meta(out, "Unix seconds"), "1700000000000")
        XCTAssertEqual(TT.meta(out, "Unix nanoseconds")?.count, 22)
    }

    /// 2023-11-14T22:13:20Z
    private let ref = 1_700_000_000.0

    private func seconds(_ s: String, unit: String = "auto") -> Double? {
        UnixTimeTool.parse(s, unit: unit)?.date.timeIntervalSince1970
    }

    func testUnitAutoDetection() {
        let cases: [(String, String)] = [
            ("1700000000", "Unix seconds"), ("1700000000000", "Unix milliseconds"),
            ("1700000000000000", "Unix microseconds"), ("1700000000000000000", "Unix nanoseconds"),
            ("1700000000.5", "Unix seconds"), ("0", "Unix seconds"), ("-86400", "Unix seconds"),
        ]
        for (input, source) in cases { XCTAssertEqual(UnixTimeTool.parse(input)?.source, source, input) }
        XCTAssertEqual(seconds("1700000000"), ref)
        XCTAssertEqual(seconds("1700000000000"), ref)
        XCTAssertEqual(seconds("1700000000000000"), ref)
        XCTAssertEqual(seconds("1700000000000000000"), ref)
        XCTAssertEqual(seconds("1700000000.5") ?? 0, ref + 0.5, accuracy: 1e-6)
        XCTAssertEqual(seconds("-86400"), -86_400)
        XCTAssertEqual(seconds("1,700,000,000"), ref, "thousands separators are accepted")
        XCTAssertEqual(seconds("1_700_000_000"), ref)
    }

    func testBoundaryBetweenSecondsAndMilliseconds() {
        // 99,999,999,999 s is the year 5138; 100,000,000,000 is treated as milliseconds (1973).
        XCTAssertEqual(UnixTimeTool.parse("99999999999")?.source, "Unix seconds")
        XCTAssertEqual(UnixTimeTool.parse("100000000000")?.source, "Unix milliseconds")
        XCTAssertEqual(seconds("100000000000"), 100_000_000)
    }

    func testExplicitUnitOverridesDetection() {
        XCTAssertEqual(seconds("1700000000", unit: "ms"), 1_700_000)
        XCTAssertEqual(seconds("1700000000", unit: "us"), 1_700)
        XCTAssertEqual(seconds("1700000000", unit: "ns") ?? 0, 1.7, accuracy: 1e-6)   // Date stores offsets from 2001 as Double
        XCTAssertEqual(seconds("1700000000000", unit: "s"), 1_700_000_000_000)
    }

    func testISO8601Parsing() {
        XCTAssertEqual(seconds("2023-11-14T22:13:20Z"), ref)
        XCTAssertEqual(seconds("2023-11-14T22:13:20.500Z") ?? 0, ref + 0.5, accuracy: 1e-6)
        XCTAssertEqual(seconds("2023-11-14T23:13:20+01:00"), ref)
        XCTAssertEqual(seconds("2023-11-14T17:13:20-05:00"), ref)
        XCTAssertEqual(seconds("2023-11-15T03:43:20+05:30"), ref)
        XCTAssertEqual(UnixTimeTool.parse("2023-11-14T22:13:20Z")?.source, "ISO 8601")
        XCTAssertEqual(UnixTimeTool.parse("2023-11-14", zone: .gmt)?.date.timeIntervalSince1970, 1_699_920_000)
    }

    func testRFC2822Parsing() {
        XCTAssertEqual(seconds("Tue, 14 Nov 2023 22:13:20 +0000"), ref)
        XCTAssertEqual(seconds("Tue, 14 Nov 2023 23:13:20 +0100"), ref)
        XCTAssertEqual(UnixTimeTool.parse("Tue, 14 Nov 2023 22:13:20 +0000")?.source, "RFC 2822")
    }

    func testNowAndGarbage() {
        XCTAssertEqual(seconds("now") ?? 0, Date().timeIntervalSince1970, accuracy: 2)
        XCTAssertNil(UnixTimeTool.parse(""))
        XCTAssertNil(UnixTimeTool.parse("banana"))
    }

    func testRowsForKnownInstant() async throws {
        let out = try await TT.run("time.unix", "1700000000", ["timeZone": .string("UTC")])
        XCTAssertEqual(TT.meta(out, "Interpreted as"), "Unix seconds")
        XCTAssertEqual(TT.meta(out, "ISO 8601 (UTC)"), "2023-11-14T22:13:20Z")
        XCTAssertEqual(TT.meta(out, "RFC 2822"), "Tue, 14 Nov 2023 22:13:20 +0000")
        XCTAssertEqual(TT.meta(out, "Unix seconds"), "1700000000")
        XCTAssertEqual(TT.meta(out, "Unix milliseconds"), "1700000000000")
        XCTAssertEqual(TT.meta(out, "Unix microseconds"), "1700000000000000")
        XCTAssertEqual(TT.meta(out, "Unix nanoseconds"), "1700000000000000000")
        XCTAssertEqual(TT.meta(out, "UTC offset"), "UTC+00:00")
        XCTAssertEqual(TT.meta(out, "Day"), "Tuesday"); XCTAssertEqual(TT.meta(out, "Day of the year"), "318"); XCTAssertEqual(TT.meta(out, "ISO week"), "Week 46 of 2023")
        XCTAssertEqual(TT.meta(out, "Excel serial"), "45244.925926")
        XCTAssertEqual(TT.meta(out, "Julian day"), "2460263.42593")
        XCTAssertEqual(TT.meta(out, "Mac absolute time"), "721692800.000")
        XCTAssertEqual(TT.facet(out, "ISO 8601"), "2023-11-14T22:13:20Z")
        XCTAssertEqual(TT.facet(out, "Unix seconds"), "1700000000")
    }

    func testTimeZonesAndCities() async throws {
        let ny = try await TT.run("time.unix", "1700000000", ["timeZone": .string("America/New_York")])
        XCTAssertEqual(TT.meta(ny, "ISO 8601 (local)"), "2023-11-14T17:13:20-05:00")
        XCTAssertEqual(TT.meta(ny, "UTC offset"), "UTC-05:00")
        let summer = try await TT.run("time.unix", "1720000000", ["timeZone": .string("Europe/Berlin")])   // 2024-07-03T09:46:40Z
        XCTAssertEqual(TT.meta(summer, "UTC offset"), "UTC+02:00 (DST)")
        let kolkata = try await TT.run("time.unix", "1700000000", ["timeZone": .string("Asia/Kolkata")])
        XCTAssertEqual(TT.meta(kolkata, "UTC offset"), "UTC+05:30")
        XCTAssertNotNil(TT.meta(kolkata, "Tokyo"))
        XCTAssertTrue(TT.meta(kolkata, "Tokyo")?.hasSuffix("UTC+09:00") == true)
        do { _ = try await TT.run("time.unix", "1700000000", ["timeZone": .string("Mars/Olympus")]); XCTFail("expected error") } catch { XCTAssertTrue(error is ToolError) }
    }

    func testBatchMode() async throws {
        let out = try await TT.run("time.unix", "1700000000\n1700000000000\nnope", ["timeZone": .string("UTC")])
        let lines = out.text.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines[0].contains("2023-11-14T22:13:20Z")); XCTAssertTrue(lines[1].contains("2023-11-14T22:13:20Z"))
        XCTAssertTrue(lines[2].hasSuffix("?"))
    }

    func testRelativeAndOffsetHelpers() {
        let now = Date()
        XCTAssertEqual(UnixTimeTool.relative(now.addingTimeInterval(1), to: now), "just now")
        XCTAssertTrue(UnixTimeTool.relative(now.addingTimeInterval(-7200), to: now).contains("2 hours ago"))
        XCTAssertTrue(UnixTimeTool.relative(now.addingTimeInterval(86_400 * 3), to: now).contains("in 3 days"))
        XCTAssertEqual(UnixTimeTool.offset(TimeZone(identifier: "Asia/Kathmandu")!, Date(timeIntervalSince1970: ref)), "UTC+05:45")
    }

    func testDetect() {
        XCTAssertEqual(UnixTimeTool.detect("1700000000")?.reason, "Unix timestamp (seconds)")
        XCTAssertEqual(UnixTimeTool.detect("1700000000000")?.reason, "Unix timestamp (milliseconds)")
        XCTAssertEqual(UnixTimeTool.detect("1700000000000000")?.reason, "Unix timestamp (microseconds)")
        XCTAssertEqual(UnixTimeTool.detect("1700000000000000000")?.reason, "Unix timestamp (nanoseconds)")
        XCTAssertNotNil(UnixTimeTool.detect("2023-11-14T22:13:20Z"))
        XCTAssertNotNil(UnixTimeTool.detect("Tue, 14 Nov 2023 22:13:20 +0000"))
        XCTAssertNil(UnixTimeTool.detect("12345"))
    }

    /// Every value from Python's datetime and email.utils.
    func testNothingBesideADateIsDropped() throws {
        let utc: [(String, Double)] = [
            ("2023-11-14 22:13:20", ref), ("2023-11-14T22:13:20", ref), ("2023-11-14 22:13", ref - 20), ("2023-11-14T22:13", ref - 20), ("2023-11-14t22:13:20z", ref),
            ("2023-11-14 22:13:20+0000", ref), ("2023-11-14 22:13:20 +0000", ref), ("2023-11-14T22:13:20+0000", ref), ("2023-11-14T22:13:20-0530", 1_700_019_800),
            ("2023-11-14 22:13:20 EST", 1_700_018_000), ("2023-07-14 22:13:20 EST", 1_689_390_800), ("2023-07-14 22:13:20 EDT", 1_689_387_200), ("2023-11-14 22:13:20 +02:00", 1_699_992_800), ("2023-11-14 22:13:20 +02", 1_699_992_800),
            ("2023-11-14 22:13:20 UTC", ref), ("2023-11-14 22:13:20 UTC+2", 1_699_992_800), ("2023-11-14 22:13:20 CET", 1_699_996_400), ("2023-11-14 22:13:20.5", ref + 0.5), ("2023-11-14 22:13:20,250", ref + 0.25),
            ("2023/11/14 22:13:20", ref), ("14/11/2023 22:13", ref - 20), ("14.11.2023 22:13:20", ref), ("11/14/2023 10:13 PM", ref - 20), ("14 Nov 2023 22:13:20", ref), ("14 November 2023, 22:13", ref - 20),
            ("Nov 14, 2023 at 10:13:20 PM", ref), ("November 14, 2023", 1_699_920_000), ("Tue Nov 14 22:13:20 UTC 2023", ref), ("Tue Nov 14 22:13:20 2023", ref), ("Tue Nov 14 22:13:20 2023 +0100", ref - 3600),
            ("Tue Nov 14 2023 22:13:20 GMT+0100 (Central European Standard Time)", ref - 3600), ("14/Nov/2023:22:13:20 +0000", ref), ("Tuesday, 14-Nov-23 22:13:20 GMT", ref), ("Tue, 14 Nov 2023 22:13:20 GMT", ref),
            ("20231114T221320Z", ref), ("20231114T221320", ref), ("20231114T2213Z", ref - 20), ("2023-11-14T22Z", ref - 800), ("2023-11-14T22:13:20+01:00[Europe/Paris]", ref - 3600), ("2023-11-14 22:13:20 America/New_York", 1_700_018_000),
            ("2023-W46-2", 1_699_920_000), ("2023-318", 1_699_920_000), ("2023-11-14T24:00:00Z", 1_700_006_400), ("2016-12-31T23:59:60Z", 1_483_228_800), ("0001-01-01T00:00:00Z", -62_135_596_800), ("1900-02-28T00:00:00Z", -2_203_977_600),
        ]
        for (s, want) in utc { XCTAssertEqual(UnixTimeTool.parse(s, zone: .gmt)?.date.timeIntervalSince1970 ?? .nan, want, accuracy: 1e-6, s) }
        let ny = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        XCTAssertEqual(UnixTimeTool.parse("2023-11-14 22:13:20", zone: ny)?.date.timeIntervalSince1970, 1_700_018_000, "without a zone, the chosen one")
        XCTAssertEqual(UnixTimeTool.parse("2023-11-14", zone: ny)?.date.timeIntervalSince1970, 1_699_938_000)
        XCTAssertEqual(UnixTimeTool.parse("2023-11-14T22:13:20Z", zone: ny)?.date.timeIntervalSince1970, ref, "its own zone wins")
    }

    func testDatesThatCannotBeAreRefusedWithAReason() async throws {
        for (s, reason) in [("2024-02-30", "There is no 30 February 2024"), ("2023-02-29", "There is no 29 February 2023"), ("2024-02-30T10:00:00Z", "There is no 30 February 2024"), ("2024-13-01", "There is no month 13"), ("31/04/2024", "There is no 31 April 2024"),
                            ("2024-01-01 25:00", "25:00:00 is not a time of day"), ("2024-01-01T10:61:00Z", "10:61:00 is not a time of day"), ("2024-01-01 13:00 pm", "13 pm is not a time"), ("2021-W53-1", "2021 has no week 53"), ("2023-366", "2023 has no day 366"),
                            ("2023-11-14 banana", "\"banana\""), ("2023-11-14 22:13:20 XYZ", "\"XYZ\""), ("2023-11-14 22:13:20 Mars/Olympus", "is not a time zone"), ("2023-11-14 22:13:20 2024-01-01", "2024-01-01")] {
            do { let out = try await TT.run("time.unix", s); XCTFail("\(s) gave \(TT.facet(out, "ISO 8601") ?? "")") } catch { XCTAssertTrue("\(error)".contains(reason), "\(s): \(error)") }
        }
        let batch = try await TT.run("time.unix", "2024-02-30\n2024-02-29 12:00", ["timeZone": .string("UTC")])
        XCTAssertEqual(batch.text.components(separatedBy: "\n")[0], "2024-02-30  →  ?  (There is no 30 February 2024)")
        XCTAssertTrue(batch.text.contains("2024-02-29T12:00:00Z"))
    }

    func testWhatIsAssumedIsSaid() async throws {
        func warnings(_ s: String, _ zone: String = "UTC") async throws -> String { try await TT.run("time.unix", s, ["timeZone": .string(zone)]).warnings.joined(separator: " ") }
        for (s, zone, want) in [("03/04/2024", "UTC", "3 April 2024. With the month first it is 4 March 2024"), ("2023-11-14 22:13:20 IST", "UTC", "India, UTC+05:30"), ("Mon, 14 Nov 2023 22:13:20 GMT", "UTC", "is a Tuesday, not a Monday"),
                                ("2024-03-10 02:30", "America/New_York", "skipped"), ("2024-11-03 01:30", "America/New_York", "came twice"), ("06-Nov-94 08:49:37 GMT", "UTC", "1994")] {
            let said = try await warnings(s, zone)
            XCTAssertTrue(said.contains(want), "\(s): \(said)")
        }
        for s in ["2023-11-14 22:13:20", "14/11/2023", "04/04/2024", "Tue, 14 Nov 2023 22:13:20 GMT", "2023-11-14 22:13:20 EST"] { let said = try await warnings(s); XCTAssertEqual(said, "", s) }
        let naive = try await TT.run("time.unix", "2023-11-14 22:13:20", ["timeZone": .string("Europe/Paris")])
        XCTAssertEqual(TT.meta(naive, "Interpreted as"), "ISO 8601, read in Europe/Paris")
        // Python: datetime(…, tzinfo=ZoneInfo("America/New_York")).timestamp(), fold=0.
        let gap = try await TT.run("time.unix", "2024-03-10 02:30", ["timeZone": .string("America/New_York")]), twice = try await TT.run("time.unix", "2024-11-03 01:30", ["timeZone": .string("America/New_York")])
        XCTAssertEqual(TT.facet(gap, "Unix seconds"), "1710055800")
        XCTAssertEqual(TT.facet(twice, "Unix seconds"), "1730611800")
    }

    func testEveryDigitOfATimestampSurvives() async throws {
        let out = try await TT.run("time.unix", "1700000000123456789", ["timeZone": .string("UTC")])
        XCTAssertEqual(TT.meta(out, "Unix nanoseconds"), "1700000000123456789")
        XCTAssertEqual(TT.meta(out, "Unix microseconds"), "1700000000123456")
        XCTAssertEqual(TT.meta(out, "ISO 8601 (UTC)"), "2023-11-14T22:13:20.123Z", "to the millisecond; the nanoseconds have a row of their own")
        let ms = try await TT.run("time.unix", "1700000000123", ["timeZone": .string("Asia/Tokyo")])
        XCTAssertEqual(TT.facet(ms, "ISO 8601"), "2023-11-15T07:13:20.123+09:00")
        let before = try await TT.run("time.unix", "-1.5", ["timeZone": .string("UTC")])
        XCTAssertEqual(TT.facet(before, "ISO 8601"), "1969-12-31T23:59:58.500Z")
        XCTAssertEqual(TT.meta(before, "Unix milliseconds"), "-1500")
        XCTAssertNil(UnixTimeTool.parse("1,5"), "a comma that does not group thousands is not nothing")
        XCTAssertNil(UnixTimeTool.parse("99999999999999999999999999"))
    }
}
