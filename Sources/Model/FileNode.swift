import Foundation

/// One entry in the scanned tree. Folders keep every child of at least
/// `Scanner.minNodeSize`; everything smaller is rolled into a single
/// "Smaller items" node so a full-disk scan stays light in memory.
final class FileNode: Identifiable, @unchecked Sendable {
    enum Kind {
        case file, folder, package, smallItems, systemData
    }

    let id = UUID()
    let url: URL
    let name: String
    let kind: Kind
    var size: Int64
    var itemCount: Int
    var children: [FileNode] = []
    weak var parent: FileNode?
    var unreadable = false

    init(url: URL, name: String, kind: Kind, size: Int64 = 0, itemCount: Int = 0) {
        self.url = url
        self.name = name
        self.kind = kind
        self.size = size
        self.itemCount = itemCount
    }

    var key: String { id.uuidString }
    var path: String { url.path }

    var displayName: String {
        switch kind {
        case .smallItems: return "Smaller items"
        case .systemData: return "System Data and snapshots"
        default: return name
        }
    }

    /// Real files and folders on disk, as opposed to the synthetic rollups.
    var isReal: Bool { kind == .file || kind == .folder || kind == .package }
    var isContainer: Bool { kind == .folder || kind == .package }
    var canDrill: Bool { isContainer && !children.isEmpty }

    func isDescendant(of other: FileNode) -> Bool {
        var cursor: FileNode? = self
        while let n = cursor {
            if n === other { return true }
            cursor = n.parent
        }
        return false
    }

    /// Root first, self last.
    var lineage: [FileNode] {
        var out: [FileNode] = []
        var cursor: FileNode? = self
        while let n = cursor {
            out.append(n)
            cursor = n.parent
        }
        return out.reversed()
    }

    func sortChildren() {
        children.sort { $0.size > $1.size }
    }

    /// Changes this node's size and every ancestor's by the same amount.
    func adjust(size delta: Int64, items itemDelta: Int) {
        var cursor: FileNode? = self
        while let n = cursor {
            n.size += delta
            n.itemCount += itemDelta
            n.sortChildren()
            cursor = n.parent
        }
    }
}
