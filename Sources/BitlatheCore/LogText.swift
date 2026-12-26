import Foundation

/// What a log says about itself: which lines are errors and which are warnings, whoever wrote it.
public enum LogText {
    public enum Level: Int, Sendable, Comparable {
        case quiet, info, warning, error
        public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }

    /// One entry: its first line and the lines that belong to it (a stack trace under an error).
    public struct Entry: Sendable, Equatable {
        public var level: Level?
        public var lines: [Substring]
    }

    private static let errors: Set<String> = ["error", "err", "fatal", "critical", "crit", "severe", "panic", "emerg", "alert", "failure", "exception"]
    private static let warnings: Set<String> = ["warn", "warning"]
    private static let infos: Set<String> = ["info", "notice"]

    /// The words a program marks its lines with. In capitals or in brackets they are a level; in small letters they are
    /// ordinary words, unless they are given as one ("level=error", "error: …").
    public static let levelPattern = "\\b(TRACE|DEBUG|INFO|NOTICE|WARN|WARNING|ERROR|ERR|FATAL|CRITICAL|CRIT|SEVERE|PANIC|EMERG|ALERT)\\b"
        + "|(?i:[\\[<](trace|debug|info|notice|warn|warning|error|err|fatal|critical|crit|severe|panic|emerg|alert)[\\]>])"
        + "|(?i:\\b(?:level|lvl|severity)\"?\\s*[=:]\\s*\"?(trace|debug|info|notice|warn|warning|error|err|fatal|critical|crit|severe|panic|emerg|alert)\\b)"
        + "|(?i:\\b(fatal|error|warning|panic|\\w+Exception|\\w+Error)(?=: ))"

    // A web server's line has no level, but the status says it: 500 and up is the server's fault, 400 the visitor's.
    private static let regex = try! NSRegularExpression(pattern: levelPattern + "|\" ([45]\\d\\d) (?:\\d+|-)")   // swiftlint:disable:this force_try

    /// The first level in the line. Only its start is read: further on is the message.
    public static func level(of line: Substring) -> Level? {
        let head = String(line.prefix(400)), ns = head as NSString
        guard let m = regex.firstMatch(in: head, range: NSRange(location: 0, length: ns.length)) else { return nil }
        for group in 1..<m.numberOfRanges where m.range(at: group).location != NSNotFound {
            let word = ns.substring(with: m.range(at: group)).lowercased()
            if word.hasPrefix("5") || errors.contains(word) || word.hasSuffix("exception") || word.hasSuffix("error") { return .error }
            if word.hasPrefix("4") || warnings.contains(word) { return .warning }
            return infos.contains(word) ? .info : .quiet
        }
        return nil
    }

    private static let start = try! NSRegularExpression(pattern: "^" + Detect.logPrefix)   // swiftlint:disable:this force_try

    /// Lines grouped into entries. A line that neither starts like an entry nor has a level of its own belongs to the
    /// one above it.
    public static func entries(_ text: String) -> [Entry] {
        var out: [Entry] = []
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isLineBreak) {
            let level = level(of: line)
            let head = String(line.prefix(200))
            let isIndented = line.first == " " || line.first == "\t" || line.isEmpty
            let begins = !isIndented && (level != nil || start.firstMatch(in: head, range: NSRange(location: 0, length: (head as NSString).length)) != nil)
            if begins || out.isEmpty { out.append(Entry(level: level, lines: [line])) } else { out[out.count - 1].lines.append(line) }
        }
        return out
    }

    public static func counts(_ entries: [Entry]) -> (errors: Int, warnings: Int) {
        (entries.count { $0.level == .error }, entries.count { $0.level == .warning })
    }
}
