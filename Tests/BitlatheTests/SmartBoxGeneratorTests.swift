import XCTest
@testable import BitlatheCore
@testable import BitlatheTools

/// Things that are made, with a number, a size and what to leave in or out, in any order. The title says each of them, and
/// what no tool can do is named instead of dropped.
final class SmartBoxGeneratorTests: XCTestCase {
    typealias Ask = SmartBoxLanguageTests.Ask
    let language = SmartBoxLanguageTests(), patterns = SmartBoxPatternTests()

    func testCharactersLeftInAndOut() async throws {
        for (s, headline, count, size, fits) in [
            ("I need 3 random passwords, 24 characters each, no symbols", "3 passwords, 24 characters, no symbols", 3, 24, "^[A-Za-z0-9]+$"), ("passwords, 3 of them, letters only", "3 passwords, 20 characters, letters only", 3, 20, "^[A-Za-z]+$"),
            ("password without vowels", "Password, 20 characters, no vowels", 1, 20, "^[^aeiouAEIOU]+$"), ("5 pins of 4 digits each", "5 PINs, 4 digits", 5, 4, "^[0-9]+$"), ("6 digit pin without 0", "PIN, 6 digits, no “0”", 1, 6, "^[1-9]+$"),
            ("4 random strings, 10 characters each, no digits", "4 random strings, 10 characters, letters only", 4, 10, "^[A-Za-z]+$"), ("two 12 letter lowercase strings", "2 random strings, 12 characters, small letters only", 2, 12, "^[a-z]+$"),
            ("password with only lowercase letters and digits, 15 long", "Password, 15 characters, no capitals, no symbols", 1, 15, "^[a-z0-9]+$"), ("an 8 character string made of capitals and digits", "Random string, 8 characters, no small letters", 1, 8, "^[A-Z0-9]+$"),
            ("i need a random string with no l or o, 10 chars", "Random string, 10 characters, no “l”, no “o”", 1, 10, "^[^lLoO]+$"), ("3 passwords for the wifi, 14 characters, no symbols", "3 passwords, 14 characters, no symbols", 3, 14, "^[A-Za-z0-9]+$"),
            ("20 letter random string without uppercase", "Random string, 20 characters, small letters only", 1, 20, "^[a-z]+$"), ("password, 10 characters, no uppercase", "Password, 10 characters, no capitals", 1, 10, "^[^A-Z]+$"),
            ("four 6-digit codes", "4 PINs, 6 digits", 4, 6, "^[0-9]+$"), ("passwords without symbols, 5", "5 passwords, 20 characters, no symbols", 5, 20, "^[A-Za-z0-9]+$"),
        ] {
            let a = try language.first(s)
            XCTAssertEqual(a.tool.id, "random.string", s); XCTAssertEqual(a.headline, headline, s); XCTAssertNil(a.unmet, s)
            let made = try await a.tool.run(text: "", options: a.options).text.split(separator: "\n")
            XCTAssertEqual(made.count, count, s)
            for m in made { XCTAssertEqual(m.count, size, s); XCTAssertNotNil(m.range(of: fits, options: .regularExpression), "\(s): \(m)") }
        }
        patterns.none(["We need 3 passwords changed, each on a different server, before Monday.", "passwords must be 12 characters with no symbols", "we lost 3 passwords, 12 characters each", "password policy: 12 characters, no spaces", "my pin has 4 digits", "pin 3 of them to the wall",
                       "two tokens each for the arcade", "string of pearls, 40 long", "no symbols, letters only", "a word with 5 letters and no vowels", "the uuid column", "3 passwords that rhyme", "25 and 30 in hex"])
        XCTAssertEqual(try language.first("give me 25 in hex").tool.id, "number.base")
    }

    func testOtherThings() async {
        await language.check([
            Ask("3 uuids without hyphens, each in uppercase", "id.generate", headline: "3 UUIDs, version 4, in uppercase, no hyphens"), Ask("3 nanoids of 12 characters", "id.generate", headline: "3 Nano IDs, 12 characters"),
            Ask("3 nanoids, 8 characters each, no dashes or underscores", "id.generate", headline: "3 Nano IDs, 8 characters, no hyphens, no underscores"), Ask("6 numbers, each between 1 and 49, no repeats", "random.number", headline: "6 random numbers, 1 to 49, no repeats"),
            Ask("3 random numbers with 2 decimals between 0 and 5", "random.number", headline: "3 random numbers, 0 to 5, 2 decimals"), Ask("3 random 4-digit numbers", "random.number", headline: "3 random numbers, 1,000 to 9,999"), Ask("random numbers up to 10, 3 of them", "random.number", headline: "3 random numbers, 1 to 10"),
            Ask("3 paragraphs of placeholder text, 20 words each", "lorem.ipsum", "Words: 60", headline: "Placeholder text, 3 paragraphs, 20 words each"), Ask("5 fake users with name and email only", "fake.data", headline: "5 fake records, name and email only"),
            Ask("3 fake users, no phone numbers, as json", "fake.data", "[\n  {\n    \"id\": 1", headline: "3 fake records, no phone, as JSON"), Ask("10 fake customers but no ibans", "fake.data", headline: "10 fake records, no IBAN"), Ask("5 fake users without phone and iban as csv", "fake.data", "id,fullName,email,city", headline: "5 fake records, no phone, no IBAN, as CSV"), Ask("4 passphrases with 5 words each, joined by dots", "random.string", headline: "4 passphrases, 5 words, joined with “.”"),
        ])
        patterns.none(["I need 3 people with no allergies", "users with no phone numbers", "2 numbers between 1 and 5 were wrong", "numbers only", "six numbers on the door", "5 users without email complained", "sentences with 5 words each are easy to read", "an example user", "3 sentences about dogs", "ids without hyphens are rejected"])
    }

    /// In the screen's own words: what is left undone, and nothing that was done.
    func testWhatCannotBeDoneIsNamed() async throws {
        for (s, unmet) in [("password that starts with a capital letter, 12 characters", "that starts with a capital letter"), ("make me 3 pronounceable passwords", "pronounceable"), ("two passwords, 20 characters, that i can say out loud", "that i can say out loud"),
                           ("I need 3 random passwords, 24 characters each, no symbols", nil), ("password with all letters except vowels, 10 characters", nil), ("chmod for everyone can read but only I can write", nil), ("a password that i can use for my router, 16 characters", nil)] as [(String, String?)] {
            let read = try XCTUnwrap(SmartBox.analyse(s, tools: language.tools), s), shown = await SmartBox.Advisor.withSuggestions(read, for: s, tools: language.tools)
            XCTAssertEqual(shown.kind, .command, s)
            XCTAssertEqual(shown.actions.first?.unmet, unmet, s)
        }
    }

    func testPermissionsInWords() throws {
        for (s, mode) in ["chmod number so only I can read and write": "600", "chmod for everyone can read but only I can write": "644", "what permissions for owner read write execute, group and others read and execute": "755", "permissions for owner only read write": "600",
                          "read only for everyone chmod": "444", "i need a chmod where the owner can do everything and others can only read": "744", "chmod owner read/write, group read": "640", "chmod so I can read, write and run it and nobody else can do anything": "700",
                          "chmod read and write for owner, read for group and others": "644", "file permissions so everybody can read and write": "666"] {
            let a = try language.first(s)
            XCTAssertEqual(a.tool.id, "chmod.calc", s); XCTAssertEqual(a.inputOverride, mode, s); XCTAssertEqual(a.answerFact, "Octal", s)
        }
        patterns.none(["only I can read permissions", "permissions are wrong on the server", "you need write permission for this file", "the group has permission to use the room", "give me read permission", "everyone needs permission to run", "chmod so nobody can read", "everyone has permission to read",
                       "permissions: ask the owner to read the docs", "chmod is a command everyone should read about"])
    }
}
