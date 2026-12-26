import XCTest
@testable import BitlatheCore
@testable import BitlatheTools

/// Lines with the same number of commas may be a table or a letter. A letter shown as a table is wrong in every cell,
/// and a table read as a letter is only less helpful, but both are asked here.
final class ProseOrTableTests: XCTestCase {
    static let prose = [
        "We shipped it, finally.\nIt was late, but fine.\nThanks, everyone.",
        "Hi Sam, hope you are well.\nThe build is green again, so we can release.\nLet me know, please.",
        "First, open the file.\nThen, change the port.\nLast, restart the server.",
        "Yes, that works.\nNo, not today.\nWell, maybe on Monday.",
        "Roses are red, violets are blue,\nSugar is sweet, and so are you,\nThe night is long, the day is new,",
        "I came, I saw, I conquered.\nYou came, you waited, you left.\nThey came, they talked, they slept.",
        "Dear Ada,\nthank you for the notes, they helped.\nBest,\nGrace",
        "Milk, eggs and bread.\nButter, if they have it.\nTea, as always.",
        "The server is down, again.\nI restarted it, twice.",
        "wait, what\nok, sure\nyeah, fine by me\nright, see you then",
        "Hello, world!\nGoodbye, world!\nSee you, world!",
        "Is it done, or not?\nIf it is, tell me.\nIf not, when?",
        "Fixed the login page, which was broken.\nRemoved the old banner, as agreed.\nAdded tests, mostly for dates.",
        "Honestly, it is fine.\nHowever, we need a plan.\nOtherwise, nothing changes.\nSo, who starts?",
        "To be, or not to be, that is the question:\nWhether it is nobler, in the mind, to suffer\nThe slings, the arrows, of fortune",
        "On Monday, we met.\nOn Tuesday, we wrote it down.\nOn Friday, it was live.",
        "Thanks, Sam\nCheers, Alex\nRegards, Kim and the team",
        "Paris, je t'aime.\nLondres, à bientôt.\nRome, enfin.",
        "Morning, all.\nQuick note, nothing urgent.\nThe office is closed on Friday, so plan for that.",
        "Turn left, then right.\nGo past the church, over the bridge.\nStop at the gate, ring twice.",
        "It compiles, it runs, it ships.\nIt breaks, we fix, we learn.",
        "Rain in the north, sun in the south.\nWind in the west, fog in the east.\nSnow on the hills, ice on the roads.",
        "He said it was \"done\", and left.\nShe said it was not, and stayed.\nWe asked them both, and waited.",
        "Good question, I'd say no.\nIt's cheap, but it won't last.\nDon't, unless you have to.",
        "Wir sind fertig, endlich.\nEs war spät, aber gut.\nDanke, alle zusammen.",
    ]

    static let tables = [
        "name,comment\nAda,\"We shipped it, finally.\"\nSam,\"It was late, but fine.\"",
        "id,note\n1,It was late but we got there.\n2,Thanks to everyone.\n3,No comment.",
        "name, city\nAda, London\nGrace, New York\nLinus, Helsinki",
        "name,age\nAda,36\nGrace,45",
        "question,answer\nIs it done?,Yes it is.\nWho did it?,We all did.\nWhen?,On Friday.",
        "Ada,London\nGrace,Arlington\nLinus,Portland",
        "date,entry\n2026-01-03,Went to the sea.\n2026-01-04,Stayed at home.",
        "key,en,fr\ngreeting,Hello.,Bonjour.\nthanks,Thank you.,Merci.",
        "item, price, stock\nTea, 3.50, 12\nMilk, 1.20, 40\nBread, 2.10, 8",
        "Product, Description\nLamp, a small light for the desk\nChair, a seat with four legs\nRug, wool from the north",
        "sku,title,available\nA-1,Red shirt,true\nA-2,Blue shirt,false",
        "first name,last name\nAda,Lovelace\nGrace,Hopper\nAlan,Turing",
        "city, country\nparis, france\nrome, italy\noslo, norway",
        "email,message\nada@example.com,Hi there.\nsam@example.com,Call me back.",
        "2026-01-01, 12.5, ok\n2026-01-02, 13.1, ok\n2026-01-03, 11.9, late",
        "lat, lon\n51.5, -0.12\n48.85, 2.35\n40.71, -74.0",
        "error,meaning\nE1,The file is missing.\nE2,The file is locked.\nE3,The disk is full.",
        "name;quote\nAda;We shipped it, finally.\nSam;It was late, but fine.",
        "name\tquote\nAda\tWe shipped it, finally.\nSam\tIt was late, but fine.",
        "word, meaning\nlathe, a machine that turns wood\nplane, a tool that shaves wood\nvice, a tool that holds things",
        "id, status, text\n7, open, please look at this\n8, closed, fixed last week\n9, open, waiting for a reply",
        "Name,Role,Bio\nAda,Engineer,\"She wrote the first program, and it worked.\"\nGrace,Admiral,\"Compilers, mostly.\"",
        "review,stars\nGreat product.,5\nBroke after a week.,1\nFine.,3",
        "term,definition\nmutex,a lock that only one thread holds\nqueue,first in and first out\nstack,last in and first out",
    ]

    func testProseIsNotATable() throws {
        for text in Self.prose {
            XCTAssertNil(CSVViewerTool.detect(text), text)
            let a = try XCTUnwrap(SmartBox.analyse(text, tools: ToolCatalog.all))
            XCTAssertFalse(a.kind == .data && ["csv.viewer", "convert.json-csv"].contains(a.actions.first?.tool.id), "\(a.actions.first?.tool.id ?? "") for \(text)")
            XCTAssertNotEqual(a.facts.first, "A list", text)
        }
    }

    func testTablesStayTables() {
        for text in Self.tables {
            XCTAssertGreaterThanOrEqual(CSVViewerTool.detect(text)?.confidence ?? 0, 0.7, text)
        }
    }
}
