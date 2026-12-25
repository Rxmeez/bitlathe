import XCTest
@testable import BitlatheCore
@testable import BitlatheTools

/// Requests that pick from data, lists on one line, and conditions on what is made. A title says what was picked, and a
/// column that is not there is never guessed.
final class SmartBoxPickingTests: XCTestCase {
    typealias Ask = SmartBoxLanguageTests.Ask
    let language = SmartBoxLanguageTests(), patterns = SmartBoxPatternTests()
    let people = "id,name,age\n1,Ann,34\n2,Bo,19\n3,Cy,41", teams = "name,team,score\nAnn,red,3\nBo,blue,9\nCy,red,7"
    let bills = #"[{"n":"x","paid":true,"total":5},{"n":"y","paid":false,"total":8}]"#

    func testRowsByACondition() async {
        await language.check([
            Ask(people + "\n\nonly rows where age > 30 as json", "data.pick", "\"name\": \"Cy\"", headline: "2 of 3 rows, age over 30, as JSON"),
            Ask("rows with age between 20 and 40\n" + people, "data.pick", "1,Ann,34"), Ask(people + "\nrows where age is at least 34", "data.pick", "3,Cy,41"),
            Ask(teams + "\nwho is on the red team", "data.pick", "Cy"), Ask(teams + "\ndrop the rows where team is blue", "data.pick", "Cy,red,7"), Ask(teams + "\nteam is red and score over 5", "data.pick", "Cy,red,7"),
            Ask(teams + "\ntop 2 by score", "data.pick", "Bo,blue,9\nCy,red,7"), Ask(teams + "\nremove the team column", "data.pick", "name,score\nAnn,3"), Ask(teams + "\njust name and score as markdown", "data.pick", "| Ann"),
            Ask(teams + "\nwithout the header", "data.pick", "Ann,red,3"), Ask(bills + "\nunpaid ones", "data.pick", "\"y\""), Ask("only the paid ones: " + bills, "data.pick", "\"x\""),
            Ask(bills + "\nonly n and total as csv", "data.pick", "n,total\nx,5"), Ask("keys only, sorted\n{\"zeta\":1,\"alpha\":2,\"mid\":3}", "data.pick", "alpha"), Ask("rows where the name starts with a\n" + teams, "data.pick", "Ann,red,3"),
        ])
    }

    func testAColumnThatIsNotThere() async throws {
        let a = try XCTUnwrap(SmartBox.analyse(teams + "\nonly rows where height > 3", tools: language.tools)?.actions.first)
        XCTAssertEqual(a.headline, "No column called “height”")
        do { _ = try await a.tool.run(ToolInput(text: a.inputOverride ?? ""), options: a.options); XCTFail("There is nothing to pick") } catch { XCTAssertTrue("\(error)".contains("height"), "\(error)") }
    }

    func testLines() async {
        await language.check([
            Ask("lines containing error\n10:01 info start\n10:02 ERROR db down\n10:03 warn slow", "text.lines", "10:02 ERROR db down"), Ask("remove lines starting with #\n# a\nb=1\n# c\nd=2", "text.lines", "b=1\nd=2"),
            Ask("lines with error, sorted and joined with commas\nerror b\nok\nerror a", "text.lines", "error a, error b"), Ask("first 2 lines\na\nb\nc", "text.lines", "a\nb"), Ask("all but the last line\na\nb\nc", "text.lines", "a\nb"),
            Ask("last 2 lines\na\nb\nc", "text.lines", "b\nc"), Ask("sort these but not the header\nname\nbob\nann", "text.lines", "name\nann\nbob"), Ask("only numbers over 10\n4\n90\n17", "text.lines", "90\n17"),
            Ask("the 2 biggest numbers\n4\n90\n17", "text.lines", "90\n17"), Ask("only the unique lines, sorted\nb\na\nb", "text.lines", "a\nb"), Ask("replace foo with bar\nfoo is not food, foo!", "text.lines", "bar is not"),
            Ask("a b c\nreplace spaces with underscores", "text.lines", "a_b_c"), Ask("swap commas for semicolons: a,b,c", "text.lines", "a;b;c"), Ask("grep timeout\na timeout\nb", "text.lines", "a timeout"),
        ])
        patterns.none(["only rows of seats at the back were free", "the first three lines of the poem", "replace the filter with a new one", "keep the lines of communication open", "who is on the red team", "drop me a line when you land",
                       "we need to replace foo with something better", "top 2 by score wins", "the last few rows were empty", "remove the lines from the car park", "Only the first 10 people get in\nbring a friend", "without the header it looks odd",
                       "lines containing errors were sent to the vendor", "everyone but Sam came"])
    }

    func testAListOnOneLine() async {
        await language.check([
            Ask("userId, createdAt, isActive to snake case", "text.case", "user_id, created_at, is_active"), Ask("userId; createdAt; isActive to kebab case", "text.case", "user-id; created-at; is-active"),
            Ask("sort: pear, apple, fig", "text.lines", "apple, fig, pear"), Ask("sort and dedupe: b, a, b", "text.lines", "a, b"), Ask("reverse: one, two, three", "text.lines", "three, two, one"),
            Ask("255, 16, 10 in hex", "number.base", "0xFF, 0x10, 0xA", headline: "3 numbers in hex"), Ask("convert 255, 16 and 10 to binary", "number.base", "0b11111111, 0b10000 and 0b1010"), Ask("0xff, 0x10 to decimal", "number.base", "255, 16"),
            Ask("255, 16 in binary and hex", "number.base", "255: 0b11111111, 0xFF\n16: 0b10000, 0x10"), Ask("#ff0000, #00ff00 to rgb", "color.convert", "rgb(255, 0, 0), rgb(0, 255, 0)", headline: "2 colours in RGB"), Ask("5, 10, 15 km in miles", "convert.units", "3.1069 miles, 6.2137 miles"), Ask("10 px, 24 px to rem", "convert.units", "0.625rem, 1.5rem"),
            Ask("1700000000, 1700003600 to date", "time.unix", "14 November 2023", headline: "2 timestamps as dates"), Ask("1,250,000 to hex", "number.base", "0x13 12D0"),
        ])
        patterns.none(["I have 3 cats, 2 dogs", "5 km, then left at the church", "we sold 10, 12 and 15 last week", "room 12, floor 3", "Leeds, York and Bath by train", "tea, coffee or water", "3 march, room 12", "call 555, then 0", "the 5, the 6 and the 7 bus", "Smith, Jones and Co to court"])
        XCTAssertNil(InlineList.read("Well, that went better than expected"))
        XCTAssertNil(InlineList.read("1,250,000"))
        XCTAssertNil(InlineList.read("Hello, how are you?"))
        XCTAssertEqual(InlineList.read("red, green and blue")?.items, ["red", "green", "blue"])
        XCTAssertEqual(InlineList.read("a|b|c")?.joined(["1", "2", "3"]), "1|2|3")
    }

    func testHowMadeThingsComeOut() async {
        await language.check([
            Ask("3 uuids uppercase, comma separated", "id.generate", ", ", headline: "3 UUIDs, version 4, in uppercase, comma separated"), Ask("4 ulids as a json array", "id.generate", "[\n", headline: "4 ULIDs, as a JSON array"),
            Ask("3 ulids in lowercase", "id.generate", "\n01", headline: "3 ULIDs, in lowercase"), Ask("5 nanoids joined with a pipe", "id.generate", " | "), Ask("7 uuids in quotes separated by commas", "id.generate", "\", \""), Ask("12 uuids without dashes, comma separated", "id.generate", ", "),
            Ask("10 random numbers between 1 and 6 and sum them", "random.number", "Total", headline: "10 random numbers, 1 to 6, added up"), Ask("8 random numbers between 1 and 9 and average them", "random.number", "Average"),
            Ask("6 random numbers from 1 to 50 in order", "random.number", headline: "6 random numbers, 1 to 50, sorted"), Ask("5 random numbers between 1 and 100 descending on one line", "random.number", ", "), Ask("roll 3 dice and add them up", "random.number", "Total"),
            Ask("7 pins as json", "random.string", "\",\n"), Ask("random hex string uppercase", "random.string", headline: "Random hex, 32 bytes, in uppercase"), Ask("two passwords, one per line", "random.string", headline: "2 passwords, 20 characters"),
        ])
        patterns.none(["3 uuids and email them", "two uuids separated by lawyers", "3 uuids separated by lawyers", "random number between 1 and 10 and sum them", "they were separated by commas", "comma separated", "sort them", "10 people in order of height",
                       "a password in capitals on the door", "sum them", "random people joined by a rope"])
    }

    func testCurlInWords() async throws {
        await language.check([
            Ask("curl to post json to localhost 3000/users", "code.to-curl", "http://localhost:3000/users", headline: "curl: POST localhost:3000/users, with JSON"), Ask("curl for GET https://api.test.dev/v1/items", "code.to-curl", "curl https://api.test.dev/v1/items"),
            Ask("curl command to delete api.test.dev/items/4 with bearer token", "code.to-curl", "-X DELETE"), Ask("send {\"id\":2} to https://x.test/a with curl", "code.to-curl", "-d '{\"id\":2}'"), Ask("make me a curl that posts {\"a\":1} to localhost:8080/x", "code.to-curl", "http://localhost:8080/x"),
            Ask("curl put json to https://x.test/a", "code.to-curl", "-X PUT"), Ask("how do i curl https://x.test/a with a bearer token", "code.to-curl", "Authorization: Bearer"), Ask("curl request for localhost port 8000/health", "code.to-curl", "http://localhost:8000/health"),
            Ask("write a curl to post form data to https://x.test/login", "code.to-curl", "x-www-form-urlencoded"), Ask("curl to patch https://x.test/a with {\"on\":true}", "code.to-curl", "-X PATCH"),
        ])
        for s in ["curl https://example.com", "curl -s https://x.test", "curl -X POST localhost:3000/users -d '{}'", "curl example.com/a"] { XCTAssertEqual(SmartBox.analyse(s, tools: language.tools)?.actions.first?.tool.id, "curl.to-code", s) }
        patterns.none(["curl up with a book", "the curl of her hair", "curl to the left", "curl failed on localhost", "curl my hair at example.com salon", "install curl from example.com and reboot", "curl", "we use curl to test api.test.dev every night",
                       "curl times out against localhost", "does curl follow redirects"])
    }

    /// The first line of a trace is the error itself, not a request about the lines below it.
    func testATraceKeepsItsFirstLine() {
        for s in ["TypeError: Cannot read properties of undefined (reading 'map')\n    at List (/app/src/List.tsx:14:22)\n    at render (/app/node_modules/react-dom/x.js:14985:18)",
                  "Uncaught ReferenceError: user is not defined\n    at show (app.js:3:1)", "java.lang.IllegalStateException: Cannot find the bean to load\n\tat com.acme.App.run(App.java:12)",
                  "Exception in thread \"main\" java.lang.NullPointerException: name is null\n\tat com.acme.App.main(App.java:5)", "Error [ERR_HTTP_HEADERS_SENT]: Cannot set headers after they are sent to the client\n    at new NodeError (node:internal/errors:405:5)"] {
            XCTAssertNil(SmartBox.Advisor.reading(of: s, tools: language.tools)?.request, s)
        }
    }

    func testCharactersByName() async {
        await language.check([
            Ask("ascii code for tilde", "hex.text", "126", headline: "ASCII code of “~”"), Ask("ascii code of a newline", "hex.text", "10"), Ask("char code of capital a", "hex.text", "65"), Ask("ascii code of comma", "hex.text", "44"),
            Ask("what is the ascii code for space", "hex.text", "32"), Ask("ascii value of question mark", "hex.text", "63"), Ask("unicode for the euro sign", "unicode.escape", "U+20AC"), Ask("ascii code for @", "hex.text", "64"), Ask("ascii number of backslash", "hex.text", "92"), Ask("character code for pipe", "hex.text", "124"),
        ])
        patterns.none(["the code for the pipe is on the box", "code for tilde island ferry", "space", "tab", "a new line of code", "the dash", "question mark over the plan", "value of a dollar", "the star of the show", "period"])
    }

    func testPastesNamedForWhatTheyAre() async throws {
        for (s, name) in ["AKIAIOSFODNN7EXAMPLE": "AWS access key ID", "xoxb-123456789012-abcdefghijkl": "Slack bot token", "sk_test_abcdefghijklmnop1234": "Stripe secret key, test", "ghp_" + String(repeating: "a1B2", count: 9): "GitHub personal access token",
                          "AIza" + String(repeating: "aB3_x", count: 7): "Google API key", "glpat-abcdefghij0123456789": "GitLab personal access token", "TypeError: Cannot read properties of undefined (reading 'map')": "Error message"] {
            let a = try XCTUnwrap(SmartBox.analyse(s, tools: language.tools), s)
            XCTAssertEqual(a.formatName, name)
            if name != "Error message" { XCTAssertTrue(a.isSensitive, s) }
        }
        for s in ["AKIA", "sk_test_", "xoxb", "ghp_short", "AKIAIOSFODNN7EXAMPLEXX", "Note: call Sam", "Error handling: a guide", "pk_live", "asian fusion menu", "hf_"] {
            if case .credential? = Detect.shape(s) { XCTFail(s) }
            if case .errorMessage? = Detect.shape(s) { XCTFail(s) }
        }
        for (s, words) in ["P1DT12H30M": "1 day 12 hours 30 minutes", "PT90S": "90 seconds", "P1Y2M": "1 year 2 months", "PT1.5S": "1.5 seconds", "P2W": "2 weeks", "-PT5M": "minus 5 minutes"] {
            let a = try XCTUnwrap(SmartBox.analyse(s, tools: language.tools)?.actions.first, s)
            XCTAssertEqual(a.tool.id, "convert.units", s)
            let out = try await a.tool.run(ToolInput(text: s), options: a.options)
            XCTAssertEqual(out.metadata.first { $0.label == "In words" }?.value, words, s)
        }
        for s in ["P", "PT", "P1", "POST", "P5", "PM", "P1X", "PT5", "PDT", "P1DT"] { XCTAssertNotEqual(SmartBox.analyse(s, tools: language.tools)?.actions.first?.tool.id, "convert.units", s) }
    }

    func testAnHTTPDateIsADay() throws {
        let a = try XCTUnwrap(SmartBox.analyse("Tue, 04 Nov 2025 09:30:00 GMT", tools: language.tools)?.actions.first)
        XCTAssertNil(a.answerFact)
        XCTAssertEqual(SmartBox.analyse("3pm london in tokyo", tools: language.tools)?.actions.first?.answerFact, "Time")
    }
}
