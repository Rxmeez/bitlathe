import Foundation

public extension Character {
    /// Swift takes "\r\n" for one character, which is not "\n". Text from Windows has no other line breaks, so a search
    /// for "\n" finds a single line in it.
    var isLineBreak: Bool { self == "\n" || self == "\r\n" }
}

public extension StringProtocol {
    /// Every line, empty ones too, however they end.
    var lines: [String] {
        let isOldMac = has(0x0D) && !has(0x0A)
        return split(omittingEmptySubsequences: false, whereSeparator: { (c: Character) -> Bool in isOldMac ? c == "\r" : c.isLineBreak }).map { String($0) }
    }
}

public extension StringProtocol {
    var hasNewline: Bool { has(0x0A) || has(0x0D) }

    /// Asked of whole documents on every key: `memchr` reads a megabyte in no time, `contains` does not.
    internal func has(_ byte: UInt8) -> Bool {
        utf8.withContiguousStorageIfAvailable { b in b.baseAddress.map { memchr($0, Int32(byte), b.count) != nil } ?? false } ?? utf8.contains(byte)
    }
}

/// How the lines of a text end, when that is not with "\n". Tools are written for "\n": they get the text that way, and
/// what they make of it ends its lines as the text did.
public struct LineEnding: Sendable, Equatable {
    private let isOldMac: Bool
    /// A few "\r\n" among many "\n" are the odd ones out: the result has none.
    private let isMinority: Bool

    /// Nil when there is nothing to do.
    public init?(of text: String) {
        guard text.has(0x0D) else { return nil }
        var pairs = 0, feeds = 0, previous: UInt8 = 0
        for b in text.utf8 {
            if b == 0x0A { if previous == 0x0D { pairs += 1 } else { feeds += 1 } }
            previous = b
        }
        // A return among line feeds is no line break: a progress bar writes over its own line with it.
        if pairs == 0, feeds > 0 { return nil }
        isOldMac = pairs == 0
        isMinority = feeds > pairs
    }

    public func removed(from text: String) -> String {
        isOldMac ? text.replacingOccurrences(of: "\r", with: "\n") : text.replacingOccurrences(of: "\r\n", with: "\n")
    }

    public func restored(to text: String) -> String {
        guard !isMinority, text.has(0x0A) else { return text }
        var out: [UInt8] = [], previous: UInt8 = 0
        out.reserveCapacity(text.utf8.count + text.utf8.count / 16)
        for b in text.utf8 {
            if b == 0x0A, previous != 0x0D { out.append(0x0D); if !isOldMac { out.append(b) } } else { out.append(b) }
            previous = b
        }
        return String(decoding: out, as: UTF8.self)
    }

    func restored(to payload: ToolPayload) -> ToolPayload { if case .text(let t) = payload { .text(restored(to: t)) } else { payload } }

    /// Places in the text without returns, as places in the text that has them.
    func moving(_ ranges: [Range<Int>], in text: String) -> [Range<Int>] {
        guard !isOldMac, !ranges.isEmpty else { return ranges }
        // Where each "\n" of a pair stands once the returns are gone; a place after it moves by one more.
        var feeds: [Int] = [], at = 0, previous: UInt16 = 0
        for u in text.utf16 {
            if u == 0x0A, previous == 0x0D { at -= 1; feeds.append(at) }
            at += 1
            previous = u
        }
        func moved(_ x: Int) -> Int {
            var lo = 0, hi = feeds.count
            while lo < hi { let mid = (lo + hi) / 2; if feeds[mid] < x { lo = mid + 1 } else { hi = mid } }
            return x + lo
        }
        return ranges.map { moved($0.lowerBound)..<moved($0.upperBound) }
    }

    /// Runs a tool on the text as it expects it, and hands the result back in the text's own terms.
    static func apart(_ input: ToolInput, _ run: (ToolInput) async throws -> ToolOutput) async throws -> ToolOutput {
        var input = input
        if case .text(let t)? = input.secondary, let e = LineEnding(of: t) { input.secondary = .text(e.removed(from: t)) }
        guard case .text(let text) = input.payload, let ending = LineEnding(of: text) else { return try await run(input) }
        let plain = ending.removed(from: text)
        input.written = text
        input.payload = .text(plain)
        if let s = input.selection { input.selection = ending.removing(s, from: text) }
        do {
            var out = try await run(input)
            let shown = out.payload.text
            out.payload = ending.restored(to: out.payload)
            out.whole = out.whole.map(ending.restored(to:))
            for i in out.facets.indices { out.facets[i].payload = ending.restored(to: out.facets[i].payload) }
            let inInput = out.annotations.filter { $0.target == .input }, inOutput = out.annotations.filter { $0.target == .output }
            let a = ending.moving(inInput.map(\.range), in: text), b = shown == out.payload.text ? inOutput.map(\.range) : ending.moving(inOutput.map(\.range), in: out.payload.text ?? "")
            out.annotations = zip(inInput + inOutput, a + b).map { note, range in var n = note; n.range = range; return n }
            return out
        } catch var e as ToolError {
            if let r = e.range { e.range = ending.moving([r], in: text)[0] }
            throw e
        }
    }

    private func removing(_ r: Range<Int>, from text: String) -> Range<Int> {
        guard !isOldMac else { return r }
        func moved(_ x: Int) -> Int {
            var pairs = 0, previous: UInt16 = 0
            for (i, u) in text.utf16.enumerated() where i < x { if u == 0x0A, previous == 0x0D { pairs += 1 }; previous = u }
            return x - pairs
        }
        return moved(r.lowerBound)..<max(moved(r.lowerBound), moved(r.upperBound))
    }
}
