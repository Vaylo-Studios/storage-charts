import Foundation

/// Where the space actually sits, as one flat ranked list.
///
/// Big folders are split until each piece is either a single thing (a file,
/// an app, a folder with nothing big inside) or the rest of a folder once
/// its big children are listed on their own. No byte is listed twice, so
/// the list adds up.
struct Hotspot: Identifiable {
    let node: FileNode
    let size: Int64
    /// What is left in `node` after its big children are listed separately.
    let loose: Bool

    var id: String { node.key + (loose ? "-loose" : "") }
}

enum Hotspots {
    /// Pieces smaller than this are not worth listing on their own.
    static func threshold(for total: Int64) -> Int64 {
        max(total / 200, 100_000_000)
    }

    static func find(in top: FileNode, limit: Int = 60) -> [Hotspot] {
        let min = threshold(for: top.size)
        var out: [Hotspot] = []
        var queue: [FileNode] = top.isContainer ? [top] : []

        while let node = queue.popLast() {
            let big = node.isContainer && node.kind != .package
                ? node.children.filter { $0.size >= min }
                : []
            if big.isEmpty {
                out.append(Hotspot(node: node, size: node.size, loose: false))
                continue
            }
            queue.append(contentsOf: big)
            let rest = node.size - big.reduce(Int64(0)) { $0 + $1.size }
            if rest >= min { out.append(Hotspot(node: node, size: rest, loose: true)) }
        }
        return Array(out.sorted { $0.size > $1.size }.prefix(limit))
    }

    /// Follows the child that holds most of `node` down to where the size
    /// stops being concentrated. Nil when no single child dominates.
    static func mostlyIn(_ node: FileNode) -> FileNode? {
        guard node.isContainer, node.kind != .package else { return nil }
        var cursor = node
        while cursor.isContainer, cursor.kind != .package,
              let first = cursor.children.first(where: { $0.isReal }),
              first.size * 2 >= cursor.size, first.size > 0 {
            cursor = first
        }
        return cursor === node ? nil : cursor
    }

    /// `node`'s path below `top`, for a compact "Developer/CoreSimulator".
    static func relativePath(_ node: FileNode, from top: FileNode) -> String {
        var parts: [String] = []
        var cursor: FileNode? = node
        while let c = cursor, c !== top {
            parts.append(c.name)
            cursor = c.parent
        }
        return parts.reversed().joined(separator: "/")
    }
}
