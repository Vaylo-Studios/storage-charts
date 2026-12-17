import Foundation
import SwiftUI

/// The disk split into plain areas (build files, simulators, apps, media...)
/// so the first screen answers "what is using my space and what can I cut"
/// instead of showing a folder tree. Every byte lands in exactly one area.
enum AreaKind: String, CaseIterable, Identifiable {
    case buildFiles, caches, simulators, android, aiModels, virtualMachines, devTools
    case apps, appData, projects, media, downloads, icloud, mail, files, trash, system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .buildFiles: return "Developer build files"
        case .caches: return "Caches"
        case .simulators: return "Xcode and iOS Simulators"
        case .android: return "Android SDK and emulators"
        case .aiModels: return "AI models"
        case .virtualMachines: return "Docker and virtual machines"
        case .devTools: return "Developer tools"
        case .apps: return "Apps"
        case .appData: return "App data"
        case .projects: return "Code projects"
        case .media: return "Photos, videos and music"
        case .downloads: return "Downloads"
        case .icloud: return "iCloud Drive"
        case .mail: return "Mail and Messages"
        case .files: return "Documents and other files"
        case .trash: return "Trash"
        case .system: return "macOS and system"
        }
    }

    var symbol: String {
        switch self {
        case .buildFiles: return "hammer.fill"
        case .caches: return "arrow.triangle.2.circlepath"
        case .simulators: return "iphone"
        case .android: return "smartphone"
        case .aiModels: return "cpu.fill"
        case .virtualMachines: return "shippingbox.fill"
        case .devTools: return "wrench.and.screwdriver.fill"
        case .apps: return "square.grid.2x2.fill"
        case .appData: return "tray.full.fill"
        case .projects: return "chevron.left.forwardslash.chevron.right"
        case .media: return "photo.fill.on.rectangle.fill"
        case .downloads: return "arrow.down.circle.fill"
        case .icloud: return "icloud.fill"
        case .mail: return "envelope.fill"
        case .files: return "doc.fill"
        case .trash: return "trash.fill"
        case .system: return "applelogo"
        }
    }

    var color: Color {
        switch self {
        case .buildFiles: return Color(red: 0.98, green: 0.45, blue: 0.09)
        case .caches: return Color(red: 0.64, green: 0.90, blue: 0.21)
        case .simulators: return Color(red: 0.24, green: 0.42, blue: 1.00)
        case .android: return Color(red: 0.06, green: 0.73, blue: 0.51)
        case .aiModels: return Color(red: 0.66, green: 0.33, blue: 0.97)
        case .virtualMachines: return Color(red: 0.13, green: 0.76, blue: 0.93)
        case .devTools: return Color(red: 0.39, green: 0.40, blue: 0.95)
        case .apps: return Color(red: 0.08, green: 0.72, blue: 0.65)
        case .appData: return Color(red: 0.93, green: 0.28, blue: 0.60)
        case .projects: return Color(red: 0.96, green: 0.62, blue: 0.04)
        case .media: return Color(red: 0.94, green: 0.27, blue: 0.27)
        case .downloads: return Color(red: 0.30, green: 0.65, blue: 1.00)
        case .icloud: return Color(red: 0.55, green: 0.75, blue: 1.00)
        case .mail: return Color(red: 0.85, green: 0.55, blue: 0.95)
        case .files: return Color(white: 0.62)
        case .trash: return Color(white: 0.48)
        case .system: return Color(white: 0.36)
        }
    }

    /// What it is, in one line.
    var what: String {
        switch self {
        case .buildFiles: return "node_modules, Rust target, DerivedData, .next and other build output. All of it rebuilds."
        case .caches: return "Temporary files apps and tools keep to go faster. They rebuild as needed."
        case .simulators: return "Simulator devices, iOS runtimes, device symbols and Xcode data."
        case .android: return "Android SDK platforms, system images and emulators."
        case .aiModels: return "Downloaded local models. Each one is several GB."
        case .virtualMachines: return "Docker's disk image and virtual machine disks."
        case .devTools: return "Homebrew, toolchains, package managers and SDKs."
        case .apps: return "The installed apps themselves."
        case .appData: return "Settings, accounts and files apps keep in your Library."
        case .projects: return "Your source code, not counting build output."
        case .media: return "Your Photos library, Movies and Music."
        case .downloads: return "Everything in your Downloads folder."
        case .icloud: return "iCloud Drive files stored on this Mac."
        case .mail: return "Mail messages and attachments, Messages history."
        case .files: return "Documents, Desktop and everything else in your home folder."
        case .trash: return "Deleted items still taking space until the Trash is emptied."
        case .system: return "macOS itself, swap, snapshots and system data. Managed by macOS."
        }
    }

    /// How to make it smaller.
    var howToCut: String {
        switch self {
        case .buildFiles: return "Safe to clear. Each project rebuilds what it needs on its next build."
        case .caches: return "Safe to clear. Apps rebuild their caches the next time they need them."
        case .simulators: return "Remove Unused deletes simulators whose iOS version is gone. Delete old iOS versions in Xcode > Settings > Components, and devices in Window > Devices and Simulators."
        case .android: return "Delete emulators you do not use in Android Studio > Device Manager, and old system images in SDK Manager."
        case .aiModels: return "Remove models you no longer run. For Ollama: ollama list, then ollama rm <name>."
        case .virtualMachines: return "Run docker system prune to drop unused images, and delete VMs you no longer use."
        case .devTools: return "brew cleanup, and uninstall toolchains and versions you no longer use."
        case .apps: return "Uninstall apps you do not use. The Apps tab shows each one with its data."
        case .appData: return "Mostly one or two apps. Clean up inside the app, or uninstall it from the Apps tab."
        case .projects: return "Archive or delete old projects you no longer work on."
        case .media: return "Turn on Optimize Mac Storage in Photos, and move old videos to an external drive."
        case .downloads: return "Installers and old downloads are usually safe to delete."
        case .icloud: return "Turn on Optimize Mac Storage in System Settings > Apple Account > iCloud."
        case .mail: return "Delete large attachments, or set Messages to keep messages for one year."
        case .files: return "Your own files. Look through the biggest ones below."
        case .trash: return "Empty the Trash to free this space."
        case .system: return "Nothing to do here. macOS frees purgeable space on its own when it needs it."
        }
    }

    /// Areas whose contents can be cleared in one click without losing anything.
    var isSafeToClear: Bool { self == .buildFiles || self == .caches }
}

struct AreaItem: Identifiable {
    let node: FileNode
    let size: Int64
    /// The rest of a folder once its big parts are listed on their own.
    let partial: Bool
    let advice: Advice
    var id: String { node.key + (partial ? "-rest" : "") }
}

struct Area: Identifiable {
    let kind: AreaKind
    var size: Int64 = 0
    /// The biggest pieces, each one thing you can act on.
    var items: [AreaItem] = []
    /// Nodes cleared by the one-click clear, for areas where that is safe.
    var clearable: [FileNode] = []
    var clearableSize: Int64 { clearable.reduce(0) { $0 + $1.size } }
    var id: String { kind.rawValue }
}

struct Overview {
    var areas: [Area] = []
    var total: Int64 = 0
    var safe: [FileNode] { areas.filter(\.kind.isSafeToClear).flatMap(\.clearable) }
    var safeSize: Int64 { areas.filter(\.kind.isSafeToClear).reduce(0) { $0 + $1.clearableSize } }
}

enum OverviewBuilder {
    private static let home = NSHomeDirectory()

    private enum Rule {
        /// The whole subtree belongs to the area and is listed as one item.
        case unit(AreaKind)
        /// The subtree belongs to the area unless a deeper rule says otherwise.
        case broad(AreaKind)
    }

    private static let buildNames: Set<String> = [
        "node_modules", ".next", ".nuxt", ".svelte-kit", ".turbo", ".parcel-cache", ".expo",
        "DerivedData", "Pods", ".dart_tool", ".build",
    ]

    private static func h(_ p: String) -> String { home + "/" + p }

    /// Exact paths first, so names like .gradle in the home folder do not
    /// get treated as a project's build cache.
    private static let pathRules: [String: Rule] = {
        var r: [String: Rule] = [:]
        func s(_ p: String) -> String { NSHomeDirectory() + "/" + p }
        r[s(".Trash")] = .unit(.trash)
        r[s("Library/Caches")] = .broad(.caches)
        r[s(".cache")] = .broad(.caches)
        r[s(".npm")] = .unit(.caches)
        r["/Library/Caches"] = .broad(.caches)
        r[s("Library/Developer/Xcode/DerivedData")] = .unit(.buildFiles)
        r[s("Library/Developer")] = .broad(.simulators)
        r["/Library/Developer/CoreSimulator"] = .broad(.simulators)
        r[s("Library/Android")] = .broad(.android)
        r[s(".android")] = .broad(.android)
        r[s(".gradle")] = .broad(.android)
        r[s(".ollama")] = .broad(.aiModels)
        r[s(".cache/huggingface")] = .broad(.aiModels)
        r[s(".cache/lm-studio")] = .broad(.aiModels)
        r[s(".lmstudio")] = .broad(.aiModels)
        r[s("Library/Containers/com.docker.docker")] = .broad(.virtualMachines)
        r[s(".docker")] = .broad(.virtualMachines)
        r[s("Library/Containers/com.utmapp.UTM")] = .broad(.virtualMachines)
        r[s("Parallels")] = .broad(.virtualMachines)
        r[s("Virtual Machines.localized")] = .broad(.virtualMachines)
        r[s(".orbstack")] = .broad(.virtualMachines)
        r["/opt/homebrew"] = .broad(.devTools)
        r["/usr/local"] = .broad(.devTools)
        r["/Library/Developer"] = .broad(.devTools)
        for p in [".rustup", ".cargo", ".nvm", ".bun", ".yarn", "Library/pnpm", ".pyenv", "miniconda3", "anaconda3",
                  ".conda", ".pub-cache", "fvm", "flutter", "go", ".dartServer", ".vscode", ".cursor", ".m2", ".sdkman"] {
            r[s(p)] = .broad(.devTools)
        }
        r["/Applications"] = .broad(.apps)
        r[s("Applications")] = .broad(.apps)
        r[s("Library")] = .broad(.appData)
        r[s("Library/Mobile Documents")] = .broad(.icloud)
        r[s("Library/Mail")] = .broad(.mail)
        r[s("Library/Messages")] = .broad(.mail)
        r[s("Pictures")] = .broad(.media)
        r[s("Movies")] = .broad(.media)
        r[s("Music")] = .broad(.media)
        r[s("Downloads")] = .broad(.downloads)
        for p in ["Projects", "projects", "Developer", "code", "Code", "dev", "src", "GitHub", "repos", "Repos", "workspace"] {
            r[s(p)] = .broad(.projects)
        }
        r["/Users"] = .broad(.files)
        r[NSHomeDirectory()] = .broad(.files)
        for p in ["/System", "/private", "/usr", "/bin", "/sbin", "/Library", "/opt", "/cores", "/Volumes"] {
            r[p] = r[p] ?? .broad(.system)
        }
        return r
    }()

    private static func rule(for node: FileNode) -> Rule? {
        if node.kind == .systemData { return .unit(.system) }
        let path = node.path
        if let r = pathRules[path] { return r }
        if path.hasPrefix("/System/Library/AssetsV2/"), node.name.contains("SimulatorRuntime") { return .unit(.simulators) }
        guard node.kind == .folder else { return nil }
        if buildNames.contains(node.name) { return .unit(.buildFiles) }
        if node.name == "target", node.children.contains(where: { ["debug", "release", "doc", "CACHEDIR.TAG"].contains($0.name) }) {
            return .unit(.buildFiles)
        }
        if node.name == "build", node.children.contains(where: { ["intermediates", "ios", "macos", "app", "outputs", "web", "generated", "tmp"].contains($0.name) }) {
            return .unit(.buildFiles)
        }
        return nil
    }

    static func build(root: FileNode) -> Overview {
        var sizes: [AreaKind: Int64] = [:]
        var anchors: [AreaKind: [FileNode]] = [:]
        var units: [AreaKind: [FileNode]] = [:]
        /// Bytes of each node that belong to the node's own area.
        var own: [ObjectIdentifier: Int64] = [:]
        var areaOf: [ObjectIdentifier: AreaKind] = [:]

        let rootDefault: AreaKind = root.path == "/" ? .system : .files

        /// Every byte goes to exactly one area: units take their whole
        /// subtree, loose files and leftovers go to the folder's area.
        func walk(_ node: FileNode, inherited: AreaKind) {
            let id = ObjectIdentifier(node)
            let r = rule(for: node)
            if case .unit(let k) = r {
                sizes[k, default: 0] += node.size
                units[k, default: []].append(node)
                own[id] = node.size
                areaOf[id] = k
                return
            }
            var k = inherited
            if case .broad(let b) = r {
                k = b
                if b != inherited || node === root { anchors[b, default: []].append(node) }
            }
            areaOf[id] = k
            var mine: Int64 = 0
            var childSum: Int64 = 0
            for c in node.children {
                childSum += c.size
                let cid = ObjectIdentifier(c)
                if c.kind == .folder || (c.kind == .package && rule(for: c) != nil) {
                    walk(c, inherited: k)
                    if areaOf[cid] == k { mine += own[cid] ?? 0 }
                } else {
                    areaOf[cid] = k
                    own[cid] = c.size
                    sizes[k, default: 0] += c.size
                    mine += c.size
                }
            }
            let leftover = max(node.size - childSum, 0)
            sizes[k, default: 0] += leftover
            own[id] = mine + leftover
        }

        if rule(for: root) == nil { anchors[rootDefault, default: []].append(root) }
        walk(root, inherited: rootDefault)

        func ownSize(_ n: FileNode) -> Int64 { own[ObjectIdentifier(n)] ?? 0 }

        var areas: [Area] = []
        for kind in AreaKind.allCases {
            let size = sizes[kind] ?? 0
            guard size >= 50_000_000 else { continue }
            var area = Area(kind: kind, size: size)
            let min = max(size / 60, 150_000_000)
            var items: [AreaItem] = []
            let unitIDs = Set((units[kind] ?? []).map(ObjectIdentifier.init))

            for u in units[kind] ?? [] where u.size >= min {
                items.append(AreaItem(node: u, size: u.size, partial: false, advice: advice(for: u, in: kind)))
            }
            // Broad areas are split until each piece is one thing to act on.
            func split(_ n: FileNode) {
                let big = n.children.filter { c in
                    areaOf[ObjectIdentifier(c)] == kind && ownSize(c) >= min && c.kind == .folder
                        && !unitIDs.contains(ObjectIdentifier(c))
                }
                let bigFiles = n.children.filter {
                    areaOf[ObjectIdentifier($0)] == kind && ownSize($0) >= min && $0.kind != .folder
                }
                if big.isEmpty && n !== root {
                    if ownSize(n) >= min { items.append(AreaItem(node: n, size: ownSize(n), partial: false, advice: advice(for: n, in: kind))) }
                    return
                }
                for b in big { split(b) }
                for f in bigFiles { items.append(AreaItem(node: f, size: f.size, partial: false, advice: advice(for: f, in: kind))) }
                let rest = ownSize(n) - big.reduce(0) { $0 + ownSize($1) } - bigFiles.reduce(0) { $0 + $1.size }
                if rest >= min && n !== root {
                    items.append(AreaItem(node: n, size: rest, partial: true, advice: advice(for: n, in: kind)))
                }
            }
            for a in anchors[kind] ?? [] where areaOf[ObjectIdentifier(a)] == kind { split(a) }

            area.items = Array(items.sorted { $0.size > $1.size }.prefix(8))
            if kind.isSafeToClear {
                area.clearable = clearable(kind: kind, units: units[kind] ?? [], anchors: anchors[kind] ?? [], areaOf: areaOf)
            }
            areas.append(area)
        }
        return Overview(areas: areas.sorted { $0.size > $1.size }, total: root.size)
    }

    /// What the one-click clear removes: every build folder, and the
    /// contents of cache folders (not the folders apps expect to exist).
    private static func clearable(kind: AreaKind, units: [FileNode], anchors: [FileNode],
                                  areaOf: [ObjectIdentifier: AreaKind]) -> [FileNode] {
        switch kind {
        case .buildFiles:
            return units.filter { $0.size >= 1_000_000 }
        case .caches:
            var out = units.filter { $0.size >= 1_000_000 }
            for a in anchors {
                out += a.children.filter {
                    $0.isReal && $0.size >= 1_000_000 && areaOf[ObjectIdentifier($0)] == .caches
                }
            }
            return out
        default:
            return []
        }
    }

    private static func advice(for node: FileNode, in kind: AreaKind) -> Advice {
        switch kind {
        case .buildFiles:
            return BreakdownBuilder.unitAdvice(for: node) ?? Advice(text: "Build output. Rebuilt on the next build.", action: .trash)
        case .caches:
            return Advice(text: "Cache. Safe to clear, rebuilt when needed.", action: node.path == h("Library/Caches") ? .emptyContents : .trash)
        case .trash:
            return Advice(text: "Emptying the Trash frees it.", action: .emptyTrash)
        case .system:
            return Advice(text: "Managed by macOS.", action: .none)
        case .apps where node.name.hasSuffix(".app"):
            return Advice(text: "An app. Uninstall it from the Apps tab to remove its data too.", action: .none)
        default:
            break
        }
        if let a = BreakdownBuilder.unitAdvice(for: node) { return a }
        if node.kind == .file { return BreakdownBuilder.fileAdvice(for: node) }
        return BreakdownBuilder.generalAdvice(for: node)
    }
}
