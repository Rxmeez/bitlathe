import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// One question for the model, as it arrives in JSON.
struct Question: @unchecked Sendable {   // `schema` is JSON (strings, numbers, arrays, dictionaries) and never changed
    let instructions: String
    let prompt: String
    /// The shape the reply must have; nil for free text. See `Shape`.
    let schema: [String: Any]?
    /// More to ask in the same session, by the value of "tool" in the first reply: {"<tool>": {"prompt": …, "schema": …}}.
    /// The two replies are merged into one object.
    let then: [String: [String: Any]]
    let maximumTokens: Int

    init?(json: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return nil }
        self.init(object: object)
    }

    init?(object: [String: Any]) {
        guard let instructions = object["instructions"] as? String, let prompt = object["prompt"] as? String else { return nil }
        self.instructions = instructions
        self.prompt = prompt
        schema = object["schema"] as? [String: Any]
        then = object["then"] as? [String: [String: Any]] ?? [:]
        maximumTokens = object["maximumTokens"] as? Int ?? 160
    }
}

struct ModelUnavailable: LocalizedError {
    var errorDescription: String? { "the model is not available" }
}

/// The model's reply: free text, or JSON when the question has a schema.
func answer(_ question: Question) async throws -> String {
    #if canImport(FoundationModels)
    guard #available(macOS 26.0, *) else { throw ModelUnavailable() }
    return try await Sessions.shared.answer(question)
    #else
    throw ModelUnavailable()
    #endif
}

/// Gets the model ready to answer questions with these instructions.
func prewarm(instructions: String) async {
    #if canImport(FoundationModels)
    guard #available(macOS 26.0, *), unavailableReason() == nil else { return }
    await Sessions.shared.prepare(instructions)
    #endif
}

#if canImport(FoundationModels)

/// Every question gets a session of its own (one request must not colour the next), but the next session is made and
/// warmed ahead of time: loading the model and reading the instructions is work that can be done before anyone asks.
@available(macOS 26.0, *)
actor Sessions {
    static let shared = Sessions()
    private var ready: [String: LanguageModelSession] = [:]
    private var recent: [String] = []

    func prepare(_ instructions: String) {
        recent.removeAll { $0 == instructions }
        recent.append(instructions)
        // The app has two sets of instructions (requests, and "what is this"); anything older is stale.
        while recent.count > 2 { ready[recent.removeFirst()] = nil }
        guard ready[instructions] == nil else { return }
        let session = Self.make(instructions)
        session.prewarm()
        ready[instructions] = session
    }

    private func take(_ instructions: String) -> LanguageModelSession {
        ready.removeValue(forKey: instructions) ?? Self.make(instructions)
    }

    private static func make(_ instructions: String) -> LanguageModelSession {
        // The text is the person's own and is only sorted into a tool, never written about. The default guardrails
        // refuse ordinary developer text ("kill the process", a log with an insult in it).
        LanguageModelSession(model: SystemLanguageModel(guardrails: .permissiveContentTransformations), instructions: instructions)
    }

    func answer(_ question: Question) async throws -> String {
        let session = take(question.instructions)
        defer { prepare(question.instructions) }
        // Routing is a lookup, not creative writing: always the most likely answer, and a short one.
        #if compiler(>=6.4)
        let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: question.maximumTokens)
        #else
        let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: question.maximumTokens)
        #endif
        guard let shape = question.schema else {
            return try await session.respond(to: question.prompt, options: options).content
        }
        // The prompt already describes the tools, so the schema is only enforced, not repeated to the model.
        let first = try await session.respond(to: question.prompt, schema: Shape.schema(shape), includeSchemaInPrompt: false, options: options).content.jsonString
        guard let picked = try? JSONSerialization.jsonObject(with: Data(first.utf8)) as? [String: Any], let tool = picked["tool"] as? String,
              let more = question.then[tool], let prompt = more["prompt"] as? String, let next = more["schema"] as? [String: Any] else { return first }
        try Task.checkCancellation()
        // The tool is chosen; if the details fail it is still a useful answer.
        guard let second = try? await session.respond(to: prompt, schema: Shape.schema(next), includeSchemaInPrompt: false, options: options).content.jsonString,
              let details = try? JSONSerialization.jsonObject(with: Data(second.utf8)) as? [String: Any],
              let merged = try? JSONSerialization.data(withJSONObject: details.merging(picked) { _, first in first }) else { return first }
        return String(decoding: merged, as: UTF8.self)
    }
}

/// The app describes a reply's shape in plain JSON, so it needs neither this SDK nor this framework:
///   {"type":"object","name":"Pick","properties":[{"name":"tool","optional":false,"schema":…}]}
///   {"type":"enum","name":"Tool","values":["a","b"]}      {"type":"oneOf","name":"Choice","choices":[…]}
///   {"type":"array","items":…,"max":3}   {"type":"int","min":1,"max":10}   {"type":"string"}   {"type":"bool"}
@available(macOS 26.0, *)
enum Shape {
    struct Unknown: LocalizedError { var errorDescription: String? { "unknown schema" } }

    static func schema(_ json: [String: Any]) throws -> GenerationSchema {
        try GenerationSchema(root: dynamic(json), dependencies: [])
    }

    private static func dynamic(_ json: [String: Any]) throws -> DynamicGenerationSchema {
        let name = json["name"] as? String ?? "Value"
        let about = json["description"] as? String
        switch json["type"] as? String {
        case "object":
            let properties = try (json["properties"] as? [[String: Any]] ?? []).map { p -> DynamicGenerationSchema.Property in
                guard let key = p["name"] as? String, let inner = p["schema"] as? [String: Any] else { throw Unknown() }
                return .init(name: key, description: p["description"] as? String, schema: try dynamic(inner), isOptional: p["optional"] as? Bool ?? false)
            }
            return DynamicGenerationSchema(name: name, description: about, properties: properties)
        case "enum":
            guard let values = json["values"] as? [String], !values.isEmpty else { throw Unknown() }
            return DynamicGenerationSchema(name: name, description: about, anyOf: values)
        case "oneOf":
            return DynamicGenerationSchema(name: name, description: about, anyOf: try (json["choices"] as? [[String: Any]] ?? []).map(dynamic))
        case "array":
            guard let items = json["items"] as? [String: Any] else { throw Unknown() }
            return DynamicGenerationSchema(arrayOf: try dynamic(items), minimumElements: json["min"] as? Int, maximumElements: json["max"] as? Int)
        case "int":
            guard let low = json["min"] as? Int, let high = json["max"] as? Int, low <= high else { return DynamicGenerationSchema(type: Int.self) }
            return DynamicGenerationSchema(type: Int.self, guides: [.range(low...high)])
        case "string": return DynamicGenerationSchema(type: String.self)
        case "bool": return DynamicGenerationSchema(type: Bool.self)
        default: throw Unknown()
        }
    }
}
#endif
