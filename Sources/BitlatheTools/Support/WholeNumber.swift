import Foundation

/// Whole numbers of any length, between their bytes (the most significant first) and their decimal digits.
enum WholeNumber {
    static func decimal(_ bytes: [UInt8]) -> String {
        var parts: [UInt64] = [0]      // billions, the least first
        for b in bytes {
            var carry = UInt64(b)
            for i in parts.indices { let n = parts[i] * 256 + carry; parts[i] = n % 1_000_000_000; carry = n / 1_000_000_000 }
            if carry > 0 { parts.append(carry) }
        }
        return String(parts[parts.count - 1]) + parts.dropLast().reversed().map { String(format: "%09llu", $0) }.joined()
    }

    static func bytes(_ digits: some StringProtocol) -> [UInt8] {
        var out: [UInt8] = []          // the least first
        for c in digits.utf8 where (48...57).contains(c) {
            var carry = Int(c) - 48
            for i in out.indices { let n = Int(out[i]) * 10 + carry; out[i] = UInt8(n & 0xFF); carry = n >> 8 }
            if carry > 0 { out.append(UInt8(carry)) }
        }
        return out.reversed()
    }

    /// One more than a run of digits: CBOR counts negative numbers from -1.
    static func successor(_ digits: String) -> String { step(digits, up: true) }
    static func predecessor(_ digits: String) -> String { step(digits, up: false) }

    private static func step(_ digits: String, up: Bool) -> String {
        var d = Array(digits.utf8), i = d.count - 1
        while i >= 0 {
            if up ? d[i] < 57 : d[i] > 48 { d[i] = up ? d[i] + 1 : d[i] - 1; break }
            d[i] = up ? 48 : 57
            i -= 1
        }
        if i < 0, up { d.insert(49, at: 0) }
        let s = String(decoding: d, as: UTF8.self).drop { $0 == "0" }
        return s.isEmpty ? "0" : String(s)
    }
}
