import Foundation
import BitlatheCore

/// Code in a language there is no formatter for: named, coloured, and left as it is.
public struct CodeViewerTool: DevTool {
    public static let id = "code.view"
    public static let name = "Code Viewer"
    public static let summary = "Read code in colour, with its language named"
    public static let category = ToolCategory.inspect
    public static let symbol = "chevron.left.forwardslash.chevron.right"
    public static let keywords = ["code", "source", "syntax", "highlight", "swift", "python", "go", "rust", "java", "kotlin", "ruby", "shell", "indent"]
    public static let io = ToolIO.text(.plain, .plain)
    public static let samples = [
        ToolSample("Swift", "struct User: Codable {\n    let id: Int\n    var name: String\n\n    // Shown in the list\n    var title: String { \"\\(id): \\(name)\" }\n}"),
        ToolSample("Python", "def add(a, b):\n    \"\"\"Adds two numbers.\"\"\"\n    return a + b\n\nprint(add(1, 2))  # 3"),
    ]

    private static let languages: [(name: String, language: CodeLanguage)] = [
        ("Swift", .swift), ("Python", .python), ("Go", .go), ("Rust", .rust), ("Kotlin", .kotlin), ("Java", .java), ("C", .c), ("C#", .csharp),
        ("Ruby", .ruby), ("PHP", .php), ("Shell script", .shell), ("Dockerfile", .shell), ("Makefile", .shell), ("Terraform", .ruby), ("nginx", .shell),
        ("Protocol Buffers", .c), ("JavaScript", .javascript), ("TypeScript", .typescript),
    ]
    public static let optionFields: [OptionField] = [
        .picker("language", "Language", [.init("auto", "Automatic")] + languages.map { .init($0.name, $0.name) }, default: "auto"),
        .toggle("outdent", "Remove shared indentation", help: "Moves a piece cut from the middle of a file to the left edge"),
    ]
    public struct Options: ToolOptions {
        public var language = "auto"
        public var outdent = false
        public init() {}
    }
    public init() {}

    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text
        guard !text.trimmed().isEmpty else { throw ToolError.emptyInput }
        let name = options.language == "auto" ? Detect.otherLanguage(text) : options.language
        let language = Self.languages.first { $0.name == name }?.language ?? .plain
        return ToolOutput(text: options.outdent ? Self.outdented(text) : text, language: language, metadata: [MetaRow("Language", name ?? "Not recognised")])
    }

    /// Without the white space that every line starts with.
    static func outdented(_ text: String) -> String {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isLineBreak)
        var shared: Substring?
        for line in lines where !line.allSatisfy(\.isWhitespace) {
            let lead = line.prefix { $0 == " " || $0 == "\t" }
            shared = shared.map { Substring($0.commonPrefix(with: lead)) } ?? lead
        }
        guard let count = shared?.count, count > 0 else { return text }
        return lines.map { $0.allSatisfy(\.isWhitespace) ? "" : $0.dropFirst(count) }.joined(separator: "\n")
    }

    public static func detect(_ s: String) -> DetectionScore? {
        guard !Detect.looksLikeStackTrace(s), !Detect.looksLikeLog(s), let name = Detect.codeName(s) else { return nil }
        return DetectionScore(0.85, name)
    }
}
