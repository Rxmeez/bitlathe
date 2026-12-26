import Foundation

/// Finds a character in a long text without looking at every unit in Swift: line ends for the ruler, quotes in JSON that
/// is one line. A text of five megabytes is gone through while the window waits.
enum UnitScan {
    /// Calls `found` with each position, in order, until it returns false. For ASCII characters.
    static func positions(of unit: UInt8, in text: NSString, range: NSRange? = nil, _ found: (Int) -> Bool) {
        let range = range ?? NSRange(location: 0, length: text.length), size = 65_536
        let buffer = UnsafeMutablePointer<unichar>.allocate(capacity: size)
        defer { buffer.deallocate() }
        var base = range.location
        while base < NSMaxRange(range) {
            let n = min(size, NSMaxRange(range) - base)
            text.getCharacters(buffer, range: NSRange(location: base, length: n))
            let start = UnsafeRawPointer(buffer), end = start + n * 2
            var at = start
            while at < end, let hit = memchr(at, Int32(unit), end - at) {
                let offset = UnsafeRawPointer(hit) - start
                // Units are little-endian, so the character is an even byte with a zero after it.
                if offset.isMultiple(of: 2), buffer[offset / 2] == unichar(unit), !found(base + offset / 2) { return }
                at = start + offset + 1
            }
            base += n
        }
    }
}
