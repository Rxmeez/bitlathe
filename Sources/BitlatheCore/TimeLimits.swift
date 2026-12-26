import Foundation
import JavaScriptCore

/// Work that a few characters can make endless: a pattern with a repeat inside a repeat, a loop in a script. It ends
/// when the person has gone on to something else, and after a while in any case.
public enum TimeLimit {
    /// For one run of a tool.
    public static let pattern: TimeInterval = 5

    public static func tooSlow(_ seconds: TimeInterval) -> ToolError {
        ToolError("Stopped after \(Int(seconds)) seconds without an answer", hint: "This pattern can match the same text in too many ways. Look for a repeat inside a repeat, such as (a+)+, or two repeats that take the same characters.")
    }
}

public extension NSRegularExpression {
    /// The matches, as `matches(in:)` finds them, but it gives up in time and says so.
    func matches(in text: String, options: MatchingOptions = [], limit: Int = .max, within seconds: TimeInterval) throws -> [NSTextCheckingResult] {
        let end = ContinuousClock.now + .seconds(seconds)
        var found: [NSTextCheckingResult] = [], isLate = false, isUnwanted = false
        enumerateMatches(in: text, options: options.union(.reportProgress), range: text.nsRange) { match, _, stop in
            if let match { found.append(match) }
            if found.count >= limit { stop.pointee = true; return }
            // Called now and then while a match is looked for too, which is what makes the limit hold.
            isUnwanted = Task.isCancelled
            isLate = ContinuousClock.now > end
            if isUnwanted || isLate { stop.pointee = true }
        }
        if isUnwanted { throw CancellationError() }
        if isLate { throw TimeLimit.tooSlow(seconds) }
        return found
    }
}

public extension String {
    /// Whether a pattern from somewhere else (a schema, a query, a script) is in the text. An invalid one is not.
    func has(pattern: String, ignoringCase: Bool = false, within seconds: TimeInterval = TimeLimit.pattern) throws -> Bool {
        guard let re = try? NSRegularExpression(pattern: pattern, options: ignoringCase ? .caseInsensitive : []) else { return false }
        return try !re.matches(in: self, limit: 1, within: seconds).isEmpty
    }
}

/// Stops JavaScript that does not stop by itself. Without it a loop in a script keeps a processor busy until the app is
/// quit, and holds up every other tool that needs JavaScript.
final class ScriptWatch {
    private typealias Ask = @convention(c) (JSContextRef?, UnsafeMutableRawPointer?) -> Bool
    private typealias SetLimit = @convention(c) (JSContextGroupRef?, Double, Ask?, UnsafeMutableRawPointer?) -> Void
    // JavaScriptCore has this, and WebKit's own header names it, but the SDK leaves the header out. Where it is missing,
    // scripts run without a limit, as before.
    private static let setLimit: SetLimit? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "JSContextGroupSetExecutionTimeLimit").map { unsafeBitCast($0, to: SetLimit.self) }
    private static let interval = 0.2
    private static let ask: Ask = { context, data in
        guard let data else { return false }
        let watch = Unmanaged<ScriptWatch>.fromOpaque(data).takeUnretainedValue()
        if watch.isUnwanted() || ContinuousClock.now > watch.end { watch.hasStopped = true; return true }
        // Asked once for each limit set.
        ScriptWatch.setLimit?(JSContextGetGroup(context), ScriptWatch.interval, ScriptWatch.ask, data)
        return false
    }

    private let end: ContinuousClock.Instant
    private let isUnwanted: () -> Bool
    private var hasStopped = false

    private init(end: ContinuousClock.Instant, isUnwanted: @escaping () -> Bool) { self.end = end; self.isUnwanted = isUnwanted }

    /// Runs the body. Throws when its script had to be stopped.
    static func run<T>(_ context: JSContext, for seconds: TimeInterval, isUnwanted: @escaping () -> Bool = { Task.isCancelled }, _ body: () throws -> T) throws -> T {
        let watch = ScriptWatch(end: .now + .seconds(seconds), isUnwanted: isUnwanted), group = JSContextGetGroup(context.jsGlobalContextRef)
        setLimit?(group, interval, ask, Unmanaged.passUnretained(watch).toOpaque())
        defer { setLimit?(group, .infinity, nil, nil) }
        let result = Swift.Result { try body() }
        return try withExtendedLifetime(watch) {
            guard watch.hasStopped else { return try result.get() }
            context.exception = nil
            if isUnwanted() { throw CancellationError() }
            throw ToolError("Stopped after \(Int(seconds)) seconds without an answer")
        }
    }
}
