import AppKit
import CoreServices
import Foundation

/// What to do about something big.
enum CleanAction: Equatable {
    /// Move it to the Trash (one click, undoable).
    case trash
    /// Empty a cache folder into the Trash, keeping the folder.
    case emptyContents
    case emptyTrash
    /// `xcrun simctl delete unavailable`: simulators whose runtime is gone.
    case removeUnusedSimulators
    /// Only the owner knows; open it in Finder to decide.
    case review
    /// Managed by macOS or another app; the advice says where.
    case none
}

struct Advice {
    let text: String
    let action: CleanAction
}

// MARK: Apps

struct AppPart: Identifiable {
    enum Kind { case app, data, caches, sandbox, logs, developer, runtime }
    let node: FileNode
    let kind: Kind
    var id: String { node.key }

    var label: String {
        switch kind {
        case .app: return "App"
        case .data: return "Saved data"
        case .caches: return "Caches"
        case .sandbox: return "Sandbox data"
        case .logs: return "Logs"
        case .developer: return "Developer data"
        case .runtime: return "Simulator runtimes"
        }
    }

    var hint: String {
        switch kind {
        case .app: return "The app itself"
        case .data: return "Settings, accounts and files the app keeps. Lost if removed."
        case .caches: return "Safe to clear. The app rebuilds it."
        case .sandbox: return "Everything a sandboxed app stores. Lost if removed."
        case .logs: return "Safe to clear."
        case .developer: return "Tool data. See the advice above."
        case .runtime: return "Managed by Xcode: Settings > Components."
        }
    }
}

struct AppUsage: Identifiable {
    let id: String
    let name: String
    /// The .app bundle; nil for command line tools like Homebrew.
    let appNode: FileNode?
    let symbol: String
    var parts: [AppPart]
    var lastUsed: Date?
    var tip: String?

    var total: Int64 { parts.reduce(0) { $0 + $1.node.size } }
    func size(of kinds: Set<AppPart.Kind>) -> Int64 {
        parts.filter { kinds.contains($0.kind) }.reduce(0) { $0 + $1.node.size }
    }
    var cacheParts: [FileNode] { parts.filter { $0.kind == .caches || $0.kind == .logs }.map(\.node) }
}

// MARK: Folders and files

struct BigItem: Identifiable {
    let node: FileNode
    /// For folders: bytes not counting subfolders listed on their own rows.
    let size: Int64
    let partial: Bool
    let advice: Advice
    var id: String { node.key + (partial ? "-rest" : "") }
}

struct Breakdown {
    var apps: [AppUsage] = []
    var folders: [BigItem] = []
    var files: [BigItem] = []
}

enum BreakdownBuilder {
    private static let home = NSHomeDirectory()
    private static func expand(_ p: String) -> String { p.hasPrefix("~") ? home + p.dropFirst() : p }

    static func build(root: FileNode) -> Breakdown {
        var b = Breakdown()
        b.apps = apps(root: root)
        b.folders = folders(root: root)
        b.files = files(root: root)
        return b
    }

    /// The node for exactly `path`, if the scan kept one.
    static func find(_ path: String, in root: FileNode) -> FileNode? {
        let rootPath = root.path
        let rest: Substring
        if path == rootPath { return root }
        if rootPath == "/" { rest = path.dropFirst() }
        else if path.hasPrefix(rootPath + "/") { rest = path.dropFirst(rootPath.count + 1) }
        else { return nil }
        var cursor = root
        for part in rest.split(separator: "/") {
            guard let next = cursor.children.first(where: { $0.isReal && $0.name == part }) else { return nil }
            cursor = next
        }
        return cursor
    }

    // MARK: Apps

    private struct Extra {
        let path: String
        let kind: AppPart.Kind
        /// Children of `path` whose name starts with this, instead of `path` itself.
        var childPrefix: String? = nil
        var childContains: String? = nil
    }

    /// Data that lives outside the usual Library folders, keyed by bundle id.
    private static let extras: [String: [Extra]] = [
        "com.apple.dt.Xcode": [
            Extra(path: "~/Library/Developer", kind: .developer),
            Extra(path: "/Library/Developer/CoreSimulator", kind: .runtime),
            Extra(path: "/System/Library/AssetsV2", kind: .runtime, childContains: "SimulatorRuntime"),
        ],
        "com.google.Chrome": [
            Extra(path: "~/Library/Application Support/Google/Chrome", kind: .data),
            Extra(path: "~/Library/Caches/Google/Chrome", kind: .caches),
        ],
        "com.google.android.studio": [
            Extra(path: "~/Library/Application Support/Google", kind: .data, childPrefix: "AndroidStudio"),
            Extra(path: "~/Library/Caches/Google", kind: .caches, childPrefix: "AndroidStudio"),
            Extra(path: "~/Library/Android", kind: .developer),
            Extra(path: "~/.android", kind: .developer),
            Extra(path: "~/.gradle", kind: .developer),
        ],
        "com.docker.docker": [Extra(path: "~/.docker", kind: .developer)],
        "com.microsoft.VSCode": [
            Extra(path: "~/Library/Application Support/Code", kind: .data),
            Extra(path: "~/.vscode", kind: .developer),
        ],
        "com.todesktop.230313mzl4w4u92": [Extra(path: "~/.cursor", kind: .developer)],
        "com.unity3d.unityhub": [Extra(path: "~/Library/Unity", kind: .data)],
        "com.electron.ollama": [Extra(path: "~/.ollama", kind: .developer)],
    ]

    private static let tips: [String: String] = [
        "com.apple.dt.Xcode": "Simulator runtimes are the big part. Remove the ones you no longer build for in Xcode > Settings > Components. Remove Unused Simulators clears devices whose runtime is gone.",
        "com.google.android.studio": "Delete emulators you do not use in Device Manager, and old SDK versions in SDK Manager.",
        "com.docker.docker": "Most of it is the Docker disk image. Run docker system prune to drop unused images and containers.",
        "com.electron.ollama": "Each model is several GB. ollama list shows them, ollama rm <name> removes one.",
        "com.google.Chrome": "Saved data is your profiles, history and extensions. Clear browsing data inside Chrome to shrink it.",
    ]

    /// Command line tools and SDKs with no app of their own.
    private struct Tool {
        let name: String
        let symbol: String
        let paths: [String]
        let tip: String
    }

    private static let tools: [Tool] = [
        Tool(name: "Homebrew", symbol: "mug", paths: ["/opt/homebrew", "/usr/local/Cellar", "~/Library/Caches/Homebrew"],
             tip: "brew cleanup drops old versions and downloads. brew uninstall removes packages you no longer use."),
        Tool(name: "Rust toolchains", symbol: "gearshape.2", paths: ["~/.rustup", "~/.cargo"],
             tip: "rustup toolchain list shows installed toolchains; uninstall old ones. Build output sits in each project's target folder, under Folders."),
        Tool(name: "Node.js", symbol: "shippingbox", paths: ["~/.npm", "~/.nvm", "~/Library/pnpm", "~/.bun", "~/.yarn"],
             tip: "npm cache clean --force clears the download cache. Remove Node versions you no longer use from nvm."),
        Tool(name: "Ollama models", symbol: "cpu", paths: ["~/.ollama"],
             tip: "ollama list shows models, ollama rm <name> removes one."),
        Tool(name: "Android SDK", symbol: "iphone", paths: ["~/Library/Android", "~/.android", "~/.gradle"],
             tip: "Delete emulators you do not use and old SDK platforms."),
        Tool(name: "Python", symbol: "chevron.left.forwardslash.chevron.right", paths: ["~/.pyenv", "~/miniconda3", "~/anaconda3", "~/.conda"],
             tip: "Remove Python versions and conda environments you no longer use."),
        Tool(name: "Flutter and Dart", symbol: "bird", paths: ["~/.pub-cache", "~/.dartServer", "~/fvm"],
             tip: "flutter pub cache clean clears downloaded packages."),
        Tool(name: "Docker CLI", symbol: "shippingbox.fill", paths: ["~/.docker"],
             tip: "docker system prune drops unused images and containers."),
    ]

    private static var bundleIDs: [String: String] = [:]
    private static var lastUsedCache: [String: Date?] = [:]

    private static func bundleID(for path: String) -> String? {
        if let hit = bundleIDs[path] { return hit.isEmpty ? nil : hit }
        let id = Bundle(url: URL(fileURLWithPath: path))?.bundleIdentifier ?? ""
        bundleIDs[path] = id
        return id.isEmpty ? nil : id
    }

    private static func lastUsed(_ path: String) -> Date? {
        if let hit = lastUsedCache[path] { return hit }
        var date: Date?
        if let item = MDItemCreate(nil, path as CFString) {
            date = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
        }
        lastUsedCache[path] = date
        return date
    }

    /// Every .app under the Applications folders, not looking inside apps.
    private static func appBundles(root: FileNode) -> [FileNode] {
        var out: [FileNode] = []
        func walk(_ n: FileNode) {
            for c in n.children where c.isContainer {
                if c.name.hasSuffix(".app") { out.append(c) } else if c.kind == .folder { walk(c) }
            }
        }
        for p in ["/Applications", "~/Applications"] {
            if let n = find(expand(p), in: root) { walk(n) }
        }
        return out
    }

    static func apps(root: FileNode) -> [AppUsage] {
        var claimed: [String] = []
        func isClaimed(_ path: String) -> Bool {
            claimed.contains { path == $0 || path.hasPrefix($0 + "/") || $0.hasPrefix(path + "/") }
        }
        func take(_ node: FileNode?, _ kind: AppPart.Kind, into parts: inout [AppPart]) {
            guard let node, node.size > 0, !isClaimed(node.path) else { return }
            claimed.append(node.path)
            parts.append(AppPart(node: node, kind: kind))
        }
        func children(of path: String, where match: (String) -> Bool) -> [FileNode] {
            find(expand(path), in: root)?.children.filter { $0.isReal && match($0.name) } ?? []
        }

        var out: [AppUsage] = []
        let lib = "~/Library"
        for app in appBundles(root: root) {
            var name = String(app.name.dropLast(4))
            // Apps kept in a subfolder, like several Unity editors, get the
            // folder name so copies can be told apart.
            if let parent = app.parent, !["Applications"].contains(parent.name) {
                name += " (\(parent.name))"
            }
            let id = bundleID(for: app.path)
            var parts: [AppPart] = []
            take(app, .app, into: &parts)
            for e in id.flatMap({ extras[$0] }) ?? [] {
                if let prefix = e.childPrefix {
                    for c in children(of: e.path, where: { $0.hasPrefix(prefix) }) { take(c, e.kind, into: &parts) }
                } else if let part = e.childContains {
                    for c in children(of: e.path, where: { $0.contains(part) }) { take(c, e.kind, into: &parts) }
                } else {
                    take(find(expand(e.path), in: root), e.kind, into: &parts)
                }
            }
            let keys = [id, String(app.name.dropLast(4))].compactMap { $0 }
            for k in keys {
                take(find(expand("\(lib)/Application Support/\(k)"), in: root), .data, into: &parts)
                take(find(expand("\(lib)/Caches/\(k)"), in: root), .caches, into: &parts)
                take(find(expand("\(lib)/Logs/\(k)"), in: root), .logs, into: &parts)
                take(find("/Library/Application Support/\(k)", in: root), .data, into: &parts)
            }
            if let id {
                for c in children(of: "\(lib)/Containers", where: { $0 == id || $0.hasPrefix(id + ".") }) { take(c, .sandbox, into: &parts) }
                for c in children(of: "\(lib)/Group Containers", where: { $0.localizedCaseInsensitiveContains(id) }) { take(c, .sandbox, into: &parts) }
                for c in children(of: "\(lib)/Caches", where: { $0.hasPrefix(id + ".") }) { take(c, .caches, into: &parts) }
                take(find(expand("\(lib)/HTTPStorages/\(id)"), in: root), .caches, into: &parts)
                take(find(expand("\(lib)/WebKit/\(id)"), in: root), .data, into: &parts)
                take(find(expand("\(lib)/Saved Application State/\(id).savedState"), in: root), .caches, into: &parts)
            }
            out.append(AppUsage(id: app.path, name: name, appNode: app, symbol: "app",
                                parts: parts, lastUsed: lastUsed(app.path), tip: id.flatMap { tips[$0] }))
        }
        for tool in tools {
            var parts: [AppPart] = []
            for p in tool.paths { take(find(expand(p), in: root), .developer, into: &parts) }
            guard !parts.isEmpty else { continue }
            out.append(AppUsage(id: "tool:" + tool.name, name: tool.name, appNode: nil, symbol: tool.symbol,
                                parts: parts, lastUsed: nil, tip: tool.tip))
        }
        return out.filter { $0.total >= 50_000_000 }.sorted { $0.total > $1.total }
    }

    // MARK: Folders

    static func folders(root: FileNode, limit: Int = 80) -> [BigItem] {
        let min = max(root.size / 1000, 250_000_000)
        var out: [BigItem] = []
        var queue = [root]
        while let node = queue.popLast() {
            for child in node.children where child.kind == .folder && child.size >= min {
                if let a = unitAdvice(for: child) {
                    out.append(BigItem(node: child, size: child.size, partial: false, advice: a))
                    continue
                }
                let big = child.children.filter { $0.kind == .folder && $0.size >= min }
                if big.isEmpty {
                    out.append(BigItem(node: child, size: child.size, partial: false, advice: generalAdvice(for: child)))
                } else {
                    queue.append(child)
                    let rest = child.size - big.reduce(Int64(0)) { $0 + $1.size }
                    if rest >= min {
                        out.append(BigItem(node: child, size: rest, partial: true, advice: generalAdvice(for: child)))
                    }
                }
            }
        }
        return Array(out.sorted { $0.size > $1.size }.prefix(limit))
    }

    private static let rebuildable: [String: String] = [
        "node_modules": "Dependencies. Reinstall with npm, pnpm or yarn.",
        ".next": "Next.js build output. Rebuilt on the next build.",
        ".nuxt": "Nuxt build output. Rebuilt on the next build.",
        ".svelte-kit": "SvelteKit build output. Rebuilt on the next build.",
        ".turbo": "Turborepo cache. Rebuilt as needed.",
        ".parcel-cache": "Parcel cache. Rebuilt as needed.",
        ".expo": "Expo cache. Rebuilt as needed.",
        "DerivedData": "Xcode build output. Rebuilt on the next build.",
        "Pods": "CocoaPods dependencies. Reinstall with pod install.",
        ".dart_tool": "Dart build cache. Rebuilt on the next build.",
        ".gradle": "Gradle cache. Rebuilt on the next build.",
    ]

    /// Folders that are cleaned as one unit, so splitting them further
    /// would only hide the answer.
    static func unitAdvice(for node: FileNode) -> Advice? {
        let path = node.path
        let name = node.name
        if path == home + "/.Trash" {
            return Advice(text: "Deleted items still taking space. Emptying the Trash frees it.", action: .emptyTrash)
        }
        if let text = rebuildable[name] { return Advice(text: text, action: .trash) }
        if name == "target", node.children.contains(where: { ["debug", "release", "doc"].contains($0.name) }) {
            return Advice(text: "Rust build output. Cargo rebuilds it on the next build.", action: .trash)
        }
        if name == "build", node.children.contains(where: { ["intermediates", "ios", "macos", "app", "outputs", "web"].contains($0.name) }) {
            return Advice(text: "Build output. Rebuilt on the next build.", action: .trash)
        }
        if path == home + "/Library/Developer/CoreSimulator/Devices" {
            return Advice(text: "iOS Simulator devices. Remove unused ones here, or delete others in Xcode > Window > Devices and Simulators.", action: .removeUnusedSimulators)
        }
        if path.hasPrefix("/System/Library/AssetsV2/"), name.contains("SimulatorRuntime") {
            return Advice(text: "Simulator runtimes. Remove ones you no longer build for in Xcode > Settings > Components.", action: .none)
        }
        if path == home + "/Library/Caches" || path == home + "/.cache" || path == home + "/.npm" {
            return Advice(text: "Caches. Safe to clear, apps rebuild them.", action: .emptyContents)
        }
        if path == home + "/Library/Developer/Xcode/iOS DeviceSupport" {
            return Advice(text: "Debug symbols for devices you plugged in. Xcode recreates them when needed.", action: .emptyContents)
        }
        if path == home + "/.ollama/models" {
            return Advice(text: "Ollama models. ollama list shows them, ollama rm <name> removes one.", action: .review)
        }
        if path == home + "/.android/avd" {
            return Advice(text: "Android emulators. Delete unused ones in Android Studio > Device Manager.", action: .review)
        }
        if path == home + "/Library/Mobile Documents" {
            return Advice(text: "iCloud Drive files kept on this Mac. Turn on Optimize Mac Storage to keep only recent ones here.", action: .review)
        }
        if path == home + "/Pictures/Photos Library.photoslibrary" {
            return Advice(text: "Your Photos library. Turn on Optimize Mac Storage in Photos settings.", action: .review)
        }
        if path == "/private/var/vm" {
            return Advice(text: "Memory swap and sleep image, managed by macOS.", action: .none)
        }
        return nil
    }

    static func generalAdvice(for node: FileNode) -> Advice {
        let path = node.path
        if path == "/Applications" || path == home + "/Applications" {
            return Advice(text: "Installed apps. See the Apps tab for each one with its data, and uninstall from there.", action: .none)
        }
        if path.hasPrefix("/System") || path.hasPrefix("/usr") || path.hasPrefix("/private") || path.hasPrefix("/Library/Apple") {
            return Advice(text: "Managed by macOS.", action: .none)
        }
        if path.hasPrefix(home + "/Library/Application Support/") || path.hasPrefix(home + "/Library/Containers/") {
            return Advice(text: "An app's saved data. Clean it up from inside the app, or remove the app in Apps.", action: .review)
        }
        if path.hasPrefix(home + "/Library/Caches/") {
            return Advice(text: "Cache. Safe to clear, the app rebuilds it.", action: .trash)
        }
        if path.hasPrefix(home + "/Downloads") {
            return Advice(text: "Downloads. Installers and old files are usually safe to delete.", action: .review)
        }
        if path.hasPrefix(home + "/Library/") || path.hasPrefix("/Library/") || path.hasPrefix("/opt/") {
            return Advice(text: "Used by an app or tool. Check Apps to see which.", action: .review)
        }
        return Advice(text: "Your files. Open it to decide what to keep.", action: .review)
    }

    // MARK: Files

    static func files(root: FileNode, limit: Int = 60) -> [BigItem] {
        let min = max(root.size / 2000, 200_000_000)
        var out: [FileNode] = []
        func walk(_ n: FileNode) {
            for c in n.children where c.size >= min {
                if c.kind == .file { out.append(c) } else if c.kind == .folder { walk(c) }
            }
        }
        walk(root)
        return out.sorted { $0.size > $1.size }.prefix(limit).map {
            BigItem(node: $0, size: $0.size, partial: false, advice: fileAdvice(for: $0))
        }
    }

    static func fileAdvice(for node: FileNode) -> Advice {
        let path = node.path
        let ext = (node.name as NSString).pathExtension.lowercased()
        if path.contains("SimulatorRuntime") {
            return Advice(text: "An iOS Simulator runtime. Remove versions you no longer build for in Xcode > Settings > Components.", action: .none)
        }
        if path.hasPrefix(home + "/Library/Android/sdk/system-images") {
            return Advice(text: "An Android emulator image. Remove unused ones in Android Studio > SDK Manager.", action: .none)
        }
        if path.hasPrefix("/System") || path.hasPrefix("/private") || path.hasPrefix("/usr") {
            return Advice(text: "Managed by macOS.", action: .none)
        }
        if path.hasPrefix(home + "/.ollama/") {
            return Advice(text: "Part of an Ollama model. Remove it with ollama rm.", action: .none)
        }
        switch ext {
        case "dmg", "pkg", "iso", "xip":
            return Advice(text: "Installer. Safe to delete once the app is installed.", action: .trash)
        case "zip", "rar", "7z", "tar", "gz", "tgz":
            return Advice(text: "Archive. Delete it if you already unpacked it.", action: .trash)
        case "mov", "mp4", "m4v", "mkv", "avi", "prores":
            return Advice(text: "Video. Move it to an external drive or delete it.", action: .trash)
        case "qcow2", "img", "vdi", "vmdk", "raw":
            return Advice(text: "An emulator or virtual machine disk. Delete the device in its app instead.", action: .review)
        default:
            return Advice(text: "Check what it is before deleting.", action: .trash)
        }
    }
}
