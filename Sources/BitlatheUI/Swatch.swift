import SwiftUI

/// A small colour sample with a hairline so white and transparent colours stay visible.
public struct SwatchDot: View {
    let color: Color
    var size: CGFloat = 18
    public init(color: Color, size: CGFloat = 18) {
        self.color = color
        self.size = size
    }
    public var body: some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(color)
            .background(CheckerboardBackground().clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous)))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Palette.text.opacity(0.15)))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    /// The colour of a value that is exactly a hex colour: #RGB, #RRGGBB or #RRGGBBAA.
    public static func color(in value: String) -> Color? {
        guard value.hasPrefix("#"), [4, 7, 9].contains(value.count) else { return nil }
        let digits = value.dropFirst()
        let hex = digits.count == 3 ? digits.map { "\($0)\($0)" }.joined() : String(digits)
        guard digits.allSatisfy(\.isHexDigit), let v = UInt64(hex.count == 6 ? hex + "FF" : hex, radix: 16) else { return nil }
        func part(_ shift: UInt64) -> Double { Double((v >> shift) & 0xFF) / 255 }
        return Color(.sRGB, red: part(24), green: part(16), blue: part(8), opacity: part(0))
    }
}
