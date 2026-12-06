import SwiftUI

@main
struct StorageChartsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // The panel under the notch is the whole app; this scene only
        // provides the menu bar commands while it is frontmost.
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .newItem) {
                    Button("Show Storage Charts") { delegate.notch?.expand(pinned: true) }
                        .keyboardShortcut("o")
                    Button("Rescan") {
                        delegate.store.scan()
                        delegate.notch?.expand(pinned: true)
                    }
                    .keyboardShortcut("r")
                }
                CommandGroup(replacing: .appSettings) {
                    Button("Grant Full Disk Access...") {
                        delegate.store.watchForAccess()
                        Permissions.openFullDiskAccessSettings()
                    }
                }
            }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = StorageStore()
    var notch: NotchController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "--scope"), i + 1 < args.count, args[i + 1] == "home" {
            store.scope = .home
        }
        if let i = args.firstIndex(of: "--path"), i + 1 < args.count {
            store.folderURL = URL(fileURLWithPath: args[i + 1])
            store.scope = .folder
        }
        if args.contains("--without-access") { store.scanAnyway = true }
        if let i = args.firstIndex(of: "--mode"), i + 1 < args.count, let m = ViewMode(rawValue: args[i + 1]) {
            store.mode = m
        }
        notch = NotchController(store: store)
        _ = store.consumeAccessGrantedSinceLastRun()
        // Opening the app, from the Dock or anywhere else, opens the panel.
        notch?.expand(pinned: true)
    }

    /// A click on the Dock icon while running opens the panel straight away.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        notch?.expand(pinned: true)
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if notch?.expanded == false { notch?.expand(pinned: true) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.saveNow(wait: true)
    }
}
