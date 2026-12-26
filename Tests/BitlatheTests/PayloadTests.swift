import XCTest
@testable import BitlatheCore
@testable import BitlatheTools

/// JSON is taken out of a longer text only when it is what the text carries, and what was around it is said.
final class PayloadTests: XCTestCase {
    private func analyse(_ s: String) throws -> SmartBox.Analysis { try XCTUnwrap(SmartBox.analyse(s, tools: ToolCatalog.all), s) }

    func testABracketIsNotADocument() throws {
        let texts = [
            "Traceback (most recent call last):\n  File \"/app/main.py\", line 42, in <module>\n    run()\n  File \"/app/main.py\", line 17, in run\n    return data[\"user\"][\"id\"]\nKeyError: 'user'",
            "Traceback (most recent call last):\n  File \"x.py\", line 3, in <module>\n    print(row[\"name\"])\nKeyError: 'name'",
            "Traceback (most recent call last):\n  File \"x.py\", line 3, in <module>\n    send({\"id\": 1})\nTypeError: send() takes 0 positional arguments",
            "TypeError: unsupported operand type(s) for +: 'int' and 'str' in items[\"a\"][0]",
            "KeyError in config[\"roles\"][\"admin\"]",
            "user = params[:user]\nroles = [\"admin\", \"editor\"]\nputs roles.first",
            "$users = $_POST['user'];\n$roles = [\"admin\", \"dev\"];\necho $roles[0]\n?>",
            "x = load()\ny = {\"a\": 1}\nsend(x, y)",
            "local t = get()\nprint(t[\"name\"])\nreturn t[\"id\"]",
            "Dear all, the config key is called \"roles\" and should be [\"admin\",\"dev\"] in production. Thanks",
            "Please set tags to [\"a\", \"b\"].",
            "Sending {\"id\": 1} to the server makes the whole page wait for a while, so do not do that before noon.",
            "The array [\"red\", \"green\"] and the array [\"blue\"] are equal in length to me.",
        ]
        for s in texts {
            let a = try analyse(s)
            XCTAssertNotEqual(a.actions.first?.tool.id, "json.format", s)
            XCTAssertFalse(a.actions.contains { $0.inputOverride?.first == "[" && $0.inputOverride != s }, s)
        }
        XCTAssertEqual(try analyse(texts[0]).formatName, "Stack trace")
        XCTAssertEqual(try analyse(texts[3]).facts.first, "Error message")
        XCTAssertEqual(try analyse(texts[5]).facts.first, "Ruby code")
        XCTAssertEqual(try analyse(texts[6]).facts.first, "PHP code")
    }

    func testWhatWasLeftOutIsSaid() throws {
        let cases: [(String, String, String?)] = [
            ("2026-03-01 12:00:01.123 INFO [web] order saved payload={\"ok\":true}", "{\"ok\":true}", "Rest of the line: 2026-03-01 12:00:01.123 INFO [web] order saved payload"),
            ("payload: {\"a\": 1}", "{\"a\": 1}", "Left out: payload"),
            ("roles = [\"admin\", \"editor\"]", "[\"admin\", \"editor\"]", "Left out: roles"),
            ("Here is what I got back:\n{\"error\": \"no such user\"}\nAny idea?", "{\"error\": \"no such user\"}", "Left out: Here is what I got back … Any idea?"),
            ("ValidationError: {\"code\": 422}", "{\"code\": 422}", "Left out: ValidationError"),
            ("```json\n{\"a\": 1}\n```", "{\"a\": 1}", nil),
            ("\"{\\\"a\\\":1}\"", "{\"a\":1}", nil),
            ("*/5 * * * * /usr/bin/backup.sh", "*/5 * * * *", "Left out: /usr/bin/backup.sh"),
            ("2024-03-01T12:00:01Z INFO start {\"a\":1}\n2024-03-01T12:00:02Z WARN stop {\"a\":2}", "[{\"a\":1},\n{\"a\":2}]", "Left out: 2024-03-01T12:00:01Z INFO start … 2024-03-01T12:00:02Z WARN stop"),
        ]
        for (s, inner, rest) in cases {
            let top = try XCTUnwrap(try analyse(s).actions.first)
            XCTAssertEqual(top.inputOverride, inner, s)
            XCTAssertEqual(top.leftOut, rest, s)
        }
        let long = "Here is a letter about what the server sent us:\n" + (1...9).map { "This is line \($0) and it says a little more about it." }.joined(separator: "\n") + "\n{\"a\": [1, 2, 3], \"b\": \"" + String(repeating: "x", count: 400) + "\"}"
        XCTAssertEqual(try analyse(long).actions.first?.leftOut, "Left out: Here is a letter about what the server sent us and 9 more lines")
    }

    /// Settings and lists are not taken for a program.
    func testWhatIsNotCode() {
        for s in ["PORT=80\nHOST=example.com", "name = \"x\"\nsize = 3", "Milk\nEggs\nBread", "a: 1\nb: 2", "I went home (late).\nIt was cold (very).", "return the book\nprint the page", "if you can, come.\nend of story."] {
            XCTAssertFalse(Detect.looksLikeCode(s), s)
        }
    }
}
