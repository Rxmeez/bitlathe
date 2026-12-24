import Foundation

extension SmartBox.Advisor {

    /// Talks to `bl-advisor --serve`: one helper process, started when first needed and kept, so a question does not
    /// pay for starting a process and loading the model. Everything that can go wrong (no helper, no model, a crash, a
    /// reply that never comes) ends in "no suggestion", never in an error or a wait.
    ///
    /// The helper cannot outlive its use: it exits when this object goes (its stdin closes), when this process ends,
    /// and by itself after a few idle minutes; the next question starts a new one.
    public actor Helper {
        public enum Outcome: Sendable, Equatable {
            case reply(String)
            /// The model cannot be used at the moment (switched off, still downloading); the text says why.
            case unavailable(String)
            /// Cancelled, timed out, or the helper failed.
            case nothing
        }

        private let executable: URL
        private let idleSeconds: Int
        private var process: Process?
        private var input: FileHandle?
        /// Counts processes, so late output from one that was replaced is not taken for the current one's.
        private var generation = 0
        private var buffer = Data()
        private var waiting: [String: CheckedContinuation<Outcome?, Never>] = [:]
        private var nextID = 0
        private var quickDeaths = 0
        private var startedAt = Date.distantPast

        public init(executable: URL, idleSeconds: Int = 300) {
            self.executable = executable
            self.idleSeconds = idleSeconds
        }

        deinit { try? input?.close() }

        /// The process id of the running helper, for tests.
        public var processID: Int32? { process.flatMap { $0.isRunning ? $0.processIdentifier : nil } }

        /// Starts the helper and has it read the instructions, so the first question is as fast as the rest.
        public func prewarm() {
            guard start() else { return }
            // The second is warmed last: requests in words are the common case and should be the freshest.
            for instructions in [SmartBox.Advisor.identifyInstructions, SmartBox.Advisor.requestInstructions] { send(["prewarm": instructions]) }
        }

        /// Asks, and waits at most `timeout` seconds. Cancelling the calling task tells the helper to stop at once.
        public func ask(_ query: Query, timeout: TimeInterval = 8) async -> Outcome {
            let deadline = Date().addingTimeInterval(timeout)
            // Once more if the helper went away under the question (it had just decided it was idle, or crashed).
            for _ in 0..<2 {
                guard !Task.isCancelled, start() else { return .nothing }
                nextID += 1
                let id = String(nextID)
                let clock = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(max(0.05, deadline.timeIntervalSinceNow)))
                    if !Task.isCancelled { await self?.abandon(id) }
                }
                defer { clock.cancel() }
                let outcome = await withTaskCancellationHandler {
                    await withCheckedContinuation { (continuation: CheckedContinuation<Outcome?, Never>) in
                        // Cancelled before we got here: `abandon` has nothing to find yet, so it is checked again.
                        if Task.isCancelled { return continuation.resume(returning: Outcome.nothing) }
                        waiting[id] = continuation
                        write(query.requestLine(id: id))
                    }
                } onCancel: {
                    Task { await self.abandon(id) }
                }
                if let outcome { return outcome }
            }
            return .nothing
        }

        public func stop() {
            generation += 1
            try? input?.close()
            input = nil
            process = nil
            for (_, continuation) in waiting { continuation.resume(returning: Outcome.nothing) }
            waiting = [:]
        }

        private func abandon(_ id: String) {
            guard let continuation = waiting.removeValue(forKey: id) else { return }
            send(["cancel": id])
            continuation.resume(returning: Outcome.nothing)
        }

        private func start() -> Bool {
            if let process, process.isRunning, input != nil { return true }
            // A helper that dies as soon as it starts would be restarted on every pause in typing: leave it for a while.
            if quickDeaths >= 3, Date().timeIntervalSince(startedAt) < 60 { return false }
            if input != nil { ended(generation) }
            let p = Process(), stdin = Pipe(), stdout = Pipe()
            p.executableURL = executable
            p.arguments = ["--serve"]
            p.environment = ProcessInfo.processInfo.environment.merging(["BL_ADVISOR_IDLE": String(idleSeconds)]) { _, new in new }
            p.standardInput = stdin
            p.standardOutput = stdout
            p.standardError = FileHandle.nullDevice
            // Writing to a helper that has just died must be an error here, not a signal that ends the app.
            _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            do { try p.run() } catch { return false }
            generation += 1
            startedAt = Date()
            buffer = Data()
            process = p
            input = stdin.fileHandleForWriting
            let current = generation
            // One consumer reading in order: separate tasks per chunk could deliver them out of order.
            let (chunks, feed) = AsyncStream.makeStream(of: Data.self)
            stdout.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty { handle.readabilityHandler = nil; feed.finish() } else { feed.yield(data) }
            }
            Task { [weak self] in
                for await chunk in chunks { await self?.received(chunk, from: current) }
                await self?.ended(current)
            }
            return true
        }

        private func received(_ data: Data, from source: Int) {
            guard source == generation else { return }
            buffer.append(data)
            while let end = buffer.firstIndex(of: 10) {
                let line = Data(buffer[buffer.startIndex..<end])
                buffer = Data(buffer[buffer.index(after: end)...])
                guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let id = message["id"] as? String,
                      let continuation = waiting.removeValue(forKey: id) else { continue }
                quickDeaths = 0
                if let reply = message["reply"] as? String { continuation.resume(returning: .reply(reply)) }
                else if message["unavailable"] as? Bool == true { continuation.resume(returning: .unavailable(message["error"] as? String ?? "")) }
                else { continuation.resume(returning: Outcome.nothing) }
            }
        }

        private func ended(_ source: Int) {
            guard source == generation, input != nil else { return }
            quickDeaths = Date().timeIntervalSince(startedAt) < 2 ? quickDeaths + 1 : 0
            try? input?.close()
            input = nil
            process = nil
            // nil, not `.nothing`: whoever is waiting asks a new helper.
            for (_, continuation) in waiting { continuation.resume(returning: nil) }
            waiting = [:]
        }

        private func send(_ message: [String: String]) {
            guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
            write(data + Data([10]))
        }

        private func write(_ data: Data) {
            do { try input?.write(contentsOf: data) } catch { ended(generation) }
        }
    }
}
