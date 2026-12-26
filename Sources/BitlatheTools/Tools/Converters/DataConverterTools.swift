import Foundation
import BitlatheCore

// MARK: - YAML ⇄ JSON

public struct YAMLJSONTool: DevTool {
    public static let id = "convert.yaml-json"
    public static let name = "YAML ⇄ JSON"
    public static let summary = "Convert between YAML and JSON in either direction"
    public static let category = ToolCategory.convert
    public static let symbol = "arrow.left.arrow.right.square"
    public static let keywords = ["yaml", "yml", "json", "convert"]
    public static let samples = [ToolSample("YAML → JSON", "name: Bitlathe\nfeatures:\n  - fast\n  - offline\nversion: 1.0\nstable: true"),
                                 ToolSample("JSON → YAML", #"{"name":"Bitlathe","features":["fast","offline"],"nested":{"ok":true}}"#, options: ["direction": .string("json2yaml")])]
    public static let optionFields: [OptionField] = [
        .segmented("direction", "Direction", [.init("auto", "Auto"), .init("yaml2json", "YAML → JSON"), .init("json2yaml", "JSON → YAML")], default: "auto"),
        .picker("indent", "Indent", [.init("2", "2 spaces"), .init("4", "4 spaces")], default: "2"),
        .toggle("sortKeys", "Sort keys"),
    ]
    public struct Options: ToolOptions {
        public var direction = "auto"
        public var indent = "2"
        public var sortKeys = false
        public init() {}
    }
    public init() {}
    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text
        guard !text.trimmed().isEmpty else { throw ToolError.emptyInput }
        let toJSON: Bool = switch options.direction {
        case "yaml2json": true
        case "json2yaml": false
        default: !Detect.looksLikeJSON(text.trimmed())
        }
        let indent = Int(options.indent) ?? 2
        if toJSON {
            let (docs, notes) = try YAMLBridge.read(text)
            let (v, warnings) = (docs.count == 1 ? docs[0] : .array(docs)).inJSON()
            var o = JSONSerializerOptions()
            o.indent = indent
            o.sortKeys = options.sortKeys
            return ToolOutput(text: JSONSerializer.string(v, options: o), language: .json, metadata: [MetaRow("Documents", "\(docs.count)")], warnings: warnings + notes)
        } else {
            let v = try JSONParser.parse(text, options: .json5)
            return ToolOutput(text: try YAMLBridge.serialize(v, indent: indent, sortKeys: options.sortKeys), language: .yaml)
        }
    }
    public static func detect(_ s: String) -> DetectionScore? {
        guard let y = YAMLFormatTool.detect(s), y.confidence >= 0.7 else { return nil }
        return DetectionScore(min(0.6, y.confidence - 0.1), "YAML → JSON")
    }
}

// MARK: - JSON ⇄ CSV

public struct JSONCSVTool: DevTool {
    public static let id = "convert.json-csv"
    public static let name = "JSON ⇄ CSV"
    public static let summary = "Convert arrays of objects to CSV/TSV and back"
    public static let category = ToolCategory.convert
    public static let symbol = "tablecells"
    public static let keywords = ["json", "csv", "tsv", "table", "spreadsheet", "convert"]
    public static let samples = [ToolSample("JSON → CSV", #"[{"id":1,"name":"Ada","langs":["en","fr"]},{"id":2,"name":"Linus","address":{"city":"Portland"}}]"#),
                                 ToolSample("CSV → JSON", "id,name,active\n1,Ada,true\n2,\"Smith, John\",false", options: ["direction": .string("csv2json")])]
    public static let optionFields: [OptionField] = [
        .segmented("direction", "Direction", [.init("auto", "Auto"), .init("json2csv", "JSON → CSV"), .init("csv2json", "CSV → JSON")], default: "auto"),
        .picker("delimiter", "Delimiter", [.init("auto", "Auto"), .init(",", "Comma"), .init("\t", "Tab"), .init(";", "Semicolon"), .init("|", "Pipe")], default: "auto"),
        .toggle("flatten", "Flatten nested", default: true, help: "address.city style columns for nested objects"),
        .toggle("header", "First row is header", default: true, visibleWhen: ("direction", ["auto", "csv2json"])),
        .segmented("rows", "Rows as", [.init("objects", "Objects"), .init("markdown", "Markdown table")], default: "objects", visibleWhen: ("direction", ["auto", "csv2json"])),
        .toggle("typed", "Infer types", default: true, visibleWhen: ("direction", ["auto", "csv2json"])),
    ]
    public struct Options: ToolOptions {
        public var direction = "auto"
        public var delimiter = "auto"
        public var flatten = true
        public var header = true
        public var rows = "objects"
        public var typed = true
        public init() {}
    }
    public init() {}
    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text
        guard !text.trimmed().isEmpty else { throw ToolError.emptyInput }
        let toCSV: Bool = switch options.direction {
        case "json2csv": true
        case "csv2json": false
        default: Detect.looksLikeJSON(text.trimmed())
        }
        if toCSV {
            let v = try JSONParser.parse(text, options: .json5)
            let rowsIn: [JSONValue]
            switch v {
            case .array(let a): rowsIn = a
            case .object(let o):
                if let first = o.first(where: { $0.value.arrayValue != nil }), o.count == 1 { rowsIn = first.value.arrayValue ?? [] } else { rowsIn = [v] }
            default: throw ToolError("Expected an array of objects", hint: "CSV needs rows; wrap the value in [ ]")
            }
            var columns: [String] = []
            var flatRows: [[String: String]] = []
            for r in rowsIn {
                var flat: [String: String] = [:]
                Self.flatten(r, prefix: "", flatten: options.flatten, into: &flat, order: &columns)
                flatRows.append(flat)
            }
            let delim: Character = options.delimiter == "auto" ? "," : Character(options.delimiter)
            let out = CSV.write(header: columns, rows: flatRows.map { row in columns.map { row[$0] ?? "" } }, delimiter: delim)
            return ToolOutput(text: out, language: .csv, metadata: [MetaRow("Rows", "\(flatRows.count)"), MetaRow("Columns", "\(columns.count)")])
        } else {
            let table = try CSV.parse(text, delimiter: options.delimiter == "auto" ? nil : Character(options.delimiter), hasHeader: options.header)
            if options.rows == "markdown" {
                return ToolOutput(text: Self.markdown(table), language: .markdown, metadata: [MetaRow("Rows", "\(table.rows.count)"), MetaRow("Columns", "\(table.header.count)")])
            }
            let objects: [JSONValue] = table.rows.map { row in
                .object(zip(table.header, row).map { (key: $0, value: options.typed ? CSV.typed($1) : .string($1)) })
            }
            var o = JSONSerializerOptions()
            o.indent = 2
            return ToolOutput(text: JSONSerializer.string(.array(objects), options: o), language: .json,
                              metadata: [MetaRow("Rows", "\(table.rows.count)"), MetaRow("Columns", "\(table.header.count)"), MetaRow("Delimiter", table.delimiter == "\t" ? "tab" : String(table.delimiter))])
        }
    }

    /// The columns padded to one width, so the table reads as one in its source too.
    static func markdown(_ table: CSV.Table) -> String {
        func cell(_ s: String) -> String { s.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\r\n", with: "<br>").replacingOccurrences(of: "\n", with: "<br>") }
        let head = table.header.map(cell), rows = table.rows.map { r in head.indices.map { $0 < r.count ? cell(r[$0]) : "" } }
        let widths = head.indices.map { c in min(40, max(3, head[c].count, rows.prefix(2000).map { $0[c].count }.max() ?? 0)) }
        func line(_ cells: [String]) -> String { "| " + cells.enumerated().map { i, s in s + String(repeating: " ", count: max(0, widths[i] - s.count)) }.joined(separator: " | ") + " |" }
        return ([line(head), line(widths.map { String(repeating: "-", count: $0) })] + rows.map(line)).joined(separator: "\n")
    }

    static func flatten(_ v: JSONValue, prefix: String, flatten: Bool, into out: inout [String: String], order: inout [String]) {
        switch v {
        case .object(let o) where flatten || prefix.isEmpty:
            for (k, val) in o { Self.flatten(val, prefix: prefix.isEmpty ? k : "\(prefix).\(k)", flatten: flatten, into: &out, order: &order) }
        case .array(let a) where flatten && a.allSatisfy({ $0.objectValue != nil || $0.arrayValue != nil }):
            for (i, val) in a.enumerated() { Self.flatten(val, prefix: "\(prefix)[\(i)]", flatten: flatten, into: &out, order: &order) }
        default:
            let key = prefix.isEmpty ? "value" : prefix
            if !order.contains(key) { order.append(key) }
            switch v {
            case .string(let s): out[key] = s
            case .null: out[key] = ""
            case .array, .object: out[key] = JSONSerializer.string(v, options: .minified)
            default: out[key] = XMLJSON.scalar(v)
            }
        }
    }

    public static func detect(_ s: String) -> DetectionScore? {
        guard s.contains("\n"), !s.hasPrefix("{"), !s.hasPrefix("["), !s.hasPrefix("<") else { return nil }
        guard Detect.otherLanguage(s) == nil, !Detect.looksLikeLog(s) else { return nil }
        // A Markdown or psql table has a ruled line under its header.
        guard s.range(of: "(?m)^[ \\t]*\\|?[ \\t]*:?-{3,}:?[ \\t]*[|+]", options: .regularExpression) == nil else { return nil }
        let sample = String(s.prefix(32 * 1024))
        guard let delim = [Character("\t"), ";", "|", ","].first(where: { d in
            let header = sample.prefix { $0 != "\n" }
            return header.contains(d) && (d != ";" || (header.last != ";" && !sample.contains("{")))       // a line of code ends in one
        }) else { return nil }
        // Count columns the way the parser does, so a comma inside quotes is not a column.
        // "Dear Ada, thank you for your letter" has commas too: long cells after ", " are clauses.
        // Under a short header, "Lamp, a small light for the desk" is a cell all the same.
        let header = sample.prefix { !$0.isNewline }
        let isHeader = header.last.map { !".!?:,".contains($0) } == true && header.split(separator: delim).allSatisfy { $0.split(separator: " ").count <= 2 }
        let longest = delim == "," && sample.contains(", ") ? (isHeader ? 10 : 4) : 6
        var widths: [Int] = [], width = 1, quoted = false, cells = 0, wordy = 0, words = 1
        for c in sample {
            if quoted { if c == "\"" { quoted = false }; continue }
            switch c {
            case "\"": quoted = true
            case delim: width += 1; cells += 1; if words > longest { wordy += 1 }; words = 1
            case "\n", "\r\n": widths.append(width); width = 1; cells += 1; if words > longest { wordy += 1 }; words = 1
            case " ": words += 1
            default: break
            }
        }
        // The last row may be cut off, or have lost its empty last cells to trimming.
        let last = width
        guard let first = widths.first, first >= 2, last >= 2, last <= first || s.utf8.count > sample.utf8.count else { return nil }
        guard widths.allSatisfy({ $0 == first }), wordy * 5 <= cells else { return nil }
        let rows = widths.count + 1
        if delim == "," {
            if last != first, rows < 4 { return nil }
            // "Bread, milk" over two lines is a sentence; so is "key: a, b".
            if rows < 3, sample.contains(", ") { return nil }
            if first == 2, sample.contains(": ") { return nil }
            if sample.contains("{") || sample.contains(";\n") { return nil }
            if isWriting(sample) { return nil }
        }
        return DetectionScore(rows >= 3 ? 0.8 : 0.65, "CSV rows → JSON", options: ["direction": .string("csv2json")])
    }

    private static let openers: Set<String> = Set("""
        yes no ok okay well wait yeah yep nope right sure thanks thank cheers regards best hi hello hey dear morning evening welcome sorry please \
        first second then next last lastly finally now today so also still however otherwise honestly actually sadly luckily goodbye bye
        """.split(separator: " ").map(String.init))
    private static let joiners: Set<String> = Set("and but or so then if when while because which who where as though although unless since that not nor yet i we you he she it they".split(separator: " ").map(String.init))
    private static let small: Set<String> = Set("the a an is are was were be been am do does did has have had will would can could should i i'm i'd we you he she it it's they this that these in on at to of for by from with if as so my your our".split(separator: " ").map(String.init))

    /// "We shipped it, finally.\nIt was late, but fine." has a comma in each line and is no table. People put a space
    /// after a comma, begin what follows it with a small word, and end a line with a full stop; rows do little of it.
    static func isWriting(_ s: String) -> Bool {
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

// MARK: - JSON ⇄ TOML

public struct JSONTOMLTool: DevTool {
    public static let id = "convert.json-toml"
    public static let name = "JSON ⇄ TOML"
    public static let summary = "Convert between JSON and TOML"
    public static let category = ToolCategory.convert
    public static let symbol = "doc.text.below.ecg"
    public static let keywords = ["json", "toml", "convert", "cargo", "pyproject"]
    public static let samples = [ToolSample("TOML → JSON", "title = \"Example\"\n[owner]\nname = \"Tom\"\n[database]\nports = [8000, 8001]\nenabled = true"),
                                 ToolSample("JSON → TOML", #"{"package":{"name":"bl","version":"0.1.0"},"dependencies":{"serde":"1"}}"#, options: ["direction": .string("json2toml")])]
    public static let optionFields: [OptionField] = [
        .segmented("direction", "Direction", [.init("auto", "Auto"), .init("toml2json", "TOML → JSON"), .init("json2toml", "JSON → TOML")], default: "auto"),
    ]
    public struct Options: ToolOptions {
        public var direction = "auto"
        public init() {}
    }
    public init() {}
    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text
        guard !text.trimmed().isEmpty else { throw ToolError.emptyInput }
        let toJSON: Bool = switch options.direction {
        case "toml2json": true
        case "json2toml": false
        default: !Detect.looksLikeJSON(text.trimmed())
        }
        if toJSON {
            let (v, warnings) = try TOMLBridge.parse(text).inJSON()
            return ToolOutput(text: JSONSerializer.string(v), language: .json, warnings: warnings)
        }
        let value = try JSONParser.parse(text, options: .json5)
        let dropped = Self.nullCount(value)
        let toml = try TOMLBridge.serialize(value)
        return ToolOutput(text: toml.text.trimmed(), language: .toml,
                          warnings: toml.warnings + (dropped == 0 ? [] : ["\(dropped) null value\(dropped == 1 ? " was" : "s were") omitted: TOML has no null"]))
    }

    static func nullCount(_ v: JSONValue) -> Int {
        switch v {
        case .null: 1
        case .array(let a): a.reduce(0) { $0 + nullCount($1) }
        case .object(let o): o.reduce(0) { $0 + nullCount($1.value) }
        default: 0
        }
    }
    public static func detect(_ s: String) -> DetectionScore? {
        guard let t = TOMLFormatTool.detect(s), t.confidence >= 0.8 else { return nil }
        return DetectionScore(0.55, "TOML → JSON")
    }
}

// MARK: - JSON ⇄ XML

public struct JSONXMLTool: DevTool {
    public static let id = "convert.json-xml"
    public static let name = "JSON ⇄ XML"
    public static let summary = "Convert between JSON and XML (attributes as @keys, text as #text)"
    public static let category = ToolCategory.convert
    public static let symbol = "chevron.left.forwardslash.chevron.right"
    public static let keywords = ["json", "xml", "convert", "soap", "plist"]
    public static let samples = [ToolSample("XML → JSON", "<library name=\"Main\"><book id=\"1\"><title>Dune</title><year>1965</year></book><book id=\"2\"><title>Emma</title></book></library>"),
                                 ToolSample("JSON → XML", #"{"note":{"@priority":"high","to":"Ada","body":"Hello"}}"#, options: ["direction": .string("json2xml")])]
    public static let optionFields: [OptionField] = [
        .segmented("direction", "Direction", [.init("auto", "Auto"), .init("xml2json", "XML → JSON"), .init("json2xml", "JSON → XML")], default: "auto"),
        .text("rootName", "Root", placeholder: "root", default: "root", visibleWhen: ("direction", ["auto", "json2xml"])),
        .text("attributesPrefix", "Attr prefix", placeholder: "@", default: "@", advanced: true),
        .text("textKey", "Text key", placeholder: "#text", default: "#text", advanced: true),
    ]
    public struct Options: ToolOptions {
        public var direction = "auto"
        public var rootName = "root"
        public var attributesPrefix = "@"
        public var textKey = "#text"
        public init() {}
    }
    public init() {}
    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text
        guard !text.trimmed().isEmpty else { throw ToolError.emptyInput }
        let toJSON: Bool = switch options.direction {
        case "xml2json": true
        case "json2xml": false
        default: text.trimmed().hasPrefix("<")
        }
        if toJSON {
            return ToolOutput(text: JSONSerializer.string(try XMLJSON.toJSON(text, attributesPrefix: options.attributesPrefix, textKey: options.textKey)), language: .json)
        }
        let v = try JSONParser.parse(text, options: .json5)
        let xml = XMLJSON.toXML(v, rootName: options.rootName.isEmpty ? "root" : options.rootName, attributesPrefix: options.attributesPrefix, textKey: options.textKey)
        return ToolOutput(text: xml.text, language: .xml, warnings: xml.warnings)
    }
}

// MARK: - JSON ⇄ Property List

public struct JSONPlistTool: DevTool {
    public static let id = "convert.json-plist"
    public static let name = "JSON ⇄ Property List"
    public static let summary = "Convert between JSON and XML or binary property lists"
    public static let category = ToolCategory.convert
    public static let symbol = "list.bullet.rectangle"
    public static let keywords = ["plist", "property list", "json", "xcode", "info.plist", "convert"]
    public static let io = ToolIO(input: .text, output: .text, acceptsFiles: true)
    public static let samples = [ToolSample("JSON → plist", #"{"CFBundleName":"Bitlathe","CFBundleVersion":"1","LSMinimumSystemVersion":"14.0","Features":["a","b"],"Sandboxed":true}"#),
                                 ToolSample("plist → JSON", "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n<plist version=\"1.0\"><dict><key>Name</key><string>Bitlathe</string><key>Count</key><integer>3</integer></dict></plist>")]
    public static let optionFields: [OptionField] = [
        .segmented("direction", "Direction", [.init("auto", "Auto"), .init("json2plist", "JSON → plist"), .init("plist2json", "plist → JSON")], default: "auto"),
        .segmented("format", "Format", [.init("xml", "XML"), .init("binary", "Binary")], default: "xml", visibleWhen: ("direction", ["auto", "json2plist"])),
    ]
    public struct Options: ToolOptions {
        public var direction = "auto"
        public var format = "xml"
        public init() {}
    }
    public init() {}
    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let data = input.data
        guard !data.isEmpty else { throw ToolError.emptyInput }
        let text = input.payload.text ?? ""
        let isBinaryPlist = data.starts(with: Array("bplist".utf8))
        let toPlist: Bool = switch options.direction {
        case "json2plist": true
        case "plist2json": false
        default: !(isBinaryPlist || text.contains("<plist") || text.trimmed().hasPrefix("<?xml"))
        }
        if toPlist {
            let v = try JSONParser.parse(text, options: .json5)
            let obj = v.foundationObject
            guard PropertyListSerialization.propertyList(obj, isValidFor: .xml) else {
                throw ToolError("This JSON cannot be a property list", hint: "Property lists cannot contain null values")
            }
            let fmt: PropertyListSerialization.PropertyListFormat = options.format == "binary" ? .binary : .xml
            let out = try PropertyListSerialization.data(fromPropertyList: obj, format: fmt, options: 0)
            if fmt == .binary { return ToolOutput(.data(out), metadata: [MetaRow("Size", ByteFormatter.string(out.count))], suggestedFileName: "output.plist") }
            return ToolOutput(text: String(decoding: out, as: UTF8.self).trimmed(), language: .xml)
        }
        var fmt = PropertyListSerialization.PropertyListFormat.xml
        let obj: Any
        do { obj = try PropertyListSerialization.propertyList(from: data, options: [], format: &fmt) } catch {
            throw ToolError("Invalid property list: \((error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String ?? error.localizedDescription)")
        }
        return ToolOutput(text: JSONSerializer.string(JSONValue(foundation: obj)), language: .json,
                          metadata: [MetaRow("Source format", fmt == .binary ? "Binary" : (fmt == .openStep ? "OpenStep" : "XML"))])
    }
    public static func detect(_ s: String) -> DetectionScore? {
        if s.contains("<plist") || s.hasPrefix("bplist") { return DetectionScore(0.95, "Property list") }
        return nil
    }
}

// MARK: - JSON ⇄ query string

public struct JSONQueryStringTool: DevTool {
    public static let id = "convert.json-query"
    public static let name = "JSON ⇄ Query String"
    public static let summary = "Convert URL query strings to JSON and back (supports a[b]=1 and a[]=1)"
    public static let category = ToolCategory.convert
    public static let symbol = "questionmark.square"
    public static let keywords = ["query", "querystring", "url", "params", "form", "json", "convert"]
    public static let samples = [ToolSample("Query → JSON", "page=2&sort=name&filter[status]=active&tags[]=a&tags[]=b&q=hello%20world"),
                                 ToolSample("JSON → query", #"{"page":2,"filter":{"status":"active"},"tags":["a","b"]}"#, options: ["direction": .string("json2query")])]
    public static let optionFields: [OptionField] = [
        .segmented("direction", "Direction", [.init("auto", "Auto"), .init("query2json", "Query → JSON"), .init("json2query", "JSON → Query")], default: "auto"),
        .toggle("typed", "Infer types", default: true),
    ]
    public struct Options: ToolOptions {
        public var direction = "auto"
        public var typed = true
        public init() {}
    }
    public init() {}
    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        var text = input.text.trimmed()
        guard !text.isEmpty else { throw ToolError.emptyInput }
        let toJSON: Bool = switch options.direction {
        case "query2json": true
        case "json2query": false
        default: !Detect.looksLikeJSON(text)
        }
        if toJSON {
            if let q = text.firstIndex(of: "?"), text.contains("://") || text.hasPrefix("?") { text = String(text[text.index(after: q)...]) }
            if let h = text.firstIndex(of: "#") { text = String(text[..<h]) }
            if text.contains(/^\w+:\/\/[^=&]*$/) { throw ToolError("This address has no query", hint: "A query comes after a ?, as in ?page=2") }
            var root: [(key: String, value: JSONValue)] = []
            for pair in text.split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                let key = Self.decode(String(kv[0]))
                let raw = kv.count > 1 ? Self.decode(String(kv[1])) : ""
                // "a=" is an empty text. Only "a" on its own has no value.
                let value: JSONValue = kv.count > 1 && raw.isEmpty ? .string("") : options.typed ? CSV.typed(raw) : .string(raw)
                Self.insert(path: Self.parseKey(key), value: value, into: &root)
            }
            root = root.map { ($0.key, Self.listed($0.value)) }
            return ToolOutput(text: JSONSerializer.string(.object(root)), language: .json, metadata: [MetaRow("Parameters", "\(text.split(separator: "&").count)")])
        }
        let v = try JSONParser.parse(text, options: .json5)
        guard case .object(let o) = v else { throw ToolError("Expected a JSON object") }
        var parts: [String] = []
        for (k, val) in o { Self.flatten(val, key: k, into: &parts) }
        func hasEmpty(_ v: JSONValue) -> Bool { switch v { case .array(let a): a.isEmpty || a.contains(where: hasEmpty); case .object(let o): o.isEmpty || o.contains { hasEmpty($0.value) }; default: false } }
        return ToolOutput(text: parts.joined(separator: "&"), warnings: o.contains { hasEmpty($0.value) } ? ["Empty lists and objects are left out, as a query has no way to write them"] : [])
    }

    /// a[0]=x&a[1]=y is a list with its places written out.
    static func listed(_ v: JSONValue) -> JSONValue {
        switch v {
        case .array(let a): return .array(a.map(listed))
        case .object(let o):
            let inner = o.map { (key: $0.key, value: listed($0.value)) }
            let isList = !inner.isEmpty && Set(inner.map(\.key)) == Set((0..<inner.count).map(String.init))
            return isList ? .array(inner.sorted { Int($0.key)! < Int($1.key)! }.map(\.value)) : .object(inner)
        default: return v
        }
    }

    /// A % that starts no code, as in "100%", stays, and what follows it is still read.
    static func decode(_ s: String) -> String {
        let plain = s.replacingOccurrences(of: "+", with: " ")
        return plain.removingPercentEncoding ?? plain.replacing(/%(?![0-9a-fA-F]{2})/, with: "%25").removingPercentEncoding ?? plain
    }
    static func encode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    static func parseKey(_ key: String) -> [String] {
        guard let b = key.firstIndex(of: "["), b > key.startIndex else { return [key] }
        let parts = key[b...].matches(of: /\[([^\]]*)\]/).map { String($0.1) }
        return parts.isEmpty ? [key] : [String(key[..<b])] + parts
    }

    /// a[] is the next free place in a, which is what makes a[][x]=1&a[][x]=2 two items. `listed` turns the places into lists.
    static func insert(path: [String], value: JSONValue, into obj: inout [(key: String, value: JSONValue)]) {
        guard let first = path.first else { return }
        let rest = Array(path.dropFirst()), at = obj.firstIndex { $0.key == first }
        guard !rest.isEmpty else {
            guard let at else { obj.append((key: first, value: value)); return }
            // a=1&a=2
            if case .array(let list) = obj[at].value { obj[at].value = .array(list + [value]) } else { obj[at].value = .array([obj[at].value, value]) }
            return
        }
        var child: [(key: String, value: JSONValue)] = switch at.map({ obj[$0].value }) {
        case nil: []
        case .object(let o)?: o
        case .array(let a)?: a.enumerated().map { (String($0.offset), $0.element) }
        case let v?: [("0", v)]
        }
        let next = rest[0].isEmpty ? [String((child.compactMap { Int($0.key) }.max() ?? -1) + 1)] + rest.dropFirst() : rest
        insert(path: next, value: value, into: &child)
        if let at { obj[at].value = .object(child) } else { obj.append((key: first, value: .object(child))) }
    }

    static func flatten(_ v: JSONValue, key: String, into parts: inout [String]) {
        switch v {
        case .object(let o): for (k, val) in o { flatten(val, key: "\(key)[\(k)]", into: &parts) }
        case .array(let a):
            // In a[][x]=1&a[][y]=2 nobody can tell where one item ends, so items that hold more than a value are numbered.
            let isDeep = a.contains { switch $0 { case .array, .object: true; default: false } }
            for (i, val) in a.enumerated() { flatten(val, key: isDeep ? "\(key)[\(i)]" : "\(key)[]", into: &parts) }
        case .null: parts.append(encode(key))
        default: parts.append("\(encode(key))=\(encode(XMLJSON.scalar(v)))")
        }
    }

    public static func detect(_ s: String) -> DetectionScore? {
        guard Detect.isSingleLine(s), s.contains("="), !s.contains("://"), !s.contains(" ") else { return nil }
        // From an address bar: "?utm_source=news&id=42".
        let q = s.hasPrefix("?") ? String(s.dropFirst()) : s
        guard q.range(of: "^[^=&?#]+=[^&]*(&[^=&]+=[^&]*)+$", options: .regularExpression) != nil else { return nil }
        return DetectionScore(0.85, "Query string parameters")
    }
}
