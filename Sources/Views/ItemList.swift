import AppKit
import SwiftUI

@MainActor
enum IconCache {
    private static var cache: [String: NSImage] = [:]

    static func icon(for node: FileNode) -> NSImage? {
        guard node.isReal else { return nil }
        if let hit = cache[node.path] { return hit }
        let img = NSWorkspace.shared.icon(forFile: node.path)
        img.size = NSSize(width: 32, height: 32)
        cache[node.path] = img
        return img
    }
}

enum PathText {
    static func short(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}

struct ItemList: View {
    @EnvironmentObject private var store: StorageStore
    let focus: FileNode
    let colors: [String: Color]

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(focus.children.filter { $0.size > 0 }) { node in
                    ItemRow(node: node,
                            color: colors[node.key] ?? Theme.other,
                            fraction: Double(node.size) / Double(max(focus.size, 1)))
                    Rectangle().fill(Theme.hairline).frame(height: 1)
                }
                if focus.unreadable {
                    Text("This folder could not be read. Grant Full Disk Access and rescan.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondary)
                        .padding(.vertical, 16)
                }
            }
        }
        .scrollIndicators(.automatic)
    }
}

struct ItemRow: View {
    @EnvironmentObject private var store: StorageStore
    @EnvironmentObject private var notes: NotesStore
    let node: FileNode
    let color: Color
    let fraction: Double
    @State private var hovering = false

    var body: some View {
        let note = notes.text(for: node.path)
        let selected = store.selected === node
        let hot = hovering || store.hoveredKey == node.key || selected

        HStack(spacing: 10) {
            Circle().fill(color).frame(width: 8, height: 8)
            icon.frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(node.displayName)
                        .font(.system(size: 13, weight: hot ? .medium : .regular))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if node.canDrill {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Theme.tertiary)
                    }
                }
                if let note {
                    Text(note)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.accent)
                        .lineLimit(1)
                } else if selected {
                    Text(PathText.short(node.path))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else if let deep = Hotspots.mostlyIn(node) {
                    // Saves clicking down a chain of folders that each hold
                    // most of the one above.
                    Button {
                        store.reveal(deep)
                    } label: {
                        Text("Mostly in \(Hotspots.relativePath(deep, from: node)), \(Bytes.format(deep.size))")
                            .font(.system(size: 11))
                            .foregroundStyle(hovering ? Theme.accent : Theme.tertiary)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                    .buttonStyle(.plain)
                    .help("Jump straight to \(PathText.short(deep.path))")
                }
            }
            Spacer(minLength: 6)
            if hovering || selected {
                actions
            } else {
                Text(fraction >= 0.001 ? fraction.formatted(.percent.precision(.fractionLength(0...1))) : "")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiary)
                    .monospacedDigit()
            }
            Text(Bytes.format(node.size))
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
                .frame(width: 70, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 40)
        .background(alignment: .leading) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    if hot { Theme.surface }
                    color.opacity(0.10).frame(width: g.size.width * fraction)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(Rectangle())
        .onHover { inside in
            hovering = inside
            if inside { store.hoveredKey = node.key } else if store.hoveredKey == node.key { store.hoveredKey = nil }
        }
        .onTapGesture { store.activate(node) }
        .contextMenu { menu }
    }

    @ViewBuilder private var icon: some View {
        switch node.kind {
        case .smallItems:
            Image(systemName: "square.stack.3d.up").foregroundStyle(Theme.secondary)
        case .systemData:
            Image(systemName: "gearshape.2.fill").foregroundStyle(Theme.secondary)
        default:
            if let img = IconCache.icon(for: node) {
                Image(nsImage: img).resizable().interpolation(.high)
            }
        }
    }

    @ViewBuilder private var actions: some View {
        if node.isReal {
            HStack(spacing: 2) {
                IconButton(symbol: "note.text", help: "Add a note") { store.editingNoteFor = node }
                IconButton(symbol: "magnifyingglass", help: "Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([node.url])
                }
                if store.isDeletable(node) {
                    IconButton(symbol: "trash", help: "Move to Trash") { store.trash(node) }
                        .foregroundStyle(Theme.danger)
                } else {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiary)
                        .frame(width: 26, height: 26)
                        .help("Protected: macOS or your account needs this folder")
                }
            }
            .disabled(store.busy)
        }
    }

    @ViewBuilder private var menu: some View {
        if node.isReal {
            if node.canDrill { Button("Open") { store.drill(node) } }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([node.url]) }
            Button(notes.text(for: node.path) == nil ? "Add Note" : "Edit Note") { store.editingNoteFor = node }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(node.path, forType: .string)
            }
            Divider()
            Button("Move to Trash") { store.trash(node) }
                .disabled(!store.isDeletable(node) || store.busy)
            Button("Delete Immediately...") { store.pendingPermanentDelete = node }
                .disabled(!store.isDeletable(node) || store.busy)
            if node.isContainer {
                Divider()
                Button("Rescan This Folder") { store.refresh(node) }
            }
        } else if node.kind == .systemData {
            Text("Snapshots, swap, purgeable space and protected system files")
        }
    }
}
