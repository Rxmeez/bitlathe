import XCTest
@testable import BitlatheCore
@testable import BitlatheTools

/// Requests in the words people happen to use: with a reason behind them, their parts in any order, a synonym, a story in
/// front. What they have in common is that every word is a part of the request, a courtesy or a purpose.
final class SmartBoxLooseTests: XCTestCase {
    typealias Ask = SmartBoxLanguageTests.Ask
    let language = SmartBoxLanguageTests(), patterns = SmartBoxPatternTests()

    func testThingsToMakeWithAPurpose() async {
        await language.check([
            Ask("8 uuids for my seed file", "id.generate", headline: "8 UUIDs, version 4"), Ask("can i get 8 uuids for my seed file", "id.generate", headline: "8 UUIDs, version 4"), Ask("need a password for the new staging database", "random.string", headline: "Password, 20 characters"),
            Ask("two passphrases, six words each", "random.string", headline: "2 passphrases, 6 words"), Ask("i'm setting up a server and need a 24 character password", "random.string", headline: "Password, 24 characters"), Ask("got any test card numbers i can use in the checkout", "fake.data"),
            Ask("a ulid to use as a primary key", "id.generate", headline: "ULID"), Ask("3 paragraphs of lorem ipsum for a mockup", "lorem.ipsum"), Ask("some filler text to put in the footer", "lorem.ipsum"), Ask("throwaway password please", "random.string"),
            Ask("a random 32 byte hex key for encrypting cookies", "random.string", headline: "Random hex, 32 bytes"), Ask("wifi password, 16 characters, no symbols", "random.string", headline: "Password, 16 characters, no symbols"), Ask("a pin with 6 digits for the door", "random.string", headline: "PIN, 6 digits"),
            Ask("5 fake users so i can test the signup page", "fake.data"), Ask("i could do with a couple of guids", "id.generate", headline: "2 UUIDs, version 4"), Ask("would love 4 uuid v7s for a migration", "id.generate", headline: "4 UUIDs, version 7"), Ask("uuids, ten of them", "id.generate", headline: "10 UUIDs, version 4"),
        ])
        patterns.none(["the password for the staging database is wrong", "password for the server: ask Dan", "we need a new password policy for the team", "uuid for each row before insert", "a key for my flat", "need a token of appreciation for my team", "the uuid for my order never arrived", "I need 3 words from you for the poster",
                       "a pin for my jacket", "random thoughts for my blog", "5 users for the beta so far", "we lost the passwords for two accounts", "one code for all of us", "test the numbers for the board meeting", "need fake plants for the office", "a password for the wifi with no repeats", "3 uuids for a file with my name on them", "need 2 keys for the office door"])
    }

    func testSchedulesHoweverTheyAreSaid() throws {
        for (s, expression) in [
            ("every 4 hours in cron format", "0 */4 * * *"), ("run my script every weekday evening at 6", "0 18 * * 1-5"), ("cron to clean up the logs every night at 2", "0 2 * * *"), ("i need a cron that emails the report on fridays at 5pm", "0 17 * * 5"), ("cron for my backup, daily at 3:30am", "30 3 * * *"),
            ("crontab for friday nights at 10", "0 22 * * 5"), ("what would i write in crontab for 7am every weekday", "0 7 * * 1-5"), ("how would you say every ten minutes in cron", "*/10 * * * *"), ("kick off my backup script at 4am every day", "0 4 * * *"), ("run the nightly backup every day at 1am", "0 1 * * *"),
            ("cron notation, sundays 8pm", "0 20 * * 0"), ("weekday mornings at 9 as a cron schedule", "0 9 * * 1-5"), ("mondays and thursdays 6pm cron", "0 18 * * 1,4"), ("cron: quarter past every hour", "15 * * * *"), ("a cron line that runs my sync every 3 hours", "0 */3 * * *"), ("need this job to run at noon on the first of the month", "0 12 1 * *"),
        ] {
            let action = try XCTUnwrap(SmartBox.analyse(s, tools: language.tools)?.actions.first, s)
            XCTAssertEqual(action.tool.id, "cron.parse", s)
            XCTAssertEqual(action.inputOverride, expression, s)
        }
        patterns.none(["the cron to clean up logs failed every night at 2", "cron did not run at 3am", "run the dishwasher every night at 10", "our cron stopped on friday at 5pm", "cron keeps running every minute", "I run every weekday evening at 6", "run my mouth every day", "my script ran every hour", "friday nights at 10", "why does cron run twice a day",
                       "cron for the last weekday of the month", "the backup every night at 2 is not needed", "kick off is at 4pm on sunday"])
    }

    func testJobsOnDataInOtherWords() async {
        let rows = "name,qty\nbolt,4\nnut,9", json = "{\"name\":\"bolt\",\"qty\":4}"
        await language.check([
            Ask(rows + "\n\nmake a json array out of this", "convert.json-csv", "\"name\": \"bolt\""), Ask("i have some csv here and want json\n" + rows, "convert.json-csv", "\"qty\""), Ask("got a csv, need it as json\n" + rows, "convert.json-csv", "\"qty\""), Ask("json version of this csv\n" + rows, "convert.json-csv", "\"qty\""),
            Ask(json + "\nyaml version of that please", "convert.yaml-json", "name: bolt"), Ask("could i have this as yaml instead: " + json, "convert.yaml-json", "name: bolt"), Ask("what would this look like as yaml? " + json, "convert.yaml-json", "name: bolt"), Ask("my config needs to be yaml not json " + json, "convert.yaml-json", "name: bolt"),
            Ask("my api chokes on this, can you spot why? {\"a\":1 \"b\":2}", "json.format", "\"b\": 2"), Ask("my api chokes on this\n{\"a\":1 \"b\":2}", "json.format", "\"b\": 2"), Ask("why won't this parse\n{\"a\":1,}", "json.format", "\"a\": 1"), Ask("the parser complains about this json, what's off? {\"a\":1,}", "json.format", "\"a\": 1"), Ask("something is broken in here: {\"a\":1,}", "json.format", "\"a\": 1"),
            Ask("make this easier to read {\"a\":1,\"b\":[1]}", "json.format", "\"a\": 1,\n"), Ask("this is a mess, neaten it up\n{\"a\":1,\"b\":[1]}", "json.format", "\"a\": 1,\n"), Ask("squash this down to one line\n{\n \"a\": 1\n}", "json.format", "{\"a\":1}"), Ask("lay this query out nicely: select a,b from t where x=1", "sql.format", "SELECT\n  a"),
            Ask("the thing that makes text safe to put in a link: a b&c", "url.encode", "a%20b%26c"), Ask("make this safe for a url: a b&c", "url.encode", "a%20b%26c"), Ask("make this safe to show on a web page: <b>x</b>", "html.entities", "&lt;b&gt;"), Ask("what does this base64 say? aGVsbG8gdGhlcmU=", "base64.text", "hello there"), Ask("turn this back into normal text: aGVsbG8gdGhlcmU=", "base64.text", "hello there"),
        ])
        await language.check([
            Ask("red\ngreen\nred\nonly keep the unique ones", "text.lines", "red\ngreen"), Ask("i only want each of these once\nred\ngreen\nred", "text.lines", "red\ngreen"), Ask("kill the repeats in this\nred\ngreen\nred", "text.lines", "red\ngreen"), Ask("turn this list into a comma separated one\na\nb\nc", "text.lines", "a, b, c"), Ask("a\nb\nc\nall on one line with commas between", "text.lines", "a, b, c"),
            Ask("put each of these on its own line: a, b, c", "text.lines", "a\nb\nc"), Ask("one per line please: a, b, c", "text.lines", "a\nb\nc"), Ask("abc order please\nzoe\namy", "text.lines", "amy\nzoe"), Ask("arrange these from a to z\nzoe\namy", "text.lines", "amy\nzoe"), Ask("shortest first\nlonger\nabc", "text.lines", "abc\nlonger"), Ask("upside down please\n1\n2\n3", "text.lines", "3\n2\n1"),
            Ask("make this shouty: hello there", "text.case", "HELLO THERE"), Ask("no capitals please: Hello There", "text.case", "hello there"), Ask("underscores instead of spaces: user first name", "text.case", "user_first_name"), Ask("i want this in capitals: mind the gap", "text.case", "MIND THE GAP"), Ask("drawer backwards", "text.case", "reward"), Ask("drawer backwards please", "text.case", "reward"),
            Ask("how many words have i written here: one two three", "string.inspect", "Words: 3"), Ask("word count for this please: one two three", "string.inspect", "Words: 3"), Ask("what do these have different\nabc\nabd", "text.diff"), Ask("give me a typescript type i can use for this {\"id\":1}", "json.to-code", "id: number"), Ask("python version of this please\ncurl https://a.test/x", "curl.to-code", "requests"),
            Ask("sku;price\nA1;3.50\nB2;4\nas a markdown table please", "convert.json-csv", "| A1  | 3.50  |"), Ask("markdown table from this csv\nname,qty\nbolt,4\na|b,9", "convert.json-csv", "| a\\|b | 9   |"), Ask("can people read grey #999 text on a white page", "color.convert", headline: "Contrast of #999 on white"), Ask("is #777 on #fff readable enough", "color.convert", headline: "Contrast of #777 on #fff"),
            Ask("a checksum i can compare, sha256, of this: hello", "hash.generate", "2cf24dba"),
        ])
        patterns.none(["my api chokes on this", "my api chokes on large files, can you look?", "Dear all,\nplease find the list below\nbread\nmilk", "this is a mess", "Hi Tom,\ncan you sort these out before lunch\nthanks", "we need it as json by friday", "yaml not json", "make this safe for children", "one per line", "i only want one of these", "turn this into a party",
                       "moving backwards", "leaning backwards", "bend backwards", "went backwards", "Notes\nwe turned the list into a table\nand sent it", "make this work: the plan for june", "why won't this start", "the shortest first draft", "json is easier to read than xml", "upside down cake\nflour\neggs", "this list: a, b, c", "in capitals on the sign: STOP"])
    }

    /// Notes, messages and lists whose every word is an everyday one: the widest lists are the likeliest to take them.
    func testEverydayTextIsLeftAlone() {
        patterns.none(["Things to bring\ntent\nstove", "for each of these\nbread\nmilk", "what we need\neggs\nflour", "what is wrong with this one\nthe left leg\nthe right leg", "we have to keep these\nbox one\nbox two", "here is the list\nanna\nbob", "same again please\ntea\ncoffee", "once more\nthe first verse\nthe second verse",
                       "bread\nmilk\nwe need more of these", "anna\nbob\nthey could not open it", "anna\nbob\nare on the list", "It was a mess.\nWe had to clean it up.", "The order of things\nfirst this\nthen that", "we could do with some new ones", "do you have a table for two", "can you find me a quiet place", "hit me with your best shot",
                       "i want this to be easier", "it is not safe to go in", "what a mess: the kitchen", "one line: I am out", "my words: be kind", "how to read this: from left to right", "work in progress: the shed", "please keep it clean: no shoes", "is it broken? the boiler", "need more: paper, ink", "not valid: ticket 7", "different: how?", "any chance of a lift home", "is there a way to the beach",
                       "I'm after a used bike", "find me some shoes for my wedding", "we were hoping you could come", "in order: a, b, c", "back to normal: monday", "caps for the kids", "one for the road", "wrong: the third answer", "copies: 3", "the same line: twice", "own goal: Smith", "unique: yes", "the changes: none"])
    }

    func testLookUpsInOtherWords() async {
        await language.check([
            Ask("http 418 stand for", "http.reference", "teapot"), Ask("what does http 418 stand for", "http.reference", "teapot"), Ask("got a 503, what's that", "http.reference", "Service Unavailable"), Ask("which http code is used for a redirect that is permanent", "http.reference", "301"), Ask("status code when the server is overloaded", "http.reference", "503"),
            Ask("what status do i send when someone isn't logged in", "http.reference", "401"), Ask("http status for a duplicate record", "http.reference", "409"), Ask("what do i return when the upload is too big, http code", "http.reference", "413"), Ask("http code when a user has no permission", "http.reference", "403"), Ask("status code for a page that doesn't exist", "http.reference", "404"),
            Ask("unicode for the euro sign €", "unicode.escape", "U+20AC"), Ask("what port should i open for postgres", "http.reference", "5432"), Ask("which port is redis normally on", "http.reference", "6379"), Ask("how many machines can i fit in a /26", "cidr.calc", "Usable hosts: 62"), Ask("ascii number of the letter Q", "hex.text", "81"), Ask("1999 the roman way", "number.base", "MCMXCIX"),
        ])
        patterns.none(["the server is overloaded", "the status of the upload is unknown", "permanent redirect to the new office", "status update when the server is back", "error in the code for the redirect", "what is the code for the garage", "stand for something", "http is the protocol of the web", "I got 503 replies", "the euro sign is missing", "which port did the ship leave", "code for a page that does not load on my phone"])
    }

    /// Doing one of two things and saying nothing about the other looks finished, and is not.
    func testSeveralThingsToDoAreAllDone() async throws {
        func result(_ text: String) async throws -> String {
            let a = try XCTUnwrap(SmartBox.analyse(text, tools: language.tools)?.actions.first, text)
            XCTAssertEqual(SmartBox.analyse(text, tools: language.tools)?.kind, .command, text)
            let first = try await a.tool.run(ToolInput(.text(a.inputOverride ?? text)), options: a.options)
            guard let step = a.then else { return first.text }
            return try await step.tool.run(ToolInput(.text(first.text)), options: step.options).text
        }
        for (text, expected) in [
            ("sort and dedupe\nb\na\nb", "a\nb"), ("b\na\nb\nsort and dedupe", "a\nb"), ("sort and dedupe: b, a, b", "a, b"), ("trim and sort\n b\na", "a\nb"), ("lowercase and remove duplicates\nB\nb\na", "b\na"), ("trim, sort and dedupe\n b\na\nb", "a\nb"),
            ("get rid of duplicates then sort them please\nb\na\nb", "a\nb"), ("b\na\nb\n\ncan you sort this list and take out the repeats", "a\nb"), ("sort then join with commas\nb\na", "a, b"), ("remove blank lines and number them\nb\n\na", "1  b\n2  a"), ("strip whitespace and lowercase\n B\nA", "b\na"),
            ("minify and base64 encode {\"a\": 1}", "eyJhIjoxfQ=="), ("convert to yaml and sort the keys {\"b\":1,\"a\":2}", "a: 2\nb: 1"), ("url decode and make uppercase: a%20b", "A B"), ("fix and minify this json {\"a\":1,}", "{\"a\":1}"), ("uppercase and reverse: abc", "CBA"),
            ("convert this yaml to json and minify\na: 1", "{\"a\":1}"), ("make it a json array and minify it\nid,n\n1,a", "[{\"id\":1,\"n\":\"a\"}]"), ("encode in base64 and url encode: a?b?", "YT9iPw%3D%3D"), ("our config is in toml, i'd like yaml\n[db]\nport = 1", "db:\n  port: 1"),
        ] {
            let got = try await result(text)
            XCTAssertEqual(got.trimmingCharacters(in: .newlines), expected, text)
        }
        patterns.noneOrNamed(["decode this and give me yaml: eyJhIjoxfQ=="])
        patterns.none(["sort and dedupe the milk and eggs", "Sort and dedupe\n\nThis commit adds an operation to the line tool.", "rock and roll\nsalt and pepper", "sort and file the invoices", "trim and tidy\n\nThe hedge needs it.", "we sort and dedupe the lines at night", "minify and ship it", "sorted and deduped", "compare and contrast\nthe two poems",
                       "count and check the money", "sort, fold and iron: shirts", "upper and lower: both decks"])
    }

    /// Two wishes look like YAML, and a password is not to be tidied up.
    func testWhatWasMadeIsLeftAsItIs() async throws {
        for text in ["a uuid and a 16 char password", "give me 2 uuids", "random password 24 chars"] {
            let a = try XCTUnwrap(SmartBox.analyse(text, tools: language.tools)?.actions.first, text)
            XCTAssertNil(SmartBox.chain(after: a, output: "UUID: 9dfab251-4b39-4380-836b-b8bdc9c8fa36\nPassword: 9{5LqnG4fBmj#8.!", tools: language.tools), text)
        }
        let base64 = try XCTUnwrap(SmartBox.analyse("eyJhIjoxLCJiIjpbMSwyXX0=", tools: language.tools)?.actions.first { $0.tool.id == "base64.text" })
        XCTAssertNotNil(SmartBox.chain(after: base64, output: "{\"a\":1,\"b\":[1,2]}", tools: language.tools))
    }

    /// The last line of a patch reads like a wish, and is none.
    func testAPatchAsksForNothing() async throws {
        let patch = "diff --git a/app.py b/app.py\nindex 1..2 100644\n--- a/app.py\n+++ b/app.py\n@@ -1,3 +1,3 @@\n import os\n-port = 80\n+port = 8080\n print(port)\ndiff --git a/old.txt b/new.txt\nsimilarity index 100%\nrename from old.txt\nrename to new.txt"
        let analysis = try XCTUnwrap(SmartBox.analyse(patch, tools: language.tools))
        XCTAssertEqual(analysis.actions.map(\.tool.id), ["text.diff"])
        let more = await SmartBox.Advisor.withSuggestions(analysis, for: patch, tools: language.tools)
        XCTAssertEqual(more.actions.map(\.tool.id), ["text.diff"])
        XCTAssertNil(SmartBox.Advisor.query(for: patch, analysis: analysis, tools: language.tools))
    }

    /// What is to be kept is never taken out, and a condition is not a word to look for.
    func testKeepIsNotDrop() {
        for (text, options) in [("sort and keep the blank lines\nb\n\na", "removeEmpty"), ("keep the blank lines and sort\nb\n\na", "removeEmpty"), ("sort and dedupe but keep the blank lines\nb\n\na\nb", "removeEmpty"),
                                ("sort these and leave the duplicates in\nb\na\nb", "dedupe"), ("sort but keep the repeats\nb\na\nb", "dedupe"), ("sort the lines except the first\nh\nb\na", "keep"), ("trim the lines and drop the ones with foo\n a\nfoo", "match"), ("sort these but put the longest first\nbb\na", "match")] {
            let key = SmartBox.analyse(text, tools: language.tools).flatMap { $0.kind == .command ? $0.actions.first?.key : nil } ?? ""
            XCTAssertFalse(key.contains(options), "\(text): \(key)")
        }
        for (text, option) in [("sort these but remove the blank lines\nb\n\na", "removeEmpty"), ("sort and drop the duplicates\nb\na\nb", "dedupe")] {
            XCTAssertTrue(SmartBox.analyse(text, tools: language.tools)?.actions.first?.key.contains(option) == true, text)
        }
    }

    /// A condition that no rule reads must stop the answer: done without it, the answer is wrong and looks right.
    func testEveryWordOfARequestCounts() async {
        patterns.noneOrNamed(["sort the lines except the first\nh\nb\na", "dedupe ignoring the date column\n1,a\n2,a", "base64 encode only the first word: hello world", "uppercase everything after the comma: a,b", "uppercase only the vowels: hello", "uppercase hello but only the first letter", "cron every weekday at 9 except bank holidays",
                       "cron every day at 9 but not on mondays", "sha256 of hello truncated to 8 characters", "trim the lines and drop the ones with foo\n a\nfoo", "sort by last name\nann lee\nbob king", "sort and dedupe but keep the blank lines\nb\n\na\nb", "sha256 of hello but not the newline", "lowercase everything except the acronyms: NASA Launch"])
        await language.check([
            Ask("md5 of hello in uppercase", "hash.generate", "5D41402ABC4B2A76B9719D911017C592"), Ask("401 or 403 when the user is not an admin", "http.reference", "403"), Ask("200 or 204 when there is nothing to return", "http.reference", "204"), Ask("uppercase: only the brave", "text.case", "ONLY THE BRAVE"), Ask("base64 encode \"just this: x\"", "base64.text", "anVzdCB0aGlzOiB4"), Ask("password with 16 characters and no symbols", "random.string"),
            Ask("fromat this json {\"b\":1}", "json.format", "\"b\": 1"), Ask("prettfy {\"b\":1}", "json.format"), Ask("foramt json: {\"b\":1}", "json.format"), Ask("minfy {\"b\": 1}", "json.format", "{\"b\":1}"), Ask("sotr these lines\nb\na", "text.lines", "a\nb"), Ask("deocde base64 aGVsbG8=", "base64.text", "hello"), Ask("covnert to yaml {\"b\":1}", "convert.yaml-json", "b: 1"), Ask("valdiate this json {\"b\":1}", "json.format"), Ask("uppercsae: abc", "text.case", "ABC"), Ask("revrese: abc", "text.case", "cba"), Ask("escpae the quotes: say \"hi\"", "text.backslash", "say \\\"hi\\\""), Ask("escape the quotes: say \"hi\"", "text.backslash", "say \\\"hi\\\""),
        ])
    }

    func testMarksOnEachLineAndCommonPatterns() async {
        await language.check([
            Ask("put a comma after each one\na\nb", "text.lines", "a,\nb,"), Ask("wrap each line in quotes\na\nb", "text.lines", "\"a\"\n\"b\""), Ask("add a semicolon to the end of every line\na\nb", "text.lines", "a;\nb;"), Ask("a\nb\nmake this a bulleted list please", "text.lines", "- a\n- b"), Ask("put quotes around these\na\nb", "text.lines", "\"a\""), Ask("prefix each line with a dash\na\nb", "text.lines", "- a\n- b"),
            Ask("number each line\na\nb", "text.lines", "1  a"), Ask("biggest number first\n10\n9\n100", "text.lines", "100\n10\n9"), Ask("longest line first\na\nccc\nbb", "text.lines", "ccc\nbb\na"), Ask("take the empty lines out\na\n\nb", "text.lines", "a\nb"), Ask("split on the pipe: a|b|c", "text.lines", "a\nb\nc"),
            Ask("regex to match an email address", "regex.test", "[\\w.%+-]+@"), Ask("give me a regex that matches uk postcodes", "regex.test", "SW1A"), Ask("regular expression for a hex colour", "regex.test", "#ff8800"), Ask("pattern for a uuid", "regex.test"), Ask("what regex would match an ipv4 address", "regex.test", "192.168"),
            Ask("sha of this file name: report.pdf", "hash.generate", "6466e450"), Ask("how do i url encode a plus sign: +", "url.encode", "%2B"), Ask("what would HelloWorldAgain be as a python variable", "text.case", "hello_world_again"), Ask("sentence case please: THE END. IT STOPS.", "text.case", "The end. It stops."), Ask("first letter of each word big: the old man, and the sea", "text.case", "The Old Man, And The Sea"),
            Ask("i keep forgetting, what's 0644 in rwx form", "chmod.calc", "rw-r--r--"), Ask("got this from a log, what date is it 1718900000", "time.unix", "2024-06-20"), Ask("what does \"0 0 * * 1\" mean in english", "cron.parse"), Ask("convert mask 255.255.240.0 to cidr", "cidr.calc", headline: "255.255.240.0 is a /20"), Ask("which port for smtp over tls", "http.reference", "465"),
        ])
        for (_, known) in SmartBox.Asked.patterns { XCTAssertNotNil(known.sample.range(of: known.pattern, options: .regularExpression), known.name) }
        patterns.none(["a comma after each clause", "put the bullet points on slide two", "each line of the poem has a comma", "quotes for each job\nroof: 400\nfloor: 300", "regex is hard", "the pattern for the dress", "a pattern of late payments", "email pattern", "regex for the thing we spoke about", "I keep forgetting, what's the plan", "We were late, reverse the charge", "my password is weak, change it", "our plan is good, sort the rest", "the numbers are in, count on it", "the regex for emails is broken"])
    }

    func testSeveralSlips() async {
        await language.check([
            Ask("genrate a rnadom pasword", "random.string"), Ask("fxi this json {\"a\":1,}", "json.format", "\"a\": 1"), Ask("generate a rnadom pasword", "random.string"), Ask("5 radnom uiuds", "id.generate"), Ask("remvoe the duplictes\na\nb\na", "text.lines", "a\nb"), Ask("convrt this to yalm {\"a\":1}", "convert.yaml-json", "a: 1"), Ask("sotr these lnies\nb\na", "text.lines", "a\nb"),
            Ask("pasword with 12 charactrs and no symblos", "random.string", headline: "Password, 12 characters, no symbols"), Ask("cron evrey 5 mintues", "cron.parse"), Ask("uppercase tihs: abc", "text.case", "ABC"), Ask("base64 decdoe aGk=", "base64.text", "hi"), Ask("lorem ispum two paragrahps", "lorem.ipsum"),
        ])
        patterns.none(["the pastor sent a letter", "random passage from a book", "the sorted lnies are fine", "coverts and hedges", "reserve the hall", "remote the dupes", "hush hello", "dedicate the song", "count der worms", "shuttle the guests", "fomat is a word", "a tolken of thanks"])
        let action = SmartBox.analyse("3 uiuds", tools: language.tools)?.actions.first
        XCTAssertEqual(action?.correction, "Read as “uuids”")
        XCTAssertNil(SmartBox.analyse("3 uuids", tools: language.tools)?.actions.first?.correction)
    }
}
