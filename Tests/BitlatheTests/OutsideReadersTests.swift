import XCTest
@testable import BitlatheTools
@testable import BitlatheCore

/// Output other programs have to read, and input they wrote. The expected values come from PHP, docker compose, Python and gzip.
final class OutsideReadersTests: XCTestCase {
    private func opt(_ k: String, _ v: String) -> OptionValues { [k: .string(v)] }

    func testAReferenceSeesTheLineAboveIt() async throws {
        let env = "A=1\nE=${A}\nA=2\nF=\"\\$A x\"\nG=${Z:-d${A}}\nH=\nI=${H:-e}\nJ=${H-e}\nK=${A:+yes}\nM='$A'\nN=${Q}x\nP=\"a\\\\$A\""
        let out = try await T.run(EnvInspectTool.self, env)
        XCTAssertEqual(try JSONParser.parse(out.text), try JSONParser.parse(#"{"E":"1","A":"2","F":"$A x","G":"d2","H":"","I":"e","J":"","K":"yes","M":"$A","N":"x","P":"a\\2"}"#))
        XCTAssertTrue(out.warnings.contains("Line 11: ${Q} is not set above this line, so it is empty"), "\(out.warnings)")
        let compose = try await T.text(EnvInspectTool.self, env, opt("output", "compose"))
        XCTAssertTrue(compose.contains("  F: \"$$A x\"\n") && compose.contains("  M: \"$$A\"\n"), compose)
        // What it writes, it reads back as the same.
        let again = try await T.text(EnvInspectTool.self, try await T.text(EnvInspectTool.self, env, opt("output", "dotenv")))
        XCTAssertEqual(try JSONParser.parse(again), try JSONParser.parse(out.text))
    }

    func testPythonClassesImport() async throws {
        let json = #"{"a":null,"b":1,"class":"x","1st":true,"foo-bar":1,"foo_bar":2,"field":{"x":{"y":{"z":null,"w":[1]}}}}"#
        let out = try await T.text(JSONToCodeTool.self, json, opt("language", "python"))
        XCTAssertEqual(out, """
        from dataclasses import dataclass
        from typing import Any, Optional


        @dataclass
        class Y:
            w: list[int]
            z: Optional[Any] = None


        @dataclass
        class X:
            y: Y


        @dataclass
        class FieldModel:
            x: X


        @dataclass
        class Root:
            b: int
            class_: str  # "class"
            n1st: bool  # "1st"
            foo_bar: int  # "foo-bar"
            foo_bar2: int  # "foo_bar"
            field: FieldModel
            a: Optional[Any] = None
        """)
        for (language, line) in [("swift", "case fooBar2 = \"foo_bar\""), ("rust", "pub n1st: bool"), ("java", "String class_"), ("go", "FooBar2 int64"), ("kotlin", "val `class`: String"), ("typescript", "\"1st\": boolean;"), ("csharp", "public long FooBar2 ")] {
            let text = try await T.text(JSONToCodeTool.self, json, opt("language", language))
            XCTAssertTrue(text.replacingOccurrences(of: " +", with: " ", options: .regularExpression).contains(line), text)
        }
    }

    func testPHPSerializeKeys() async throws {
        let out = try await T.text(PHPSerializeTool.self, #"{"1":1,"01":2,"-0":3,"-5":4,"+1":5,"f":-0,"é":1.5}"#, opt("mode", "serialize"))
        XCTAssertEqual(out, #"a:7:{i:1;i:1;s:2:"01";i:2;s:2:"-0";i:3;i:-5;i:4;s:2:"+1";i:5;s:1:"f";d:-0;s:2:"é";d:1.5;}"#)
        let big = try await T.run(PHPSerializeTool.self, "[12345678901234567890]", opt("mode", "serialize"))
        XCTAssertEqual(big.warnings.count, 1)
        let inf = try await T.run(PHPSerializeTool.self, "a:1:{i:0;d:INF;}x")
        XCTAssertEqual(inf.text, "[\n  \"Infinity\"\n]")
        XCTAssertEqual(inf.warnings.count, 2)
    }

    func testPHPArraysReadAsPHPReadsThem() async throws {
        let php = #"return ["x" => [0 => 'a', 1 => 'b'], 'n' => array (017, 0x1F, .5, 5., 1_000, -3, 0b11), 's' => "\x41\101\u{1F600}\e\xC3\xA9\$x\q", 'a' => 1, 'a' => 2, '01' => 3, 1.7 => 4, true => 5, null => 6, 'o' => (object) array('p' => 1)];"#
        let out = try await T.text(PHPArrayJSONTool.self, php, opt("direction", "php2json"))
        XCTAssertEqual(try JSONParser.parse(out), try JSONParser.parse(##"{"x":["a","b"],"n":[15,31,0.5,5.0,1000,-3,3],"s":"AA😀\u001bé$x\\q","a":2,"01":3,"1":5,"":6,"o":{"p":1}}"##))
        try await AEq(try await T.text(PHPArrayJSONTool.self, #"{"a\\":"b\\'"}"#, opt("direction", "json2php")), "[\n    'a\\\\' => 'b\\\\\\'',\n];")
    }

    func testJoinedGzipFilesAllComeOut() async throws {
        let one = try Compressor.compress(Data("a\n".utf8), algorithm: .gzip), two = try Compressor.compress(Data("b\n".utf8), algorithm: .gzip)
        var options = CompressTool.Options()
        options.mode = "decompress"
        options.algorithm = "auto"
        let both = try await CompressTool().run(ToolInput(.data(one + two)), options: options)
        XCTAssertEqual(both.text, "a\nb\n")
        XCTAssertEqual(both.warnings, [])
        let padded = try await CompressTool().run(ToolInput(.data(one + Data(count: 512))), options: options)
        XCTAssertEqual(padded.warnings, [])
        let trailing = try await CompressTool().run(ToolInput(.data(one + Data("junk".utf8))), options: options)
        XCTAssertEqual(trailing.text, "a\n")
        XCTAssertEqual(trailing.warnings, ["4 bytes after the end of the compressed data were left out"])
        XCTAssertThrowsError(try Compressor.decompress(one.dropLast(9), algorithm: .gzip))
    }
}
