import Foundation
import TOMLKit
import BitlatheCore

enum TOMLBridge {
    static func parse(_ text: String) throws -> JSONValue {
        do {
            // The parser says what is wrong; the reader keeps the order and every digit.
            _ = try TOMLTable(string: text)
            return try TOMLReader.read(text)
        } catch let e as ToolError {
            throw e
        } catch let e as TOMLParseError {
            throw PlainErrors.toml(e.debugDescription.split(whereSeparator: \.isLineBreak).first.map(String.init) ?? "", line: Int(e.source.begin.line), column: Int(e.source.begin.column))
        } catch {
            throw ToolError("This is not valid TOML", hint: error.localizedDescription)
        }
    }

    static func serialize(_ v: JSONValue) throws -> (text: String, warnings: [String]) {
        guard case .object = v else { throw ToolError("TOML documents must be an object at the top level", hint: "Wrap the value in an object") }
        let out = TOMLWriter.write(v)
        guard let first = out.tooLong.first else { return (out.text, []) }
        return (out.text, ["\(first)\(out.tooLong.count > 1 ? " and \(out.tooLong.count - 1) more" : "") is written as text: whole numbers in TOML end at 9223372036854775807."])
    }
}
