#if DEBUG
import AppKit
import WebKit
import BitlatheCore
import BitlatheUI

/// Scripted interaction for screenshots and reviews: `-BLHarness YES -BLSteps64 <base64>`, one step per line, 250 ms
/// apart. scripts/shots.sh builds this from its `steps:` target.
///
///     clip:<text>       put text on the harness's private clipboard      paste:<text>   paste into the Smart Box
///     type:<text>       real key presses, wherever the keyboard focus is  key:<combo>    e.g. key:cmd+return, key:esc, key:down
///     slow:<text>       the same at the pace of someone thinking, 260 ms a key
///     tool:<id>         open a tool                                       input:<text>   the open tool's input
///     second:<text>     the open tool's second input                      choose:<n>     Smart Box action n (from 1)
///     home, clear, palette, wait:<ms>                                     log:<path>     append the state as one JSON line
///     back, forward, sidebar, inspector                                   size:<w>x<h>   resize the window, in points
///     close, reopen     the main window                                   quickpanel     open the Quick Panel; prints its window number
///     seed:recents      example history for the home page (also the launch argument `-BLSeedRecents YES`); seed:none empties it
///     click:<x>,<y>     a mouse click, in points from the window's top left; move:<x>,<y> only hovers; double:<x>,<y>
///     drag:<x>,<y>,<x>,<y>
///     scroll:<part>     the longest text or list, 0 for its top and 1 for its end
///     menu:<title>      print a menu's items, shortcuts and whether they are on
///     web:              print what the preview's page holds, and whether other windows cover it: a covered page is not
///                       drawn, so its picture is blank though the page is there
///     long:<MB>         paste one line of JSON that long, wherever the keyboard is
///     watch:            from here on, print every time the main thread did not answer for more than 150 ms
///     refocus           look at the clipboard as if the app had just come forward
///     mark:<name>       print the time, for scripts/frames.sh to cut its recording at; takes no time itself
///     +<step>           any step with no pause after it, for keys that follow each other at once
@MainActor
enum DebugSteps {
    static func start(_ app: AppModel) {
        guard StorePaths.isHarnessLaunch else { return }
        // Every picture shows the window as it looks in use, not greyed out behind another app.
        Task { try? await Task.sleep(for: .milliseconds(600)); HarnessFocus.start() }
        guard let b64 = UserDefaults.standard.string(forKey: "BLSteps64"),
              let data = Data(base64Encoded: b64), let script = String(data: data, encoding: .utf8) else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(1200))
            for line in script.split(separator: "\n").map(String.init) {
                let isQuick = line.hasPrefix("+") || line.hasPrefix("mark:")
                let parts = line.drop { $0 == "+" }.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                let value = parts.count > 1 ? parts[1].replacingOccurrences(of: "\\n", with: "\n") : ""
                HarnessFocus.update()
                await run(parts[0].trimmingCharacters(in: .whitespaces), value, AppModel.front)
                if isQuick { continue }
                try? await Task.sleep(for: .milliseconds(250))
                HarnessFocus.update()
            }
        }
    }

    private static func run(_ step: String, _ value: String, _ app: AppModel) async {
        switch step {
        case "clip": Clipboard.copy(value, toast: nil)
        case "paste": app.smartBox.paste(value)
        // How long from a paste to its answer, or from a clear to an empty box.
        case "drop": app.openInBox(value.split(separator: ",").map { URL(filePath: String($0)) })
        case "timed":
            let box = app.smartBox, clock = ContinuousClock(), start = clock.now, old = box.shown?.request
            if value.isEmpty { box.clear() } else { box.paste(value) }
            while box.screen != (value.isEmpty ? .home : .answer) || !value.isEmpty && (box.shown?.request == old || !box.canAccept), clock.now - start < .seconds(3) { try? await Task.sleep(for: .milliseconds(1)) }
            say("timed \(clock.now - start) \(value.prefix(20))")
        case "type": for c in value { HarnessFocus.update(); key(String(c), code: 0, flags: []); try? await Task.sleep(for: .milliseconds(12)) }
        case "slow": for c in value { HarnessFocus.update(); key(String(c), code: 0, flags: []); try? await Task.sleep(for: .milliseconds(260)) }
        case "key": await combo(value)
        case "tool": app.open(toolID: value)
        case "input": app.currentSession?.inputText = value
        case "second": app.currentSession?.secondaryText = value
        case "choose": app.smartBox.choose((Int(value) ?? 1) - 1)
        case "home": app.goHome()
        case "clear": if app.isHome { app.smartBox.clear() } else { app.currentSession?.clear() }
        case "palette": app.togglePalette()
        case "back": app.goBack()
        case "forward": app.goForward()
        case "inspector": app.toggleInspector()
        case "sidebar": NSApp.sendAction(#selector(NSSplitViewController.toggleSidebar(_:)), to: nil, from: nil)
        case "refocus": app.detectClipboardIfNeeded()
        case "size":
            let sides = value.lowercased().split(separator: "x").compactMap { Double($0) }
            guard sides.count == 2, let window = mainWindow else { return }
            let screen = window.screen?.visibleFrame ?? .zero
            window.setFrame(NSRect(x: screen.minX, y: max(screen.maxY - sides[1], screen.minY), width: sides[0], height: sides[1]), display: true)
        case "scroll":
            func largest(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(largest) }
            guard let part = Double(value), let root = (NSApp.keyWindow ?? mainWindow)?.contentView,
                  let scroll = largest(root).filter({ !$0.isHiddenOrHasHiddenAncestor }).max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }), let page = scroll.documentView else { return }
            page.scroll(NSPoint(x: 0, y: (page.frame.height - scroll.contentView.bounds.height) * part))
            scroll.reflectScrolledClipView(scroll.contentView)
        case "close": (app.window ?? mainWindow)?.performClose(nil)
        case "reopen": MenuBarController.shared.showMainWindow()
        case "settings": MenuBarController.shared.showSettings()
        case "quickpanel":
            MenuBarController.shared.togglePanel(anchoredToStatusItem: false)
            try? await Task.sleep(for: .milliseconds(400))
            if let panel = NSApp.windows.first(where: { $0 is QuickNSPanel }) { say("quickpanel window \(panel.windowNumber)") }
        case "click", "move", "double", "drag": await mouse(step, value.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) })
        case "menu":
            MenuRefresh.refresh()
            for item in NSApp.mainMenu?.item(withTitle: value)?.submenu?.items ?? [] where !item.isSeparatorItem {
                say("\(item.title) [\(item.keyEquivalentModifierMask.rawValue >> 17) \(item.keyEquivalent.unicodeScalars.map { $0.value < 33 ? "U+\($0.value)" : String($0) }.joined())] \(item.isEnabled ? "on" : "off")")
            }
        case "seed": if value == "none" { try? await DataStore.shared.clearHistory(toolID: nil, includePinned: true); await app.smartBox.refreshRecent() } else { await seedRecents(app) }
        case "web": await web()
        case "long":
            let item = #"{"id":12345,"name":"A person with a name","tags":["one","two"],"ok":true},"#
            Clipboard.copy("[" + String(repeating: item, count: Int((Double(value) ?? 1) * 1_000_000) / item.utf8.count) + "0]", toast: nil)
            NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
        case "watch": watch()
        case "mark": say("mark \(value) \(Int(Date().timeIntervalSince1970 * 1000))")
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
            "windows": AppModel.open.map { String($0.smartBox.text.prefix(40)) }, "stop": box.tabStops.current ?? "", "focus": NSApp.keyWindow?.firstResponder.map { String(describing: type(of: $0)) } ?? "none", "palette": app.showPalette,
            "canGoBack": app.canGoBack, "canGoForward": app.canGoForward, "recents": box.recent.count, "offer": app.clipboardOffer?.title ?? "",
            "title": box.shown?.action.headline ?? "", "screenState": String(describing: box.screen), "completions": box.completions.map(\.text),
            "caret": (NSApp.keyWindow?.firstResponder as? NSTextView).map { NSStringFromRange($0.selectedRange()) } ?? "",
            "actions": box.analysis?.actions.map(\.title) ?? [], "sourceIsOpen": app.currentSession?.sourceIsOpen ?? false, "toolInput": String((app.currentSession?.inputText ?? "").prefix(200)),
        ]
        // The app is sandboxed: a bare name lands in its temporary folder, printed to the console.
        let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : FileManager.default.temporaryDirectory.appendingPathComponent(path)
        guard let line = try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]) else { return }
        say(String(decoding: line, as: UTF8.self))
        if !path.isEmpty { try? line.write(to: url) }
    }

    private static func web() async {
        func find(_ view: NSView?) -> WKWebView? { (view as? WKWebView) ?? view?.subviews.lazy.compactMap { find($0) }.first }
        guard let window = mainWindow, let page = find(window.contentView) else { return say("no web page") }
        let text = try? await page.evaluateJavaScript("document.visibilityState + ' | ' + document.body.innerText.slice(0, 200) + ' | svg ' + document.querySelectorAll('svg').length")
        say("web covered=\(!window.occlusionState.contains(.visible)) \(text ?? "nil")".replacingOccurrences(of: "\n", with: " / "))
    }

    /// Asks the main thread every 20 ms whether it is still there.
    private static func watch() {
        Thread.detachNewThread {
            let start = Date.now
            while true {
                let asked = Date.now
                DispatchQueue.main.sync {}
                let took = Date.now.timeIntervalSince(asked)
                if took > 0.15 {
                    let line = String(format: "stall: %.0f ms, %.1f s in\n", took * 1000, asked.timeIntervalSince(start))
                    FileHandle.standardOutput.write(Data(line.utf8))
                }
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
    }

    private static func say(_ line: String) { FileHandle.standardOutput.write(Data((line + "\n").utf8)) }

    private static var mainWindow: NSWindow? {
        NSApp.windows.filter { $0.isVisible && $0.canBecomeMain && !($0 is NSPanel) }.max { $0.frame.width < $1.frame.width }
    }

    /// A believable history for the home page and the palette, secret included. Harness launches only: their database is
    /// a throwaway, so the person's own history is never touched.
    static func seedRecents(_ app: AppModel) async {
        guard StorePaths.isHarnessLaunch else { return }
        try? await DataStore.shared.clearHistory(toolID: nil, includePinned: true)
        let items: [(String, String)] = [
            ("url.parse", "https://shop.example.com/products/42?color=blue&utm_source=newsletter&utm_campaign=autumn"),
            ("curl.to-code", "curl https://api.example.com/v1/items -H 'Authorization: Bearer 4f9c2e7ab01d4c55a1'"),
            ("time.unix", "1700000000"),
            ("json.format", "{\n  \"name\": \"Bitlathe\",\n  \"version\": \"1.0\",\n  \"tags\": [\"mac\", \"dev\"],\n  \"nested\": {\"ok\": true}\n}"),
        ]
        for item in items {
            try? await DataStore.shared.addHistory(toolID: item.0, input: item.1, options: [:])
            try? await Task.sleep(for: .milliseconds(5))   // ordered by time
        }
        await app.smartBox.refreshRecent()
    }

    private static let named: [String: (String, UInt16)] = [
        "return": ("\r", 36), "esc": ("\u{1b}", 53), "tab": ("\t", 48), "delete": ("\u{7f}", 51), "space": (" ", 49),
        "up": ("\u{F700}", 126), "down": ("\u{F701}", 125), "left": ("\u{F702}", 123), "right": ("\u{F703}", 124),
        "[": ("[", 33), "]": ("]", 30),
    ]

    /// AppKit matches shortcuts by key code and layout, so a letter needs the code of its key.
    private static let letterCodes: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38,
        "k": 40, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47,
    ]

    private static func combo(_ s: String) async {
        var parts = s.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let last = parts.popLast() else { return }
        var flags: NSEvent.ModifierFlags = []
        for p in parts { switch p { case "cmd": flags.insert(.command); case "shift": flags.insert(.shift); case "opt": flags.insert(.option); case "ctrl": flags.insert(.control); default: break } }
        let (chars, code) = named[last] ?? (last, letterCodes[last] ?? 0)
        // On a keyboard the modifiers go down first, as an event of their own, and the app may act on it.
        if !flags.isEmpty, let window = NSApp.keyWindow,
           let down = NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                                       isARepeat: false, keyCode: 55) {
            NSApp.postEvent(down, atStart: false)
            try? await Task.sleep(for: .milliseconds(40))
        }
        // Made from a hardware-style event: which characters ⇧⌘C carries is the system's business, and menus depend on it.
        guard !flags.isEmpty else { key(chars, code: code, flags: flags); return }
        for isDown in [true, false] {
            guard let hardware = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: isDown) else { continue }
            hardware.flags = CGEventFlags(rawValue: UInt64(flags.rawValue))
            if let event = NSEvent(cgEvent: hardware) { NSApp.postEvent(event, atStart: false) }
        }
    }

    /// Mouse events posted to the front window only; the person's pointer does not move.
    private static func mouse(_ step: String, _ n: [Double]) async {
        guard n.count >= 2, let window = NSApp.keyWindow ?? mainWindow else { return }
        func post(_ type: NSEvent.EventType, _ x: Double, _ y: Double, clicks: Int = 1) async {
            let point = NSPoint(x: x, y: window.frame.height - y)
            guard let e = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                             context: nil, eventNumber: 0, clickCount: clicks, pressure: type == .leftMouseUp || type == .mouseMoved ? 0 : 1) else { return }
            NSApp.postEvent(e, atStart: false)
            try? await Task.sleep(for: .milliseconds(40))
        }
        await post(.mouseMoved, n[0], n[1])
        switch step {
        case "click", "double":
            for c in 1...(step == "double" ? 2 : 1) { await post(.leftMouseDown, n[0], n[1], clicks: c); await post(.leftMouseUp, n[0], n[1], clicks: c) }
        case "drag" where n.count == 4:
            await post(.leftMouseDown, n[0], n[1])
            for i in 1...8 { await post(.leftMouseDragged, n[0] + (n[2] - n[0]) * Double(i) / 8, n[1] + (n[3] - n[1]) * Double(i) / 8) }
            await post(.leftMouseUp, n[2], n[3])
        default: break
        }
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
