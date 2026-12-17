import SwiftUI

struct ExpandedView: View {
    @EnvironmentObject private var store: StorageStore
    @AppStorage("chartStyle") private var style: ChartStyle = .donut

    var body: some View {
        VStack(spacing: 12) {
            HeaderBar(style: $style)
            if !store.hasFullDiskAccess && !store.needsAccessFirst && !store.lockedSkipped.isEmpty && !store.scanning { AccessBanner() }

            Group {
                if store.root == nil && !store.scanning && store.needsAccessFirst {
                    AccessGate()
                } else if store.scanning {
                    ScanningView()
                } else if store.root != nil && store.mode == .apps {
                    AppsView()
                } else if store.root != nil && store.mode == .folders {
                    BigItemsView(files: false)
                } else if store.root != nil && store.mode == .files {
                    BigItemsView(files: true)
                } else if store.root != nil && store.mode == .overview {
                    OverviewView()
                } else if let focus = store.focus {
                    let slices = SliceBuilder.slices(for: focus)
                    VStack(spacing: 10) {
                        Breadcrumb(focus: focus)
                        HStack(alignment: .top, spacing: 18) {
                            ChartView(style: style, focus: focus, slices: slices)
                                .frame(width: 340)
                                .id(style)
                            ItemList(focus: focus, colors: SliceBuilder.colorMap(slices))
                        }
                    }
                } else {
                    EmptyStateView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            FooterBar()
        }
        .padding(.bottom, 20)
        .foregroundStyle(Theme.text)
    }
}

// MARK: Header

private struct HeaderBar: View {
    @EnvironmentObject private var store: StorageStore
    @EnvironmentObject private var notch: NotchController
    @Binding var style: ChartStyle

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(store.volume.name).font(.system(size: 14, weight: .semibold))
                        Text("\(Bytes.format(store.volume.available)) free of \(Bytes.format(store.volume.total))")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .lineLimit(1)
                    .fixedSize()
                    CapacityBar().frame(width: 260, height: 6)
                }

                Spacer(minLength: 0)

                Picker("Scope", selection: Binding(
                    get: { store.scope == .folder ? StorageStore.Scope.folder : store.scope },
                    set: { new in
                        if new == .folder { DispatchQueue.main.async { store.chooseFolder() } } else { store.switchScope(new) }
                    })) {
                    Text("Whole Disk").tag(StorageStore.Scope.disk)
                    Text("Home Folder").tag(StorageStore.Scope.home)
                    Divider()
                    Text(store.scope == .folder ? store.title(for: .folder) : "Choose Folder...").tag(StorageStore.Scope.folder)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()

                Button { store.scan() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Rescan (Command-R)")
                    .keyboardShortcut("r")
                    .disabled(store.scanning)

                Menu {
                    Button("Rescan") { store.scan() }
                        .disabled(store.scanning)
                    if store.trashSize > 0 {
                        Button("Empty Trash (\(Bytes.format(store.trashSize)))...") { store.confirmingEmptyTrash = true }
                    }
                    Divider()
                    Button(store.hasFullDiskAccess ? "Full Disk Access Is On" : "Grant Full Disk Access...") {
                        store.watchForAccess()
                        Permissions.openFullDiskAccessSettings()
                    }
                    .disabled(store.hasFullDiskAccess)
                    Divider()
                    Button("Close Panel") { notch.collapse(force: true) }
                    Button("Quit Storage Charts") { NSApp.terminate(nil) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More")

                Button { notch.collapse(force: true) } label: { Image(systemName: "xmark") }
                    .help("Close (Esc)")
            }
            .controlSize(.regular)

            HStack(spacing: 12) {
                Picker("View", selection: $store.mode) {
                    ForEach(ViewMode.allCases) { m in Text(m.title).tag(m) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
                .disabled(store.root == nil || store.scanning)

                Spacer(minLength: 0)

                if store.mode == .chart {
                    Picker("Chart style", selection: $style) {
                        ForEach(ChartStyle.allCases) { s in
                            Image(systemName: s.symbol).help(s.title).tag(s)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
            }
        }
    }
}

/// The disk as one stacked bar, split the same way as the top-level chart.
private struct CapacityBar: View {
    @EnvironmentObject private var store: StorageStore

    var body: some View {
        GeometryReader { g in
            let total = Double(max(store.volume.total, 1))
            let parts: [ChartSlice] = store.root.map { SliceBuilder.slices(for: $0, limit: 8) } ?? []
            let rootSize = Double(store.root?.size ?? 0)
            let usedWidth = g.size.width * min(Double(store.volume.used) / total, 1)
            HStack(spacing: 1) {
                if parts.isEmpty {
                    Rectangle().fill(Theme.accent).frame(width: usedWidth)
                } else {
                    ForEach(parts) { p in
                        Rectangle().fill(p.color)
                            .frame(width: max(usedWidth * Double(p.size) / max(rootSize, 1) - 1, 0))
                    }
                }
                Spacer(minLength: 0)
            }
            .background(Color.white.opacity(0.1))
            .clipShape(Capsule())
        }
    }
}

private struct AccessBanner: View {
    @EnvironmentObject private var store: StorageStore

    var body: some View {
        let names = store.lockedSkipped.prefix(3).map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
        let more = store.lockedSkipped.count > 3 ? " and \(store.lockedSkipped.count - 3) more" : ""
        HStack(spacing: 10) {
            Image(systemName: "lock.fill").foregroundStyle(Theme.warning)
            Text("Left out \(names)\(more). Turn on Full Disk Access to include them.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer()
            Button("Turn on") {
                store.watchForAccess()
                Permissions.openFullDiskAccessSettings()
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.accent)
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(Theme.warning.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onAppear { store.watchForAccess() }
    }
}

/// "Live" once changes are being followed; how old the last full scan is
/// on hover, since everything after it was applied as it happened.
private struct ScanStatus: View {
    @EnvironmentObject private var store: StorageStore

    var body: some View {
        if store.refreshing {
            HStack(spacing: 4) {
                ProgressView().controlSize(.mini)
                Text("Rechecking")
            }
            .help("macOS lost track of some changes, so the disk is being rechecked in the background. The numbers update when it finishes.")
        } else if store.catchingUp {
            HStack(spacing: 4) {
                ProgressView().controlSize(.mini)
                Text("Catching up on changes")
            }
        } else if let at = store.scannedAt {
            TimelineView(.periodic(from: .now, by: 60)) { _ in
                HStack(spacing: 4) {
                    Circle().fill(Theme.success).frame(width: 6, height: 6)
                    Text("Live")
                }
                .help("Following changes as they happen. Last full scan \(at.formatted(.relative(presentation: .named))).")
            }
        }
    }
}

// MARK: Navigation

private struct Breadcrumb: View {
    @EnvironmentObject private var store: StorageStore
    let focus: FileNode

    var body: some View {
        HStack(spacing: 4) {
            IconButton(symbol: "chevron.left", help: "Up one level") { store.up() }
                .disabled(focus.parent == nil)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(focus.lineage.enumerated()), id: \.element.id) { i, node in
                        if i > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Theme.tertiary)
                        }
                        Button(node.displayName) { store.drill(node) }
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: node === focus ? .semibold : .regular))
                            .foregroundStyle(node === focus ? Theme.text : Theme.secondary)
                            .padding(.horizontal, 4)
                    }
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Text("\(Bytes.format(focus.size)) in \(focus.itemCount.formatted()) items")
                    .monospacedDigit()
                ScanStatus()
            }
            .font(.system(size: 11))
            .foregroundStyle(Theme.tertiary)
        }
        .frame(height: 22)
    }
}

// MARK: States

private struct ScanningView: View {
    @EnvironmentObject private var store: StorageStore

    var body: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
            Text("Scanning \(store.title(for: store.scope).lowercased() == "whole disk" ? store.volume.name : store.title(for: store.scope))")
                .font(.system(size: 18, weight: .semibold))
            Text("\(store.progress.files.formatted()) files, \(Bytes.format(store.progress.bytes))")
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondary)
                .monospacedDigit()
            Text(store.progress.currentPath)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 520)
        }
    }
}

/// The one place the app asks for access. macOS never shows its own
/// per-folder prompts, because the scanner stays out of private folders
/// until access is on.
private struct AccessGate: View {
    @EnvironmentObject private var store: StorageStore
    @State private var opened = false

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.shield")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Theme.accent)
            VStack(spacing: 6) {
                Text("Give Storage Charts Full Disk Access")
                    .font(.system(size: 18, weight: .semibold))
                Text("One switch lets it measure every folder, so macOS does not ask about Desktop, Music, Photos and other apps one at a time. Nothing leaves your Mac.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 470)
            }

            VStack(alignment: .leading, spacing: 8) {
                Step(n: 1, text: "Click Open Settings below.")
                Step(n: 2, text: "Drag Storage Charts from the Finder window into the list, or click + and pick it.")
                Step(n: 3, text: "Turn its switch on. If macOS offers Quit and Reopen, click it.")
            }
            .frame(maxWidth: 420, alignment: .leading)

            Button {
                opened = true
                store.watchForAccess()
                Permissions.openFullDiskAccessSettings()
            } label: {
                Text(opened ? "Open Settings again" : "Open Settings")
                    .frame(minWidth: 160)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .controlSize(.large)

            if opened {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for the switch. The scan starts on its own.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondary)
                }
            }

            HStack(spacing: 14) {
                Button("Scan without it") {
                    store.scanAnyway = true
                    store.scan()
                }
                Text("Leaves private folders out.").foregroundStyle(Theme.tertiary)
            }
            .buttonStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(Theme.secondary)
        }
        .onAppear { if opened { store.watchForAccess() } }
    }

    private struct Step: View {
        let n: Int
        let text: String
        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(n)")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 20, height: 20)
                    .background(Theme.surface, in: Circle())
                Text(text)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct EmptyStateView: View {
    @EnvironmentObject private var store: StorageStore

    var body: some View {
        VStack(spacing: 12) {
            Text("See what is filling your disk")
                .font(.system(size: 18, weight: .semibold))
            Button("Scan now") { store.scan() }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
        }
    }
}

// MARK: Footer: toasts and inline confirmations

private struct FooterBar: View {
    @EnvironmentObject private var store: StorageStore

    var body: some View {
        Group {
            if let node = store.editingNoteFor {
                NoteEditor(node: node)
            } else if let c = store.pendingConfirm {
                ConfirmBar(message: c.message, action: c.action, destructive: c.destructive, perform: c.perform)
            } else if let node = store.pendingPermanentDelete {
                ConfirmBar(
                    message: "Delete \(node.displayName) (\(Bytes.format(node.size))) right away? It skips the Trash and cannot be undone.",
                    action: "Delete", destructive: true
                ) { store.deletePermanently(node) }
            } else if store.confirmingCleanAll {
                ConfirmBar(
                    message: "Move all \(store.quickWins.count) rebuildable items to the Trash? Projects reinstall them on the next build.",
                    action: "Move to Trash", destructive: false
                ) { store.cleanAll() }
            } else if store.confirmingEmptyTrash {
                ConfirmBar(
                    message: "Empty the Trash (\(Bytes.format(store.trashSize)))? Everything in it is deleted for good.",
                    action: "Empty Trash", destructive: true
                ) { store.emptyTrash() }
            } else if let toast = store.toast {
                HStack(spacing: 10) {
                    Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(toast.isError ? Theme.danger : Theme.success)
                    Text(toast.message).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if toast.canUndo {
                        Button("Undo") { store.undo() }
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                    }
                }
            } else if store.busy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Working").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    Spacer()
                }
            } else {
                HStack {
                    Text(hint).font(.system(size: 11)).foregroundStyle(Theme.tertiary)
                    Spacer()
                    if store.trashSize > 0 {
                        Button("Trash holds \(Bytes.format(store.trashSize)). Empty it") {
                            store.confirmingEmptyTrash = true
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondary)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 36)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(.easeOut(duration: 0.15), value: store.toast)
    }

    private var hint: String {
        switch store.mode {
        case .chart: return "Click a slice to open it. Trash is one click and can be undone."
        case .apps: return "Uninstall and Clear Caches move items to the Trash, so both can be undone."
        case .folders, .files: return "Right-click a row for more. Trash is one click and can be undone."
        case .overview: return "Click an area to see what is in it and how to cut it down. Trash can be undone."
        }
    }
}

private struct ConfirmBar: View {
    @EnvironmentObject private var store: StorageStore
    let message: String
    let action: String
    let destructive: Bool
    let perform: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(destructive ? Theme.danger : Theme.warning)
            Text(message).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
            Spacer()
            Button("Cancel") { store.cancelInteraction() }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondary)
            Button(action) { perform() }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(destructive ? Theme.danger : Theme.accent, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }
}

private struct NoteEditor: View {
    @EnvironmentObject private var store: StorageStore
    @EnvironmentObject private var notes: NotesStore
    let node: FileNode
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "note.text").foregroundStyle(Theme.accent)
            TextField("Note for \(node.displayName)", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($focused)
                .onSubmit(save)
            Button("Cancel") { store.editingNoteFor = nil }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondary)
            Button("Save", action: save)
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.accent)
        }
        .onAppear {
            text = notes.text(for: node.path) ?? ""
            DispatchQueue.main.async { focused = true }
        }
    }

    private func save() {
        notes.set(text, for: node.path)
        store.editingNoteFor = nil
    }
}

// MARK: Shared controls

struct IconButton: View {
    let symbol: String
    let help: String
    var active = false
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 26, height: 26)
                .foregroundStyle(active ? Color.white : (enabled ? Theme.text : Theme.tertiary))
                .background(
                    active ? Theme.accent : (hovering && enabled ? Theme.surface : Color.clear),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}
