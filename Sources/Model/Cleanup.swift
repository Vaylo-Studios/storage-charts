import Foundation

/// Something that can be cleared and comes back on its own: build output,
/// dependency folders and caches.
struct CleanTarget: Identifiable {
    let id = UUID()
    let node: FileNode
    let reason: String
    /// Caches are emptied rather than removed, so the apps that own them keep
    /// their folder.
    let contentsOnly: Bool
}

enum Cleanup {
    static let minimumSize: Int64 = 50_000_000

    /// Folder names that are always rebuildable wherever they appear.
    private static let rebuildable: [String: String] = [
        "node_modules": "Reinstalls with npm, pnpm or yarn",
        ".next": "Next.js rebuilds it on the next build",
        ".nuxt": "Nuxt rebuilds it on the next build",
        ".svelte-kit": "SvelteKit rebuilds it on the next build",
        ".turbo": "Turborepo cache",
        ".parcel-cache": "Parcel cache",
        ".expo": "Expo cache",
        "DerivedData": "Xcode rebuilds it on the next build",
        "Pods": "Reinstalls with pod install",
    ]

    /// Specific cache folders, emptied in place.
    private static var caches: [String: String] {
        let h = NSHomeDirectory()
        return [
            h + "/Library/Caches": "Apps rebuild their caches as needed",
            h + "/.npm": "npm download cache",
            h + "/.cache": "Tool caches and downloaded models, fetched again when needed",
            h + "/.gradle/caches": "Gradle download cache",
            h + "/.dartServer": "Dart analysis cache",
            h + "/Library/Developer/Xcode/iOS DeviceSupport": "Xcode recreates it when a device connects",
            h + "/Library/Developer/CoreSimulator/Caches": "Simulator caches",
            h + "/Library/Developer/Xcode/DerivedData": "Xcode rebuilds it on the next build",
        ]
    }

    static func find(in root: FileNode) -> [CleanTarget] {
        let cachePaths = caches
        var out: [CleanTarget] = []

        func walk(_ node: FileNode) {
            if node.isContainer {
                if let reason = cachePaths[node.path] {
                    if node.size >= minimumSize { out.append(CleanTarget(node: node, reason: reason, contentsOnly: true)) }
                    return
                }
                if let reason = rebuildable[node.name], node.kind == .folder {
                    if node.size >= minimumSize { out.append(CleanTarget(node: node, reason: reason, contentsOnly: false)) }
                    return
                }
            }
            for child in node.children where child.isContainer && child.size >= minimumSize {
                walk(child)
            }
        }

        walk(root)
        return out.sorted { $0.node.size > $1.node.size }
    }
}
