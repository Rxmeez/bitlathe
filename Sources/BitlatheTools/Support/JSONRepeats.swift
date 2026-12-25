import Foundation
import BitlatheCore

/// Keys that stand more than once in the same object. JSON allows it, and nearly every program that reads it keeps only the
/// last one, so whoever wrote the first will wonder where it went.
enum JSONRepeats {
    struct Repeat: Equatable {
        let key: String
        /// Where the object is, as the filter writes it: "users[0]". Empty for the outermost.
        let path: String
        let count: Int
        let last: JSONValue
    }

    static func find(in value: JSONValue, path: String = "") -> [Repeat] {
        switch value {
        case .array(let items):
            return items.enumerated().flatMap { i, item in isLeaf(item) ? [] : find(in: item, path: path + "[\(i)]") }
        case .object(let pairs):
            var found = repeated(pairs.map(\.key)).map { key, places in Repeat(key: key, path: path, count: places.count, last: pairs[places.last!].value) }
            for pair in pairs where !isLeaf(pair.value) { found += find(in: pair.value, path: path.isEmpty ? pair.key : path + "." + pair.key) }
            return found
        default: return []
        }
    }

    private static func isLeaf(_ v: JSONValue) -> Bool {
        switch v { case .array, .object: false; default: true }
    }

    /// The keys there are several of, in the order they first appear.
    private static func repeated(_ keys: [String]) -> [(String, [Int])] {
        guard keys.count > 1, Set(keys).count < keys.count else { return [] }
        let places = Dictionary(grouping: keys.indices) { keys[$0] }
        return places.filter { $0.value.count > 1 }.sorted { $0.value[0] < $1.value[0] }.map { ($0.key, $0.value) }
    }

    static func warnings(_ found: [Repeat]) -> [String] {
        let shown = found.prefix(3).map { r in
            let times = r.count == 2 ? "twice" : "\(r.count) times", place = r.path.isEmpty ? "" : " in \(r.path)"
            var last = isLeaf(r.last) ? JSONSerializer.string(r.last) : ""
            if last.count > 40 { last = "" }
            return "“\(r.key)” is there \(times)\(place). \(r.count == 2 ? "Both" : "All") are kept here, but most programs read only the last one\(last.isEmpty ? "" : ": \(last)")."
        }
        let more = found.count - shown.count
        return shown + (more > 0 ? ["\(more) more \(more == 1 ? "key is" : "keys are") repeated in the same way."] : [])
    }

    /// Where the repeated keys stand in JSON that is known to be sound, in UTF-16 offsets.
    static func places(in json: String) -> [(range: Range<Int>, isLast: Bool)] {
        let text = json as NSString, tokens = JSONRepair.tokenRanges(in: json)
        var open: [(isObject: Bool, keys: [(String, Range<Int>)])] = [], found: [(range: Range<Int>, isLast: Bool)] = []
        for (i, token) in tokens.enumerated() {
            switch text.character(at: token.lowerBound) {
            case 0x7B: open.append((true, []))
            case 0x5B: open.append((false, []))
            case 0x7D, 0x5D:
                guard let done = open.popLast() else { return [] }
                for (_, places) in repeated(done.keys.map(\.0)) { found += places.map { (done.keys[$0].1, $0 == places.last) } }
            case 0x22 where i + 1 < tokens.count && text.character(at: tokens[i + 1].lowerBound) == 0x3A && open.last?.isObject == true:
                let raw = text.substring(with: NSRange(token))
                var key = String(raw.dropFirst().dropLast())
                if raw.contains("\\"), case .string(let plain)? = try? JSONParser.parse(raw) { key = plain }
                open[open.count - 1].keys.append((key, token))
            default: break
            }
        }
        return found.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }
}
