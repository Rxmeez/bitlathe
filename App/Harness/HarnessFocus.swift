#if DEBUG
import AppKit
import BitlatheCore

/// Keyboard focus for scripted harness launches, kept inside this process: the front window of the app counts as the key
/// window, whichever app the person is using and whether or not the screen is locked. The key presses a script makes are
/// posted to this app's own queue only, so several launches can run side by side and none takes the focus away.
@MainActor
enum HarnessFocus {
    private static weak var key: NSWindow?
    private static var isOn = false

    static func start() {
        guard StorePaths.isHarnessLaunch, !isOn else { return }
        isOn = true
        replace(NSApplication.self, #selector(getter: NSApplication.keyWindow)) { _ in MainActor.assumeIsolated { HarnessFocus.key } }
        replace(NSApplication.self, #selector(getter: NSApplication.mainWindow)) { _ in MainActor.assumeIsolated { HarnessFocus.main } }
        replaceFlag(NSApplication.self, #selector(getter: NSApplication.isActive)) { _ in true }
        replaceFlag(NSWindow.self, #selector(getter: NSWindow.isKeyWindow)) { w in MainActor.assumeIsolated { HarnessFocus.key === w } }
        replaceFlag(NSWindow.self, #selector(getter: NSWindow.isMainWindow)) { w in MainActor.assumeIsolated { HarnessFocus.main === w } }
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        update()
    }

    /// Hands the focus to the front window when that changed: a panel opened, a window closed.
    static func update() {
        guard isOn else { return }
        // The Quick Panel is not among the ordered windows, and takes the keys while it is open.
        let front = NSApp.windows.first(where: { $0 is QuickNSPanel && $0.isVisible }) ?? NSApp.orderedWindows.first(where: takesKeys) ?? NSApp.windows.first(where: takesKeys)
        guard front !== key else { return }
        let old = key
        key = front
        old?.resignKey()
        front?.becomeKey()
        if let main, main === front { main.becomeMain() }
    }

    /// Not the little window the system puts by the caret for the input source: it says it can become key, never does in
    /// use, and swallowed the script's next keys.
    private static func takesKeys(_ window: NSWindow) -> Bool {
        window.isVisible && window.canBecomeKey && !String(describing: type(of: window)).hasPrefix("NSCampo")
    }

    private static var main: NSWindow? {
        if let key, key.canBecomeMain { return key }
        return NSApp.windows.first { $0.isVisible && $0.canBecomeMain }
    }

    private static func replace(_ type: AnyClass, _ selector: Selector, with body: @escaping (AnyObject) -> NSWindow?) {
        guard let method = class_getInstanceMethod(type, selector) else { return }
        let block: @convention(block) (AnyObject) -> NSWindow? = { body($0) }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    private static func replaceFlag(_ type: AnyClass, _ selector: Selector, with body: @escaping (AnyObject) -> Bool) {
        guard let method = class_getInstanceMethod(type, selector) else { return }
        let block: @convention(block) (AnyObject) -> Bool = { body($0) }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }
}
#endif
