import AppKit
import SwiftUI

/// Every place the space sits, biggest first, with no byte counted twice.
/// Clicking a row shows it highlighted in its folder's chart.
struct LargestView: View {
    @EnvironmentObject private var store: StorageStore

    var body: some View {
        if let top = store.focus {
            let spots = Hotspots.find(in: top)
            let clearable = Set(store.quickWins.map(\.node.path))
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(top === store.root ? "Where \(Bytes.format(top.size)) sits" : "Where \(Bytes.format(top.size)) in \(top.displayName) sits")
                        .font(.system(size: 18, weight: .semibold))
                    Text("Big folders are split until each row is one thing, or the rest of a folder once its big items are listed on their own. Nothing is counted twice. Click a row to see it in the chart.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondary)
                }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(spots) { spot in
                            LargestRow(spot: spot,
                                       fraction: Double(spot.size) / Double(max(top.size, 1)),
                                       clearable: isClearable(spot, clearable))
                            Rectangle().fill(Theme.hairline).frame(height: 1)
                        }
                    }
                }
            }
        }
    }

    private func isClearable(_ spot: Hotspot, _ paths: Set<String>) -> Bool {
        guard spot.node.isReal, !spot.loose else { return false }
        var path = spot.node.path
        while path.count > 1 {
            if paths.contains(path) { return true }
            path = (path as NSString).deletingLastPathComponent
        }
        return false
    }
}

private struct LargestRow: View {
    @EnvironmentObject private var store: StorageStore
    let spot: Hotspot
    let fraction: Double
    let clearable: Bool
    @State private var hovering = false

    private var node: FileNode { spot.node }

    private var title: String {
        switch node.kind {
        case .smallItems: return "Small files in \(node.parent?.displayName ?? node.url.lastPathComponent)"
        case .systemData: return node.displayName
        default: return spot.loose ? "Other items in \(node.displayName)" : node.displayName
        }
    }

    /// Where it is, relative to the view's top folder when that is shorter.
    private var location: String {
        let folder = spot.loose || node.kind == .smallItems ? node.path : (node.path as NSString).deletingLastPathComponent
        return PathText.short(folder)
    }

    var body: some View {
        HStack(spacing: 10) {
            icon.frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 13, weight: hovering ? .medium : .regular))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if clearable {
                        Text("Safe to clear")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Theme.success)
                            .padding(.horizontal, 5)
                            .frame(height: 16)
                            .background(Theme.success.opacity(0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                }
                if node.kind != .systemData {
                    Text(location)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiary)
                        .lineLimit(1)
                        .truncationMode(.head)
                } else {
                    Text("Snapshots, swap, purgeable space and protected system files")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            if hovering && node.isReal {
                actions
            } else {
                Text(fraction.formatted(.percent.precision(.fractionLength(0...1))))
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiary)
                    .monospacedDigit()
            }
            Text(Bytes.format(spot.size))
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
                .frame(width: 70, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 44)
        .background(alignment: .leading) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    if hovering { Theme.surface }
                    Theme.accent.opacity(0.10).frame(width: g.size.width * fraction)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { reveal() }
        .contextMenu {
            if node.isReal {
                Button("Show in Chart") { reveal() }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([node.url]) }
                Button("Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(node.path, forType: .string)
                }
                if !spot.loose {
                    Divider()
                    Button("Move to Trash") { store.trash(node) }
                        .disabled(!store.isDeletable(node) || store.busy)
                }
            }
        }
    }

    private func reveal() {
        switch node.kind {
        case .smallItems, .systemData:
            if let parent = node.parent { store.reveal(parent, loose: true) }
        default:
            store.reveal(node, loose: spot.loose)
        }
    }

    @ViewBuilder private var icon: some View {
        switch node.kind {
        case .smallItems:
            Image(systemName: "square.stack.3d.up").foregroundStyle(Theme.secondary)
        case .systemData:
            Image(systemName: "gearshape.2.fill").foregroundStyle(Theme.secondary)
        default:
            if spot.loose {
                Image(systemName: "doc.on.doc").foregroundStyle(Theme.secondary)
            } else if let img = IconCache.icon(for: node) {
                Image(nsImage: img).resizable().interpolation(.high)
            }
        }
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 2) {
            IconButton(symbol: "chart.pie", help: "Show in chart") { reveal() }
            IconButton(symbol: "magnifyingglass", help: "Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([node.url])
            }
            if !spot.loose && store.isDeletable(node) {
                IconButton(symbol: "trash", help: "Move to Trash") { store.trash(node) }
                    .foregroundStyle(Theme.danger)
                    .disabled(store.busy)
            }
        }
    }
}
