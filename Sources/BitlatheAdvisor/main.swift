// bl-advisor: the one place Bitlathe talks to a language model, and only to the one built into macOS (Apple
// Intelligence, on this Mac, no network). It is a separate helper because that framework needs a newer SDK than the
// app is built with; built without it, the helper simply reports that no model is available.
//
//   bl-advisor --status          prints "available" (exit 0) or "unavailable: <why>" (exit 3)
//   bl-advisor --serve           stays running: one JSON request per line on stdin, one JSON reply per line on stdout
//   bl-advisor < query.json      {"instructions": "...", "prompt": "..."} on stdin; prints the model's reply
//
// It has no knowledge of Bitlathe's tools: the app builds the prompt and checks the reply (SmartBox.Advisor).
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

enum Exit { static let ok: Int32 = 0, failed: Int32 = 1, usage: Int32 = 2, unavailable: Int32 = 3 }

func finish(_ code: Int32, _ message: String, toError: Bool = false) -> Never {
    FileHandle(fileDescriptor: toError ? 2 : 1).write(Data((message + "\n").utf8))
    exit(code)
}

/// Nil when the model can be used; otherwise why not, in words a person can act on.
func unavailableReason() -> String? {
    #if canImport(FoundationModels)
    guard #available(macOS 26.0, *) else { return "needs macOS 26 or later" }
    switch SystemLanguageModel.default.availability {
    case .available: return nil
    case .unavailable(.deviceNotEligible): return "this Mac does not support Apple Intelligence"
    case .unavailable(.appleIntelligenceNotEnabled): return "Apple Intelligence is switched off in System Settings"
    case .unavailable(.modelNotReady): return "the model is still downloading or preparing"
    case .unavailable(let other): return "unavailable (\(other))"
    }
    #else
    return "this copy was built without on-device model support"
    #endif
}

let usage = "usage: bl-advisor --status | bl-advisor --serve | bl-advisor < query.json"
let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "--status":
    if let why = unavailableReason() { finish(Exit.unavailable, "unavailable: \(why)") }
    finish(Exit.ok, "available")
case "--serve":
    serve()
case nil:
    let input = FileHandle.standardInput.readDataToEndOfFile()
    guard let question = Question(json: input) else {
        finish(Exit.usage, "expected {\"instructions\": …, \"prompt\": …} on stdin", toError: true)
    }
    if let why = unavailableReason() { finish(Exit.unavailable, "unavailable: \(why)") }
    do { finish(Exit.ok, try await answer(question)) } catch {
        finish(Exit.failed, "model error: \(error.localizedDescription)", toError: true)
    }
default:
    finish(Exit.usage, usage, toError: true)
}
