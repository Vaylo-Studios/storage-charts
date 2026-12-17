import AppKit
import SwiftUI

/// The first screen: the disk as plain areas, biggest first, each with what
/// it is, how to make it smaller, and the button that does it.
struct OverviewView: View {
    @EnvironmentObject private var store: StorageStore
    @State private var open: Set<String> = []

    var body: some View {
        let ov = store.overview
        ScrollView {
            VStack(spacing: 8) {
                SummaryCard(overview: ov)
                    .padding(.bottom, 4)
                ForEach(ov.areas) { area in
                    AreaRow(area: area, total: ov.total, open: binding(area.id))
                }
            }
            .padding(.bottom, 4)
        }
        .scrollIndicators(.never)
    }

    private func binding(_ id: String) -> Binding<Bool> {
        Binding(get: { open.contains(id) },
                set: { v in withAnimation(.easeOut(duration: 0.18)) { if v { open.insert(id) } else { open.remove(id) } } })
    }
}

// MARK: Summary

private struct SummaryCard: View {
    @EnvironmentObject private var store: StorageStore
    let overview: Overview

    var body: some View {
        let safe = overview.safeSize
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Bytes.format(overview.total)) in use")
                        .font(.system(size: 20, weight: .semibold))
                        .monospacedDigit()
                    Text(topLine)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                }
                AreaBar(areas: overview.areas, total: overview.total)
                    .frame(height: 8)
            }
            if safe > 0 {
                VStack(alignment: .trailing, spacing: 6) {
                    Text("\(Bytes.format(safe)) safe to clear")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.success)
                        .monospacedDigit()
                    Button {
                        let nodes = overview.safe
                        store.pendingConfirm = PendingConfirm(
                            message: "Move \(Bytes.format(safe)) of build files and caches to the Trash? They rebuild on their own.",
                            action: "Move to Trash", destructive: false
                        ) { store.pendingConfirm = nil; store.trashAll(nodes, label: "build files and caches") }
                    } label: {
                        Text("Clear \(Bytes.format(safe))").frame(minWidth: 110)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.success)
                    .controlSize(.large)
                    .disabled(store.busy)
                }
                .fixedSize()
            }
        }
        .padding(16)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// "Mostly build files, simulators and apps."
    private var topLine: String {
        let names = overview.areas.filter { $0.kind != .system }.prefix(3).map { $0.kind.title.lowercased() }
        guard !names.isEmpty else { return "" }
        let list = names.count > 1 ? names.dropLast().joined(separator: ", ") + " and " + names.last! : names[0]
        return "Mostly \(list)."
    }
}

private struct AreaBar: View {
    let areas: [Area]
    let total: Int64

    var body: some View {
        GeometryReader { g in
            HStack(spacing: 1.5) {
                ForEach(areas) { a in
                    let w = g.size.width * Double(a.size) / Double(max(total, 1)) - 1.5
                    if w > 0.5 { Rectangle().fill(a.kind.color).frame(width: w) }
                }
                Spacer(minLength: 0)
            }
            .background(Color.white.opacity(0.08))
            .clipShape(Capsule())
        }
    }
}

// MARK: Area

private struct AreaRow: View {
    @EnvironmentObject private var store: StorageStore
    let area: Area
    let total: Int64
    @Binding var open: Bool
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if open { details }
        }
        .background(hovering || open ? Color.white.opacity(0.075) : Theme.surface,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onHover { hovering = $0 }
    }

    private var header: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 12) {
                Image(systemName: area.kind.symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(area.kind.color)
                    .frame(width: 30, height: 30)
                    .background(area.kind.color.opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(area.kind.title).font(.system(size: 13, weight: .semibold))
                    Text(area.kind.what)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 12)
                if area.kind.isSafeToClear && area.clearableSize > 0 {
                    Text("Safe to clear")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.success)
                        .padding(.horizontal, 7)
                        .frame(height: 18)
                        .background(Theme.success.opacity(0.14), in: Capsule())
                }
                VStack(alignment: .trailing, spacing: 4) {
                    Text(Bytes.format(area.size))
                        .font(.system(size: 14, weight: .semibold))
                        .monospacedDigit()
                    Capsule().fill(Color.white.opacity(0.08))
                        .frame(width: 70, height: 4)
                        .overlay(alignment: .leading) {
                            Capsule().fill(area.kind.color)
                                .frame(width: max(70 * Double(area.size) / Double(max(total, 1)), 3))
                        }
                }
                .frame(width: 84, alignment: .trailing)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.tertiary)
                    .rotationEffect(.degrees(open ? 90 : 0))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "lightbulb.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.warning)
                    .frame(width: 30)
                Text(area.kind.howToCut)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.text.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                areaAction
            }
            if !area.items.isEmpty {
                VStack(spacing: 2) {
                    ForEach(area.items) { item in ItemLine(item: item) }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .transition(.opacity)
    }

    @ViewBuilder private var areaAction: some View {
        Group {
            switch area.kind {
            case .buildFiles, .caches:
                if area.clearableSize > 0 {
                    Button("Clear \(Bytes.format(area.clearableSize))") {
                        let nodes = area.clearable
                        let label = area.kind.title.lowercased()
                        store.pendingConfirm = PendingConfirm(
                            message: "Move \(Bytes.format(area.clearableSize)) of \(label) to the Trash? They rebuild on their own.",
                            action: "Move to Trash", destructive: false
                        ) { store.pendingConfirm = nil; store.trashAll(nodes, label: label) }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.success)
                }
            case .simulators:
                if let root = store.root,
                   let devices = BreakdownBuilder.find(NSHomeDirectory() + "/Library/Developer/CoreSimulator/Devices", in: root) {
                    Button("Remove Unused Simulators") {
                        store.pendingConfirm = PendingConfirm(
                            message: "Delete simulators whose iOS version is no longer installed? Their apps and data go with them.",
                            action: "Remove", destructive: true) { store.removeUnusedSimulators(devices) }
                    }
                }
            case .trash:
                Button("Empty Trash") { store.confirmingEmptyTrash = true }
            case .apps:
                Button("Show Apps") { store.mode = .apps }
            default:
                EmptyView()
            }
        }
        .controlSize(.small)
        .disabled(store.busy)
        .fixedSize()
    }
}

/// One big thing inside an area: what it is, where it is, what to do.
private struct ItemLine: View {
    @EnvironmentObject private var store: StorageStore
    let item: AreaItem
    @State private var hovering = false

    private var node: FileNode { item.node }

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if item.partial {
                    Image(systemName: "folder").font(.system(size: 15)).foregroundStyle(Theme.secondary)
                } else if let img = IconCache.icon(for: node) {
                    Image(nsImage: img).resizable().interpolation(.high)
                }
            }
            .frame(width: 22, height: 22)
            .frame(width: 30)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(item.partial ? "Other files in \(node.displayName)" : node.displayName)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(PathText.short((node.path as NSString).deletingLastPathComponent))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                Text(item.advice.text)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 8)
            if hovering {
                Button { NSWorkspace.shared.activateFileViewerSelecting([node.url]) } label: {
                    Image(systemName: "magnifyingglass")
                }
                .buttonStyle(.borderless)
                .help("Show in Finder")
            }
            Text(Bytes.format(item.size))
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
                .frame(width: 70, alignment: .trailing)
            action.frame(width: 104, alignment: .trailing)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 5)
        .background(hovering ? Color.white.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu { NodeMenu(node: node) }
    }

    @ViewBuilder private var action: some View {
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
            default:
                if node.isContainer {
                    Button("Open") { store.reveal(node, loose: item.partial) }
                } else {
                    EmptyView()
                }
            }
        }
        .controlSize(.small)
        .disabled(store.busy)
    }
}
