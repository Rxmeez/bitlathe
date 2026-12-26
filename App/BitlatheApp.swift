import SwiftUI
import BitlatheCore
import BitlatheUI
import BitlatheTools

@main
struct BitlatheApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("Bitlathe", id: "main") {
            MainWindowRoot()
                .frame(minWidth: Layout.minWindow.width, minHeight: Layout.minWindow.height)
                .toastOverlay()
                .background(MainWindowOpenerCapture()) // menubar:
                .capturesOpenWindow() // url-scheme:
                // scratchpad: DEBUG screenshot harness hook (no-op in release)
                .scratchpadDebugLaunch()
        }
        .defaultSize(width: 1280, height: 820)
        .commands { BitlatheCommands() }
        // scratchpad: Scratchpad commands
        .commands { ScratchpadCommands() }

        // scratchpad: single large autosaved editor with the in-place tool picker
        Window("Scratchpad", id: ScratchpadWindow.id) {
            ScratchpadView(model: ScratchpadModel.shared)
        }
        .defaultSize(ScratchpadView.defaultSize)
        .keyboardShortcut("p", modifiers: [.command, .option])

        // url-scheme: extra windows ("Open in new window"). Value = "<toolID>#<uuid>" so every request is a distinct window.
        WindowGroup("Bitlathe", id: "tool-window", for: String.self) { $value in
            ToolWindowRoot(value: value)
                .frame(minWidth: Layout.minWindow.width, minHeight: Layout.minWindow.height)
                .toastOverlay()
        }
        .defaultSize(width: 1100, height: 760)

        Settings {
            SettingsView().environment(AppModel.shared)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = true
        AppearanceController.apply(Settings.shared.appearance)
        MenuBarController.shared.start() // menubar:
        MenuRefresh.start()
        ServiceProvider.register() // url-scheme: Services menu
    }

    // url-scheme: bitlathe:// URLs (handled here, not via .onOpenURL, so SwiftUI does not spawn a window per URL).
    @MainActor
    func application(_ application: NSApplication, open urls: [URL]) {
        DeepLinkRouter.handle(urls.filter { DeepLink.acceptedSchemes.contains($0.scheme?.lowercased() ?? "") })
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !flag else { return true }
        // Only the main window: the app also owns hidden panels and the status item's window, which must stay hidden.
        MenuBarController.shared.showMainWindow()
        return false
    }
}

@MainActor
enum AppearanceController {
    static func apply(_ mode: AppearanceMode) {
        switch mode {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
        #if DEBUG
        // Screenshot harness, with `NSAppearance.hasIncreasedContrast`: the system's own colours follow too.
        if UserDefaults.standard.bool(forKey: "BLContrast") {
            NSApp.appearance = NSAppearance(named: mode == .dark ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua)
        }
        #endif
    }
}
