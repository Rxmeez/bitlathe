import Foundation

extension Detect {
    private static let openers: Set<String> = Set("""
        yes no ok okay well wait yeah yep nope right sure thanks thank cheers regards best hi hello hey dear morning evening welcome sorry please \
        first second then next last lastly finally now today so also still however otherwise honestly actually sadly luckily goodbye bye
        """.split(separator: " ").map(String.init))
    private static let joiners: Set<String> = Set("and but or so then if when while because which who where as though although unless since that not nor yet i we you he she it they".split(separator: " ").map(String.init))
    private static let small: Set<String> = Set("the a an is are was were be been am do does did has have had will would can could should i i'm i'd we you he she it it's they this that these in on at to of for by from with if as so my your our".split(separator: " ").map(String.init))

    /// "We shipped it, finally.\nIt was late, but fine." has a comma in each line and is no table. People put a space
    /// after a comma, begin what follows it with a small word, and end a line with a full stop; rows do little of it.
    public static func isWriting(_ s: String) -> Bool {
        var rows: [[String]] = [[""]], quoted = false
        let chars = Array(s)
        for (i, c) in chars.enumerated() {
            // A quote opens a cell only where one starts: he said it was "done", and left.
            if quoted { if c == "\"" { quoted = false }; continue }
            switch c {
            case "\"" where rows[rows.count - 1].last?.allSatisfy(\.isWhitespace) == true: quoted = true; rows[rows.count - 1][rows[rows.count - 1].count - 1] += "Q"
            case ",":
                let next = i + 1 < chars.count ? chars[i + 1] : "\n"
                // Programs that write tables leave no space. The comma of 1,000 says nothing.
                if !next.isWhitespace { if next.isNumber, i > 0, chars[i - 1].isNumber { continue }; return false }
                rows[rows.count - 1].append("")
            case "\n", "\r\n": rows.append([""])
            default: rows[rows.count - 1][rows[rows.count - 1].count - 1].append(c)
            }
        }
        rows = rows.map { $0.map { $0.trimmingCharacters(in: .whitespaces) } }.filter { $0 != [""] }
        guard rows.count >= 2 else { return false }
        func words(_ cell: String) -> [String] { cell.lowercased().replacingOccurrences(of: "’", with: "'").split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init) }
        func isValue(_ cell: String) -> Bool { cell.contains(where: \.isNumber) && !cell.contains(" ") || ["true", "false", "null", "yes", "no"].contains(cell.lowercased()) && cell != cell.capitalized }
        if rows.dropFirst().count(where: { $0.contains(where: isValue) }) * 2 > rows.count - 1 { return false }
        func ends(_ row: [String]) -> Bool { row.last.map { $0.isEmpty || ".!?:…".contains($0.last ?? " ") } ?? false }
        func speaks(_ row: [String]) -> Bool {
            let first = words(row[0])
            return first.first.map(openers.contains) == true || first.contains(where: small.contains) || row.dropFirst().contains { words($0).first.map(joiners.contains) == true }
        }
        // name, note / Ada, Went to the sea. / Sam, Stayed at home.
        if !ends(rows[0]), !speaks(rows[0]), rows[0].allSatisfy({ words($0).count <= 3 }),
           rows.dropFirst().allSatisfy({ row in !speaks(row) && row.allSatisfy { $0.first?.isLowercase != true } }) { return false }
        return rows.count(where: { ends($0) || speaks($0) }) * 5 >= rows.count * 3
    }
}
