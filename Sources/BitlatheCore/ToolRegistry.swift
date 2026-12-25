import Foundation
import Observation

/// The single source of truth for every tool: native, script and pipeline.
@MainActor
@Observable
public final class ToolRegistry {
    public static let shared = ToolRegistry()

    public private(set) var tools: [AnyTool] = []
    private var byID: [String: AnyTool] = [:]

    public init() {}

    public func register(_ tool: AnyTool) {
        if let i = tools.firstIndex(where: { $0.id == tool.id }) {
            tools[i] = tool
        } else {
            tools.append(tool)
        }
        byID[tool.id] = tool
    }

    public func register(_ newTools: [AnyTool]) {
        for t in newTools { register(t) }
    }

    public func unregister(id: String) {
        tools.removeAll { $0.id == id }
        byID[id] = nil
    }

    public func unregister(kind: AnyTool.Kind) {
        for t in tools where t.kind == kind { byID[t.id] = nil }
        tools.removeAll { $0.kind == kind }
    }

    public func tool(_ id: String) -> AnyTool? { byID[id] }

    public subscript(id: String) -> AnyTool? { byID[id] }

    public var native: [AnyTool] { tools.filter { $0.kind == .native } }
    public var scripts: [AnyTool] { tools.filter { $0.kind == .script } }
    public var pipelines: [AnyTool] { tools.filter { $0.kind == .pipeline } }

    public func tools(in category: ToolCategory) -> [AnyTool] {
        tools.filter { $0.category == category && $0.kind == .native }
    }

    /// Tools most people reach for. Among equally good matches they rank first ("base" → Base64 before Base32).
    public nonisolated static let everyday: [String] = [
        "json.format", "base64.text", "jwt.debug", "url.encode", "time.unix", "id.generate", "hash.generate",
        "regex.test", "text.diff", "color.convert", "html.format", "yaml.format", "cron.parse", "markdown.preview",
        "sql.format", "qr.code",
    ]

    /// Finds tools by name, by what they are for, and past a typing mistake.
    /// - Parameter boost: extra score per tool id (e.g. from the user's own usage), added to the match score.
    public func search(_ query: String, limit: Int = 50, boost: [String: Int] = [:]) -> [AnyTool] {
        query.contains { !$0.isWhitespace } ? ToolFinder.find(query, in: tools, limit: limit, boost: boost).map(\.tool) : tools
    }

    /// By name and keyword only, for callers that must not guess. Usable off the main actor (the Smart Box engine runs it on
    /// a tool snapshot).
    public nonisolated static func search(_ query: String, in tools: [AnyTool], limit: Int = 50) -> [AnyTool] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? Array(tools.prefix(limit)) : ToolFinder.byName(q, in: tools).prefix(limit).map(\.tool)
    }
}
