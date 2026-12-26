import Foundation
import BitlatheCore

public struct SQLFormatTool: DevTool {
    public static let id = "sql.format"
    public static let name = "SQL Formatter"
    public static let summary = "Format SQL for PostgreSQL, MySQL, BigQuery, Snowflake, SQLite and more"
    public static let category = ToolCategory.format
    public static let symbol = "cylinder.split.1x2"
    public static let keywords = ["sql", "query", "postgres", "mysql", "bigquery", "snowflake", "sqlite", "format", "beautify"]
    public static let io = ToolIO.text(.sql, .sql)
    public static let samples = [ToolSample("Join", "select u.id, u.name, count(o.id) as orders from users u left join orders o on o.user_id = u.id where u.active = true group by u.id, u.name having count(o.id) > 1 order by orders desc limit 10;")]
    public static let optionFields: [OptionField] = [
        .picker("dialect", "Dialect", [.init("sql", "Standard"), .init("postgresql", "PostgreSQL"), .init("mysql", "MySQL"), .init("mariadb", "MariaDB"),
                                       .init("bigquery", "BigQuery"), .init("snowflake", "Snowflake"), .init("sqlite", "SQLite"), .init("tsql", "T-SQL"),
                                       .init("plsql", "PL/SQL"), .init("redshift", "Redshift"), .init("spark", "Spark"), .init("trino", "Trino"), .init("db2", "Db2")], default: "sql"),
        .segmented("keywordCase", "Keywords", [.init("preserve", "As is"), .init("upper", "UPPER"), .init("lower", "lower")], default: "upper"),
        .picker("indent", "Indent", [.init("2", "2 spaces"), .init("4", "4 spaces"), .init("tab", "Tab")], default: "2"),
        .toggle("minify", "Minify"),
        .picker("indentStyle", "Style", [.init("standard", "Standard"), .init("tabularLeft", "Tabular left"), .init("tabularRight", "Tabular right")], default: "standard", advanced: true),
        .picker("logicalOperatorNewline", "AND/OR", [.init("before", "Before"), .init("after", "After")], default: "before", advanced: true),
        .stepper("linesBetweenQueries", "Lines between queries", min: 0, max: 5, default: 1, advanced: true),
    ]
    public struct Options: ToolOptions {
        public var dialect = "sql"
        public var keywordCase = "upper"
        public var indent = "2"
        public var minify = false
        public var indentStyle = "standard"
        public var logicalOperatorNewline = "before"
        public var linesBetweenQueries = 1
        public init() {}
    }
    public init() {}

    public func run(_ input: ToolInput, options: Options) async throws -> ToolOutput {
        let text = input.text
        guard !text.trimmed().isEmpty else { throw ToolError.emptyInput }
        if options.minify {
            let short = Minify.sql(text, dialect: options.dialect)
            return ToolOutput(text: short.text, language: .sql, warnings: Minify.commentsLeftOut(short.comments))
        }
        let dialect = options.dialect == "sql" ? Self.grammar(for: text) : options.dialect
        var cfg: [String: Any] = [
            "language": dialect,
            "keywordCase": options.keywordCase,
            "dataTypeCase": options.keywordCase,
            "functionCase": options.keywordCase,
            "tabWidth": options.indent == "tab" ? 4 : (Int(options.indent) ?? 2),
            "useTabs": options.indent == "tab",
            "indentStyle": options.indentStyle,
            "logicalOperatorNewline": options.logicalOperatorNewline,
            "linesBetweenQueries": options.linesBetweenQueries,
        ]
        // dbt and shell scripts fill these in before the database sees them.
        if text.contains("{{") || text.contains("{%") || text.contains("{#") || text.contains("${") {
            cfg["paramTypes"] = ["custom": [#"\{\{[\s\S]*?\}\}"#, #"\{%[\s\S]*?%\}"#, #"\{#[\s\S]*?#\}"#, #"\$\{[^}\n]*\}"#].map { ["regex": $0] }]
        }
        let cfgJSON = String(decoding: try JSONSerialization.data(withJSONObject: cfg), as: UTF8.self)
        var out: String
        do {
            out = try await JSRuntime.shared.evaluate("return sqlFormatter.format(__source, \(cfgJSON));", in: JSBundles.sqlFormatter, arguments: ["__source": text])
        } catch let e as ToolError { throw PlainErrors.sql(e) }
        guard let named = Minify.sqlNames(of: text, in: out, dialect: dialect) else {
            throw ToolError("This SQL cannot be formatted without changing it", hint: "Choose your database under Dialect. The original is unchanged")
        }
        out = named
        let statements = out.split(separator: ";").filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        return ToolOutput(text: out, language: .sql, metadata: [MetaRow("Statements", "\(statements)")])
    }

    /// The dialect to read "standard" SQL with. Some spellings belong to one database, and read as anything else they would be refused, or
    /// come apart: E'a\nb' would become a column E called 'a\nb'.
    static func grammar(for text: String) -> String {
        let bare = text.replacing(/--[^\n]*|\/\*[\s\S]*?\*\/|(\b[eE])?'(?:[^']|'')*'|"[^"]*"/) { $0.1 == nil ? "''" : "E''" }
        if bare.contains(/\$(?:[A-Za-z_]\w*)?\$|\bE''|::\s*[A-Za-z"]|\$\d|->>|@>|<@|\bARRAY\s*\[|[\w)]\[\d*\]/.ignoresCase()) { return "postgresql" }
        if bare.contains(/(?:^|[\s.,(])\[[A-Za-z_][\w $]*\]/) { return "tsql" }
        if bare.contains("`") { return "mysql" }
        return "sql"
    }

    public static func detect(_ s: String) -> DetectionScore? {
        // Every SQL verb is also an English one ("select the best option", "update the readme"), so the verb alone says
        // nothing: what follows has to have the shape of a statement.
        var text = String(s.prefix(4096))
        while let r = text.range(of: "^\\s*(--[^\\n]*(\\n|$)|/\\*[\\s\\S]*?\\*/)", options: .regularExpression) { text.removeSubrange(r) }
        text = text.trimmed()
        func has(_ p: String) -> Bool { text.range(of: p, options: [.regularExpression, .caseInsensitive]) != nil }
        if let r = text.range(of: "^explain\\s+(analyze\\s+|query\\s+plan\\s+|\\([^)]*\\)\\s*)?", options: [.regularExpression, .caseInsensitive]) { text.removeSubrange(r) }
        let name = "[\\w.`\"\\[\\]$#@]+"
        let article = "(the|a|an|my|your|our|his|her|their|this|that|these|those|all|each|every)\\b(?=\\s+(?!from\\b|as\\b)\\w)"      // "select a, b" names a column
        let isStatement: Bool
        if has("^select\\b") {
            let columns = "^select\\s+((distinct|all)\\s+|top\\s*\\(?\\d+\\)?\\s+)*(\\*|\\(|'|-?\\d|@|:|case\\s+when\\b|\(name)\\s*(,|\\(|::|\\|\\||[-+*/]|$|;|(as|from)\\s))"
            let loud = text.hasPrefix("SELECT ") && text.contains(" FROM ")
            isStatement = (has(columns) || has("^select\\s+(distinct\\s+)?(\\*|\\(|'|-?\\d)") || loud) && !has("^select\\s+\(article)") && (!has("\\bfrom\\s+\(article)") || loud) && (has("\\bfrom\\b|\\(|\\d|'") )
        } else {
            isStatement = has("^insert\\s+(ignore\\s+|overwrite\\s+)?into\\s+\(name)\\s*(\\(|values\\b|select\\b|default\\b)")
                || has("^update\\s+(only\\s+)?\(name)(\\s+(as\\s+)?\\w+)?\\s+set\\s+\(name)\\s*=")
                || ((has("^delete\\s+from\\s+\(name)\\s*(;|where\\b|using\\b)") || text.hasPrefix("DELETE FROM ")) && !has("^delete\\s+from\\s+\(article)"))
                || has("^create\\s+((or\\s+replace|temp(orary)?|unique|materialized|global|local|clustered|nonclustered|external|virtual)\\s+)*(table|index|view|function|procedure|trigger|schema|database|type|extension|sequence|role|user|policy)\\s+(concurrently\\s+)?(if\\s+not\\s+exists\\s+)?\(name)\\s*(\\(|as\\b|on\\b|;|$|using\\b|before\\b|after\\b|with\\b)")
                || has("^alter\\s+(table|index|view|database|role|type|sequence)\\s+(if\\s+exists\\s+)?(only\\s+)?\(name)\\s+(add|drop|alter|modify|rename|change|owner|set|enable|disable|attach|validate|to)\\b")
                || has("^drop\\s+(table|index|view|database|schema|function|trigger|type|role|sequence|column)\\s+(if\\s+exists\\s+)?\(name)\\s*(,|;|$|cascade\\b|restrict\\b)")
                || has("^truncate\\s+(table\\s+)?\(name)\\s*(;|$|cascade\\b|restart\\b)")
                || has("^with\\s+(recursive\\s+)?\(name)\\s*(\\([^)]*\\)\\s*)?as\\s+((not\\s+)?materialized\\s+)?\\(")
                || has("^merge\\s+(into\\s+)?\(name)[\\s\\S]*\\busing\\b") || has("^(grant|revoke)\\s+[\\w, ]+\\s+on\\s+[\\s\\S]+\\s+(to|from)\\s+")
                || has("^(begin|start\\s+transaction)\\s*;") || has("^pragma\\s+\\w+\\s*[;=(]")
        }
        guard isStatement else { return nil }
        // Standard SQL cannot read [names] or ::casts, so the answer would be an error about correct SQL.
        if has("(^|[\\s.,(])\\[[a-z_][\\w $]*\\]") { return DetectionScore(0.92, "SQL statement", options: ["dialect": .string("tsql")]) }
        if has("[\\w)'\"\\]]::[a-z]") || has("\\$\\$|->>|@>") { return DetectionScore(0.92, "SQL statement", options: ["dialect": .string("postgresql")]) }
        return DetectionScore(0.92, "SQL statement")
    }
}
