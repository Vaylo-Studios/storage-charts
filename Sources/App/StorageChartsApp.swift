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
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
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
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "chart.pie.fill", accessibilityDescription: "Storage Charts")
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item
        _ = store.consumeAccessGrantedSinceLastRun()
        // Opening the app, from the Dock or anywhere else, opens the panel.
        notch?.expand(pinned: true)
    }

    /// The menu bar icon opens the panel straight away; the menu lives inside it.
    @objc private func togglePanel() {
        guard let notch else { return }
        if notch.expanded { notch.collapse(force: true) } else { notch.expand(pinned: true) }
    }

    /// A click on the Dock icon while running opens the panel straight away.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        notch?.expand(pinned: true)
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.saveNow(wait: true)
    }
}
