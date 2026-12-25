import Foundation

// The long-lived mode. One JSON object per line, in both directions; replies may come in any order.
//
//   → {"prewarm": "<instructions>"}                                  get ready; no reply
//   → {"id": "7", "instructions": "…", "prompt": "…", "schema": {…}}  ask (schema and maximumTokens are optional)
//   → {"cancel": "7"}                                                stop working on it; its reply is an error
//   ← {"event": "ready"}  or  {"event": "unavailable", "reason": "…"}    once, at the start
//   ← {"id": "7", "reply": "…"}  or  {"id": "7", "error": "…", "unavailable": true}
//
// It ends when stdin closes, when the process that started it is gone, or after `BL_ADVISOR_IDLE` seconds (default
// 300) without a line: a model helper must never be left running on its own.

private actor Desk {
    private var working: [String: Task<Void, Never>] = [:]

    func receive(_ line: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
            return send(["error": "expected one JSON object per line"])
        }
        if let instructions = object["prewarm"] as? String {
            Task { await prewarm(instructions: instructions) }
        } else if let id = object["cancel"] as? String {
            working[id]?.cancel()
        } else if let id = object["id"] as? String {
            guard let question = Question(object: object) else { return send(["id": id, "error": "expected instructions and a prompt"]) }
            if let why = unavailableReason() { return send(["id": id, "error": why, "unavailable": true]) }
            working[id] = Task {
                do { finish(id, ["reply": try await answer(question)]) } catch {
                    finish(id, ["error": Task.isCancelled ? "cancelled" : error.localizedDescription])
                }
            }
        }
    }

    private func finish(_ id: String, _ message: [String: Any]) {
        working[id] = nil
        send(message.merging(["id": id]) { a, _ in a })
    }

    func send(_ message: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: message) else { return }
        data.append(10)
        // Nobody is reading any more: there is no reason to go on.
        do { try FileHandle.standardOutput.write(contentsOf: data) } catch { exit(Exit.ok) }
    }
}

func serve() -> Never {
    signal(SIGPIPE, SIG_IGN)
    let desk = Desk()
    let idle = ProcessInfo.processInfo.environment["BL_ADVISOR_IDLE"].flatMap(Int.init) ?? 300

    // stdin normally closes with the parent; this covers a copy of the pipe held open by some other process.
    let parent = DispatchSource.makeProcessSource(identifier: getppid(), eventMask: .exit, queue: .global())
    parent.setEventHandler { exit(Exit.ok) }
    parent.resume()
    // It may have gone before the watch began: this process then belongs to launchd, which never exits.
    if getppid() == 1 { exit(Exit.ok) }
    let clock = DispatchSource.makeTimerSource(queue: .global())
    clock.setEventHandler { exit(Exit.ok) }
    clock.schedule(deadline: .now() + .seconds(idle))
    clock.resume()

    let (lines, feed) = AsyncStream.makeStream(of: Data.self)
    Task {
        if let why = unavailableReason() { await desk.send(["event": "unavailable", "reason": why]) } else { await desk.send(["event": "ready"]) }
        for await line in lines { await desk.receive(line) }     // one at a time, so a cancel never overtakes its question
    }
    var buffer = Data()
    while true {
        let chunk = FileHandle.standardInput.availableData
        if chunk.isEmpty { exit(Exit.ok) }
        clock.schedule(deadline: .now() + .seconds(idle))
        buffer.append(chunk)
        while let end = buffer.firstIndex(of: 10) {
            let line = Data(buffer[buffer.startIndex..<end])
            buffer = Data(buffer[buffer.index(after: end)...])
            if !line.isEmpty { feed.yield(line) }
        }
    }
}
