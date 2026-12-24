import AppKit

/// SwiftUI only works out a menu's titles and which items are on when the menu is opened. Until then a shortcut meets
/// whatever was true last time: ⇧⌘C does nothing because there was no result yet when the app started. So the menus are
/// brought up to date when ⌘ goes down, before the letter arrives, and once more with the letter.
@MainActor
enum MenuRefresh {
    private static var monitor: Any?

    static func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { event in
            if event.modifierFlags.contains(.command) { MainActor.assumeIsolated(refresh) }
            return event
        }
    }

    static func refresh() {
        for menu in (NSApp.mainMenu?.items ?? []).compactMap(\.submenu) { menu.delegate?.menuNeedsUpdate?(menu) }
    }
}
