import XCTest
import Foundation
import BitlatheCore
@testable import BitlatheTools

/// Every tool on the numbers that trap: the ends of the integer types, doubles past them, lengths and counts out of
/// reach. Swift stops the whole app on an overflow, so a test that ends at all has passed. When one does not, the last
/// line in `$TMPDIR/bitlathe-hostile.txt` names the tool and what it was given.
final class HostileNumberTests: XCTestCase {
    static let numbers = ["0", "-0", "-1", "127", "128", "-128", "255", "256", "-129", "32768", "65536", "2147483647", "2147483648", "-2147483648", "-2147483649", "4294967295", "4294967296", "9007199254740993",
                          "9223372036854775807", "9223372036854775808", "-9223372036854775807", "-9223372036854775808", "-9223372036854775809", "18446744073709551615", "18446744073709551616",
                          "340282366920938463463374607431768211456", "99999999999999999999999999999999999999999999999999", "1e18", "1e19", "-1e19", "1e39", "1e308", "1e309", "-1e309", "1e-308", "1e-400",
                          "0.1", ".5", "-0.0", "1e999999999999", "NaN", "inf", "-Infinity", "0x7fffffffffffffff", "0x8000000000000000", "-0x8000000000000000", "0xffffffffffffffff", "0b" + String(repeating: "1", count: 64), "0o777777777777777777777777"]
    /// Fewer, for what multiplies.
    static let worst = ["-1", "9223372036854775807", "-9223372036854775808", "1e19", "1e309", "0", "18446744073709551615", "99999999999999999999999"]

    /// Numbers where the tools expect one. `N` stands for it.
    static let shapes = [
        "N", "#N", "/N", "N/N", "-N", "N px", "NMB", "N KiB/s", "N s", "N C", "N ft in m", "N at 10 Mbps", "NxN", "N-N", "N..N", "N,N\nN,N", "N:N", "N:N:N", "N * N", "2 ^ N", "N!", "N % 7", "N << 3", "NdN", "round(N)", "N%",
        "{\"a\": N, \"b\": [N, {\"c\": N}]}", "[N, N]", "a: N\nb:\n  - N", "a = N\n[t]\nb = [N]", "<a b=\"N\">N</a>", "A=N\nPORT=N", "N-N-N", "N-N-NTN:N:N", "2024-01-01T00:00:00+N", "Tue, N Nov N N:N:N +N",
        "N * * * *", "*/N * * * *", "0 0 N-N * *", "0 0 L-N * ?", "0 0 NW * ?", "0 0 * * N#N", "0 N * * * * N", "10.0.0.0/N", "10.0.0.N/8", "2001:db8::/N", "N.N.N.N", "10.0.0.0 - 10.0.0.N", "N.N.N", "^N.N", "1.2.3-N",
        "rgb(N, N, N)", "rgba(N,N,N,N)", "hsl(N, N%, N%)", "oklch(N N N)", "oklab(N N N)", "color(display-p3 N N N)", "#NN", "i:N;", "s:N:\"x\";", "a:N:{i:N;i:N;}", "d:N;", "O:N:\"x\":N:{}", "array(N => N, 'a' => N)", "[N => N]",
        "a{N}", "a{N,N}", "(a)\\N", "&#N;", "&#xN;", "\\uN", "\\u{N}", "\\N", "\\xN", "=N", "%N", "xn--N", "N rwxr-xr-x", "chmod N", "<svg width=\"N\" height=\"N\" viewBox=\"N N N N\"><path d=\"MN N aN N N 1 1 N N lN N\"/><rect x=\"N\" width=\"N\" rx=\"N\"/></svg>",
        "{\"alg\":\"HS256\"}\n{\"exp\": N, \"iat\": N}", "{\"type\":\"integer\",\"minimum\":N,\"multipleOf\":N}", "SELECT * FROM t LIMIT N OFFSET N", ".a{width:Npx;margin:N}", "{\"kind\":\"Pod\",\"spec\":{\"replicas\":N,\"ports\":[{\"port\":N}]}}",
        "width=N height=N", "$2y$N$abcdefghijklmnopqrstuv", "$argon2id$v=19$m=N,t=N,p=N$c29tZXNhbHQ$aGFzaA", "$scrypt$ln=N,r=N,p=N$c29tZXNhbHQ$aGFzaA",
    ]

    /// Lengths and integers at the ends of MessagePack, CBOR, Protobuf, ASN.1 and SSH.
    static let bytes = ["3bffffffffffffffff", "3b7fffffffffffffff", "3b8000000000000000", "1bffffffffffffffff", "5bffffffffffffffff", "7bffffffffffffffff", "7b7fffffffffffffff", "9bffffffffffffffff", "bbffffffffffffffff", "5f5bffffffffffffffff", "dbffffffffffffffff",
                        "9b7fffffffffffffff01", "c1fb7fefffffffffffff", "c1fbffefffffffffffff", "c11bffffffffffffffff", "c1fb7ff0000000000000", "c1f97e00", "f97c00", "fa7f800000", "fb7ff0000000000000", "c25bffffffffffffffff", "d9ffffffffff", "ff", "5fff", "bf", "9f",
                        "cfffffffffffffffff", "d38000000000000000", "cb7ff0000000000000", "cb7fefffffffffffff", "ca7f800000", "dbffffffff", "c6ffffffff", "ddffffffff", "dfffffffff", "c9ffffffffff", "c70cffffffffff8000000000000000", "d7ffffffffffffffffff", "d6ffffffffff", "81ca7fc00000c0",
                        "08ffffffffffffffffff01", "0affffffffffffffffff01", "0a8080808080808080807f", "f8ffffffffffffffff0100", "09ffffffffffffef7f", "0dffff7f7f", "feffffffffffffffff01", "0dffffffff",
                        "3084ffffffff", "3088ffffffffffffffff", "30887fffffffffffffff", "0288ffffffffffffffff", "06092affffffffffffffffff7f", "0601ff", "3080", "7fffffff", "00000000", "ffffffffffffffff", "7fffffffffffffff", "8000000000000000"]

    /// Written before each run, so that a crash leaves its cause behind.
    private static let trace = FileManager.default.temporaryDirectory.appendingPathComponent("bitlathe-hostile.txt")

    private func attempt(_ t: AnyTool, _ input: String, second: String? = nil, _ options: OptionValues = [:]) async {
        try? "\(t.id)\n\(options)\n\(input)".write(to: Self.trace, atomically: false, encoding: .utf8)
        _ = try? await t.run(ToolInput(.text(input), secondary: second.map { .text($0) }), options: options)
    }

    /// Hashing a password and making a key are slow on purpose, and look at no number in the text.
    private var tools: [AnyTool] { ToolCatalog.all.filter { !["key.generate", "password.hash"].contains($0.id) } }

    func testNumbersInTheText() async {
        for t in tools where t.io.input != .none {
            for shape in Self.shapes { for n in Self.worst.prefix(5) { let text = shape.replacingOccurrences(of: "N", with: n); await attempt(t, text, second: n); _ = t.detect(text) } }
            for n in Self.numbers + Self.bytes { await attempt(t, n, second: n); _ = t.detect(n) }
            for b in Self.bytes { if let d = Data(hex: b) { await attempt(t, d.base64EncodedString()) } }
        }
    }

    /// Each choice of each option with the worst numbers, and each number an option can hold.
    func testNumbersInTheOptions() async {
        for t in tools {
            let texts = t.io.input == .none ? [""] : Self.worst + [t.samples.first?.input ?? "a"]
            for f in t.optionFields {
                switch f.kind {
                case .picker(let choices), .segmented(let choices): for c in choices { for s in texts + Array(Self.bytes.prefix(8)) + (t.io.input == .none ? [] : Self.shapes.map { $0.replacingOccurrences(of: "N", with: "9223372036854775807") }) { await attempt(t, s, second: s, [f.key: .string(c.value)]) } }
                case .toggle: for on in [true, false] { for s in texts { await attempt(t, s, second: s, [f.key: .bool(on)]) } }
                case .stepper, .slider:
                    for v in [OptionValue.int(.max), .int(.min), .int(-1), .int(0), .double(1e19), .double(-1e19), .double(1e300)] {
                        // The option only counts with the choice that shows it.
                        var o: OptionValues = [f.key: v]
                        if let (key, values) = f.visibleWhen, let first = values.first { o[key] = OptionValue.parse(first, like: t.optionFields.first { $0.key == key } ?? f) }
                        await attempt(t, texts[0], o); await attempt(t, texts.last ?? "", o)
                    }
                case .text, .secret, .multiline: for n in Self.worst { await attempt(t, texts.last ?? "", second: n, [f.key: .string(n)]) }
                }
            }
        }
    }

    /// RFC 8949, appendix A, and the MessagePack specification.
    func testBinaryNumbersKeepEveryDigit() async throws {
        func decode(_ hex: String, _ format: String) async throws -> String { try await TT.run("binary.decode", hex, ["format": .string(format), "wrap": .string("hex")]).text.filter { !$0.isWhitespace } }
        for (hex, want) in [("3bffffffffffffffff", "-18446744073709551616"), ("1bffffffffffffffff", "18446744073709551615"), ("3b7fffffffffffffff", "-9223372036854775808"), ("3903e7", "-1000"), ("c249010000000000000000", "18446744073709551616"), ("c349010000000000000000", "-18446744073709551617"),
                            ("f97c00", "\"Infinity\""), ("f9fc00", "\"-Infinity\""), ("f97e00", "\"NaN\""), ("fa47c35000", "100000"), ("fb7e37e43c8800759c", "1e+300"), ("f98000", "-0.0"), ("fa3dcccccd", "0.1"),
                            ("c11a514b67b0", "{\"$date\":\"2013-03-21T20:04:00Z\"}"), ("c1fb41d452d9ec200000", "{\"$date\":\"2013-03-21T20:04:00.500Z\"}")] {
            let got = try await decode(hex, "cbor"); XCTAssertEqual(got, want, hex)
        }
        for (hex, want) in [("d38000000000000000", "-9223372036854775808"), ("cfffffffffffffffff", "18446744073709551615"), ("d7ff1dcd650065539cc0", "{\"$timestamp\":\"2023-11-14T16:13:52.125Z\"}")] {
            let got = try await decode(hex, "msgpack"); XCTAssertEqual(got, want, hex)
        }
        for n in ["12345678901234567890", "18446744073709551615", "-9223372036854775808", "0.1", "-0.0", "1e300"] {
            for f in ["msgpack", "cbor"] {
                let out = try await TT.run("binary.decode", n, ["mode": .string("encode"), "format": .string(f)])
                let back = try await decode(out.text, f)
                XCTAssertTrue(JSONNumber.same(back, n), "\(f) \(n): \(back)"); XCTAssertEqual(out.warnings, [])
            }
        }
        let long = try await TT.run("binary.decode", "[-340282366920938463463374607431768211456, 18446744073709551616]", ["mode": .string("encode"), "format": .string("cbor")])
        let back = try await decode(long.text, "cbor"); XCTAssertEqual(back, "[-340282366920938463463374607431768211456,18446744073709551616]")
        let tooLong = try await TT.run("binary.decode", "[1, 18446744073709551617]", ["mode": .string("encode")])
        XCTAssertTrue(tooLong.warnings.first?.contains("18446744073709551617") == true)
    }

    func testTheLowestNumberInEveryBase() async throws {
        let out = try await TT.run("number.base", "-9223372036854775808")
        XCTAssertEqual(TT.meta(out, "Signed"), "-9,223,372,036,854,775,808")
        XCTAssertEqual(TT.meta(out, "Two's complement hex"), "0x8000 0000 0000 0000")
        XCTAssertEqual(TT.facet(out, "Hex"), "-8000000000000000")
    }

    func testAnOptionOutsideItsLimitsIsSaid() async throws {
        let out = try await TT.run("fake.data", "", ["count": .int(.max)])
        XCTAssertTrue(out.warnings.contains { $0.contains("1 to 10,000") }, "\(out.warnings)")
        XCTAssertEqual(JSONValue.number("12345678901234567890") == .number("12345678901234567891"), false)
        XCTAssertEqual(JSONValue.number("1.50") == .number("15e-1"), true)
    }

    func testATokenWithHostileTimes() async {
        guard let jwt = ToolCatalog.all.first(where: { $0.id == "jwt.debug" }) else { return XCTFail("no jwt.debug") }
        func part(_ s: String) -> String { Data(s.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_") }
        for n in Self.worst { await attempt(jwt, part(#"{"alg":"HS256"}"#) + "." + part("{\"exp\":\(n),\"iat\":\(n),\"nbf\":\(n)}") + ".AAAA") }
    }

    func testRequestsAndSizes() {
        for n in Self.numbers.compactMap(Double.init) { _ = Readable.duration(n); _ = Readable.duration(-n); _ = OptionValue.double(n).intValue; _ = JSONValue.number(n); _ = JSONValue.number(String(n)).intValue }
    }
}
