import Foundation
import BitlatheCore

/// Runs the `bl-advisor` helper, which asks the language model built into macOS (on this Mac, no network) which tool
/// a request in words is asking for. What goes in and what is accepted back is decided by `SmartBox.Advisor`.
enum ModelAdvisor {
    enum Status: Equatable {
        case available
        /// The helper is there but the model cannot be used; the text says why ("Apple Intelligence is switched off…").
        case unavailable(String)
        /// This build has no helper (the App Store build, or a development build without it).
        case missing

        var summary: String {
            switch self {
            case .available: "Ready. Runs on this Mac; nothing is sent anywhere."
            case .unavailable(let why): "Not available: \(why)."
            case .missing: "Not included in this copy of Bitlathe."
            }
        }
    }

    static var helper: URL? {
        // Contents/Helpers, where the build puts it (`url(forAuxiliaryExecutable:)` does not always look there).
        let candidates = [Bundle.main.url(forAuxiliaryExecutable: "bl-advisor"),
                          Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/bl-advisor")]
        return candidates.compactMap { $0 }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    @MainActor private static var cached: (status: Status, at: Date)?
    /// The one long-lived helper, started by the first `prewarm` or question. See `SmartBox.Advisor.Helper`.
    @MainActor private static var running: SmartBox.Advisor.Helper?

    @MainActor private static var shared: SmartBox.Advisor.Helper? {
        if running == nil, let helper { running = SmartBox.Advisor.Helper(executable: helper) }
        return running
    }

    /// Whether the model can be used right now. Remembered for a minute: it changes rarely (a download finishing,
    /// a switch in System Settings), and asking starts a process.
    @MainActor
    static func status(refresh: Bool = false) async -> Status {
        if !refresh, let c = cached, Date().timeIntervalSince(c.at) < 60 { return c.status }
        let status: Status
        if let helper {
            let r = await run(helper, arguments: ["--status"], timeout: 5)
            if r.code == 0 { status = .available } else {
                let text = r.output.trimmingCharacters(in: .whitespacesAndNewlines)
                status = .unavailable(text.hasPrefix("unavailable: ") ? String(text.dropFirst(13)) : (text.isEmpty ? "the helper did not answer" : text))
            }
        } else {
            status = .missing
        }
        cached = (status, Date())
        return status
    }

    /// Gets the helper and the model ready, so the first question does not wait for them. Call it when the box gets
    /// the focus, or when someone starts typing words; calling it again costs nothing. Does nothing without a model.
    @MainActor
    static func prewarm() {
        guard Settings.shared.useOnDeviceModel else { return }
        Task { if await status() == .available { await shared?.prewarm() } }
    }

    /// The model's reply to a query, or nil when there is no usable model or it failed. Never throws: a missing
    /// suggestion is not an error the person needs to hear about. Cancelling the calling task stops the model.
    @MainActor
    static func ask(_ query: SmartBox.Advisor.Query, timeout: TimeInterval = 8) async -> String? {
        #if DEBUG
        // -BLModelDelay 3: a slow model, to see what the screen does meanwhile.
        let delay = UserDefaults.standard.double(forKey: "BLModelDelay")
        if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
        #endif
        // The status is not asked first: that is a process of its own, and the running helper says the same thing.
        if let c = cached, c.status != .available, Date().timeIntervalSince(c.at) < 60 { return nil }
        guard let shared else { return nil }
        switch await shared.ask(query, timeout: timeout) {
        case .reply(let text): return text
        case .unavailable(let why):
            cached = (.unavailable(why), Date())
            return nil
        case .nothing: return nil
        }
    }

    private static func run(_ url: URL, arguments: [String], timeout: TimeInterval) async -> (code: Int32, output: String) {
        await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = url
            process.arguments = arguments
            let out = Pipe()
            process.standardOutput = out
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            do { try process.run() } catch { return (-1, "") }
            let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
            let data = out.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            killer.cancel()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        }.value
    }
}
