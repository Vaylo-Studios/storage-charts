import CoreServices
import CryptoKit
import Foundation

/// A finished scan saved to disk, so the next launch shows results at once
/// and only catches up on what changed since (see `ChangeWatcher`).
struct SavedScan: Codable {
    static let currentVersion = 2

    var version = SavedScan.currentVersion
    var rootPath: String
    var name: String
    var scannedAt: Date
    /// The FSEvents id to resume from: every change after it is replayed.
    var eventId: UInt64
    var volumeUUID: String
    var hadFullDiskAccess: Bool
    var lockedSkipped: [String]
    var tree: SavedNode
}

struct SavedNode: Codable {
    var n: String
    var k: UInt8
    var s: Int64
    var c: Int
    var u: Bool?
    var ch: [SavedNode]?
}

enum ScanCache {
    static let directory: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("com.vaylostudios.storagecharts/scans", isDirectory: true)
    }()

    static func key(for rootPath: String) -> String {
        let digest = SHA256.hash(data: Data(rootPath.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    private static func file(for rootPath: String) -> URL {
        directory.appendingPathComponent(key(for: rootPath) + ".plist")
    }

    // MARK: Tree conversion (main actor: the tree is only mutated there)

    static func encode(_ node: FileNode) -> SavedNode {
        let kind: UInt8
        switch node.kind {
        case .file: kind = 0
        case .folder: kind = 1
        case .package: kind = 2
        case .smallItems: kind = 3
        case .systemData: kind = 4
        }
        let kids = node.children.filter { $0.kind != .systemData }.map(encode)
        return SavedNode(n: node.name, k: kind, s: node.size, c: node.itemCount,
                         u: node.unreadable ? true : nil, ch: kids.isEmpty ? nil : kids)
    }

    static func decode(_ saved: SavedNode, url: URL) -> FileNode {
        let kind: FileNode.Kind
        switch saved.k {
        case 0: kind = .file
        case 2: kind = .package
        case 3: kind = .smallItems
        default: kind = .folder
        }
        let node = FileNode(url: url, name: saved.n, kind: kind, size: saved.s, itemCount: saved.c)
        node.unreadable = saved.u ?? false
        if let kids = saved.ch {
            node.children = kids.map { child in
                let childURL = child.k == 3 ? url : url.appendingPathComponent(child.n, isDirectory: child.k != 0)
                let n = decode(child, url: childURL)
                n.parent = node
                return n
            }
        }
        return node
    }

    // MARK: Disk

    static func save(_ scan: SavedScan) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            let data = try encoder.encode(scan)
            try data.write(to: file(for: scan.rootPath), options: .atomic)
        } catch {
            NSLog("Storage Charts: could not save scan: \(error)")
        }
    }

    static func load(rootPath: String) -> SavedScan? {
        guard let data = try? Data(contentsOf: file(for: rootPath)),
              let scan = try? PropertyListDecoder().decode(SavedScan.self, from: data),
              scan.version == SavedScan.currentVersion,
              scan.rootPath == rootPath
        else { return nil }
        return scan
    }

    /// FSEvents ids are only meaningful on the same volume database.
    static func volumeUUID(for path: String) -> String {
        var st = stat()
        guard stat(path, &st) == 0, let uuid = FSEventsCopyUUIDForDevice(st.st_dev) else { return "" }
        return (CFUUIDCreateString(nil, uuid) as String?) ?? ""
    }
}
