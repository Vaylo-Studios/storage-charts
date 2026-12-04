import SwiftUI

@main
struct StorageChartsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra("Storage Charts", systemImage: "chart.pie.fill") {
            Button("Open Storage Charts") { delegate.notch?.expand(pinned: true) }
                .keyboardShortcut("o")
            Button("Rescan") {
                delegate.store.scan()
                delegate.notch?.expand(pinned: true)
            }
            .keyboardShortcut("r")
            Divider()
            Button("Grant Full Disk Access...") {
                delegate.store.watchForAccess()
                Permissions.openFullDiskAccessSettings()
            }
            Divider()
            Button("Quit Storage Charts") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = StorageStore()
    var notch: NotchController?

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
        notch = NotchController(store: store)
        if args.contains("--expanded") || store.consumeAccessGrantedSinceLastRun() {
            notch?.expand(pinned: true)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.saveNow(wait: true)
    }
}
