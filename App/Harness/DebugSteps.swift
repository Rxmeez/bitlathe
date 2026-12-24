#if DEBUG
import AppKit
import BitlatheCore
import BitlatheUI

/// Scripted interaction for screenshots and reviews: `-BLHarness YES -BLSteps64 <base64>`, one step per line, 250 ms
/// apart. scripts/shots.sh builds this from its `steps:` target.
///
///     clip:<text>       put text on the harness's private clipboard      paste:<text>   paste into the Smart Box
///     type:<text>       real key presses, wherever the keyboard focus is  key:<combo>    e.g. key:cmd+return, key:esc, key:down
///     tool:<id>         open a tool                                       input:<text>   the open tool's input
///     second:<text>     the open tool's second input                      choose:<n>     Smart Box action n (from 1)
///     home, clear, palette, wait:<ms>                                     log:<path>     append the state as one JSON line
@MainActor
enum DebugSteps {
    static func start(_ app: AppModel) {
        guard StorePaths.isHarnessLaunch, let b64 = UserDefaults.standard.string(forKey: "BLSteps64"),
              let data = Data(base64Encoded: b64), let script = String(data: data, encoding: .utf8) else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(1200))
            NSApp.activate(ignoringOtherApps: true)
            for line in script.split(separator: "\n").map(String.init) {
                let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                let value = parts.count > 1 ? parts[1].replacingOccurrences(of: "\\n", with: "\n") : ""
                await run(parts[0].trimmingCharacters(in: .whitespaces), value, app)
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    private static func run(_ step: String, _ value: String, _ app: AppModel) async {
        switch step {
        case "clip": Clipboard.copy(value, toast: nil)
        case "paste": app.smartBox.paste(value)
        case "type": for c in value { key(String(c), code: 0, flags: []); try? await Task.sleep(for: .milliseconds(12)) }
        case "key": combo(value)
        case "tool": app.open(toolID: value)
        case "input": app.currentSession?.inputText = value
        case "second": app.currentSession?.secondaryText = value
        case "choose": app.smartBox.choose((Int(value) ?? 1) - 1)
        case "home": app.goHome()
        case "clear": if app.isHome { app.smartBox.clear() } else { app.currentSession?.clear() }
        case "palette": app.togglePalette()
        case "wait": try? await Task.sleep(for: .milliseconds(Int(value) ?? 500))
        case "log": log(to: value, app)
        default: NSLog("DebugSteps: unknown step \(step)")
        }
    }

    private static func log(to path: String, _ app: AppModel) {
        let box = app.smartBox
        let state: [String: Any] = [
            "screen": app.selectedToolID ?? "", "text": String(box.text.prefix(200)), "format": box.analysis?.formatName ?? "",
            "action": box.current?.key ?? "", "result": String(box.resultText.prefix(400)), "clipboard": String((Clipboard.string ?? "").prefix(400)),
            "actions": box.analysis?.actions.map(\.title) ?? [], "toolInput": String((app.currentSession?.inputText ?? "").prefix(200)),
        ]
        // The app is sandboxed: a bare name lands in its temporary folder, printed to the console.
        let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : FileManager.default.temporaryDirectory.appendingPathComponent(path)
        guard let line = try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]) else { return }
        FileHandle.standardOutput.write(line + Data("\n".utf8))
        if !path.isEmpty { try? line.write(to: url) }
    }

    private static let named: [String: (String, UInt16)] = [
        "return": ("\r", 36), "esc": ("\u{1b}", 53), "tab": ("\t", 48), "delete": ("\u{7f}", 51), "space": (" ", 49),
        "up": ("\u{F700}", 126), "down": ("\u{F701}", 125), "left": ("\u{F702}", 123), "right": ("\u{F703}", 124),
    ]

    private static func combo(_ s: String) {
        var parts = s.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let last = parts.popLast() else { return }
        var flags: NSEvent.ModifierFlags = []
        for p in parts { switch p { case "cmd": flags.insert(.command); case "shift": flags.insert(.shift); case "opt": flags.insert(.option); case "ctrl": flags.insert(.control); default: break } }
        let (chars, code) = named[last] ?? (last, 0)
        key(chars, code: code, flags: flags)
    }

    private static func key(_ chars: String, code: UInt16, flags: NSEvent.ModifierFlags) {
        guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: \.isVisible) else { return }
        let c = chars == "\n" ? "\r" : chars
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: window.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c,
                                        isARepeat: false, keyCode: chars == "\n" ? 36 : code) { NSApp.postEvent(e, atStart: false) }
        }
    }
}
#endif
