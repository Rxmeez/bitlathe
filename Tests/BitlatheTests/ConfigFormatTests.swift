import Foundation
import XCTest
import BitlatheCore
@testable import BitlatheTools

/// Files people keep by hand. Formatting moves their text about and changes none of it.
final class ConfigFormatTests: XCTestCase {
    private static let compose = """
    # Local stack
    version: '3'   # compose file
    services:
        web:
            image:   nginx:1.25
            ports: ["80:80","443:443"]   # quoted, or YAML reads base 60
            environment: {DEBUG: 'false', LEVEL: 3}
            # wait for it
            depends_on:
            - db
            command: >
                nginx
                  -g "daemon off;"

        # the database
        db: &db
            image: postgres
            restart: "no"
        replica:
            <<: *db

    """
    private static let actions = """
    name: CI
    on:
      push:
        branches: [ main ]
      schedule:
        - cron: '0 3 * * *'   # nightly
    env:
      VERSION: 1.10
    jobs:
      test:
        runs-on: ${{ matrix.os }}
        strategy:
          matrix:
            os: [ubuntu-latest, macos-14]
        steps:
        - uses: actions/checkout@v4
        - name: Test
          run: |
            if [ "$CI" = true ]; then
              make test   # not a YAML comment
            fi
    """
    private static let kubernetes = """
    apiVersion: v1
    kind: ConfigMap
    metadata:
      name: app
    data:
      port: "8080"
      motd: |-
        # hello
        world
    ---
    # the workload
    apiVersion: apps/v1
    kind: Deployment
    spec:
      template:
        spec:
          containers:
          -   name: app
              image: "app:1.0"
              args: ['--level', "info"]
    ...
    """
    private static let pyproject = """
    # Project
    [build-system]
    requires=["setuptools>=61", 'wheel']   # keep
    build-backend   = "setuptools.build_meta"
    [project]
    name = 'demo'
    dependencies = [
      "a>=1",  # why
          "b",
    ]
    description = \"\"\"
    Two   # not a comment
      lines   \"\"\"
    [tool.black]
    line-length    = 100   # wide
    """
    private static let cargo = """
    [package]
    name="tool"
    edition = "2021"

    # Sorted by hand
    [dependencies]
    serde = { version = "1", features = ["derive"] }
    anyhow="1"
    [[bin]]
    name = 'b'
    path = 'src\\main.rs'
    [profile.release]
    opt-level=3
    """

    private func ink(_ s: String) -> String { s.filter { !$0.isWhitespace } }

    func testYAMLFilesKeepEverythingTheySay() async throws {
        for (name, file) in [("compose", Self.compose), ("actions", Self.actions), ("kubernetes", Self.kubernetes)] {
            for indent in ["2", "4"] {
                let out = try await T.run(YAMLFormatTool.self, file, ["indent": .string(indent)])
                XCTAssertEqual(ink(out.text), ink(file), "\(name), \(indent)")
                XCTAssertEqual(try YAMLBridge.parse(out.text), try YAMLBridge.parse(file), "\(name), \(indent)")
                XCTAssertEqual(out.warnings, [], name)
                try await AEq(try await T.text(YAMLFormatTool.self, out.text, ["indent": .string(indent)]), out.text, "\(name) formats to itself")
            }
        }
    }

    func testYAMLLayoutIsNormalised() async throws {
        let out = try await T.text(YAMLFormatTool.self, Self.compose)
        for line in ["  web:", "    image: nginx:1.25", "    ports: [\"80:80\", \"443:443\"]   # quoted, or YAML reads base 60", "    - db", "  db: &db", "    restart: \"no\"", "    <<: *db"] {
            XCTAssertTrue(out.components(separatedBy: "\n").contains(line), "\(line)\n\n\(out)")
        }
    }

    func testTOMLFilesKeepEverythingTheySay() async throws {
        for (name, file) in [("pyproject", Self.pyproject), ("cargo", Self.cargo)] {
            let out = try await T.run(TOMLFormatTool.self, file)
            XCTAssertEqual(ink(out.text), ink(file), name)
            XCTAssertEqual(try TOMLBridge.parse(out.text), try TOMLBridge.parse(file), name)
            XCTAssertEqual(out.warnings, [], name)
            try await AEq(try await T.text(TOMLFormatTool.self, out.text), out.text, "\(name) formats to itself")
        }
        let cargo = try await T.text(TOMLFormatTool.self, Self.cargo)
        XCTAssertTrue(cargo.contains("name = \"tool\"") && cargo.contains("opt-level = 3") && cargo.contains("anyhow = \"1\""), cargo)
    }

    func testWhatCannotBeLaidOutSafelyStays() {
        XCTAssertNil(TextLayout.checked("a: 2", against: "a: 1") { _ in true }, "another character")
        XCTAssertNil(TextLayout.checked("a:  1", against: "a: 1") { _ in false }, "other data")
        XCTAssertEqual(TextLayout.checked("a: 1", against: "a:   1") { _ in true }, "a: 1")
    }

    func testSortingSaysWhatItDrops() async throws {
        let out = try await T.run(YAMLFormatTool.self, "b: &x 1 # one\na: *x", ["sortKeys": .bool(true)])
        XCTAssertEqual(out.text, "a: 1\nb: 1")
        XCTAssertTrue(out.warnings.first?.contains("comments and anchors") == true, "\(out.warnings)")
        try await AEq(try await T.run(YAMLFormatTool.self, "b: 1\na: 2", ["sortKeys": .bool(true)]).warnings, [])
    }

    /// "80:80" without its quotes is 4880 to a YAML 1.1 reader, and `no` is false.
    func testConvertingToYAMLQuotesWhatWouldReadAsSomethingElse() throws {
        let texts = [("a", "80:80"), ("b", "No"), ("c", "2024-01-02"), ("d", "0755"), ("e", "web:80")]
        let value = JSONValue.object(texts.map { (key: $0.0, value: JSONValue.string($0.1)) })
        XCTAssertEqual(try YAMLBridge.serialize(value), "a: \"80:80\"\nb: \"No\"\nc: \"2024-01-02\"\nd: \"0755\"\ne: web:80")
    }

    func testMinifyingSaysHowManyCommentsItDropped() async throws {
        let css = try await T.run(CSSFormatTool.self, "/* a */ a{color:red /* b */;content:\"/* c */\"}", ["mode": .string("minify")])
        XCTAssertEqual(css.warnings, ["2 comments were left out"])
        XCTAssertTrue(css.text.contains("\"/* c */\""), css.text)
        let html = try await T.run(HTMLFormatTool.self, "<p>x</p><!-- y -->", ["mode": .string("minify")])
        XCTAssertEqual(html.warnings, ["1 comment was left out"])
        let json = try await T.run(JSONFormatTool.self, "// a\n{\"u\": \"http://x\" /* b */}", ["inputMode": .string("jsonc")])
        XCTAssertEqual(json.warnings, ["2 comments were left out, as JSON has none"])
        let sql = try await T.run(SQLFormatTool.self, "select 'a -- b',  'x   ( y )' -- why\nfrom  t /* z */ where a = 'it''s'", ["minify": .bool(true)])
        XCTAssertEqual(sql.text, "select 'a -- b','x   ( y )' from t where a = 'it''s'")
        XCTAssertEqual(sql.warnings, ["2 comments were left out"])
    }

    // MARK: Errors in plain words

    func testErrorsAreInPlainWordsWithTheLine() async throws {
        func check<X: DevTool>(_ tool: X.Type, _ text: String, _ message: String, line: Int?, _ options: OptionValues = [:], at: UInt = #line) async {
            let e = await T.error(tool, text, options, line: at)
            XCTAssertEqual(e?.message, message, line: at)
            XCTAssertEqual(e?.line, line, line: at)
        }
        await check(SQLFormatTool.self, "select (a\nfrom b", "The SQL stops before it is finished", line: 2)
        await check(SQLFormatTool.self, "select a) from b", "This closing bracket has no opening one", line: 1)
        await check(SQLFormatTool.self, "select 'abc from b", "This quote is never closed", line: 1)
        await check(SQLFormatTool.self, #"select a from \x"#, #"“\x” is not standard SQL"#, line: 1)
        await check(XMLFormatTool.self, "<a>\n<b>\n</a>", "<b> is not closed before </a>", line: 3)
        await check(XMLFormatTool.self, "<a>\n<b>x", "<b> is never closed", line: 2)
        await check(XMLFormatTool.self, "<a>x & y</a>", "A bare & is not allowed", line: 1)
        await check(XMLFormatTool.self, "<a x=1/>", "An attribute's value has to be in quotes", line: 1)
        await check(XMLFormatTool.self, "hello", "This does not start like XML", line: 1)
        await check(YAMLFormatTool.self, "a: 1\na: 2", "“a” is set twice", line: 2)
        await check(YAMLFormatTool.self, "a: *y", "This alias points at nothing", line: 1)
        await check(YAMLFormatTool.self, "a: b: c", "There is a colon here that does not fit", line: 1)
        await check(YAMLFormatTool.self, "a: \"x", "This quote is never closed", line: 1)
        await check(TOMLFormatTool.self, "a = 1\na = 2", "“a” is set twice", line: 2)
        await check(TOMLFormatTool.self, "a = hello", "This is not a value TOML knows", line: 1)
        await check(TOMLFormatTool.self, "[a]\n[a]", "The table [a] is there twice", line: 2)
        await check(TOMLFormatTool.self, "a = [1, 2", "This list is never closed", line: 1)
        await check(CSSFormatTool.self, "a{color:red", "This rule is never closed", line: 1)
        await check(HTMLFormatTool.self, "<div></span>", "</span> closes nothing", line: 1)
        await check(JavaScriptFormatTool.self, "const a = ;", "This does not fit here", line: 1)
        await check(GraphQLFormatTool.self, "query {", "The query stops before it is finished", line: 1)
    }
}
