import Foundation
import BitlatheCore

/// What `bl` hands to a tool and what it writes: here and not in the command itself, so that tests reach it.
public enum CommandLineIO {
    /// Tools whose answer is about the bytes: a hash of `echo hi` is the hash of "hi" and a newline, as shasum has it.
    static let exact: Set<String> = ["hash.generate", "file.checksum", "hex.viewer", "hex.text", "base64.text", "base32.text", "base58.text", "base85.text", "compress.text", "aes.gcm", "string.inspect"]

    /// `isPiped`: the newline that echo puts at the end belongs to nobody, unless the bytes count.
    public static func payload(_ data: Data, for toolID: String, isPiped: Bool) -> ToolPayload {
        // `String(data:encoding:)` leaves a byte order mark out without a word.
        let text = String(decoding: data, as: UTF8.self)
        guard text.utf8.elementsEqual(data) else { return labelled(data).map(ToolPayload.text) ?? .data(data) }
        if exact.contains(toolID) { return .text(text) }
        var s = Substring(text)
        if s.unicodeScalars.first == "\u{FEFF}" { s = Substring(s.unicodeScalars.dropFirst()) }
        if isPiped {
            if s.hasSuffix("\r\n"), !s.dropLast().hasSuffix("\n"), !s.dropLast().hasSuffix("\r\n") { s = s.dropLast() }
            else if s.hasSuffix("\n"), !s.hasSuffix("\n\n") { s = s.dropLast() }
        }
        return .text(String(s))
    }

    /// Text that says itself how it is written: UTF-16 by its first bytes, XML by its first line.
    private static func labelled(_ data: Data) -> String? {
        let start = [UInt8](data.prefix(2))
        if start == [0xFF, 0xFE] || start == [0xFE, 0xFF] { return String(data: data, encoding: .utf16) }
        let head = String(data: data.prefix(200), encoding: .isoLatin1) ?? ""
        guard let label = head.captures("^\\s*<\\?xml[^>]*?\\sencoding\\s*=\\s*[\"']([^\"']+)")?[1] else { return nil }
        return QuotedPrintableTool.text([UInt8](data), charset: label)
    }

    /// The rows of a tool that answers with rows, one to a line, or nil when it has text or a file to give.
    public static func report(_ output: ToolOutput) -> String? {
        switch output.payload {
        case .none, .text(""): output.metadata.isEmpty ? nil : output.metadata.map { "\($0.label): \($0.copyText)\n" }.joined()
        default: nil
        }
    }

    /// What is wrong with the value of an option, which would otherwise be left at its default.
    public static func complaint(about value: String, for field: OptionField) -> String? {
        switch field.kind {
        case .stepper, .slider:
            if case .int = field.defaultValue { Int(value) != nil ? nil : "--\(field.key) takes a whole number, not \"\(value)\"" }
            else { Double(value).map(\.isFinite) == true ? nil : "--\(field.key) takes a number, not \"\(value)\"" }
        case .toggle: ["true", "false", "yes", "no", "on", "off", "1", "0", ""].contains(value.lowercased()) ? nil : "--\(field.key) takes true or false, not \"\(value)\""
        default: nil
        }
    }
}
