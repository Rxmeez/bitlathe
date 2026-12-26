import XCTest
@testable import BitlatheCore
@testable import BitlatheTools

/// What is sent to the on-device model, and what is believed of its reply. No model runs here: replies are canned.
final class SmartBoxAdvisorTests: XCTestCase {
    typealias Advisor = SmartBox.Advisor
    let tools = ToolCatalog.all
    static let jwt = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c"

    func analyse(_ s: String) throws -> SmartBox.Analysis { try XCTUnwrap(SmartBox.analyse(s, tools: tools)) }
    func query(_ text: String) throws -> Advisor.Query { try XCTUnwrap(Advisor.query(for: text, analysis: try analyse(text), tools: tools), text) }
    /// A query whatever the rules make of the text: they learn new phrases, and these tests are about the model's part.
    func forced(_ text: String) throws -> Advisor.Query { try XCTUnwrap(Advisor.query(for: text, analysis: .notUnderstood, tools: tools), text) }
    func pick(_ reply: String, _ q: Advisor.Query) -> SmartBox.Action? { Advisor.action(fromReply: reply, query: q, tools: tools) }

    // MARK: What is asked

    func testOnlyRequestsInWordsAreAsked() throws {
        let q = try forced("what is 1700000000 in tokyo time")
        XCTAssertTrue(q.shortlist.contains("time.unix"), q.shortlist.joined(separator: ", "))
        XCTAssertLessThanOrEqual(q.shortlist.count, Advisor.shortlistSize)
        XCTAssertTrue(q.prompt.contains("time.unix:"))
        XCTAssertLessThan(q.instructions.count + q.prompt.count, 6000, "fits a small context window")
        func asked(_ s: String) throws -> Bool { Advisor.query(for: s, analysis: try analyse(s), tools: tools) != nil }
        XCTAssertFalse(try asked(#"{"a":1}"#), "recognised data")
        XCTAssertFalse(try asked("sha256 hello"), "an instruction the rules handle")
        XCTAssertFalse(try asked("3 uuid v7"), "a command")
        XCTAssertFalse(try asked("hello"), "one word")
        XCTAssertFalse(try asked(String(repeating: "word ", count: 40)), "a paragraph is not a request")
        XCTAssertFalse(try asked("2024-10-03 09:12:44 ERROR worker[17]: timeout\n2024-10-03 09:12:45 ERROR worker[17]: retry"), "a log is not a request")
    }

    func testARequestAboveDataIsNotTakenForData() throws {
        // As one text, a sentence over JSON looks a little like CSS rules. It is still a request.
        let text = "I need a swift model for this\n{\"id\":1,\"name\":\"Ada\"}"
        let mistaken = SmartBox.Analysis(kind: .data, formatKey: "css.format", formatName: "CSS rules", confidence: 0.75, actions: [], isSensitive: false)
        XCTAssertNotNil(Advisor.query(for: text, analysis: mistaken, tools: tools))
        // The rules lift the JSON out and are sure of that; the words above it were passed over.
        XCTAssertNotNil(Advisor.query(for: "my cluster wants yaml not this\n{\"replicas\":3}", analysis: try analyse("my cluster wants yaml not this\n{\"replicas\":3}"), tools: tools))
        XCTAssertNil(Advisor.query(for: "Response body:\n{\"replicas\":3}", analysis: try analyse("Response body:\n{\"replicas\":3}"), tools: tools), "a label asks for nothing")
        let certain = SmartBox.Analysis(kind: .data, formatKey: "yaml.format", formatName: "YAML", confidence: 0.95, actions: [], isSensitive: false)
        XCTAssertNil(Advisor.query(for: text, analysis: certain, tools: tools))
    }

    func testTheInstructionsNeverChange() throws {
        // They are read by the model ahead of time, which only helps if every query uses the same ones.
        XCTAssertEqual(try forced("which one is newer 1.2.3 or 1.3.0").instructions, try forced("make this readable\n{\"a\":1}").instructions)
    }

    func testSecretsAreNeverSent() throws {
        for text in ["decode this password=hunter2secret", "what is this key AKIAIOSFODNN7EXAMPLE", "check this please\napi_key = abcdef123456",
                     "what is this\n-----BEGIN RSA PRIVATE KEY-----\nMIIE", "explain this\nAuthorization: Bearer abc.def.ghi"] {
            XCTAssertNil(Advisor.query(for: text, analysis: .notUnderstood, tools: tools), text)
            XCTAssertNil(Advisor.identifyQuery(for: text, analysis: .notUnderstood, tools: tools), text)
        }
        // A token can be asked about, because only the fact that there is one is sent.
        for text in ["when does this token expire\n\(Self.jwt)", "when does \(Self.jwt) expire"] {
            let q = try forced(text)
            XCTAssertTrue(q.shortlist.contains("jwt.debug"))
            let sent = String(decoding: q.requestLine(id: "1"), as: UTF8.self)
            for part in Self.jwt.split(separator: ".") { XCTAssertFalse(sent.contains(part), "part of the token was sent") }
            XCTAssertTrue(sent.contains("JSON Web Token"))
            XCTAssertEqual(try XCTUnwrap(pick(#"{"tool":"jwt.debug"}"#, q)).inputOverride, Self.jwt, "and the tool still gets it")
        }
        XCTAssertNil(Advisor.identifyQuery(for: "id \(Self.jwt) end", analysis: .notUnderstood, tools: tools))
    }

    func testRecognisedDataIsNamedNotSent() throws {
        let q = try forced("make this easier to read\n{\"customer\":\"Ada Lovelace\",\"total\":12}")
        XCTAssertFalse(String(decoding: q.requestLine(id: "1"), as: UTF8.self).contains("Lovelace"))
        XCTAssertTrue(q.prompt.contains("JSON"))
    }

    func testTheSchemaOnlyAllowsTheShortlistAndRealChoices() throws {
        let q = try forced("what does SGVsbG8gd29ybGQh say")
        let schema = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(q.schema.utf8)) as? [String: Any])
        func values(_ shape: [String: Any], _ name: String) -> [String]? {
            ((shape["properties"] as? [[String: Any]])?.first { $0["name"] as? String == name }?["schema"] as? [String: Any])?["values"] as? [String]
        }
        XCTAssertEqual(values(schema, "tool"), q.shortlist + ["none"])
        let more = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(q.followUps.utf8)) as? [String: [String: Any]])
        XCTAssertTrue(Set(more.keys).isSubset(of: q.shortlist))
        let cases = try XCTUnwrap(tools.first { $0.id == "text.case" }?.optionFields.first { $0.key == "target" })
        guard case .picker(let choices) = cases.kind else { return XCTFail("the case converter's target is a picker") }
        XCTAssertEqual(values(try XCTUnwrap(more["text.case"]?["schema"] as? [String: Any]), "target"), choices.map(\.value))
        // Wherever the model may name the data, it can only point at words that are there.
        for case let shape as [String: Any] in more.values.compactMap({ $0["schema"] }) {
            for span in values(shape, "data") ?? [] { XCTAssertTrue(q.text.contains(span), span) }
        }
    }

    func testOptionsNamedInTheRequestAreNotLeftToTheModel() throws {
        func options(_ text: String, _ tool: String) throws -> OptionValues { try XCTUnwrap(pick(#"{"tool":"\#(tool)"}"#, forced(text)), text).options }
        XCTAssertEqual(try options("what is 1700000000 in new york", "time.unix"), ["timeZone": .string("America/New_York")])
        XCTAssertEqual(try options("1700000000 for my colleague in san francisco", "time.unix"), ["timeZone": .string("America/Los_Angeles")])
        XCTAssertEqual(try options("when was 1700000000", "time.unix"), [:])
        XCTAssertEqual(try options("what does SGVsbG8gd29ybGQh say", "base64.text")["mode"], .string("decode"), "the data says so")
        XCTAssertEqual(try options("shrink this\n{ \"a\": 1 }", "json.format")["mode"], .string("minify"))
        XCTAssertEqual(try options("a 6 digit pin for the door", "random.string"), ["kind": .string("pin"), "length": .int(6), "count": .int(1)])
        XCTAssertEqual(try options("five passwords of 24 characters", "random.string"), ["count": .int(5), "length": .int(24)])
        XCTAssertEqual(try options("I want the md5 of \"banana\"", "hash.generate"), ["algorithm": .string("md5")])
    }

    func testDataIsFoundWithoutTheModel() throws {
        func input(_ text: String, _ tool: String) throws -> String? { try XCTUnwrap(pick(#"{"tool":"\#(tool)"}"#, forced(text)), text).inputOverride }
        XCTAssertEqual(try input("is 10.0.0.5 inside 10.0.0.0/24", "cidr.calc"), "10.0.0.5 in 10.0.0.0/24")
        XCTAssertEqual(try input("does 10.0.0.0/24 have 10.0.0.5", "cidr.calc"), "10.0.0.5 in 10.0.0.0/24")
        XCTAssertEqual(try input("which is newer, 1.10.0 or 1.9.3?", "semver.compare"), "1.10.0\n1.9.3")
        XCTAssertEqual(try input("when does */5 * * * * run", "cron.parse"), "*/5 * * * *")
        XCTAssertEqual(try input("what is rgb(1, 2, 3) in hex", "color.convert"), "rgb(1, 2, 3)")
        XCTAssertEqual(try input("what does the server mean by 418?", "http.reference"), "418")
        let diff = try XCTUnwrap(pick(#"{"tool":"text.diff"}"#, forced("what changed between these\na: 1\na: 2")))
        XCTAssertEqual(diff.inputOverride, "a: 1")
        XCTAssertEqual(diff.secondaryInput, "a: 2")
    }

    // MARK: What is not asked

    /// Texts that ask for nothing: the model never sees them, so it cannot make anything of them.
    static let quiet = [
        "2024-03-10 14:30:01 ERROR [worker-3] Failed to decode base64 payload: invalid length 17\n2024-03-10 14:30:02 INFO retrying in 5 seconds",
        "def sha256(text):\n    return hashlib.sha256(text.encode()).hexdigest()",
        "Traceback (most recent call last):\n  File \"app.py\", line 12, in <module>\n    main()\nValueError: invalid literal for int()",
        "npm ERR! code ERESOLVE\nnpm ERR! ERESOLVE unable to resolve dependency tree",
        "HTTP/1.1 200 OK\nContent-Type: application/json\nCache-Control: no-store",
        "The password must be at least 12 characters long and contain a number.",
        "Hi Sam,\n\nPlease find the invoice attached. Total is 1,250.00 due in 30 days.\n\nBest,\nAnn",
        "Meeting moved to 3pm on Tuesday, see you in room 204", "asdkjh qwe zxmcn", "TODO: generate uuid for each row before insert",
        "Fix: decode base64 payload before hashing (#482)", "We should convert the marketing site to the new brand before the end of March.",
        "I sorted the lines at the shop and then we counted the days until the holiday.", "Remove unused imports from the parser",
        "Buy milk\nFix the bike\nClean the kitchen\nCall mum", "When the token expires, the client asks for a new one.", "git commit -m \"convert timestamps to utc\"",
        "Add timestamps to the audit log\n\nEvery row now carries created_at in UTC.",
    ]

    func testTextThatAsksForNothingIsNeverAsked() {
        for text in Self.quiet { XCTAssertNil(Advisor.reading(of: text, tools: tools).map(\.request), text) }
    }

    func testRequestsAreHeard() {
        for text in ["someone sent me 1700000000, when's that", "the server keeps answering 429, why", "a uuid that sorts by time", "md5 sum for the word banana", "1719830400 on a clock in sydney",
                     "give me something I can use as an api key", "people should be able to scan https://example.com with their phone", "my designer needs #ff8800 as hue and saturation", "I need a pin for the office door"] {
            XCTAssertEqual(Advisor.reading(of: text, tools: tools), .init(request: text, body: ""), text)
        }
    }

    func testOnlyAnInstructionIsSetAside() {
        func read(_ text: String) -> Advisor.Reading? { Advisor.reading(of: text, tools: tools) }
        XCTAssertEqual(read("my boss only opens spreadsheets\n[{\"a\":1},{\"a\":2}]"), .init(request: "my boss only opens spreadsheets", body: "[{\"a\":1},{\"a\":2}]"))
        XCTAssertEqual(read("pear\napple\npear\nget rid of the dupes"), .init(request: "get rid of the dupes", body: "pear\napple\npear"), "said afterwards")
        XCTAssertNil(read("Names\nada\ngrace\nlinus"), "a heading")
        XCTAssertNil(read("milk\neggs\nbread\ncoffee"), "a list")
        XCTAssertNil(read("The committee met on Tuesday.\nIt agreed that the budget would be revised before the end of the quarter."))
    }

    // MARK: What is believed

    func testNothingIsMadeForSomeoneWhoOnlyMentionsIt() throws {
        let q = try forced("how long does a password have to be here")
        XCTAssertNil(pick(#"{"tool":"random.string"}"#, q).flatMap { $0.tool.id == "random.string" && !Advisor.wantsSomethingMade(q.request) ? $0 : nil })
        XCTAssertFalse(Advisor.wantsSomethingMade("the password must have 12 characters"))
        XCTAssertTrue(Advisor.wantsSomethingMade("think up a strong login secret for me"))
    }

    func testAPickIsTriedBeforeItIsShown() async throws {
        func works(_ tool: String, _ input: String, _ options: OptionValues = [:]) async throws -> Bool {
            await Advisor.works(SmartBox.requested(tools.first { $0.id == tool }, options, input: input, title: "", headline: nil, reason: "")!)
        }
        let decoded = try await works("base64.text", "SGVsbG8gd29ybGQ=", ["mode": .string("decode")])
        XCTAssertTrue(decoded)
        for (tool, input, options) in [("json.format", "not json", [:]), ("jwt.debug", "hello", [:]), ("url.encode", "hello", ["mode": OptionValue.string("decode")]),
                                       ("semver.compare", "npm ERR", [:])] as [(String, String, OptionValues)] {
            let ok = try await works(tool, input, options)
            XCTAssertFalse(ok, "\(tool) on \(input)")
        }
        let mistake = try await works("json.format", #"{"a": 1 "b": 2}"#)
        XCTAssertTrue(mistake, "showing the mistake is the answer")
    }

    func testAFailedPickIsReplacedOnceAndThenItIsSilent() async throws {
        // Nothing in "hello" needs percent-encoding, so that gives it back as it was.
        let text = "can you encode hello for a link", analysis = SmartBox.Analysis.notUnderstood
        let query = try XCTUnwrap(Advisor.query(for: text, analysis: analysis, tools: tools))
        var asked: [[String]] = []
        let second = await Advisor.pick(for: query, in: text, analysis: analysis, tools: tools) { q in
            asked.append(q.shortlist)
            return asked.count == 1 ? #"{"tool":"url.encode","data":"hello"}"# : #"{"tool":"base64.text","data":"hello"}"#
        }
        XCTAssertEqual(second?.action.tool.id, "base64.text")
        XCTAssertEqual(asked.count, 2)
        XCTAssertFalse(asked.last?.contains("url.encode") ?? true)
        var times = 0
        let none = await Advisor.pick(for: query, in: text, analysis: analysis, tools: tools) { _ in times += 1; return #"{"tool":"none"}"# }
        XCTAssertNil(none)
        XCTAssertEqual(times, 1)
    }

    func testARequestBelowTheDataIsHeardAndTheDataStaysWhole() throws {
        let people = "[\n  {\"name\": \"Ada\", \"age\": 36},\n\n  {\"name\": \"Bob\", \"age\": 41}\n]", yaml = "name: web\nports:\n  - 80\n  - 443"
        let short = #"[{"name":"Ada","age":36},{"name":"Bob","age":41}]"#
        XCTAssertNotNil(Advisor.query(for: short + "\nmy boss only opens spreadsheets", analysis: try analyse(short + "\nmy boss only opens spreadsheets"), tools: tools))
        for (data, line, tool) in [(short, "my boss only opens spreadsheets", "convert.json-csv"), (people, "my boss only opens spreadsheets", "convert.json-csv"), (people, "can you make this something a spreadsheet opens?", "convert.json-csv"),
                                   (yaml, "the api only takes json, fix that", "convert.yaml-json"), (yaml, "I need this as json for the api", "convert.yaml-json")] {
            for text in [data + "\n" + line, data + "\n\n" + line] {
                let analysis = try analyse(text)
                // The rules may have understood it, and then nobody needs to ask.
                guard let query = Advisor.query(for: text, analysis: analysis, tools: tools) else {
                    XCTAssertEqual(analysis.actions.first?.tool.id, tool, text)
                    continue
                }
                XCTAssertEqual(query.request, line)
                XCTAssertTrue(query.shortlist.contains(tool), "\(text) \(query.shortlist)")
                XCTAssertEqual(Advisor.action(fromReply: "{\"tool\":\"\(tool)\"}", query: query, tools: tools)?.inputOverride, data)
            }
        }
        // The last line of a list, a letter or a log is part of it.
        for text in ["milk\neggs\nsome bread", "Water the plants\nFeed the cat\nPay the rent\nSort the recycling", "Hello Ada,\nthe report is ready for you to read now.\nCan you check this?", "2024-03-10 14:30:01 ERROR no json\nwill retry this in 5 seconds"] {
            XCTAssertNil(Advisor.query(for: text, analysis: try analyse(text), tools: tools), text)
        }
    }

    func testOnlyAPickThatUsesTheWholeRequestIsAnAnswer() async throws {
        func pick(_ text: String, _ tool: String) async throws -> Advisor.Pick? {
            let analysis = SmartBox.Analysis.notUnderstood
            let query = try XCTUnwrap(Advisor.query(for: text, analysis: analysis, tools: tools), text)
            return await Advisor.pick(for: query, in: text, analysis: analysis, tools: tools) { $0.shortlist.contains(tool) ? "{\"tool\":\"\(tool)\"}" : #"{"tool":"none"}"# }
        }
        let date = try await pick("someone sent me 1700000000, when's that", "time.unix")
        XCTAssertEqual(date?.isAnswer, true)
        // A column's total is one figure, and a table is not that.
        let total = try await pick("total the qty column\nitem,qty,price\nbolt,12,0.40\nnut,30,0.10", "csv.viewer")
        XCTAssertEqual(total?.isAnswer, false)
        // The number is not used, so it is only a suggestion.
        let limit = try await pick("does this fit into 40 characters: we are back online", "string.inspect")
        XCTAssertNotNil(limit)
        XCTAssertEqual(limit?.isAnswer, false)
        // Nothing to suggest either: half a number, a request taken for data, a password for a number.
        for (text, tool) in [("split 128.50 between 3 people", "number.base"), ("20 usd to eur", "url.encode"), ("make a random number between 1 and 100", "random.string")] {
            let query = Advisor.query(for: text, analysis: .notUnderstood, tools: tools)
            guard let query else { continue }
            let action = Advisor.action(fromReply: "{\"tool\":\"\(tool)\",\"data\":\"\(text)\"}", query: query, tools: tools)
            XCTAssertNil(action, text)
        }
    }

    // MARK: Conditions and suggestions

    func testAConditionNoOptionMeetsIsNeverAnAnswer() async throws {
        for (text, reply, condition) in [
            ("could you uppercase this but not the last word: we open at nine", #"{"tool":"text.case","options":{"target":"upper"},"data":"we open at nine"}"#, "but not the last word"),
            ("I want these sorted except the header\nname\nzoe\nadam", #"{"tool":"text.lines","options":{"operation":"sort"}}"#, "except the header"),
        ] {
            let pick = await Advisor.pick(for: try forced(text), in: text, analysis: .notUnderstood, tools: tools) { _ in reply }
            let made = try XCTUnwrap(pick, text)
            XCTAssertFalse(made.isAnswer, text)
            XCTAssertEqual(made.action.unmet, condition)
        }
    }

    func testAConditionTheRulesPassedOverIsSaid() async throws {
        let text = "prettify this except the nested part\n{\"a\":{\"b\":1},\"c\":2}"
        let screen = await Advisor.withSuggestions(try analyse(text), for: text, tools: tools)
        XCTAssertEqual(screen.actions.first?.unmet, "except the nested part")
        // Words inside the data are not conditions.
        let quoted = #"{"note":"everything except the header"}"#
        let plain = await Advisor.withSuggestions(try analyse(quoted), for: quoted, tools: tools)
        XCTAssertNil(plain.actions.first?.unmet)
    }

    func testTheRequestIsNoPartOfTheData() async throws {
        for (text, data) in [
            ("{\"a\":1,\"b\":[1,2,}\nwhere is the mistake", "{\"a\":1,\"b\":[1,2,}"),
            ("red%20kite%3F in plain letters", "red%20kite%3F"),
            ("turn &lt;br&gt; back into the real characters", "&lt;br&gt;"),
        ] {
            let screen = await Advisor.withSuggestions(try analyse(text), for: text, tools: tools)
            XCTAssertEqual(screen.actions.first?.inputOverride, data, text)
        }
        let whole = "Fish &amp; chips are good"
        let screen = await Advisor.withSuggestions(try analyse(whole), for: whole, tools: tools)
        XCTAssertNil(screen.actions.first?.inputOverride, "all of it is data")
    }

    func testARangeIsNotOneOfItsVersions() async throws {
        let text = "does ~2.3.0 let 2.4.0 in"
        let q = try forced(text)
        let made = try XCTUnwrap(pick(#"{"tool":"semver.compare"}"#, q))
        XCTAssertFalse(Advisor.answers(made, request: text, body: ""), made.inputOverride ?? "")
    }

    func testMoreWaysOfAskingAreHeard() throws {
        for text in ["mint a ulid for me", "a passphrase of five words would be great", "sha256 sum, input is hedgehog", "Z29vZCBuaWdodA== reads what once decoded"] { XCTAssertTrue(Advisor.asks(text), text) }
        for text in ["the new passphrase would be sent by post", "thanks for the review", "Deploy finished, all checks are green"] { XCTAssertFalse(Advisor.asks(text), text) }
    }

    func testAHalfUnderstoodPickIsNoAnswer() async throws {
        let ignore = "what should a python project ignore in git"
        let made = await Advisor.pick(for: try forced(ignore), in: ignore, analysis: .notUnderstood, tools: tools) { _ in #"{"tool":"gitignore.build","data":"python project ignore"}"# }
        XCTAssertFalse(made?.isAnswer ?? false, "there is no template of that name")
        let characters = try forced("twenty random characters for a db password")
        let password = try XCTUnwrap(pick(#"{"tool":"random.string"}"#, characters))
        XCTAssertEqual(password.options["count"], .int(1), "one string of twenty, not twenty strings")
        let changed = try analyse("what changed here\ncolor: red\ncolor: blue")
        XCTAssertEqual(changed.actions.first?.tool.id, "text.diff")
    }

    func testATimeWithARequestBehindItIsNotALog() throws {
        XCTAssertNotNil(Advisor.query(for: "2024-06-01T14:00:00Z for someone sitting in new york", analysis: try analyse("2024-06-01T14:00:00Z for someone sitting in new york"), tools: tools))
        XCTAssertEqual(try analyse("2024-06-01T14:00:00Z ERROR worker failed in 3 s").formatKey, "log.view")
    }

    func testAnotherFormatIsNotACondition() {
        XCTAssertNil(Advisor.condition(in: "can I have this without the yaml"))
        XCTAssertNil(Advisor.condition(in: "sort these please"))
        XCTAssertEqual(Advisor.condition(in: "uppercase only the first word: hello big world"), "only the first word")
    }

    func testToolsTheRequestSpeaksOfLeadTheChoices() async throws {
        let text = "something my phone camera can open for https://example.com"
        let screen = await Advisor.withSuggestions(.notUnderstood, for: text, tools: tools)
        XCTAssertEqual(screen.actions.first?.tool.id, "qr.code")
        XCTAssertEqual(screen.actions.first?.inputOverride, "https://example.com")
        // The model may pick the link's own tool. The request speaks of a camera, so the code stays in front.
        let url = try XCTUnwrap(pick(#"{"tool":"url.parse","data":"https://example.com"}"#, try forced(text)))
        XCTAssertEqual(Advisor.choices(screen.actions, with: url, request: text).prefix(2).map(\.tool.id), ["qr.code", "url.parse"])
    }

    func testTextThatAsksForNothingGetsNoSuggestions() async throws {
        for text in ["The QR code on the poster was printed upside down.", "hello"] {
            let rules = try analyse(text), screen = await Advisor.withSuggestions(rules, for: text, tools: tools)
            XCTAssertEqual(screen.actions.map(\.key), rules.actions.map(\.key), text)
        }
    }

    func testDataWithARequestNobodyActedOnSaysSo() async throws {
        let text = "my cluster wants yaml not this\n{\"replicas\":3}"
        let screen = await Advisor.withSuggestions(try analyse(text), for: text, tools: tools)
        XCTAssertEqual(screen.actions.first?.tool.id, "json.format", "what is known keeps its place")
        XCTAssertNotNil(screen.actions.first?.unmet)
        XCTAssertEqual(screen.actions.dropFirst().first?.tool.id, "convert.yaml-json")
        let token = "is this token still good\n" + Self.jwt
        let decoded = await Advisor.withSuggestions(try analyse(token), for: token, tools: tools)
        XCTAssertNil(decoded.actions.first?.unmet, "a decoded token is about the token")
    }

    func testAPickBesideDataMovesNothingOnceItMayBeRead() throws {
        let q = try forced("my cluster wants yaml not this\n{\"replicas\":3}")
        let yaml = try XCTUnwrap(pick(#"{"tool":"convert.yaml-json"}"#, q)), json = try analyse(#"{"replicas":3}"#).actions
        XCTAssertEqual(Advisor.beside(json, with: yaml, isFresh: true).dropFirst().first?.key, yaml.key)
        let late = Advisor.beside(json, with: yaml, isFresh: false, limit: json.count + 1)
        XCTAssertEqual(late.map(\.key), json.map(\.key) + [yaml.key])
        XCTAssertEqual(Advisor.beside(json, with: yaml, isFresh: false, limit: json.count).map(\.key), json.map(\.key), "no room")
    }

    func testAGuessAtTheKindDoesNotContradictTheRules() throws {
        let text = "AB-1023-XZ / lot 77 / rev C", query = try XCTUnwrap(Advisor.identifyQuery(for: text, analysis: .notUnderstood, tools: tools))
        XCTAssertEqual(Advisor.identification(fromReply: #"{"label":"Item code"}"#, query: query), "Item code")
        XCTAssertNil(Advisor.identification(fromReply: #"{"label":"URL"}"#, query: query))
        XCTAssertNil(Advisor.identification(fromReply: #"{"label":"JSON object"}"#, query: query))
    }

    func testBrokenJSONIsNotRenamed() throws {
        let query = try forced("something is off in here and I cannot find it\n{\"id\": 7, \"tags\": [\"a\", \"b\"}")
        XCTAssertNil(Advisor.action(fromReply: #"{"tool":"text.case","target":"camel"}"#, query: query, tools: tools))
        XCTAssertEqual(Advisor.action(fromReply: #"{"tool":"json.format"}"#, query: query, tools: tools)?.tool.id, "json.format")
    }

    func testToolsTheRequestSpeaksAgainstAreNotOffered() throws {
        XCTAssertFalse(try forced("the api will not take yaml, fix that\nname: web\nport: 80").shortlist.contains("yaml.format"))
        XCTAssertFalse(try forced("turn this into yaml\n{\"name\":\"Ann\",\"age\":3}").shortlist.contains("json.format"))
        XCTAssertTrue(try forced("tidy this json up\n{\"name\":\"Ann\",\"age\":3}").shortlist.contains("json.format"))
    }

    func testAnswersAreNamedAsTheRulesNameThem() throws {
        // The same thing asked for in words the rules know, and as the model's pick.
        for (asked, tool, options) in [("5 passwords 24 characters", "random.string", ["kind": .string("password"), "length": .int(24), "count": .int(5)]), ("password", "random.string", ["kind": .string("password"), "count": .int(1)]),
                                       ("2 uuid v7", "id.generate", ["mode": .string("generate"), "kind": .string("uuid7"), "count": .int(2)]), ("3 paragraphs of lorem ipsum", "lorem.ipsum", ["count": .int(3)])] as [(String, String, OptionValues)] {
            let rules = try XCTUnwrap(analyse(asked).actions.first, asked)
            XCTAssertEqual(rules.tool.id, tool)
            XCTAssertEqual(Advisor.titles(rules.tool, options, input: "").headline, rules.headline, asked)
        }
    }

    func testRepliesAreChecked() async throws {
        let q = try forced("what is 1700000000 in tokyo time")
        let action = try XCTUnwrap(pick(#"{"tool":"time.unix","timeZone":"Asia/Tokyo"}"#, q))
        XCTAssertEqual(action.tool.id, "time.unix")
        XCTAssertEqual(action.inputOverride, "1700000000")
        XCTAssertEqual(action.options, ["timeZone": .string("Asia/Tokyo")])
        XCTAssertEqual(action.reason, "Picked by the on-device model")
        XCTAssertEqual(action.headline, "1700000000 in Tokyo")
        let out = try await action.tool.run(text: try XCTUnwrap(action.inputOverride), options: action.options)
        XCTAssertTrue(out.metadata.contains { $0.value.contains("2023") }, "the tool, not the model, produces the result")

        for bad in [#"{"tool":"shell.exec"}"#, #"{"tool":"none"}"#, #"{"tool":7}"#, "{}", "", "The answer is 9am.", "TOOL: none", "TOOL: shell.exec rm=-rf\nINPUT: x"] {
            XCTAssertNil(pick(bad, q), bad)
        }
        // Unknown options, values that are not on offer and invented zones are dropped, the rest kept.
        let plain = try forced("when was 1700000000 again")
        XCTAssertEqual(pick(#"{"tool":"time.unix","unit":"fortnights","bogus":1,"timeZone":"Mars/Olympus"}"#, plain)?.options, [:])
        // How a number is read changes what it says (as milliseconds this one is in 1970). Only the request may decide that.
        XCTAssertEqual(pick(#"{"tool":"time.unix","unit":"ms"}"#, plain)?.options, [:])
        let time = try XCTUnwrap(tools.first { $0.id == "time.unix" })
        XCTAssertEqual(Advisor.Given.options(for: time, in: "when was 1700000000000 ms"), ["unit": .string("ms")])
        XCTAssertEqual(Advisor.Given.options(for: time, in: "what is 1700000000 in Seattle"), [:])
        XCTAssertNil(pick(#"{"tool":"time.unix"}"#, try XCTUnwrap(Advisor.identifyQuery(for: "some words nobody knows", analysis: .notUnderstood, tools: tools))), "the wrong kind of query")
    }

    func testTheModelCannotSupplyData() throws {
        let q = try forced("camel case for user name please")
        XCTAssertEqual(pick(#"{"tool":"text.case","target":"camel","data":"User Name"}"#, q)?.inputOverride, "user name", "the person's own characters")
        let invented = try XCTUnwrap(pick(#"{"tool":"text.case","target":"camel","data":"something else"}"#, q))
        XCTAssertTrue(invented.opensTool)
        XCTAssertNil(invented.inputOverride)
        XCTAssertNil(invented.headline)
    }

    func testToolsThatNeedMoreAreOfferedToOpen() throws {
        let lock = try XCTUnwrap(pick(#"{"tool":"aes.gcm","data":"meet at noon"}"#, forced("lock this for me: meet at noon")))
        XCTAssertTrue(lock.opensTool, "there is no passphrase yet")
        XCTAssertEqual(lock.inputOverride, "meet at noon", "but the data is ready")
        let match = try XCTUnwrap(pick(#"{"tool":"regex.test","pattern":"^\\d+$"}"#, forced("does ^\\d+$ match this\n123")))
        XCTAssertFalse(match.opensTool)
        XCTAssertEqual(match.options["pattern"], .string("^\\d+$"))
    }

    func testPlainTextRepliesStillWork() throws {
        let q = try forced("when was 1700000000 again")
        let action = try XCTUnwrap(pick("TOOL: `time.unix` unit=fortnights bogus=1 unit=ms\nINPUT: 1700000000", q))
        XCTAssertEqual(action.inputOverride, "1700000000")
        XCTAssertTrue(action.options.isEmpty || action.options == ["unit": .string("ms")])
    }

    func testConvertersSayWhichWayTheyWent() throws {
        XCTAssertEqual(try XCTUnwrap(pick(#"{"tool":"convert.yaml-json"}"#, forced("my cluster wants yaml not this\n{\"replicas\":3}"))).headline, "Converted to YAML")
        XCTAssertEqual(try XCTUnwrap(pick(#"{"tool":"convert.yaml-json"}"#, forced("can I have this without the yaml\nname: web\nport: 80"))).headline, "Converted to JSON")
    }

    func testGeneratorsNeedNoData() async throws {
        let key = try XCTUnwrap(pick(#"{"tool":"random.string","kind":"hex"}"#, forced("give me something I can use as an api key")))
        XCTAssertFalse(key.opensTool)
        XCTAssertEqual(key.inputOverride, "")
        let id = try XCTUnwrap(pick(#"{"tool":"id.generate","kind":"uuid7"}"#, forced("I need a primary key for a new row")))
        let out = try await id.tool.run(text: try XCTUnwrap(id.inputOverride), options: id.options)
        XCTAssertEqual(out.text.trimmingCharacters(in: .whitespacesAndNewlines).count, 36, out.text)
    }

    func testTheLinesBelowAreTheData() throws {
        let q = try forced("turn these into a typescript interface please\nsome text that is not json at all")
        XCTAssertEqual(pick(#"{"tool":"json.to-code"}"#, q)?.inputOverride, "some text that is not json at all")
    }

    // MARK: What is this

    func testIdentifyingUnknownText() throws {
        let text = "AB-1023-XZ / lot 77 / rev C"
        let q = try XCTUnwrap(Advisor.identifyQuery(for: text, analysis: .notUnderstood, tools: tools))
        XCTAssertEqual(q.kind, .identify)
        XCTAssertTrue(q.prompt.contains(text))
        func identify(_ reply: String) -> String? { Advisor.identification(fromReply: reply, query: q) }
        XCTAssertEqual(identify(#"{"label":"product  label."}"#), "Product label")
        XCTAssertNil(identify(#"{"label":"unknown text"}"#), "says nothing")
        XCTAssertNil(identify(#"{"label":"this is a very long description of the text"}"#))
        XCTAssertNil(identify("Product label"))
        XCTAssertNil(Advisor.identifyQuery(for: "The committee met on Tuesday and agreed on the budget.", analysis: .notUnderstood, tools: tools), "prose needs no name")
        XCTAssertNil(Advisor.identifyQuery(for: #"{"a":1}"#, analysis: try analyse(#"{"a":1}"#), tools: tools), "recognised")
        let trace = "Exception in thread \"main\" java.lang.NullPointerException\n    at com.example.App.run(App.java:14)\n    at com.example.App.main(App.java:5)"
        XCTAssertNil(Advisor.identifyQuery(for: trace, analysis: try analyse(trace), tools: tools), "the rules already know it is a stack trace")
        XCTAssertNil(Advisor.identifyQuery(for: "abc", analysis: .notUnderstood, tools: tools), "too short to say")
    }

    // MARK: The words

    func testEveryBuiltInToolIsDescribed() {
        let ids = Set(Advisor.candidates(in: tools).filter { $0.kind == .native }.map(\.id))
        XCTAssertEqual(ids.subtracting(Advisor.vocabulary.keys), [], "tools without an entry in SmartBoxAdvisorWords.swift")
        XCTAssertEqual(Set(Advisor.vocabulary.keys).subtracting(ids), [], "entries for tools that do not exist or cannot be suggested")
        for tool in tools {
            guard let entry = Advisor.vocabulary[tool.id] else { continue }
            XCTAssertTrue(entry.asks.isSubset(of: tool.optionFields.map(\.key)), "\(tool.id): no such option")
            for meant in entry.means.keys {
                let kv = meant.split(separator: "=").map(String.init)
                var values: [String] = []
                switch tool.optionFields.first(where: { $0.key == kv[0] })?.kind {
                case .segmented(let c)?, .picker(let c)?: values = c.map(\.value)
                default: break
                }
                XCTAssertTrue(values.contains(kv[1]), "\(tool.id) has no \(meant)")
            }
            let words = Advisor.titles(tool, [:], input: "abc")
            XCTAssertNotNil(words.headline, "\(tool.id) has no title over its answer")
            for text in [words.title, words.headline].compactMap({ $0 }) { XCTAssertFalse(text.contains(tool.name) && tool.name.contains("&"), "\(tool.id): “\(text)” is the name of the tool, not of the answer") }
        }
    }

    func testAskingIsQuick() throws {
        // It runs between key presses.
        let text = "what would 1700000000 look like in tokyo"
        _ = try forced(text)
        let start = ContinuousClock.now
        for _ in 0..<20 { _ = try forced(text) }
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(2), "20 queries")
    }
}

extension SmartBox.Analysis {
    /// Text the rules made nothing of.
    static var notUnderstood: SmartBox.Analysis {
        SmartBox.Analysis(kind: .words, formatKey: "words", formatName: "Text", confidence: 0.4, actions: [], isSensitive: false)
    }
}

/// The long-lived helper, played by a shell script: starting, restarting, timing out, cancelling, and leaving nothing behind.
final class SmartBoxAdvisorHelperTests: XCTestCase {
    private var scripts: [URL] = []

    override func tearDown() { scripts.forEach { try? FileManager.default.removeItem(at: $0) } }

    private func helper(_ body: String, idle: Int = 30) throws -> SmartBox.Advisor.Helper {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("advisor-\(UUID().uuidString).sh")
        try "#!/bin/bash\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        scripts.append(url)
        return SmartBox.Advisor.Helper(executable: url, idleSeconds: idle)
    }
    private func query() throws -> SmartBox.Advisor.Query {
        try XCTUnwrap(SmartBox.Advisor.query(for: "which is newer 1.2.3 or 1.3.0", analysis: .notUnderstood, tools: ToolCatalog.all))
    }
    /// Answers every question with its own id.
    private let echo = #"while read -r line; do id=$(sed -E 's/.*"id":"([0-9]+)".*/\1/' <<< "$line"); [[ "$line" == *'"id"'* ]] && echo "{\"id\":\"$id\",\"reply\":\"$id\"}"; done"#
    private func isAlive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 }

    func testOneProcessAnswersEverything() async throws {
        let h = try helper(echo), q = try query()
        let first = await h.ask(q), pid = await h.processID
        let second = await h.ask(q), samePid = await h.processID
        XCTAssertEqual(first, .reply("1"))
        XCTAssertEqual(second, .reply("2"))
        XCTAssertEqual(pid, samePid)
        await h.stop()
        for _ in 0..<50 where isAlive(try XCTUnwrap(pid)) { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(isAlive(try XCTUnwrap(pid)), "it ends when its input closes")
    }

    func testAHelperThatDiedIsReplaced() async throws {
        let h = try helper(echo), q = try query()
        _ = await h.ask(q)
        let running = await h.processID
        let pid = try XCTUnwrap(running)
        kill(pid, SIGKILL)
        let after = await h.ask(q)
        XCTAssertNotEqual(after, .nothing)
        await h.stop()
    }

    func testAHelperThatKeepsDyingIsLeftAlone() async throws {
        let h = try helper("exit 1"), q = try query()
        for _ in 0..<4 { let r = await h.ask(q, timeout: 2); XCTAssertEqual(r, .nothing) }
        let pid = await h.processID
        XCTAssertNil(pid)
    }

    func testSilenceAndCancellingEndTheWait() async throws {
        let h = try helper("cat > /dev/null"), q = try query()
        var start = ContinuousClock.now
        let r = await h.ask(q, timeout: 0.3)
        XCTAssertEqual(r, .nothing)
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(2))
        start = .now
        let task = Task { await h.ask(q, timeout: 20) }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        let cancelled = await task.value
        XCTAssertEqual(cancelled, .nothing)
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(2))
        await h.stop()
    }

    func testAMissingHelperIsSilent() async throws {
        let h = SmartBox.Advisor.Helper(executable: URL(fileURLWithPath: "/nonexistent/bl-advisor"))
        await h.prewarm()
        let r = await h.ask(try query())
        XCTAssertEqual(r, .nothing)
    }
}
