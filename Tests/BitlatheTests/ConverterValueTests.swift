import XCTest
@testable import BitlatheTools
@testable import BitlatheCore

/// What a converter hands over is what was put in. The expected values were made with Ruby's YAML, Python's tomllib and
/// Python's xml.etree, not with Bitlathe.
final class ConverterValueTests: XCTestCase {
    private func opt(_ k: String, _ v: String) -> OptionValues { [k: .string(v)] }
    private func compact(_ s: String) throws -> String { JSONSerializer.string(try JSONParser.parse(s), options: .minified) }
    private func yaml(_ s: String) async throws -> String { try compact(try await T.text(YAMLJSONTool.self, s, opt("direction", "yaml2json"))) }
    private func toml(_ s: String) async throws -> String { try compact(try await T.text(JSONTOMLTool.self, s, opt("direction", "toml2json"))) }

    func testYAMLNumbersAreJSONNumbers() async throws {
        for (written, json) in [("017", "15"), ("0755", "493"), ("0o17", "15"), (".5", "0.5"), ("-.5", "-0.5"), ("5.", "5.0"), ("+1", "1"), ("1_000", "1000"), ("0x1F", "31"), ("0b11", "3"),
                                ("089", "\"089\""), ("1.2.3", "\"1.2.3\""), ("12345678901234567890", "12345678901234567890"), ("1.10", "1.10"), ("01.5", "1.5"), ("-0", "-0"),
                                (".inf", "\"Infinity\""), ("-.INF", "\"-Infinity\""), (".nan", "\"NaN\""), ("!!str 5", "\"5\""), ("!!int \"5\"", "5"), ("\"017\"", "\"017\""), ("-", "[null]"), (".", "\".\""), ("1e3", "1e3")] {
            let out = try await yaml("a: " + (written == "-" ? "[~]" : written))
            XCTAssertEqual(out, "{\"a\":\(json)}", written)
        }
        let octal = try await T.run(YAMLJSONTool.self, "mode: 0755", opt("direction", "yaml2json"))
        XCTAssertEqual(octal.warnings.count, 1)
        let inf = try await T.run(YAMLJSONTool.self, "a: .inf", opt("direction", "yaml2json"))
        XCTAssertEqual(inf.warnings, ["JSON has no number for Infinity, so it is written as text."])
    }

    func testYAMLMergeKeys() async throws {
        let out = try await yaml("base: &b {x: 1, y: 2}\nother: &o {x: 9, w: 5}\none:\n  <<: *b\n  y: 3\n  z: 4\ntwo:\n  <<: [*b, *o]\nthree:\n  y: 7\n  <<: *b\nfour: {\"<<\": 1}\nfive: {<<: }")
        XCTAssertEqual(out, #"{"base":{"x":1,"y":2},"other":{"x":9,"w":5},"one":{"x":1,"y":3,"z":4},"two":{"x":1,"y":2,"w":5},"three":{"x":1,"y":7},"four":{"<<":1},"five":{"<<":null}}"#)
    }

    /// Each was read back with Ruby (YAML 1.1) as well; what must not happen is a word without quotes.
    func testTextThatLooksLikeSomethingElseIsQuoted() async throws {
        for s in [".inf", "-.INF", "+.inf", ".nan", ".NaN", "017", "0o17", "0x1F", "0b11", "1_000", "1,000", "1e3", "+1", ".5", "5.", "089", "1:20", "190:20:30", "yes", "No", "on", "OFF", "y", "N", "true", "NULL", "~", "=", "<<",
                  "2024-01-01", "2024-1-1", "2024-01-01T10:00:00Z", "", " a", "a: b", "a #b", "- a"] {
            let doc = JSONValue.object([(key: "k", value: .string(s)), (key: s, value: .number("1"))])
            let out = try await T.text(YAMLJSONTool.self, JSONSerializer.string(doc), opt("direction", "json2yaml"))
            XCTAssertTrue(out.contains("k: \"") || out.contains("k: '"), out)
            XCTAssertEqual(try YAMLBridge.parse(out), [doc], out)
        }
    }

    func testAByteOrderMarkInYAMLIsVisible() async throws {
        try await AEq(try await T.text(YAMLJSONTool.self, #"{"k":"\uFEFFa"}"#, opt("direction", "json2yaml")), #"k: "\uFEFFa""#)
    }

    func testTOMLValuesSurvive() async throws {
        let out = try await toml("""
        z = 1
        a = "x\\u0000y"
        t = 07:32:00.999999
        d = 1979-05-27T00:32:00.999999-07:00
        sp = 1979-05-27 07:32:00Z
        i = [inf, -inf, nan]
        g = 0xFF_FF
        big = 9223372036854775807
        f = 1.10
        [[k]]
        in = { a.b = 1, c = 'd\\' }
        [[k]]
        ml = \"""
        x\\
           y "" \"""
        [k.sub]
        "é.k" = 1
        """)
        XCTAssertEqual(out, #"{"z":1,"a":"x\u0000y","t":"07:32:00.999999","d":"1979-05-27T00:32:00.999999-07:00","sp":"1979-05-27T07:32:00Z","i":["Infinity","-Infinity","NaN"],"g":65535,"big":9223372036854775807,"f":1.10,"k":[{"in":{"a":{"b":1},"c":"d\\"}},{"ml":"xy \"\" ","sub":{"é.k":1}}]}"#)
    }

    func testJSONToTOML() async throws {
        let json = #"{"m":{"y":[{"b":1},{"c":{}}],"x":[]},"a":"abc\u0000def","n":12345678901234567890,"f":1.10,"k y":"a\nb","mix":[1,"a",{"q":null}],"dm":{"o":{"p":1}}}"#
        let out = try await T.run(JSONTOMLTool.self, json, opt("direction", "json2toml"))
        XCTAssertEqual(out.text, """
        a = "abc\\u0000def"
        n = "12345678901234567890"
        f = 1.10
        "k y" = "a\\nb"
        mix = [1, "a", {}]

        [m]
        x = []

        [[m.y]]
        b = 1

        [[m.y]]

        [m.y.c]

        [dm.o]
        p = 1
        """)
        XCTAssertEqual(out.warnings.count, 2)
        XCTAssertTrue(out.warnings[0].hasPrefix("12345678901234567890 is written as text"))
    }

    func testPropertyListsKeepBigNumbers() async throws {
        let json = #"{"a":9007199254740993,"b":18446744073709551615}"#
        let plist = try await T.text(JSONPlistTool.self, json, opt("direction", "json2plist"))
        XCTAssertTrue(plist.contains("<integer>18446744073709551615</integer>"), plist)
        try await AEq(try compact(try await T.text(JSONPlistTool.self, plist, opt("direction", "plist2json"))), json)
    }
}
