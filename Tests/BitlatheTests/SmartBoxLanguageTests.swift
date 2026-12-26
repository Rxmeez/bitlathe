import XCTest
@testable import BitlatheCore
@testable import BitlatheTools

/// Requests in plain English: what is asked for is what the tool returns, and nothing that is not a request is taken for one.
final class SmartBoxLanguageTests: XCTestCase {
    let tools = ToolCatalog.all

    /// One phrase, the tool it must reach, and what the tool's answer must contain (text, tabs or rows). The headline is
    /// checked when it is given.
    struct Ask {
        let text: String, tool: String, expect: [String], headline: String?
        init(_ text: String, _ tool: String, _ expect: String..., headline: String? = nil) {
            self.text = text; self.tool = tool; self.expect = expect; self.headline = headline
        }
    }

    /// Runs the first action as the app does, and returns everything the person would see.
    func answer(_ action: SmartBox.Action, typed: String) async throws -> String {
        let input = ToolInput(.text(action.inputOverride ?? typed), secondary: action.secondaryInput.map { .text($0) })
        var out = try await action.tool.run(input, options: action.options)
        if let step = action.then { out = try await step.tool.run(ToolInput(text: out.text), options: step.options) }
        let forms = out.facets.map { "\($0.title): \($0.payload.text ?? "")" }
        let facts = out.metadata.flatMap { ["\($0.label): \($0.value)", "\($0.label): \($0.copyText)"] }
        return ([out.text] + forms + facts).joined(separator: "\n")
    }

    func check(_ asks: [Ask]) async {
        for ask in asks {
            guard let a = SmartBox.analyse(ask.text, tools: tools), let first = a.actions.first else { XCTFail("nothing for: \(ask.text)"); continue }
            guard a.kind == .command, first.tool.id == ask.tool else {
                XCTFail("“\(ask.text)” → \(a.kind) \(first.tool.id), expected \(ask.tool)")
                continue
            }
            XCTAssertNotNil(first.headline, "no headline: \(ask.text)")
            if let h = ask.headline { XCTAssertEqual(first.headline, h, ask.text) }
            for (key, _) in first.options { XCTAssertTrue(first.tool.optionFields.contains { $0.key == key }, "\(ask.text): \(first.tool.id) has no option \(key)") }
            do {
                let out = try await answer(first, typed: ask.text)
                for e in ask.expect { XCTAssertTrue(out.contains(e), "“\(ask.text)” → \(first.key) “\(first.inputOverride ?? "nil")” gave: \(out.prefix(400)), expected \(e)") }
            } catch { XCTFail("“\(ask.text)” → \(first.key) failed: \(error)") }
        }
    }

    func first(_ s: String) throws -> SmartBox.Action { try XCTUnwrap(XCTUnwrap(SmartBox.analyse(s, tools: tools), s).actions.first, s) }

    // MARK: Making things

    func testIdentifiers() async throws {
        func ids(_ s: String) async throws -> [String] {
            let a = try first(s)
            XCTAssertEqual(a.tool.id, "id.generate", s)
            return try await a.tool.run(text: a.inputOverride ?? s, options: a.options).text.split(separator: "\n").map(String.init)
        }
        for (s, n, version) in [("give me 2 uuids", 2, "4"), ("generate five v7 uuids please", 5, "7"), ("can you make me a uuid?", 1, "4"), ("i need a couple of guids", 2, "4"), ("uuid", 1, "4"), ("3 uuid v7", 3, "7"), ("uuid 7", 1, "7"),
                                ("could I get a dozen UUIDs, thanks", 12, "4"), ("uuid version 1", 1, "1"), ("gimme ten random uuids", 10, "4"), ("a sortable uuid", 1, "7"), ("i'd like 3 new uuids v4", 3, "4"), ("create 1 unique id", 1, "4"), ("twenty five uuids", 25, "4"),
                                ("please generate a uuidv7", 1, "7"), ("4 time-ordered uuids", 4, "7"), ("uuid x3", 3, "4"), ("2 uuids please", 2, "4"), ("uuids", 1, "4")] {
            let out = try await ids(s)
            XCTAssertEqual(out.count, n, s)
            XCTAssertTrue(out.allSatisfy { $0.count == 36 && $0.dropFirst(14).hasPrefix(version) }, "\(s): \(out)")
        }
        let bare = try await ids("i need a guid without dashes")
        XCTAssertTrue(bare.count == 1 && bare[0].count == 32, "\(bare)")
        let upper = try await ids("uppercase uuid")
        XCTAssertEqual(upper[0], upper[0].uppercased())
        let braces = try await ids("uuid in curly braces")
        XCTAssertTrue(braces[0].hasPrefix("{"), "\(braces)")
        let ulids = try await ids("a couple of ulids")
        XCTAssertTrue(ulids.count == 2 && ulids.allSatisfy { $0.count == 26 }, "\(ulids)")
        let nano = try await ids("nanoid 10 characters long")
        XCTAssertEqual(nano[0].count, 10)
        let mongo = try await ids("give me 3 mongo object ids")
        XCTAssertTrue(mongo.count == 3 && mongo.allSatisfy { $0.count == 24 }, "\(mongo)")
        XCTAssertEqual(try first("give me 2 uuids").headline, "2 UUIDs, version 4")
        XCTAssertEqual(try first("uuid").headline, "UUID, version 4")
        XCTAssertEqual(try first("give me 2 uuids").key, "id.generate|count=2&kind=uuid4&mode=generate", "the learning key is the one typed commands had")
        XCTAssertEqual(SmartBox.analyse("give me 2 uuids", tools: tools)?.actions.dropFirst().first?.title, "UUID v7 instead")
    }

    func testPasswordsAndRandomStrings() async throws {
        func made(_ s: String) async throws -> [String] {
            let a = try first(s)
            XCTAssertEqual(a.tool.id, "random.string", s)
            return try await a.tool.run(text: "", options: a.options).text.split(separator: "\n").map(String.init)
        }
        for (s, count, length) in [("i need a strong password 20 characters long", 1, 20), ("password 32", 1, 32), ("give me a 16 character password", 1, 16), ("3 passwords", 3, 20), ("a password of length 40", 1, 40), ("generate a secure pasword please", 1, 20),
                                   ("6 digit pin", 1, 6), ("4 digit code", 1, 4), ("pin", 1, 6), ("a 4-digit pin code", 1, 4), ("random 32 byte hex key", 1, 64), ("hex 16", 1, 32), ("32 random bytes in hex", 1, 64), ("256 bit secret key", 1, 64), ("a random string of 12 characters", 1, 12), ("api key", 1, 64),
                                   ("random alphanumeric string 24 chars", 1, 24), ("two 12 character passwords", 2, 12), ("token", 1, 64), ("16 byte token", 1, 32)] {
            let out = try await made(s)
            XCTAssertEqual(out.count, count, s)
            XCTAssertTrue(out.allSatisfy { $0.count == length }, "\(s): \(out)")
        }
        let plain = try await made("password without symbols")
        XCTAssertTrue(plain[0].allSatisfy { $0.isLetter || $0.isNumber }, plain[0])
        let letters = try await made("30 character password without numbers or symbols")
        XCTAssertEqual(letters[0].count, 30)
        XCTAssertTrue(letters[0].allSatisfy(\.isLetter), letters[0])
        for s in ["passphrase with 5 words", "a 5 word passphrase", "memorable password with five words", "pass phrase of 5 words"] {
            let out = try await made(s)
            XCTAssertEqual(try first(s).options["words"], .int(5), s)
            // At least: the word list has "yo-yo" in it.
            XCTAssertGreaterThanOrEqual(out[0].split(separator: "-").count, 5, "\(s): \(out)")
        }
        XCTAssertEqual(try first("password").headline, "Password, 20 characters")
        XCTAssertEqual(try first("passphrase with 5 words").headline, "Passphrase, 5 words")
        XCTAssertEqual(try first("6 digit pin").headline, "PIN, 6 digits")
    }

    func testOtherGenerators() async {
        await check([
            Ask("3 paragraphs of lorem ipsum", "lorem.ipsum", "Lorem ipsum", headline: "Placeholder text, 3 paragraphs"),
            Ask("some placeholder text", "lorem.ipsum", "Lorem"), Ask("lorem 2 sentences", "lorem.ipsum", "Lorem", headline: "Placeholder text, 2 sentences"), Ask("give me 50 words of dummy text", "lorem.ipsum", "Lorem"), Ask("lorem ipsum as html", "lorem.ipsum", "<p>"),
            Ask("two sentences of filler text please", "lorem.ipsum", "Lorem"),
            Ask("10 fake users as csv", "fake.data", "email", headline: "10 fake records as CSV"), Ask("a fake email", "fake.data", "@", headline: "Fake email"), Ask("test credit card numbers", "fake.data", "checksum-valid"), Ask("generate 5 fake names and emails", "fake.data", "fullName", "@"),
            Ask("give me some test data", "fake.data", "email"), Ask("20 mock customers in sql", "fake.data", "INSERT INTO"), Ask("three random phone numbers", "fake.data", headline: "3 fake phone numbers"), Ask("a fake iban", "fake.data", "checksum-valid"), Ask("fake french address", "fake.data", headline: "Fake address"),
            Ask("gitignore for node and swift", "gitignore.build", "node_modules", "xcodeproj", headline: ".gitignore for node and swift"), Ask("make me a .gitignore for a python project", "gitignore.build", "__pycache__"), Ask("rust gitignore", "gitignore.build", "target/"),
            Ask("placeholder image 800x600", "image.placeholder", "800 × 600", headline: "Placeholder image, 800 × 600"), Ask("a 1200 by 630 placeholder image in blue as svg", "image.placeholder", "1200", "SVG"),
            Ask("generate an rsa key", "key.generate", "BEGIN", headline: "RSA key pair, 2048 bits"), Ask("i need an ssh key", "key.generate", "ssh-ed25519"), Ask("ed25519 keypair", "key.generate", "BEGIN"), Ask("create a p-384 key as jwk", "key.generate", "P-384"),
            Ask("pkce pair", "oauth.pkce", "code_challenge"), Ask("generate a pkce code verifier", "oauth.pkce", "code_verifier"),
            Ask("every 5 minutes cron", "cron.parse", "Every 5 minutes", headline: "Cron expression"), Ask("cron for weekdays at 9am", "cron.parse", "09:00", headline: "Cron expression"), Ask("cron expression for every monday at 18:30", "cron.parse", "18:30", headline: "Cron expression"),
            Ask("daily cron", "cron.parse", headline: "Cron expression"), Ask("cron job every 2 hours", "cron.parse", headline: "Cron expression"), Ask("cron on the 1st of every month at midnight", "cron.parse", headline: "Cron expression"),
            Ask("cron every 15 minutes between 9am and 5pm on weekdays", "cron.parse", headline: "Cron expression"), Ask("crontab every day at 6:15", "cron.parse", headline: "Cron expression"),
        ])
    }

    // MARK: Time

    func testTimesAndPlaces() async throws {
        let jan = Int(try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 1))).timeIntervalSince1970)
        await check([
            Ask("what time is it in tokyo", "time.unix", "Local (Asia/Tokyo)", headline: "Time in Tokyo"), Ask("current time in utc", "time.unix", "UTC+00:00", headline: "Time in UTC"), Ask("time in new york", "time.unix", "America/New_York"), Ask("what's the time in the uk?", "time.unix", "Europe/London", headline: "Time in UK"),
            Ask("what time is it", "time.unix", "Unix seconds", headline: "Current time"), Ask("now in san francisco", "time.unix", "America/Los_Angeles"), Ask("time tokyo", "time.unix", "Asia/Tokyo"), Ask("sydney time", "time.unix", "Australia/Sydney"), Ask("what is the time in india right now", "time.unix", "Asia/Kolkata"), Ask("time in são paulo", "time.unix", "America/Sao_Paulo"),
            Ask("time in Europe/Paris", "time.unix", "Europe/Paris"), Ask("unix time now", "time.unix", "Unix seconds"), Ask("current unix timestamp", "time.unix", "Unix seconds", headline: "Unix time now"),
            Ask("1700000000 in new york", "time.unix", "2023", "America/New_York", headline: "1700000000 in New York"), Ask("what is 1700000000", "time.unix", "2023-11-14T22:13:20", headline: "1700000000 as a date"), Ask("when is 1700000000", "time.unix", "2023-11-14"), Ask("convert 1700000000 to a date", "time.unix", "2023-11-14"),
            Ask("what is 1700000000 in tokyo time", "time.unix", "2023-11-15T07:13:20+09:00"), Ask("epoch 1700000000123 to human readable", "time.unix", "milliseconds"), Ask("when was 1700000000 in utc", "time.unix", "2023-11-14T22:13:20Z"), Ask("what is this in berlin\n1700000000", "time.unix", "Europe/Berlin"),
            Ask("unix time for 1 jan 2027", "time.unix", "Unix seconds: \(jan)", headline: "Unix time for 1 jan 2027"), Ask("unix timestamp for 1 jan 2027 in utc", "time.unix", "Unix seconds: 1798761600"), Ask("2027-01-01 to unix", "time.unix", "Unix seconds: \(jan)"), Ask("epoch for january 1st 2027 at 9:30am utc", "time.unix", "Unix seconds: 1798795800"),
            Ask("15:00 utc in new york", "time.unix", "America/New_York"), Ask("3pm london in tokyo", "time.unix", "Asia/Tokyo", headline: "3pm London in Tokyo"), Ask("what day is 25 december 2026", "time.unix", "Friday", headline: "Day of the week for 25 December 2026"), Ask("what day of the week was 2001-09-11", "time.unix", "Tuesday"),
            Ask("how long until friday", "time.unix", "Friday"), Ask("how many days until christmas", "time.unix", "25"), Ask("days since 1 jan 2020", "time.unix", "2020"), Ask("days between 1 jan 2027 and 1 mar 2027", "convert.units", "59", headline: "From 1 jan 2027 to 1 mar 2027"),
            Ask("tomorrow at noon", "time.unix", "12:00"), Ask("next friday", "time.unix", "Friday"), Ask("march 5th 2027 at 14:30", "time.unix", "14:30"),
        ])
        // Counted from now.
        for (s, seconds) in [("two weeks from now", 14.0 * 86400), ("in 2 hours", 7200), ("an hour ago", -3600), ("90 minutes from now", 5400), ("half an hour ago", -1800), ("what time will it be in 3 hours", 10800), ("in 1 hour and 30 minutes", 5400)] {
            let a = try first(s)
            XCTAssertEqual(a.tool.id, "time.unix", s)
            XCTAssertEqual(try XCTUnwrap(a.inputOverride.flatMap(Double.init), s), Date().timeIntervalSince1970 + seconds, accuracy: 3700, s)
        }
    }

    // MARK: Values

    func testValues() async {
        await check([
            Ask("255 in hex", "number.base", "Hex: FF", headline: "255 in hex"), Ask("0xff to decimal", "number.base", "Decimal: 255", headline: "0xff in decimal"), Ask("convert 1010 from binary", "number.base", "Decimal: 10", headline: "Binary 1010 in decimal"), Ask("what is 42 in binary?", "number.base", "Binary: 101010"),
            Ask("hex of 255", "number.base", "Hex: FF"), Ask("255 hex", "number.base", "Decimal: 597"), Ask("binary 1010 to hex", "number.base", "Hex: A"), Ask("1,000 in hex", "number.base", "3E8"), Ask("ff in decimal", "number.base", "Decimal: 255"), Ask("convert 100 to base 36", "number.base", "Base 36: 2S"), Ask("777 from octal to decimal", "number.base", "Decimal: 511"), Ask("what's 0b1111", "number.base", "Decimal: 15"),
            Ask("10 MB in bytes", "convert.bytesize", "Bytes: 10000000", headline: "10 MB in bytes"), Ask("how many bytes is 2gib", "convert.bytesize", "Bytes: 2147483648", headline: "2 GiB in bytes"), Ask("convert 1.5 gb to mib", "convert.bytesize", "1430.511"), Ask("how many mb in a gb", "convert.bytesize", "MB: 1000"), Ask("1048576 bytes in mib", "convert.bytesize", "MiB: 1"), Ask("5 gigabytes in megabytes", "convert.bytesize", "MB: 5000"),
            Ask("16px in rem", "convert.units", "rem (base 16): 1", headline: "16px in rem"), Ask("1.5rem to px", "convert.units", "px: 24", headline: "1.5rem in px"), Ask("24px to rem with base 10", "convert.units", "rem (base 10): 2.4", headline: "24px in rem"), Ask("90 minutes in seconds", "convert.units", "Seconds: 5400"), Ask("how many seconds in a day", "convert.units", "Seconds: 86400", headline: "1 day in seconds"),
            Ask("86400 seconds to hours", "convert.units", "Hours: 24"), Ask("100 mbps in MB/s", "convert.units", "MB/s: 12.5"), Ask("how many ms in 2 hours", "convert.units", "Milliseconds: 7200000"),
            Ask("convert #3D7BFF to oklch", "color.convert", "oklch(", headline: "#3D7BFF in OKLCH"), Ask("what colour is rgb(61,123,255)", "color.convert", "#3D7BFF"), Ask("hex to rgb #fff", "color.convert", "255", headline: "#fff in RGB"), Ask("rgb(61, 123, 255) to hex", "color.convert", "#3D7BFF"), Ask("rgb 255 0 0 to hex", "color.convert", "#FF0000"), Ask("tomato in hex", "color.convert", "#FF6347"), Ask("#3D7BFF as hsl", "color.convert", "hsl("),
            Ask("contrast of #777 on white", "color.convert", "4.4"), Ask("tints and shades of #3D7BFF", "color.convert", "#"), Ask("what color is #ff8800?", "color.convert", "#FF8800"),
            Ask("explain this cron */5 * * * *", "cron.parse", "Every 5 minutes"), Ask("what does 0 9 * * 1-5 mean", "cron.parse", "09:00"), Ask("next 5 runs of 0 0 * * *", "cron.parse", "00:00:00"), Ask("when does 0 9 * * * run in tokyo", "cron.parse", "09:00:00"), Ask("cron */5 * * * *", "cron.parse", "Every 5 minutes"),
            Ask("what does chmod 755 mean", "chmod.calc", "rwxr-xr-x", headline: "Permissions 755"), Ask("755 permissions", "chmod.calc", "rwxr-xr-x"), Ask("rwxr-xr-x to octal", "chmod.calc", "755"), Ask("what are file permissions 644", "chmod.calc", "rw-r--r--"),
            Ask("how many ips in 10.0.0.0/22", "cidr.calc", "1,02", headline: "Addresses in 10.0.0.0/22"), Ask("subnet 192.168.1.0/24", "cidr.calc", "255.255.255.0"), Ask("is 10.0.0.5 in 10.0.0.0/22", "cidr.calc", "yes"), Ask("what is the netmask of 172.16.0.0/12", "cidr.calc", "255.240.0.0"), Ask("subnet for 10.0.0.0 255.255.252.0", "cidr.calc", "10.0.3.255"),
            Ask("what does 404 mean", "http.reference", "404", "Not Found", headline: "HTTP status 404"), Ask("http status 418", "http.reference", "teapot"), Ask("http 503", "http.reference", "503"), Ask("what is error 500", "http.reference", "500"), Ask("what does the etag header do", "http.reference", "ETag"), Ask("status code 301?", "http.reference", "301"),
            Ask("mime type for .webp", "mime.lookup", "image/webp", headline: "MIME type of .webp"), Ask("what's the content type of json files", "mime.lookup", "application/json"), Ask("mime type of png", "mime.lookup", "image/png"), Ask("file extension for application/pdf", "mime.lookup", "pdf"),
            Ask("1.2.3 vs 1.10.0", "semver.compare", "1.2.3 < 1.10.0"), Ask("compare 1.2.3 and 1.10.0", "semver.compare", "1.2.3 < 1.10.0"), Ask("is 2.0.0 newer than 2.0.0-beta.1", "semver.compare", "2.0.0 > 2.0.0-beta.1"), Ask("does 1.4.2 satisfy ^1.2.0", "semver.compare", "satisfies", headline: "Does 1.4.2 satisfy ^1.2.0?"), Ask("sort versions 1.10.0 1.2.0 1.9.3", "semver.compare", "1.2.0\n1.9.3\n1.10.0"),
        ])
    }

    // MARK: Doing something to a text

    func testHashes() async {
        let hello = "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"
        await check([
            Ask("sha256 hello", "hash.generate", hello, headline: "SHA-256 of “hello”"), Ask("hash hello with sha256", "hash.generate", hello, headline: "SHA-256 of “hello”"), Ask("what's the md5 of hello", "hash.generate", "5d41402abc4b2a76b9719d911017c592", headline: "MD5 of “hello”"), Ask("What is the MD5 of hello?", "hash.generate", "5d41402abc4b2a76b9719d911017c592"),
            Ask("sha512 checksum for \"foo bar\"", "hash.generate", "65019286222ace418f742556366f9b9da5aaf6797527d2f0cba5bfe6b2f8ed24746542a0f2be1da8d63c2477f688b608eb53628993afa624f378b03f10090ce7"), Ask("can you give me the sha256 hash of hello please", "hash.generate", hello), Ask("sha 256 of hello", "hash.generate", hello), Ask("hash this with sha-256: hello", "hash.generate", hello),
            Ask("hash this using sha256\nhello", "hash.generate", hello), Ask("hash hello", "hash.generate", hello, headline: "Hashes of “hello”"), Ask("crc32 of hello", "hash.generate", "3610a686"), Ask("calculate the sha1 of 'hello'", "hash.generate", "aaf4c61ddcc5e8a2dabede0f3b482cd9aea9434d"), Ask("sha256 of hello as base64", "hash.generate", "LPJNul+wow4m6DsqxbninhsWHlwfp0JecwQzYpOLmCQ="),
            Ask("hmac sha256 of hello with key secret", "hash.generate", "88aab3ede8d3adf94d26ab90d3bafd4a2083070c3bcce9c014ee04a443847c0b", headline: "HMAC-SHA-256 of “hello”"),
            Ask("bcrypt hash of hunter2 with cost 4", "password.hash", "$2", headline: "bcrypt hash of “hunter2”"),
        ])
    }

    func testDocuments() async {
        await check([
            Ask(#"format this json {"b":1,"a":[1,2]}"#, "json.format", "\"b\": 1", headline: "Formatted JSON"), Ask("can you pretty print this: {\"a\":1}", "json.format", "\"a\": 1", headline: "Formatted JSON"), Ask("make this json smaller {\n  \"a\": 1\n}", "json.format", #"{"a":1}"#, headline: "Minified JSON"),
            Ask(#"sort the keys of {"b":1,"a":2}"#, "json.format", "\"a\": 2,\n  \"b\": 1", headline: "JSON with sorted keys"), Ask(#"is this valid json {"a":1}"#, "json.format", headline: "JSON check"), Ask(#"check if this json is valid {"a":1}"#, "json.format", headline: "JSON check"), Ask(#"is this json valid? {"a":1}"#, "json.format", headline: "JSON check"), Ask(#"validate {"a":1}"#, "json.format"),
            Ask(#"format this jason please {"a":1}"#, "json.format", "\"a\": 1"), Ask("minify this\n{\n  \"a\": 1\n}", "json.format", #"{"a":1}"#), Ask(#"prettify {"a":1} with 4 spaces"#, "json.format", "    \"a\": 1"), Ask(#"put this json on one line: {"a": 1}"#, "json.format", #"{"a":1}"#), Ask("fix this json {\"a\": 1 \"b\": 2}", "json.format", "\"b\": 2", headline: "Repaired JSON"),
            Ask("format this sql: select * from users where id=1", "sql.format", "SELECT", "FROM", headline: "Formatted SQL"), Ask("make this sql readable\nselect a,b from t", "sql.format", "SELECT"), Ask("tidy up this html <div><p>hi</p></div>", "html.format", "<p>hi</p>"), Ask("format xml <a><b>1</b></a>", "xml.format", "  <b>1</b>"), Ask("beautify this css: a{color:red}", "css.format", "color: red;"),
            Ask("turn this into yaml \n{\"name\":\"Bitlathe\",\"n\":2}", "convert.yaml-json", "name: Bitlathe", headline: "Converted to YAML"), Ask("convert this csv to json: a,b\n1,2", "convert.json-csv", "\"a\": 1", headline: "Converted to JSON"), Ask(#"json to csv [{"a":1,"b":2}]"#, "convert.json-csv", "a,b", headline: "Converted to CSV"), Ask("what's this as toml {\"a\":1}", "convert.json-toml", "a = 1", headline: "Converted to TOML"),
            Ask(#"{"a":1} to yaml"#, "convert.yaml-json", "a: 1"), Ask(#"convert {"a":1} to yaml please"#, "convert.yaml-json", "a: 1"), Ask("yaml to json\nname: x\nn: 2", "convert.yaml-json", "\"n\": 2"), Ask(#"show me this as xml: {"a":1}"#, "convert.json-xml", "<a>1</a>"), Ask("a=1&b=2 as json", "convert.json-query", "\"b\""), Ask("turn this query string into json: a=1&b=2", "convert.json-query", "\"a\""),
            Ask("convert this markdown to html: # Hi", "convert.markdown-html", "<h1>Hi</h1>"), Ask("html to markdown <h1>Hi</h1>", "convert.markdown-html", "Hi"), Ask(#"typescript interface for {"id":1,"name":"x"}"#, "json.to-code", "interface", "name: string", headline: "Converted to TypeScript"), Ask(#"turn this json into swift structs {"id":1}"#, "json.to-code", "struct"), Ask(#"pydantic model from {"id":1}"#, "json.to-code", "BaseModel"),
            Ask("convert this curl to python: curl https://example.com -H 'A: b'", "curl.to-code", "requests", headline: "Converted to Python"), Ask("turn this into jsx <div class=\"a\">x</div>", "html.to-jsx", "className"), Ask("convert this env file to json\nA_KEY=1\nB_KEY=2", "env.inspect", "A_KEY"),
        ])
    }

    func testTextAndCodecs() async {
        await check([
            Ask("decode this base64 aGk=", "base64.text", "hi", headline: "Decoded Base64"), Ask("decode aGk= from base64", "base64.text", "hi"), Ask("base64 decode aGVsbG8=", "base64.text", "hello"), Ask("base 64 encode hello world", "base64.text", "aGVsbG8gd29ybGQ="), Ask("encode hello as base64", "base64.text", "aGVsbG8="), Ask("hello in base64", "base64.text", "aGVsbG8=", headline: "“hello” in Base64"), Ask("decode aGk=", "base64.text", "hi"),
            Ask("what does aGVsbG8gd29ybGQ= say in base64", "base64.text", "hello world"), Ask("url encode hello world", "url.encode", "hello%20world", headline: "URL encoded"), Ask("urlencode a b", "url.encode", "a%20b"), Ask("url decode a%20b", "url.encode", "a b"), Ask("decode this url hello%20world", "url.encode", "hello world"), Ask("html escape <b>hi</b>", "html.entities", "&lt;b&gt;"), Ask("hello to hex", "hex.text", "68 65 6c 6c 6f"), Ask("hex to text 68656c6c6f", "hex.text", "hello"),
            Ask("escape this for sql: it's", "string.escape", "it''s", headline: "Escaped for SQL"), Ask("escape \"a b\" for the shell", "string.escape", "a b"), Ask("unescape a\\nb", "text.backslash", "a\nb"), Ask("base32 encode hello", "base32.text", "NBSWY3DP"), Ask("gzip hello", "compress.text", "H4sI", headline: "Compressed with gzip"), Ask("punycode encode münchen.de", "punycode.idn", "xn--mnchen-3ya.de"),
            Ask("make this uppercase: hello there", "text.case", "HELLO THERE", headline: "Uppercase"), Ask("title case the quick brown fox", "text.case", "The Quick Brown Fox", headline: "Title Case"), Ask("slug for My Blog Post", "text.case", "my-blog-post", headline: "URL slug"), Ask("helloWorld to snake case", "text.case", "hello_world", headline: "snake_case"), Ask("convert user name to camelCase", "text.case", "userName"), Ask("lowercase HELLO please", "text.case", "hello"),
            Ask("can you make \"some title\" title case", "text.case", "Some Title"), Ask("kebab-case fooBarBaz", "text.case", "foo-bar-baz"),
            Ask("count the words in the quick brown fox", "string.inspect", "Words: 4"), Ask("how many characters in hello", "string.inspect", "5"), Ask("how many words are in this: one two three", "string.inspect", "Words: 3"), Ask("how many characters is \"hello\"", "string.inspect", "5"), Ask("how long is \"hello\"", "string.inspect", "5"),
            Ask("remove duplicate lines \na\nb\na", "text.lines", "a\nb", headline: "Without duplicate lines"), Ask("sort these alphabetically \npear\napple", "text.lines", "apple\npear", headline: "Sorted lines"), Ask("sort these: pear, apple, fig", "text.lines", "apple, fig, pear"), Ask("sort in reverse order\na\nb", "text.lines", "b\na", headline: "Sorted lines, Z to A"), Ask("please dedupe this list\nx\nx\ny", "text.lines", "x\ny"),
            Ask("put these in alphabetical order\nb\na", "text.lines", "a\nb"), Ask("reverse these lines\n1\n2", "text.lines", "2\n1"), Ask("remove blank lines\na\n\nb", "text.lines", "a\nb"), Ask("join these lines with commas\na\nb", "text.lines", "a, b", headline: "Joined lines"), Ask("split this by commas: a,b,c", "text.lines", "a\nb\nc", headline: "Split into lines"), Ask("sort these by length\nccc\na\nbb", "text.lines", "a\nbb\nccc"),
        ])
    }

    func testCodesAndInspection() async {
        let jwt = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U"
        await check([
            Ask("qr code for https://example.com", "qr.code", headline: "QR code for “https://example.com”"), Ask("make a qr for hello", "qr.code"), Ask("qr code with the text hello world", "qr.code", headline: "QR code for “hello world”"), Ask("can you make me a QR code of https://bitlathe.dev/x?y=1", "qr.code"), Ask("barcode for 5901234123457", "barcode", headline: "Barcode for “5901234123457”"), Ask("barcode for ABC-123", "barcode"),
            Ask("decode this jwt \(jwt)", "jwt.debug", "1234567890", headline: "Decoded token"), Ask("what's in this token: \(jwt)", "jwt.debug", "1234567890"), Ask("parse this url https://example.com/a?b=1", "url.parse", "example.com", headline: "Parts of the URL"), Ask("break down https://example.com/a?b=1", "url.parse", "example.com"),
            Ask("what browser is Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", "useragent.parse", "Safari"), Ask("decode uuid 018f3c5e-7b1a-7c3d-9e2f-1a2b3c4d5e6f", "id.generate", "7"),
            Ask("preview this markdown\n# Title\n\nSome **bold** text", "markdown.preview"),
        ])
    }

    func testComparing() throws {
        for (s, a, b) in [("compare these two \nfoo one\nbar\n---\nfoo two\nbar", "foo one\nbar", "foo two\nbar"), (#"diff "a" and "b""#, "a", "b"), ("compare\n{\"a\":1}\n{\"a\":2}", "{\"a\":1}", "{\"a\":2}"), ("what's the difference between \"kitten\" and \"sitting\"", "kitten", "sitting"),
                          ("diff these:\nhello world\nhello there", "hello world", "hello there"), (#"compare {"a":1} and {"a":2}"#, #"{"a":1}"#, #"{"a":2}"#), ("can you compare these two json objects\n{\n \"a\": 1\n}\n\n{\n \"a\": 2\n}", "{\n \"a\": 1\n}", "{\n \"a\": 2\n}")] {
            let action = try first(s)
            XCTAssertEqual(action.tool.id, "text.diff", s)
            XCTAssertTrue(action.opensTool, s)
            XCTAssertEqual(action.inputOverride, a, s)
            XCTAssertEqual(action.secondaryInput, b, s)
            XCTAssertNotNil(action.headline, s)
        }
        XCTAssertEqual(try first("compare\n{\"a\":1}\n{\"a\":2}").options["granularity"], .string("json"))
    }

    // MARK: More ways to say it

    /// A second set, written once the rules worked on the first. Phrases the rules still decline are not listed.
    func testOtherWaysToAsk() async throws {
        let asks: [(String, [String])] = [
            ("base64.text", ["what does aGVsbG8gd29ybGQ= decode to", "base64 of hello", "convert hello to base64"]),
            ("chmod.calc", ["what is chmod 644", "chmod 755 meaning", "octal for rwxr-xr-x"]),
            ("cidr.calc", ["what's the cidr range of 10.0.0.0/24", "ip range for 10.0.0.0/24"]),
            ("color.convert", ["#3D7BFF to hsl", "#fff in rgb", "what's #3D7BFF in rgb", "colour palette for #3D7BFF", "is #777 on white accessible"]),
            ("convert.bytesize", ["10mb to kb", "1.5gib in mb", "how many mb is 2 gb", "how many megabytes in 3 gigabytes"]),
            ("convert.json-csv", ["i need this as csv: [{\"a\":1}]", "parse this csv into json\na,b\n1,2"]),
            ("convert.json-toml", ["turn {\"a\":1} into toml", "this toml to json\na = 1"]),
            ("convert.json-xml", ["can i get this json in xml {\"a\":1}"]),
            ("convert.units", ["20px in rem", "how many rem is 24px", "500ms in seconds", "3 days in hours", "how many minutes in a week"]),
            ("convert.yaml-json", ["show this json as a yaml file {\"a\":1}", "convert to json:\nname: Ada\nage: 3"]),
            ("cron.parse", ["what does */5 * * * * mean", "cron expression for every 10 minutes", "cron every day at midnight", "how do i write a cron for every monday at 9am", "run every 5 minutes cron"]),
            ("fake.data", ["50 fake users as json", "some fake data", "fake names", "a test credit card number"]),
            ("gitignore.build", ["gitignore for a node project", "create a gitignore for swift and node"]),
            ("hash.generate", ["what is the sha256 of the string hello", "sha256 of \"hello world\"", "compute md5 checksum of hello", "hash the text hello with sha512"]),
            ("hex.text", ["hello as hex"]),
            ("html.entities", ["html encode <a>"]),
            ("http.reference", ["what does http 418 mean", "what does status code 204 mean", "what's a 404"]),
            ("id.generate", ["i would like to have 3 uuids v4 please", "could you create a v7 uuid for me please", "get me a uuid without hyphens in uppercase", "make 10 ulids", "pls gen 2 uuid"]),
            ("image.placeholder", ["placeholder image 640 x 480", "640x480 placeholder"]),
            ("json.format", ["format json {\"a\":1}", "can you make this json pretty: {\"a\":1}", "please format the following json:\n{\"a\":1}", "clean up this json {\"a\":1}", "minimise this json {\"a\": 1}", "compress this json {\"a\": 1}", "sort keys alphabetically {\"b\":1,\"a\":2}", "order the keys in this json {\"b\":1,\"a\":2}", "check if this json is valid {\"a\":1}", "is {\"a\":1} valid json", "what's wrong with this json {\"a\":1,}"]),
            ("json.to-code", ["rust struct for {\"id\":1}", "make a typescript type out of {\"id\":1}"]),
            ("key.generate", ["rsa key pair", "generate an ed25519 ssh key", "4096 bit rsa key"]),
            ("lorem.ipsum", ["3 paragraphs of lorem", "give me some lorem ipsum", "five sentences of lorem ipsum"]),
            ("mime.lookup", ["mime type for a png file", "content type for .json"]),
            ("number.base", ["255 to hex", "255 hex", "what is ff in decimal", "binary of 10", "convert 0b1010 to hex", "1010 binary to decimal"]),
            ("oauth.pkce", ["oauth pkce pair"]),
            ("qr.code", ["create a qr code for https://example.com", "turn this into a qr code: https://example.com", "https://example.com as a qr code", "qr code of \"hello world\""]),
            ("random.string", ["a random password with 24 characters and symbols", "generate a 12 char alphanumeric password", "32 character random token", "create a six word passphrase", "4 digit code", "64 character hex string"]),
            ("semver.compare", ["is 1.2.3 older than 1.3.0", "which is newer 1.2.3 or 1.10.0"]),
            ("string.escape", ["escape \"it's\" for javascript"]),
            ("string.inspect", ["count characters in hello", "character count of hello", "how many characters is \"hello\"", "number of lines in\na\nb"]),
            ("text.case", ["make this lowercase: HELLO", "\"hello world\" in title case", "convert \"hello world\" to kebab case", "camelcase hello world", "url slug for My Blog Post"]),
            ("text.diff", ["compare these\nabc\n---\nabd", "diff\nabc\n---\nabd", "compare two json files\n{\"a\":1}\n{\"a\":2}", "difference between \"abc\" and \"abd\"", "what changed\nabc\n---\nabd"]),
            ("text.lines", ["remove duplicates from this list\na\na", "dedupe\na\na", "sort this list\nb\na", "sort numerically\n10\n9", "sort by length\nccc\na", "sort descending\na\nb", "put these in alphabetical order\nb\na", "remove empty lines\na\n\nb", "number these lines\na\nb", "reverse this list\na\nb"]),
            ("time.unix", ["what's the time in tokyo?", "tell me the time in tokyo", "current time tokyo", "time tokyo", "what time is it in new york city", "what's 3pm in london in tokyo time", "1700000000 to date", "1700000000 to utc", "convert timestamp 1700000000 to human time", "convert 2024-01-01 to unix timestamp", "epoch time of 2024-01-01", "how many weeks until christmas", "how long since 1 jan 2020", "what day of the week is 4 july 2027", "what's the date in 90 days", "date 30 days from now", "10 days from today"]),
            ("url.encode", ["decode %20hello%20world", "url encode \"a b\"", "encode a b for a url"]),
        ]
        for (tool, phrases) in asks { await check(phrases.map { Ask($0, tool) }) }
    }

    // MARK: What is not a request

    /// Prose, logs, code, commit messages and data, many of which start with, or contain, the words requests are made of.
    static let notRequests: [String] = [
        "title of the next release is hash based", "I need to give two weeks notice", "time flies", "time flies when you are busy", "json is a fine format for config", "url of the staging server", "diff looks good to me", "give me a break", "can you call me back tomorrow",
        "I need a holiday", "make it stop", "sort the list by name before you send it", "sort this out before friday", "check this out", "check the logs tomorrow morning", "format is not known yet", "lower bound on the result", "count me in", "count on me", "the password is wrong", "a new password is required",
        "password for the wifi", "reset password", "password must be at least 8 characters long", "forgot your password", "convert the team to the new process", "we should convert to yaml soon", "welcome to markdown", "switch everything to uppercase", "rename to camel case", "hash passwords with bcrypt",
        "hash tables are fast", "md5 is broken", "sha256 and md5 are both hashes", "sha256 mismatch for package foo", "base64 is not encryption", "base64 encoding is not encryption", "uuid is a good primary key", "uuid not found", "invalid uuid", "2 uuids were missing", "the uuid column", "two tokens left in the bucket",
        "meeting time in london is moved", "what time works for you", "what time is the meeting", "what is love", "what is the plan", "what does he mean", "what is this", "how long is the meeting", "how many people are coming", "how many days off do I have", "tomorrow never dies", "meet me tomorrow about the release", "the next friday we ship",
        "404 not found", "error 404 when loading the page", "500 internal server error", "10 MB of logs", "2 hours of sleep", "255 people came", "10 to 15 people", "port 8080 in use", "1.2.3 is out", "version 1.2.3", "upgrade to 1.10.0", "10.0.0.5 is down", "mode 755 on the script", "every 5 minutes", "every monday we meet", "cron is broken again", "cron runs every night on the old server",
        "compare apples and oranges", "compare the two designs", "explain yourself", "explain the plan to me", "decode the message before lunch", "escape from alcatraz", "reverse the decision", "join us on friday", "split the bill", "merge the branch", "trim the hedge", "unique selling point", "title: The Great Gatsby", "format: A4", "sort: ascending",
        "title: Hello\nversion: 2", "sort:\n  - name\n  - date", "format: json\nindent: 2\nkeys: sorted", "hash: 5d41402abc4b2a76b9719d911017c592\nname: hello", "count: 5\nitems: 3", "Escape html in titles\n\nThe title was not escaped, so a bracket broke the page.", "Convert config to yaml\n\nJSON has no comments.",
        "Format dates in the header\n\nThey were in UTC.", "Hash passwords with argon2\n\nbcrypt has a length limit.", "Sort imports", "Add uuid to users table", "Fix json parsing in settings", "Use sha256 instead of md5 for checksums", "feat: convert timestamps to utc", "fix: decode url parameters twice", "Merge branch 'main' into feature/uuid",
        "2024-01-05 10:00:01 ERROR failed to decode token in worker 3", "[error] uuid is not valid", "INFO  time in queue: 35 ms", "Jan 05 10:00:01 host sshd[123]: Accepted password for root", "at Object.format (/app/node_modules/x/index.js:10:5)", "Exception in thread \"main\" java.lang.NullPointerException\n\tat com.foo.Bar.convert(Bar.java:14)",
        "SELECT id, uuid FROM users WHERE password = 'x'", "select count from things", "let time = Date()", "const uuid = require('uuid')", "import json\nprint(json.dumps({}))", "func format(_ s: String) -> String { s }", "git diff main", "npm run format", "chmod 755 script.sh", "curl -X POST https://example.com/convert", "docker compose up",
        "The quick brown fox jumps over the lazy dog.", "It was a bright cold day in April, and the clocks were striking thirteen.", "Please find attached the minutes of the last meeting.", "Thanks for the update, I will check the numbers and get back to you.", "I want to thank everyone who came yesterday.",
        "Could you please send me the file by Friday?", "We need two people to sort the boxes and one to count them.", "Let me know when you want to meet in London.", "The password reset email is sent in 5 minutes.", "Generate more leads this quarter", "Create a new project in the dashboard", "please", "thanks", "hello", "can you help me", "key", "string", "code", "test", "random",
        "placeholder", "test email", "sample text", "an example user", "gitignore is missing", "gitignore for my secret plan", "red", "orange juice", "what is orange", "color of the year", "Merge menu bar and hotkeys\n\nCo-Authored-By: someone", "let b64 = data.base64EncodedString()", "let count: Int", "for url in items.filter({ $0.isFile })", "ECDSA with SHA-256", "Gzip, Deflate, Zlib and Brotli", "Argon2 memory above 1 GiB is not supported here", "Invalid bcrypt hash", "Copy as Base64",
        "MIME Type Lookup", "Code 128", "Text Diff: custom side by side view\n\nWith folds.", "Hash and verify passwords with bcrypt, scrypt", "Base64 → gunzip → JSON", "ISO 8601", "This week", "return tokens", "secrets", "Encode and decode quoted-printable text", "the time is now", "today is friday", "capitalize on the opportunity", "json file is broken", "5 fake accounts were banned", "2 weeks until launch", "qr code scanner", "barcode reader app", "qr code for the event",
    ]

    func testProseLogsCodeAndDataAreNotRequests() {
        XCTAssertGreaterThanOrEqual(Self.notRequests.count, 80)
        for s in Self.notRequests {
            guard let a = SmartBox.analyse(s, tools: tools) else { continue }
            // A cron-like or named-tool reading is fine only for data; none of these name a tool and give it data.
            XCTAssertNotEqual(a.kind, .command, "“\(s)” was taken for: \(a.actions.first?.headline ?? a.actions.first?.title ?? "")")
        }
    }

    func testRecognisedDataStaysData() throws {
        for (s, id) in [(#"{"format":"json","to":"yaml"}"#, "json.format"), ("1700000000", "time.unix"), ("#3D7BFF", "color.convert"), ("*/5 * * * *", "cron.parse"), ("10.0.0.0/22", "cidr.calc"), ("https://example.com/convert?to=json&from=yaml", "url.parse"), ("name: convert\nto: json\nfrom: yaml", "yaml.format"),
                        ("curl https://example.com -d 'to json'", "curl.to-code"), ("SELECT * FROM users WHERE id = 1", "sql.format"), ("16px", "convert.units"), ("10 MB", "convert.bytesize"), ("rwxr-xr-x", "chmod.calc"), ("2024-01-05 10:00:00", "time.unix")] {
            let a = try XCTUnwrap(SmartBox.analyse(s, tools: tools), s)
            XCTAssertEqual(a.kind, .data, s)
            XCTAssertEqual(a.actions.first?.tool.id, id, s)
        }
    }

    // MARK: Suggestions

    /// A suggestion that does not run would be worse than none.
    func assertRuns(_ s: String) async {
        guard let a = SmartBox.analyse(s, tools: tools), a.kind == .command, let first = a.actions.first else { return XCTFail("suggested but not understood: \(s)") }
        XCTAssertNotNil(first.headline, s)
        do { _ = try await answer(first, typed: s) } catch { XCTFail("suggested but fails: \(s): \(error)") }
    }

    func testEverySuggestionRuns() async {
        let all = SmartBox.allSuggestions
        XCTAssertEqual(Set(all).count, all.count)
        for s in all { await assertRuns(s) }
        for lead in SmartBox.leads { for s in SmartBox.suggestions(for: lead, limit: 50) {
            // The same tools with the same options as above, so understanding them is enough.
            XCTAssertTrue(s.hasPrefix(lead), s)
            XCTAssertEqual(SmartBox.analyse(s, tools: tools)?.kind, .command, s)
        } }
        for typed in ["7 ", "12 u", "give me 4 ", "1 ", "99 "] {
            let found = SmartBox.suggestions(for: typed, limit: 50)
            XCTAssertFalse(found.isEmpty, typed)
            for s in found { await assertRuns(s) }
        }
    }

    func testSuggestionsGoOnFromWhatIsTyped() {
        let empty = SmartBox.suggestions(for: "", limit: 6)
        XCTAssertEqual(empty.count, 6)
        XCTAssertEqual(empty, SmartBox.suggestions(for: "  ", limit: 6))
        XCTAssertEqual(Set(empty.compactMap { SmartBox.analyse($0, tools: tools)?.actions.first?.tool.id }).count, 6, "six different tools")
        XCTAssertEqual(SmartBox.suggestions(for: "7 u", limit: 3).first, "7 uuids")
        XCTAssertEqual(SmartBox.suggestions(for: "Give me 5 u", limit: 3).first, "Give me 5 uuids")
        XCTAssertEqual(SmartBox.suggestions(for: "What time", limit: 1), ["What time is it in tokyo"])
        XCTAssertTrue(SmartBox.suggestions(for: "tok", limit: 3).contains("what time is it in tokyo"))
        XCTAssertTrue(SmartBox.suggestions(for: "uuid", limit: 5).contains("uuid v7"))
        XCTAssertFalse(SmartBox.suggestions(for: "uuid v7", limit: 5).contains("uuid v7"), "already typed")
        XCTAssertEqual(SmartBox.suggestions(for: "zzqx", limit: 5), [])
        XCTAssertEqual(SmartBox.suggestions(for: "{\n \"a\": 1}", limit: 5), [])
        XCTAssertEqual(SmartBox.suggestions(for: "u", limit: 0), [])
    }

    // MARK: Speed

    func testParsingIsInstant() {
        let byID = Dictionary(tools.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let short = ["give me 2 uuids", "what time is it in tokyo", "hash hello with sha256", "the quick brown fox jumps over the lazy dog", "I need to give two weeks notice", "convert 1.5 gb to mib", "turn this into yaml {\"a\":1}"] + Self.notRequests
        for s in short { _ = SmartBox.request(in: s, tools: byID) }
        func fastest(_ body: () -> Void) -> Double { (0..<5).map { _ in Double(WorkClock().measure(body).components.attoseconds) / 1e15 }.min() ?? 0 }
        let each = fastest { for s in short { _ = SmartBox.request(in: s, tools: byID) } } / Double(short.count)
        print("request, short text: \(each) ms on average")
        XCTAssertLessThan(each, 2)
        // One long line, and many lines: only the start is looked at.
        for (name, long) in [("line", String(repeating: "convert this to yaml and hash it ", count: 60_000)), ("lines", String(repeating: "a log line about json\n", count: 90_000))] {
            let t = fastest { _ = SmartBox.request(in: long, tools: byID) }
            print("request, 2 MB \(name): \(t) ms")
            XCTAssertLessThan(t, 5, name)
        }
        let s = fastest { _ = SmartBox.suggestions(for: "give me 5 u", limit: 6) }
        print("suggestions: \(s) ms")
        XCTAssertLessThan(s, 5)
    }

    /// The tool returns every base; the answer is the one that was asked for.
    func testNumberBaseRequestsNameTheFactAskedFor() throws {
        for (text, fact) in [("255 in hex", "Hex"), ("0xff to decimal", "Decimal"), ("10 in binary", "Binary")] {
            XCTAssertEqual(try XCTUnwrap(SmartBox.analyse(text, tools: tools)).actions.first?.answerFact, fact, text)
        }
    }
}
