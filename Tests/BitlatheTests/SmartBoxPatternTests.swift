import XCTest
@testable import BitlatheCore
@testable import BitlatheTools

/// Ways of asking, by pattern. For each: requests that have to be understood, with what the answer must contain, and
/// sentences that look alike and are not requests. Both lists were written before the rules they test.
final class SmartBoxPatternTests: XCTestCase {
    typealias Ask = SmartBoxLanguageTests.Ask
    let tools = ToolCatalog.all
    let language = SmartBoxLanguageTests()
    static let jwt = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiI0MiIsIm5hbWUiOiJBbm4iLCJleHAiOjE3MDAwMDAwMDB9.c2lnbmF0dXJlc2lnbmF0dXJlc2lnbmF0dXJlMTI"
    static let openJWT = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U"

    /// Nothing is done with these, or what was left undone is named beside the answer. Never silently half.
    func noneOrNamed(_ texts: [String], file: StaticString = #filePath, line: UInt = #line) {
        for s in texts {
            guard let a = SmartBox.analyse(s, tools: tools), a.kind == .command, a.actions.first?.unmet?.isEmpty ?? true else { continue }
            XCTFail("“\(s)” was answered in part without a word: \(a.actions.first?.headline ?? "") (\(a.actions.first?.key ?? ""))", file: file, line: line)
        }
    }

    func none(_ texts: [String], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThanOrEqual(texts.count, 10, "ten sentences that are not requests", file: file, line: line)
        for s in texts {
            guard let a = SmartBox.analyse(s, tools: tools), a.kind == .command else { continue }
            XCTFail("“\(s)” was taken for: \(a.actions.first?.headline ?? "") (\(a.actions.first?.key ?? ""), on “\(a.actions.first?.inputOverride ?? "")”)", file: file, line: line)
        }
    }

    // MARK: Words of a request in a sentence that is not one

    func testAMessageToSomeoneIsNotARequest() async {
        await language.check([
            Ask("can you hash hello for me", "hash.generate", "2cf24dba"), Ask("could you give me the sha256 of hello please", "hash.generate", "2cf24dba"), Ask("please hash this: the build when you get a minute", "hash.generate", headline: "Hashes of “the build when you get a mi…”"),
            Ask("can you uppercase the quick brown fox", "text.case", "THE QUICK BROWN FOX"), Ask("could you base64 encode the quick brown fox for me please", "base64.text", "dGhlIHF1aWNrIGJyb3duIGZveA=="), Ask("can you count the words in to be or not to be", "string.inspect", "Words: 6"),
            Ask("please send me the md5 of \"the build\"", "hash.generate"), Ask("would you url encode fish & chips for me", "url.encode", "fish%20%26%20chips"), Ask("can you make hello world title case", "text.case", "Hello World"), Ask("can you give me the crc32 of hello, thanks", "hash.generate", "3610a686"),
            Ask("sha256 of the quick brown fox", "hash.generate", "9ecb36561341d18eb65484e833efea61edc74b84cf5e6ae1b81c63533e25fc8f"),
        ])
        none([
            "Can you send me the hash of the build when you get a minute? Thanks!", "Could you share the checksum of the installer before the release goes out?", "Please send me the md5 of the archive once you have uploaded it", "Can you count the boxes in the storeroom for me?",
            "Could you compress the images before you upload them?", "Can you encode the video again when you have time?", "would you mind checking the format of the invoice we sent?", "I need the sha256 of the release by Friday, can you post it in the channel?", "Can you give me a hash of the file you downloaded?",
            "please lowercase the tags when you tidy up the wiki", "Can you escape the quotes in the email template? It broke again.", "could you sort the tickets by priority before our call", "hi, can you uppercase the headings on the landing page when you're back", "Can you get me the base64 of the logo? I need it for the email.",
        ])
    }

    func testWordsBeforeTheColonBelongToTheRequest() async {
        await language.check([
            Ask("capitalise every word: the quick brown fox", "text.case", "The Quick Brown Fox"), Ask("capitalize each word in this sentence: hello there friend", "text.case", "Hello There Friend"), Ask("capitalise the first letter of every word: red green blue", "text.case", "Red Green Blue"),
            Ask("capitalize the first letter: hello world", "text.case", "Hello world"), Ask("uppercase all of it: hello there", "text.case", "HELLO THERE"), Ask("make every letter uppercase: hello", "text.case", "HELLO"), Ask("make all the letters lowercase: HELLO There", "text.case", "hello there"),
            Ask("put this in title case: a tale of two cities", "text.case", "A Tale Of Two Cities"), Ask("title case every word of this: war and peace", "text.case", "War And Peace"), Ask("convert each word to title case: war and peace", "text.case", "War And Peace"), Ask("count every word in this: one two three", "string.inspect", "Words: 3"),
            Ask("capitalise the quick brown fox", "text.case", "The Quick Brown Fox"), Ask("uppercase note: call me", "text.case", "NOTE: CALL ME"), Ask("sha256 name: Ann", "hash.generate", headline: "SHA-256 of “name: Ann”"),
        ])
        none(["every word counts: choose carefully", "Each line: one item", "all lower floors: closed", "first letter: a", "every letter matters: sign it", "the first word: hello", "every item: sorted by hand", "all words: 500", "letters: capital", "this sentence: too long", "capital: Paris"])
    }

    func testEscapesAreReadAsWhatTheyAre() async {
        await language.check([
            Ask("unescape &lt;p&gt;hi&lt;/p&gt;", "html.entities", "<p>hi</p>"), Ask("unescape Fish &amp; chips", "html.entities", "Fish & chips"), Ask("decode &lt;b&gt;bold&lt;/b&gt;", "html.entities", "<b>bold</b>"), Ask("can you unescape this: &quot;hi&quot;", "html.entities", "\"hi\""),
            Ask("unescape this &#39;x&#39;", "html.entities", "'x'"), Ask("unescape %20hi%20there", "url.encode", "hi there"), Ask("undo the base64 encoding of aGVsbG8=", "base64.text", "hello"), Ask("undo url encoding on a%20b", "url.encode", "a b"), Ask("what would the sha1 of hello be", "hash.generate", "aaf4c61d"), Ask("unescape caf\\u00e9", "text.backslash", "café"), Ask("unescape a\\nb", "text.backslash", "a\nb"), Ask("escape <b>hi</b>", "html.entities", "&lt;b&gt;hi&lt;/b&gt;"),
            Ask("escape this: <p class=\"a\">x</p>", "html.entities", "&lt;p"), Ask("&lt;i&gt; unescape this", "html.entities", "<i>"), Ask("&lt;i&gt;x&lt;/i&gt;\nunescape that please", "html.entities", "<i>x</i>"),
        ])
        none(["escape & survive", "unescape function is missing", "R&D; unescape later", "escaped again last night", "unescape the string before saving", "&amp; is an entity", "the &nbsp; in the title", "escape the room", "unescaped output is dangerous", "fix: unescape titles in feed", "how do I escape from vim"])
    }

    func testRegularExpressions() async {
        await language.check([
            Ask("test regex \\d+ against abc123def45", "regex.test", "\"123\"", "\"45\""), Ask("does ^\\d{4}$ match 2024", "regex.test", "\"2024\""), Ask("test the pattern [a-z]+ on foo 12 bar", "regex.test", "\"foo\"", "\"bar\""), Ask("match /\\d+/ in order 66 and 77", "regex.test", "\"66\"", "\"77\""),
            Ask("try regex (\\w+)@(\\w+) on ann@example.com", "regex.test", "\"ann@example\""), Ask("regex \\bcat\\b in cat concat cat", "regex.test", "Matches: 2"), Ask("check if abc123 matches ^[a-z]+\\d+$", "regex.test", "\"abc123\""), Ask("find all \\d+ in a1b22c333", "regex.test", "Matches: 3"),
            Ask("run the regexp ^foo on: foobar", "regex.test", "\"foo\""), Ask("regex test: ^a.c$ against abc", "regex.test", "\"abc\""), Ask("test regex \\d+\nabc123\nx9", "regex.test", "\"123\"", "\"9\""), Ask("explain regex ^\\d{3}-\\d{4}$", "regex.test", "exactly 3 times"), Ask("what does the regex ^\\w+$ match", "regex.test", "Explanation"),
            Ask("can you test this regex for me: ^[A-Z]{2}\\d$ with AB1", "regex.test", "\"AB1\""), Ask("does abc match /^a.c$/i", "regex.test", "\"abc\""),
        ])
        none(["test the regex against production data", "the regex matched 3 lines", "regex is hard", "does the pattern match our brand", "find all receipts in the drawer", "test the new build against staging", "match the colours on the wall", "fix regex for postcodes (again)", "run the tests on abc123", "check if the door is locked",
              "pattern: floral", "try C:\\Users\\dan on the old machine", "use [brackets] in the title", "please check if the total matches what we agreed with the client?", "does the invoice match the order (again)?", "Can you see whether the logo matches the new colours?", "the regex \\d+ is slow on long lines"])
        // A sentence with a pattern in it is not itself a pattern.
        XCTAssertNotEqual(SmartBox.analyse("the regex \\d+ is slow on long lines", tools: tools)?.kind, .data)
    }

    func testCharactersAndTheirCodes() async {
        await language.check([
            Ask("what character is U+1F600", "unicode.escape", "😀"), Ask("U+1F600 character", "unicode.escape", "😀"), Ask("what is U+00E9", "unicode.escape", "é"), Ask("character for U+2713", "unicode.escape", "✓"), Ask("what's the character with code 65", "unicode.escape", "A"), Ask("ascii 65", "unicode.escape", "A"),
            Ask("what is ascii 97", "unicode.escape", "a"), Ask("which emoji is U+1F44B", "unicode.escape", "👋"), Ask("show me the character U+20AC", "unicode.escape", "€"), Ask("char code 8364", "unicode.escape", "€"), Ask("unicode character 0x41", "unicode.escape", "A"),
            Ask("ascii code for A", "hex.text", "65"), Ask("ascii value of z", "hex.text", "122"), Ask("what's the ascii code of @", "hex.text", "64"), Ask("char code of a", "hex.text", "97"), Ask("ascii for 'A'", "hex.text", "65"), Ask("ascii code for !", "hex.text", "33"), Ask("ascii code of 5", "hex.text", "53"),
            Ask("unicode code point of é", "unicode.escape", "U+00E9"), Ask("code point for 😀", "unicode.escape", "U+1F600"), Ask("what is the unicode value of ✓", "unicode.escape", "U+2713"), Ask("unicode for €", "unicode.escape", "U+20AC"),
        ])
        none(["ascii art of a cat", "what character is he playing", "unicode is a standard", "character development", "the character with code name Raven", "ascii only please", "what is the code for the door", "U+1F600 is missing from the font", "which character dies first", "code point of failure", "a character of 20 letters", "ascii 300 pages"])
    }

    // MARK: The request after its data

    func testTheRequestOnTheLastLine() async {
        await language.check([
            Ask("{\"name\":\"Ann\",\"age\":3}\nturn this into yaml", "convert.yaml-json", "name: Ann"), Ask("[server]\nport = 8080\n\ntoml to json please", "convert.json-toml", "\"port\": 8080"), Ask("a\nb\na\nc\nget rid of the dupes", "text.lines", "a\nb\nc"),
            Ask("curl https://api.example.com/items\nas fetch", "curl.to-code", "fetch("), Ask("pear\napple\nfig\nsort these", "text.lines", "apple\nfig\npear"), Ask("id,name\n1,Ann\n\nconvert this to json", "convert.json-csv", "\"name\": \"Ann\""), Ask("<note><to>Ann</to></note>\nto json please", "convert.json-xml", "\"to\": \"Ann\""),
            Ask("select a,b from t where x=1\nformat this sql", "sql.format", "SELECT\n  a,"), Ask("{\n  \"a\": 1\n}\nminify", "json.format", "{\"a\":1}"), Ask("hello there\nmake it uppercase", "text.case", "HELLO THERE"), Ask("name: web\nports:\n  - 80\n\nyaml to json", "convert.yaml-json", "\"name\": \"web\""),
            Ask("foo\nbar\nbaz\njoin these with commas", "text.lines", "foo, bar, baz"), Ask("{\"b\":1,\"a\":2}\nsort the keys please", "json.format", "\"a\": 2,\n  \"b\": 1"), Ask("SGVsbG8gd29ybGQ=\ndecode this", "base64.text", "Hello world"), Ask("aGk=\nbase64 decode", "base64.text", "hi"), Ask("1700000000\nwhat time is that in tokyo", "time.unix", "2023-11-15T07:13:20+09:00"),
            Ask("the quick brown fox\ncount the words", "string.inspect", "Words: 4"), Ask("a b&c\nurl encode this please", "url.encode", "a%20b%26c"), Ask("{\"id\":1}\ncan you make typescript types from this?", "json.to-code", "id: number"), Ask("# Hi\n\nsome **bold**\n\nconvert that to html", "convert.markdown-html", "<h1>Hi</h1>"),
            Ask("one two\nthree\n\nhow many words is this?", "string.inspect", "Words: 3"), Ask("\(Self.jwt)\nis this token expired?", "jwt.debug", "1700000000"),
        ])
        none(["Shopping\nmilk\neggs\nsort the recycling", "- format dates\n- sort lines\n- minify css", "format dates\nsort lines\nremove duplicates", "Fix the list view\n\nSort the lines", "md5\nsha1\nsha256", "json\nyaml\ntoml", "Dear Sam,\nplease format the report\nand sort the names", "def f(x):\n    return sorted(x)", "TODO\n// convert to yaml",
              "title\nauthor\ndate", "Agenda\nbudget\nhiring\nsort", "Hi Ann,\n\nCan you convert the file to yaml?\n\nThanks", "We use toml now.\nBefore that it was yaml to json.", "name: x\nto: yaml", "The build is slow.\nCan you decode why?"])
    }

    func testTheRequestLineIsNeverData() async throws {
        for (s, id) in [("a\nb\na\nc\nget rid of the dupes", "text.lines"), ("pear\napple\nsort these please", "text.lines")] {
            let input = try XCTUnwrap(SmartBox.analyse(s, tools: tools)?.actions.first { $0.tool.id == id }?.inputOverride, s)
            XCTAssertFalse(input.contains("dupes") || input.contains("sort"), input)
        }
        // Not understood, and still not part of the JSON.
        let a = try XCTUnwrap(SmartBox.analyse("{\"name\":\"Ann\",\"age\":3}\ncan you rewrite this for my klingon friends", tools: tools))
        XCTAssertEqual(a.formatName, "JSON")
        XCTAssertEqual(a.actions.first?.inputOverride, "{\"name\":\"Ann\",\"age\":3}")
    }

    func testDataBeforeTheRequestOnOneLine() async {
        await language.check([
            Ask("aGkgdGhlcmU= unbase64 this", "base64.text", "hi there"), Ask("aGkgdGhlcmU= decode this", "base64.text", "hi there"), Ask("{\"a\":1} make this yaml", "convert.yaml-json", "a: 1"), Ask("hello%20world url decode it", "url.encode", "hello world"), Ask("48656c6c6f convert this from hex", "hex.text", "Hello"),
            Ask("pear,apple,fig sort these", "text.lines", "apple\nfig\npear"), Ask("https://a.com/p?id=1&utm_source=x strip the tracking", "url.parse", "https://a.com/p?id=1"), Ask("<b>hi</b> escape this html", "html.entities", "&lt;b&gt;"), Ask("myVariableName make it snake case", "text.case", "my_variable_name"),
            Ask("SGVsbG8= can you decode this", "base64.text", "Hello"), Ask("1700000000 convert to date", "time.unix", "2023-11-14"), Ask("user_profile_image camelcase it please", "text.case", "userProfileImage"),
        ])
        none(["The code reviewer will decode this", "I think we should sort these", "ticket #482 decode this later", "v1.2.3 fix this", "http://x.com/a look at this", "PR-42 please validate it before Friday", "nobody can decode this", "we never format this", "you should always uppercase this", "ABC-123 fix this please", "they said they would hash this"])
    }

    // MARK: Data after a question

    func testQuestionsAboutAPieceOfData() async throws {
        await language.check([
            Ask("is this token expired? \(Self.jwt)", "jwt.debug", "1700000000", headline: "Expired on 14 November 2023"), Ask("when does this token expire \(Self.jwt)", "jwt.debug", "1700000000"), Ask("has this jwt expired: \(Self.jwt)", "jwt.debug", headline: "Expired on 14 November 2023"), Ask("is this jwt still valid? \(Self.jwt)", "jwt.debug", headline: "Expired on 14 November 2023"),
            Ask("is this token expired \(Self.openJWT)", "jwt.debug", headline: "Never expires"), Ask("when was 018f3c5e-7b1a-7c3d-9a2b-1234567890ab created", "id.generate", "3 May 2024"), Ask("when was this uuid generated 018f3c5e-7b1a-7c3d-9a2b-1234567890ab", "id.generate", "3 May 2024"), Ask("what version is this uuid 550e8400-e29b-41d4-a716-446655440000", "id.generate", "UUID v4"),
            Ask("when was this ulid made? 01ARZ3NDEKTSV4RRFFQ69G5FAV", "id.generate", "31 Jul 2016"), Ask("what is this? \(Self.jwt)", "jwt.debug", "1700000000"), Ask("someone sent me 1700000000, when's that", "time.unix", "2023-11-14"), Ask("got 48656c6c6f20776f726c64 from the logs, what is this?", "hex.text", "Hello world"),
        ])
        none(["when was the company created", "is this offer expired?", "is this seat taken", "who issued this ticket?", "when was the last time you slept", "is this still valid?", "what is this about", "has this ever happened before", "what is this? some kind of joke", "how old is this building", "what version is this song", "is the token expired again", "Can you check https://example.com/a and tell me what this is about?"])
    }

    func testTrackingParameters() async {
        let clean = "https://shop.com/p?id=5", dirty = "https://shop.com/p?id=5&utm_source=x&fbclid=abc"
        await language.check(["strip the tracking params from \(dirty)", "remove utm parameters from \(dirty)", "clean this url: \(dirty)", "remove the tracking from this link \(dirty)", "get rid of the utm stuff in \(dirty)", "\(dirty) without tracking", "clean up this link \(dirty)", "can you take the tracking junk out of \(dirty)",
                              "remove tracking \(dirty)", "\(dirty)\nstrip the trackers please", "drop the tracking tags from this url: \(dirty)"].map { Ask($0, "url.parse", clean, headline: "Without tracking") }
            + [Ask("strip the query string from \(dirty)", "url.parse", "https://shop.com/p", headline: "Without the query"), Ask("remove the query params from \(dirty)", "url.parse", "https://shop.com/p")])
        none(["strip the paint from the door", "remove tracking from the budget", "the url params are wrong", "clean the link between the chains", "tracking number 12345", "we should remove tracking", "remove the tracking script from the page", "clean url", "utm parameters are broken", "strip tracking pixels in emails", "take the junk out of the garage"])
    }

    func testPullingThingsOutOfText() async {
        let two = "https://a.com\nhttp://b.org/x"
        await language.check([
            Ask("pull the urls out of this: see https://a.com and http://b.org/x ok", "text.lines", two), Ask("extract links from see https://a.com and http://b.org/x ok", "text.lines", two), Ask("find all the urls in\nsee https://a.com, and (http://b.org/x) ok", "text.lines", two), Ask("get the links out of this text: https://a.com http://b.org/x", "text.lines", two),
            Ask("list the email addresses in Bob <bob@x.com>, sue@y.org called", "text.lines", "bob@x.com\nsue@y.org"), Ask("extract all the ip addresses from 10.0.0.1 said hi to 10.0.0.2:80", "text.lines", "10.0.0.1\n10.0.0.2"), Ask("pull out the numbers from: 3 cats and 4.5 dogs", "text.lines", "3\n4.5"), Ask("find every url in this\nhttps://a.com\nx\nhttp://b.org/x", "text.lines", two),
            Ask("extract the uuids from id=550e8400-e29b-41d4-a716-446655440000;", "text.lines", "550e8400-e29b-41d4-a716-446655440000"), Ask("grab the emails from this: a@b.co, c@d.io", "text.lines", "a@b.co\nc@d.io"), Ask("what urls are in this: https://a.com http://b.org/x", "text.lines", two), Ask("extract all the emails from\nBob <bob@x.com>, sue@y.org called", "text.lines", "bob@x.com\nsue@y.org"),
            Ask("see https://a.com and\nhttp://b.org/x ok\npull the links out please", "text.lines", two),
        ])
        none(["pull the plug out of the socket", "find all the links in the chain", "get the numbers from accounting", "extract the tooth", "list the people in the room", "find the url in the docs", "pull the emails from last week", "get the ip address from the router", "extract emails", "show me the numbers", "find 3 numbers in the report", "links in bio"])
    }

    func testTwoTextsOnOneLine() throws {
        for (s, a, b) in [("diff these two: foo bar vs foo baz", "foo bar", "foo baz"), ("compare these: cat | car", "cat", "car"), ("diff: abc / abd", "abc", "abd"), ("diff kitten vs sitting", "kitten", "sitting"), ("compare these two strings: hello world and hello there", "hello world", "hello there"), ("what changed: a b c -> a b d", "a b c", "a b d"),
                          ("compare these two words: theatre, theater", "theatre", "theater"), ("difference between these: build-1041 versus build-1042", "build-1041", "build-1042"), ("diff this: red blue, vs red green", "red blue", "red green"), ("spot the difference: teh cat vs the cat", "teh cat", "the cat"), ("diff foo=1 vs foo=2", "foo=1", "foo=2"),
                          ("compare \"a\nb\" and \"a\nc\"", "a\nb", "a\nc"), ("what changed between “x\n\ny” and “x\n\nz”", "x\n\ny", "x\n\nz"), ("diff `one\ntwo` vs `one`", "one\ntwo", "one"), ("compare these two texts:\n\"a\nb\"\n\"a\nd\"", "a\nb", "a\nd")] {
            let action = try XCTUnwrap(SmartBox.analyse(s, tools: tools)?.actions.first, s)
            XCTAssertEqual(action.tool.id, "text.diff", s)
            XCTAssertEqual(action.inputOverride, a, s)
            XCTAssertEqual(action.secondaryInput, b, s)
        }
        none(["diff these two later", "difference between life and death", "compare Postgres vs MySQL", "cats vs dogs", "compare apples and oranges", "what changed and why", "Germany vs Brazil", "compare: prices and quality later", "diff looks good vs main", "difference between us and them", "compare notes with Ann", "She said \"compare\nthem\" and \"go\nhome\"", "compare \"a\nb\" and \"c\" and \"d\"", "what is the difference between tcp and udp"])
    }

    // MARK: Schedules

    func testSchedulesInWords() throws {
        for (s, expression) in [
            ("cron expression every 15 mins", "*/15 * * * *"), ("crontab for first of every month at midnight", "0 0 1 * *"), ("cron for the first day of the month at 6am", "0 6 1 * *"), ("cron twice a day at 6am and 6pm", "0 6,18 * * *"), ("i want a job to go off twice a day, 6 in the morning and 6 at night", "0 6,18 * * *"),
            ("cron monday to friday at 9", "0 9 * * 1-5"), ("cron every half hour", "*/30 * * * *"), ("cron job that runs every 10 mins between 8am and 6pm on weekdays", "*/10 8-18 * * 1-5"), ("cron at 2:30 on sundays", "30 2 * * 0"), ("cron every mon, wed and fri at 10am", "0 10 * * 1,3,5"), ("crontab once a week on sunday at 3am", "0 3 * * 0"),
            ("cron every quarter", "0 0 1 */3 *"), ("cron on the 1st and 15th at noon", "0 12 1,15 * *"), ("cron at quarter past every hour", "15 * * * *"), ("cron 5 minutes past every hour", "5 * * * *"), ("cron every january 1st at midnight", "0 0 1 1 *"), ("cron for 9am and 5pm every day", "0 9,17 * * *"), ("cron every night at 11", "0 23 * * *"),
            ("cron every morning at 8", "0 8 * * *"), ("schedule a job every weekday at 7:30", "30 7 * * 1-5"), ("cron every other day at 4am", "0 4 */2 * *"), ("cron every 6 hrs", "0 */6 * * *"), ("cron syntax for every 30 seconds past", ""), ("what's the cron for hourly", "0 * * * *"), ("cron for every 2 months", "0 0 1 */2 *"),
            ("crontab entry for 4:15pm every tuesday", "15 16 * * 2"), ("cron between 9 and 5 every 20 minutes", "*/20 9-17 * * *"), ("cron on the 15th of march at 10am", "0 10 15 3 *"), ("run a job every 5 minutes", "*/5 * * * *"), ("cron for weekends at noon", "0 12 * * 0,6"), ("cron every minute", "* * * * *"),
        ] where !expression.isEmpty {
            let action = try XCTUnwrap(SmartBox.analyse(s, tools: tools)?.actions.first, s)
            XCTAssertEqual(action.tool.id, "cron.parse", s)
            XCTAssertEqual(action.inputOverride, expression, s)
        }
        // A schedule cron cannot express is not answered with one it can.
        none(["cron every 90 minutes", "cron on the last day of the month", "cron every 7 hours and 10 minutes", "the job runs every 5 minutes", "every 15 mins", "first of every month", "cron at the office", "we meet twice a day", "cron failed at 3am", "the cron on server 2 runs at midnight", "schedule a meeting every monday at 9am",
              "take one tablet twice a day", "run 5 miles every morning", "schedule: tbd", "job interview at 9am on monday", "a job every student wants", "I want a job at the zoo", "run every 5 minutes"])
    }

    // MARK: Looking things up

    func testStatusCodesByName() async {
        await language.check([
            ("http code for too many requests", "429"), ("status code for not found", "404"), ("what's the http status for unauthorized", "401"), ("http status bad gateway", "502"), ("which status code means gone", "410"), ("teapot status code", "418"), ("error code for service unavailable", "503"), ("what is the code for internal server error", "500"),
            ("http code when created", "201"), ("http response code for no content", "204"), ("what http status is rate limited", "429"), ("payment required http code", "402"), ("what status code should i return for a conflict", "409"), ("http status for forbidden", "403"),
        ].map { Ask($0.0, "http.reference", $0.1) })
        none(["too many requests from marketing", "not found in the box", "gone fishing", "the code for success", "status of the request", "conflict of interest", "the code is not found", "unauthorized access", "bad request", "ok status", "the service is unavailable", "status update found", "created a new code"])
    }

    func testNetworksByPrefix() async {
        await language.check([
            Ask("how many hosts in a /27", "cidr.calc", "Usable hosts: 30"), Ask("how many ips in a /16", "cidr.calc", "Total addresses: 65,536"), Ask("netmask for /20", "cidr.calc", "255.255.240.0"), Ask("what is a /24", "cidr.calc", "255.255.255.0"), Ask("/29 subnet mask", "cidr.calc", "255.255.255.248"), Ask("usable addresses in a /28", "cidr.calc", "Usable hosts: 14"),
            Ask("how big is a /22", "cidr.calc", "1,024"), Ask("hosts in /30", "cidr.calc", "Usable hosts: 2"), Ask("how many usable ips are there in a /26 subnet", "cidr.calc", "Usable hosts: 62"), Ask("subnet mask of a /12 network", "cidr.calc", "255.240.0.0"),
        ])
        none(["how many hosts are at the party", "a /27 costs more", "either/or", "/usr/local/bin", "open the /24 folder", "10/27 of the way", "how many hosts in a /64000", "the network is down", "/help", "hosts file", "how big is a house"])
    }

    func testPorts() async {
        await language.check([
            Ask("what port does postgres use", "http.reference", "5432"), Ask("default port for mysql", "http.reference", "3306"), Ask("port for redis", "http.reference", "6379"), Ask("what runs on port 22", "http.reference", "SSH"), Ask("what is port 443", "http.reference", "HTTPS"), Ask("which port is mongodb on", "http.reference", "27017"), Ask("ssh port", "http.reference", "22"),
            Ask("https port number", "http.reference", "443"), Ask("postgresql default port", "http.reference", "5432"), Ask("what uses port 53", "http.reference", "DNS"), Ask("what is the smtp port", "http.reference", "25"),
        ])
        none(["port of london", "what port does the ship use", "port the app to linux", "ssh port is blocked", "port 8080 in use", "a glass of port", "port authority", "the port for the new cable", "usb port", "airport 22", "close port 22 on the server"])
    }

    func testRomanNumerals() async {
        await language.check([
            Ask("roman numeral for 2024", "number.base", "MMXXIV"), Ask("2024 in roman numerals", "number.base", "MMXXIV"), Ask("what number is XLII", "number.base", "Decimal: 42"), Ask("XLII to decimal", "number.base", "Decimal: 42"), Ask("convert MCMXCIV from roman", "number.base", "1,994"), Ask("roman numerals 9", "number.base", "IX"),
            Ask("what is XIV in numbers", "number.base", "Decimal: 14"), Ask("write 49 in roman numerals", "number.base", "XLIX"), Ask("what does the roman numeral XC mean", "number.base", "Decimal: 90"), Ask("how do you write 4 as a roman numeral", "number.base", "IV"),
        ])
        none(["roman holiday", "what number is best", "when in rome", "roman empire in 100 words", "what is MIX", "CIVIC to decimal", "what number is IIII", "roman numerals", "MIX the paint", "I in team", "what is LCD"])
    }

    func testTextTurnedRound() async {
        await language.check([
            Ask("reverse the string stressed", "text.case", "desserts"), Ask("reverse \"hello\"", "text.case", "olleh"), Ask("spell hello backwards", "text.case", "olleh"), Ask("reverse this text: abc def", "text.case", "fed cba"), Ask("write racecar backwards", "text.case", "racecar"), Ask("reverse the word hello", "text.case", "olleh"),
            Ask("reverse the letters in hello", "text.case", "olleh"), Ask("can you reverse the string hello for me", "text.case", "olleh"), Ask("hello\nreverse this text", "text.case", "olleh"), Ask("flip the text hello", "text.case", "olleh"),
            Ask("rot13 uryyb", "text.case", "hello"), Ask("rot13 this: uryyb", "text.case", "hello"), Ask("decode rot13 uryyb", "text.case", "hello"), Ask("uryyb from rot13", "text.case", "hello"), Ask("apply rot13 to hello", "text.case", "uryyb"), Ask("rot 13 hello", "text.case", "uryyb"), Ask("hello in rot13", "text.case", "uryyb"), Ask("encode hello with rot13", "text.case", "uryyb"),
            Ask("reverse these lines\n1\n2", "text.lines", "2\n1"), Ask("flip the order of these lines\n1\n2", "text.lines", "2\n1"), Ask("reverse this list: a, b, c", "text.lines", "c, b, a"),
        ])
        none(["reverse the car", "reverse charge", "reversed the decision", "walking backwards", "backwards compatible", "reverse engineering", "rot13 is not encryption", "reverse the string of losses", "flip the coin", "say it backwards", "reverse the word of mouth effect", "in reverse"])
    }

    func testTextAndBinary() async {
        await language.check([
            Ask("text to binary: Hi", "hex.text", "01001000 01101001"), Ask("Hi in binary", "hex.text", "01001000 01101001"), Ask("convert hello to binary", "hex.text", "01101000"), Ask("binary to text 01001000 01101001", "hex.text", "Hi"), Ask("string to hex: Hi", "hex.text", "48 69"), Ask("ascii to hex Hi", "hex.text", "48 69"), Ask("text to base64: Hi", "base64.text", "SGk="),
            Ask("hex to ascii 48 69", "hex.text", "Hi"), Ask("text to binary\nHi", "hex.text", "01001000 01101001"), Ask("turn the text Hi into binary", "hex.text", "01001000 01101001"), Ask("text to hex Hi there", "hex.text", "48 69 20"),
        ])
        none(["text to Ann: running late", "text to follow", "binary choice", "string to pull", "text in the box", "the binary is missing", "words to live by: be kind", "strings to manage: three", "text as agreed", "binary to be uploaded", "send a text to Bob"])
    }

    // MARK: Numbers, and slips of the finger

    func testNumbersInOtherBases() async {
        await language.check([
            Ask("what does 48879 look like to a computer in hex", "number.base", "BEEF"), Ask("what does 255 look like in binary", "number.base", "1111 1111"), Ask("show me how 10 is written in binary", "number.base", "1010"), Ask("how do you write 255 in hex", "number.base", "FF"), Ask("4096 as hex", "number.base", "1000"), Ask("represent 13 in binary", "number.base", "1101"),
            Ask("what would 100 be in octal", "number.base", "144"), Ask("whats 0xff as a normal number", "number.base", "255"), Ask("how is 255 represented in hex", "number.base", "FF"), Ask("hex version of 255", "number.base", "FF"), Ask("the number 31 in binary", "number.base", "1 1111"), Ask("what is 0b1010 as a regular number", "number.base", "Decimal: 10"),
        ])
        none(["what does 48879 look like", "how do you write 255 reports in a week", "3 as in the number of tries", "the 13 in the corner", "what would 100 people do", "hexed since 1999", "what does it look like in hex", "255 is the maximum", "a normal number of errors", "version 2 of hex", "octal is rare"])
    }

    func testSlipsInTheWordThatNamesTheThing() async {
        await language.check([
            Ask("3 uiuds", "id.generate", "-"), Ask("new uudi", "id.generate", "-"), Ask("gerenate 2 uuids", "id.generate", "-"), Ask("shs256 of hello", "hash.generate", "2cf24dba"), Ask("convrt {\"a\":1} to yaml", "convert.yaml-json", "a: 1"), Ask("fromat this json {\"a\":1}", "json.format", "\"a\": 1"),
            Ask("decoed aGk= from base64", "base64.text", "hi"), Ask("base46 encode hello", "base64.text", "aGVsbG8="), Ask("uppercse hello there", "text.case", "HELLO THERE"), Ask("lorem ipsum 2 paragrahs", "lorem.ipsum", "Lorem"), Ask("crno every 5 minutes", "cron.parse", "Every 5 minutes"), Ask("timestmp for 1 jan 2027", "time.unix", "2027"),
            Ask("{\"a\":1} to yalm", "convert.yaml-json", "a: 1"), Ask("mniify {\"a\": 1}", "json.format", "{\"a\":1}"),
        ])
        for s in ["a strong pasword", "generate a passwrod", "passowrd 16 characters", "random passwod"] { XCTAssertEqual(SmartBox.analyse(s, tools: tools)?.actions.first?.tool.id, "random.string", s) }
        none(["covert operation", "format war", "the paint on the wall", "hat of the year", "jason is late", "cast in bronze", "count dracula", "passport number", "pastor 5 people", "code red", "uudai", "base camp", "court date", "formal dress code", "sort of", "coat hello", "cash in hand", "sore throat, dry cough", "cone 5 minutes"])
    }

    // MARK: What a paste is

    func testXMLWithHTMLNamesInside() {
        for s in ["<note><to>Ann</to><body>Hi</body></note>", "<message><p>Hi</p></message>", "<book><title>Hi</title><a>1</a></book>", "<invoice id=\"4\"><span>3 days</span></invoice>", "<order><address>1 High St</address><div>x</div></order>", "<feed><entry><body>Hi</body></entry></feed>",
                  "<config>\n  <html>true</html>\n</config>", "<note>\n  <body>Hi</body>\n</note>", "<letter><body><p>Dear Ann</p></body></letter>", "<catalog><book id=\"1\"/></catalog>"] {
            let a = SmartBox.analyse(s, tools: tools)
            XCTAssertEqual(a?.kind, .data, s)
            XCTAssertEqual(a?.actions.first?.tool.id, "xml.format", s)
        }
        for s in ["<div><p>hi</p></div>", "<p>one</p><p>two</p>", "<html><body>x</body></html>", "<a href=\"/x\">link</a>", "<span>hi</span>", "<body><h1>x</h1></body>", "<ul><li>a</li></ul>", "<table><tr><td>1</td></tr></table>", "<h1>Hi</h1><p>x</p>", "<section><p>x</p></section>"] {
            XCTAssertEqual(SmartBox.analyse(s, tools: tools)?.actions.first?.tool.id, "html.format", s)
        }
        for s in ["<name> is required", "a <b> c", "<3 you", "x < y > z", "<<<<<<< HEAD", "<Ann> hello there", "<note>", "<-- here -->", "if (a<b) c>d", "< 5 minutes >"] {
            XCTAssertNotEqual(SmartBox.analyse(s, tools: tools)?.actions.first?.tool.id, "xml.format", s)
        }
    }

    func testAPatchIsShownAsItIs() async throws {
        let git = "diff --git a/x.py b/x.py\n--- a/x.py\n+++ b/x.py\n@@ -1 +1 @@\n-a = 1\n+a = 2"
        for patch in [git, "--- old.txt\n+++ new.txt\n@@ -1,2 +1,2 @@\n one\n-two\n+three", git + "\ndiff --git a/y b/y\n--- a/y\n+++ b/y\n@@ -1 +1,2 @@\n z\n+w"] {
            let action = try XCTUnwrap(SmartBox.analyse(patch, tools: tools)?.actions.first)
            XCTAssertEqual(action.tool.id, "text.diff")
            let out = try await action.tool.run(text: action.inputOverride ?? patch, options: action.options)
            XCTAssertEqual(out.text, patch)
            XCTAssertEqual(out.language, .diff)
        }
        let out = try await XCTUnwrap(tools.first { $0.id == "text.diff" }).run(text: git, options: [:])
        XCTAssertEqual(out.metadata.first { $0.label == "Files" }?.value, "1")
        XCTAssertEqual(out.metadata.first { $0.label == "Added" }?.value, "1")
    }
}
