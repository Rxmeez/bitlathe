import Foundation

/// What an emoji is called and what it is made of. The names are Unicode's, in small letters.
public enum Emoji {
    public struct Known: Sendable, Equatable {
        public let character: Character
        public let name: String
        public let codePoints: String
    }

    /// Every different emoji in a short text, in order. A long one has too many to name.
    public static func all(in text: String) -> [Known] {
        guard text.utf8.count <= 400 else { return [] }
        var out: [Known] = []
        for c in text where isEmoji(c) && !out.contains(where: { $0.character == c }) {
            out.append(Known(character: c, name: name(c), codePoints: c.unicodeScalars.map { String(format: "U+%04X", $0.value) }.joined(separator: " ")))
        }
        return out
    }

    public static func isEmoji(_ c: Character) -> Bool {
        guard let first = c.unicodeScalars.first else { return false }
        return first.properties.isEmojiPresentation || first.properties.isEmoji && c.unicodeScalars.contains { $0.value == 0xFE0F || $0.value == 0x20E3 }
    }

    /// Joins two pictures into one, as in a family. Not something hidden in the text.
    public static func isJoiner(_ scalars: [Unicode.Scalar], at i: Int) -> Bool {
        guard scalars[i].value == 0x200D, i > 0, i + 1 < scalars.count else { return false }
        let before = scalars[i - 1]
        return (before.properties.isEmoji || before.value == 0xFE0F) && scalars[i + 1].properties.isEmoji
    }

    public static func name(_ c: Character) -> String {
        let scalars = Array(c.unicodeScalars)
        if scalars.count == 2, scalars.allSatisfy({ (0x1F1E6...0x1F1FF).contains($0.value) }) {
            let code = String(String.UnicodeScalarView(scalars.compactMap { Unicode.Scalar($0.value - 0x1F1E6 + 65) }))
            return "flag of " + (Locale(identifier: "en_GB").localizedString(forRegionCode: code) ?? code)
        }
        if scalars.first?.value == 0x1F3F4, scalars.count > 3, scalars.last?.value == 0xE007F {
            let code = String(String.UnicodeScalarView(scalars.dropFirst().dropLast().compactMap { Unicode.Scalar($0.value - 0xE0000) }))
            return "flag of " + (["gbeng": "England", "gbsct": "Scotland", "gbwls": "Wales"][code] ?? code)
        }
        if scalars.last?.value == 0x20E3 { return "key \(scalars[0])" }
        let tones: [UInt32: String] = [0x1F3FB: "light skin", 0x1F3FC: "medium-light skin", 0x1F3FD: "medium skin", 0x1F3FE: "medium-dark skin", 0x1F3FF: "dark skin"]
        let parts = scalars.filter { ![0x200D, 0xFE0F].contains($0.value) }.map { tones[$0.value] ?? $0.properties.name?.lowercased() ?? String(format: "U+%04X", $0.value) }
        return parts.joined(separator: ", ")
    }
}
