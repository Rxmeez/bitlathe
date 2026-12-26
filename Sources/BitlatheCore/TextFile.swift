import Foundation

public enum TextFile {
    /// UTF-8, or UTF-16 with its mark. Anything else with a zero byte in it is not text.
    public static func read(_ url: URL) -> String? {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        return (try? Data(contentsOf: url)).flatMap(text(of:))
    }

    public static func text(of data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        if let s = String(data: data, encoding: .utf8) { return s.contains("\0") ? nil : s }
        return data.contains(0) ? nil : String(data: data, encoding: .windowsCP1252)
    }
}
