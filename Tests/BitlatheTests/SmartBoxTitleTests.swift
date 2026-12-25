import XCTest
@testable import BitlatheCore
@testable import BitlatheTools

final class SmartBoxTitleTests: XCTestCase {
    func testDump() async throws {
        let tools = ToolCatalog.all
        for text in ["15% of 240", "what is 15 percent of 240", "what time is it in tokyo", "tokyo", "10 miles in km", "10 miles to kilometres", "sha256 of hello", "255 in hex", "0xff in decimal", "1.5gb in mb", "3+4*2", "days until christmas", "how many days until 1 may 2027", "#3b82f6 to rgb", "5pm est in tokyo", "now", "1700000000", "#3b82f6", "20 usd in eur", "is 2028 a leap year", "xiv in decimal", "roll 2d6", "random number 1 to 10", "chmod 755", "next friday", "square root of 144", "72f in c", "10.0.0.0/24", "*/15 9-17 * * 1-5", "uppercase hello world", "count words in the quick brown fox", "average of 3, 5, 9", "reverse hello", "slugify Hello World", "md5 hello", "base64 encode hello", "tomorrow 9am", "unix time now", "unix time for 1 jan 2027", "16px in rem", "100 mbps in MB/s", "1.2.3 < 1.3.0", "550e8400-e29b-41d4-a716-446655440000", "image/png", "13 march 2024 day of the week", "https://shop.example.com/products/42?color=blue&utm_source=newsletter"] {
            guard let a = SmartBox.analyse(text, tools: tools)?.actions.first else { print("DUMP \(text) → nil"); continue }
            let session = try? await a.tool.run(text: a.inputOverride ?? text, options: a.options)
            let answer = session.flatMap { SmartBox.answer($0, tool: a.tool, input: a.inputOverride ?? text, wants: a.answerFact) }
            print("DUMP \(text) → [\(a.tool.id)] “\(a.headline ?? "nil")” rep=\(SmartBox.repeats(title: a.headline ?? "", request: text)) = \(answer?.headline ?? session?.text ?? "ERR")")
            for r in answer?.rows ?? [] { print("DUMP      \(r.label): \(r.value) [\(r.style)]") }
        }
    }
}
