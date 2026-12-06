import AppKit
import SwiftUI

// MARK: Apps

/// Every app with what it keeps around, biggest first. Expand a row to see
/// where the space is and what to do about it.
struct AppsView: View {
    @EnvironmentObject private var store: StorageStore
    @State private var expanded: Set<String> = []

    var body: some View {
        let apps = store.breakdown.apps
        let total = apps.reduce(Int64(0)) { $0 + $1.total }
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Apps and tools, \(Bytes.format(total))",
                          detail: "Each app counted with its data, caches and sandbox in your Library. Expand one to see where it sits and how to shrink it.")
            if apps.isEmpty {
                EmptyNote(text: store.scope == .disk ? "No app over 50 MB was found." : "Switch to Whole disk to see apps and their data.")
            } else {
                List {
                    ForEach(apps) { app in
                        AppRow(app: app, expanded: expandedBinding(app.id))
                            .listRowSeparator(.visible)
                            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
    }

    private func expandedBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { expanded.contains(id) },
                set: { if $0 { expanded.insert(id) } else { expanded.remove(id) } })
    }
}

private struct AppRow: View {
    @EnvironmentObject private var store: StorageStore
    let app: AppUsage
    @Binding var expanded: Bool

    private var appSize: Int64 { app.size(of: [.app]) }
    private var cacheSize: Int64 { app.cacheParts.reduce(0) { $0 + $1.size } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .frame(width: 12)
                icon.frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Text(summary)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(Bytes.format(app.total))
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                actionsMenu
            }
            .frame(minHeight: 46)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() } }

            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    if let tip = app.tip {
                        Label { Text(tip).fixedSize(horizontal: false, vertical: true) } icon: {
                            Image(systemName: "lightbulb").foregroundStyle(Theme.warning)
                        }
                        .font(.system(size: 12))
                    }
                    VStack(spacing: 0) {
                        ForEach(app.parts.sorted { $0.node.size > $1.node.size }) { part in
                            PartRow(part: part, appTotal: app.total)
                        }
                    }
                    HStack(spacing: 8) {
                        if cacheSize > 0 {
                            Button("Clear Caches, \(Bytes.format(cacheSize))") {
                                store.trashAll(app.cacheParts, label: "\(app.name) caches")
                            }
                        }
                        if let node = app.appNode, store.isDeletable(node) {
                            Button("Uninstall, \(Bytes.format(app.total))", role: .destructive) {
                                store.trashAll(app.parts.map(\.node), label: app.name)
                            }
                        }
                        Spacer()
                    }
                    .controlSize(.small)
                    .disabled(store.busy)
                }
                .padding(.leading, 60)
                .padding(.bottom, 12)
            }
        }
    }

    private var summary: String {
        var bits: [String] = []
        if app.appNode != nil {
            bits.append("App \(Bytes.format(appSize))")
            let data = app.total - appSize
            if data > 0 { bits.append("data \(Bytes.format(data))") }
        } else {
            bits.append("\(app.parts.count) location\(app.parts.count == 1 ? "" : "s")")
        }
        if let used = app.lastUsed {
            bits.append("opened \(used.formatted(.relative(presentation: .named)))")
        }
        return bits.joined(separator: ", ")
    }

    @ViewBuilder private var icon: some View {
        if let node = app.appNode {
            Image(nsImage: NSWorkspace.shared.icon(forFile: node.path)).resizable().interpolation(.high)
        } else {
            Image(systemName: app.symbol)
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }

    private var actionsMenu: some View {
        Menu {
            if let node = app.appNode {
                Button("Open") { NSWorkspace.shared.open(node.url) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([node.url]) }
            } else {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(app.parts.map(\.node.url)) }
            }
            if cacheSize > 0 {
                Divider()
                Button("Clear Caches (\(Bytes.format(cacheSize)))") {
                    store.trashAll(app.cacheParts, label: "\(app.name) caches")
                }
            }
            if let node = app.appNode, store.isDeletable(node) {
                Divider()
                Button("Uninstall (\(Bytes.format(app.total)))", role: .destructive) {
                    store.trashAll(app.parts.map(\.node), label: app.name)
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(store.busy)
    }
}

private struct PartRow: View {
    @EnvironmentObject private var store: StorageStore
    let part: AppPart
    let appTotal: Int64
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(part.label).font(.system(size: 12, weight: .medium))
                    Text(part.hint).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(PathText.short(part.node.path))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if hovering {
                Button { NSWorkspace.shared.activateFileViewerSelecting([part.node.url]) } label: {
                    Image(systemName: "magnifyingglass")
                }
                .buttonStyle(.borderless)
                .help("Show in Finder")
                Button { store.reveal(part.node) } label: { Image(systemName: "chart.pie") }
                    .buttonStyle(.borderless)
                    .help("Show in chart")
            }
            Text(Bytes.format(part.node.size))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 72, alignment: .trailing)
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .background(hovering ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu { NodeMenu(node: part.node) }
    }
}

// MARK: Folders and files

/// The fattest folders or files, each with why it is big and what to do.
struct BigItemsView: View {
    @EnvironmentObject private var store: StorageStore
    let files: Bool

    var body: some View {
        let items = files ? store.breakdown.files : store.breakdown.folders
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(
                title: files ? "Largest files" : "Largest folders",
                detail: files
                    ? "Single files, biggest first, with what each one is."
                    : "Folders are split until each row is one thing you can act on. Nothing is counted twice.")
            if items.isEmpty {
                EmptyNote(text: "Nothing big enough to list.")
            } else {
                List {
                    ForEach(items) { item in
                        BigItemRow(item: item)
                            .listRowSeparator(.visible)
                            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
    }
}

private struct BigItemRow: View {
    @EnvironmentObject private var store: StorageStore
    let item: BigItem
    @State private var hovering = false

    private var node: FileNode { item.node }

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if item.partial {
                    Image(systemName: "folder").font(.system(size: 18)).foregroundStyle(.secondary)
                } else if let img = IconCache.icon(for: node) {
                    Image(nsImage: img).resizable().interpolation(.high)
                }
            }
            .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.partial ? "Other files in \(node.displayName)" : node.displayName)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(PathText.short((node.path as NSString).deletingLastPathComponent))
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                Text(item.advice.text)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if hovering {
                Button { store.reveal(node, loose: item.partial) } label: { Image(systemName: "chart.pie") }
                    .buttonStyle(.borderless)
                    .help("Show in chart")
                Button { NSWorkspace.shared.activateFileViewerSelecting([node.url]) } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.borderless)
                    .help("Show in Finder")
            }
            Text(Bytes.format(item.size))
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .frame(width: 76, alignment: .trailing)
            primaryAction.frame(width: 104, alignment: .trailing)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu { NodeMenu(node: node) }
    }

    @ViewBuilder private var primaryAction: some View {
        Group {
            switch item.advice.action {
            case .trash where !item.partial && store.isDeletable(node):
                Button("Move to Trash") { store.trash(node) }
            case .emptyContents:
                Button("Empty") { store.trashContents(node) }
            case .emptyTrash:
                Button("Empty Trash") { store.confirmingEmptyTrash = true }
            case .removeUnusedSimulators:
                Button("Remove Unused") {
                    store.pendingConfirm = PendingConfirm(
                        message: "Delete simulators whose iOS version is no longer installed? Their apps and data go with them.",
                        action: "Remove", destructive: true) { store.removeUnusedSimulators(node) }
                }
            case .review where node.isContainer:
                Button("Open") { store.reveal(node, loose: true) }
            default:
                EmptyView()
            }
        }
        .controlSize(.small)
        .disabled(store.busy)
    }
}

// MARK: Shared

private struct SectionHeader: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4)
    }
}

private struct EmptyNote: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The right-click menu every row shares.
struct NodeMenu: View {
    @EnvironmentObject private var store: StorageStore
    let node: FileNode

    var body: some View {
        Button("Show in Chart") { store.reveal(node) }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([node.url]) }
        Button("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(node.path, forType: .string)
        }
        Divider()
        Button("Move to Trash") { store.trash(node) }
            .disabled(!store.isDeletable(node) || store.busy)
    }
}
