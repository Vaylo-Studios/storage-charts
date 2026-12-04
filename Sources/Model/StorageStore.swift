import AppKit
import Foundation

struct Toast: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let canUndo: Bool
    var isError = false
}

/// What it takes to put a trashed item back.
private struct TrashRecord {
    var moves: [(from: URL, to: URL)]
    let node: FileNode
    let parent: FileNode?
    let contentsOnly: Bool
}

@MainActor
final class StorageStore: ObservableObject {
    enum Scope: String, CaseIterable, Identifiable {
        case disk, home, folder
        var id: String { rawValue }
    }

    @Published var scope: Scope = .disk
    @Published var folderURL: URL?

    func title(for scope: Scope) -> String {
        switch scope {
        case .disk: return "Whole disk"
        case .home: return "Home folder"
        case .folder: return folderURL?.lastPathComponent ?? "Choose folder..."
        }
    }

    private var scopeURL: URL {
        switch scope {
        case .disk: return URL(fileURLWithPath: "/")
        case .home: return URL(fileURLWithPath: NSHomeDirectory())
        case .folder: return folderURL ?? URL(fileURLWithPath: NSHomeDirectory())
        }
    }

    private var scopeName: String {
        switch scope {
        case .disk: return volume.name
        case .home: return NSUserName()
        case .folder: return folderURL?.lastPathComponent ?? "Folder"
        }
    }

    /// Without Full Disk Access the app shows its own access screen before
    /// the first scan, instead of letting macOS ask about folder after folder.
    var needsAccessFirst: Bool {
        !hasFullDiskAccess && !scanAnyway
    }
    @Published var scanAnyway = false

    /// Private folders the last scan left closed because access was off.
    @Published private(set) var lockedSkipped: [String] = []

    private var lockedForScan: Set<String> {
        hasFullDiskAccess ? [] : Set(Permissions.privateFolders)
    }

    private var accessWatch: Timer?

    /// Checks for Full Disk Access every second until it turns on, then
    /// rescans on its own. Started when the access screen or banner shows.
    func watchForAccess() {
        guard !hasFullDiskAccess, accessWatch == nil else { return }
        UserDefaults.standard.set(true, forKey: "awaitingAccess")
        accessWatch = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkAccess() }
        }
    }

    func checkAccess() {
        let had = hasFullDiskAccess
        hasFullDiskAccess = Permissions.hasFullDiskAccess
        guard hasFullDiskAccess, !had else { return }
        accessWatch?.invalidate()
        accessWatch = nil
        UserDefaults.standard.removeObject(forKey: "awaitingAccess")
        show(Toast(message: "Full Disk Access is on. Scanning everything.", canUndo: false))
        if !scanning { scan() }
    }

    /// True once, on the first launch after the user turned access on while
    /// the app was waiting for it (macOS often relaunches the app for that).
    func consumeAccessGrantedSinceLastRun() -> Bool {
        guard UserDefaults.standard.bool(forKey: "awaitingAccess"), hasFullDiskAccess else { return false }
        UserDefaults.standard.removeObject(forKey: "awaitingAccess")
        return true
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Scan"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            folderURL = url
            scope = .folder
            scan()
        }
    }
    @Published private(set) var root: FileNode?
    @Published private(set) var focus: FileNode?
    @Published var selected: FileNode?
    @Published var hoveredKey: String?
    @Published private(set) var scanning = false
    @Published private(set) var progress = ScanProgress()
    @Published private(set) var volume = VolumeInfo.current()
    @Published private(set) var revision = 0
    @Published var toast: Toast?
    @Published var pendingPermanentDelete: FileNode?
    @Published var showingQuickWins = false
    @Published var editingNoteFor: FileNode?
    @Published var confirmingCleanAll = false
    @Published var confirmingEmptyTrash = false
    @Published private(set) var hasFullDiskAccess = Permissions.hasFullDiskAccess
    @Published private(set) var quickWins: [CleanTarget] = []
    @Published private(set) var trashSize: Int64 = 0
    @Published private(set) var busy = false

    let notes = NotesStore()

    private var scanTask: Task<Void, Never>?
    private var pollTimer: Timer?
    private var undoStack: [TrashRecord] = []
    private var toastWork: DispatchWorkItem?

    // MARK: Scanning

    func refreshVolume() {
        volume = VolumeInfo.current()
        hasFullDiskAccess = Permissions.hasFullDiskAccess
    }

    func scan() {
        scanTask?.cancel()
        pollTimer?.invalidate()
        scanning = true
        progress = ScanProgress()
        root = nil
        focus = nil
        selected = nil
        showingQuickWins = false
        undoStack.removeAll()
        refreshVolume()

        let counter = ScanCounter(locked: lockedForScan)
        lockedSkipped = []
        let scope = self.scope
        let url = scopeURL
        let name = scopeName
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            let snap = counter.snapshot()
            Task { @MainActor in self?.progress = snap }
        }
        scanTask = Task.detached(priority: .userInitiated) { [weak self] in
            let node = await Scanner.scan(url: url, name: name, skip: Scanner.defaultSkips, counter: counter)
            if Task.isCancelled { return }
            let skipped = counter.lockedSkipped
            await self?.finishScan(node, scope: scope, lockedSkipped: skipped)
        }
    }

    private func finishScan(_ node: FileNode, scope: Scope, lockedSkipped: [String]) {
        self.lockedSkipped = lockedSkipped
        pollTimer?.invalidate()
        pollTimer = nil
        refreshVolume()
        if scope == .disk {
            // Whatever the walk could not see: APFS snapshots, the VM and
            // preboot volumes, purgeable space and SIP-protected folders.
            let hidden = volume.used - node.size
            if hidden > 0 {
                let sys = FileNode(url: URL(fileURLWithPath: "/System/Volumes"), name: "System Data", kind: .systemData, size: hidden, itemCount: 0)
                sys.parent = node
                node.children.append(sys)
                node.size += hidden
                node.sortChildren()
            }
        }
        root = node
        focus = node
        scanning = false
        quickWins = Cleanup.find(in: node)
        revision += 1
        measureTrash()
    }

    // MARK: Navigation

    func drill(_ node: FileNode) {
        guard node.canDrill else { return }
        focus = node
        selected = nil
        hoveredKey = nil
        showingQuickWins = false
    }

    func up() {
        guard let parent = focus?.parent else { return }
        focus = parent
        selected = nil
    }

    func activate(_ node: FileNode?) {
        guard let node else { return }
        if node.canDrill {
            drill(node)
        } else {
            selected = (selected === node) ? nil : node
        }
    }

    func cancelInteraction() {
        editingNoteFor = nil
        pendingPermanentDelete = nil
        confirmingCleanAll = false
        confirmingEmptyTrash = false
    }

    // MARK: Deleting

    func isDeletable(_ node: FileNode) -> Bool {
        node.isReal && node !== root && !Protected.isProtected(node.url)
    }

    /// One click: moves the item to the Trash, with undo.
    func trash(_ node: FileNode) {
        guard isDeletable(node), !busy else { return }
        busy = true
        let url = node.url
        Task.detached(priority: .userInitiated) { [weak self] in
            let result: Result<URL?, Error>
            do {
                var out: NSURL?
                try FileManager.default.trashItem(at: url, resultingItemURL: &out)
                result = .success(out as URL?)
            } catch {
                result = .failure(error)
            }
            await self?.didTrash(node, result: result)
        }
    }

    private func didTrash(_ node: FileNode, result: Result<URL?, Error>) {
        busy = false
        switch result {
        case .success(let trashed):
            let parent = node.parent
            detach(node)
            if let trashed {
                undoStack.append(TrashRecord(moves: [(node.url, trashed)], node: node, parent: parent, contentsOnly: false))
            }
            show(Toast(message: "Moved \(node.displayName) to the Trash, \(Bytes.format(node.size))", canUndo: trashed != nil))
            trashSize += node.size
        case .failure(let error):
            show(Toast(message: "Could not trash \(node.displayName): \(error.localizedDescription)", canUndo: false, isError: true))
        }
        afterChange()
    }

    /// Empties a cache folder into the Trash, keeping the folder itself.
    func trashContents(_ node: FileNode) {
        guard node.isContainer, !busy else { return }
        busy = true
        let url = node.url
        let before = node.size
        Task.detached(priority: .userInitiated) { [weak self] in
            var moves: [(URL, URL)] = []
            let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
            for item in items {
                var out: NSURL?
                if (try? FileManager.default.trashItem(at: item, resultingItemURL: &out)) != nil, let out {
                    moves.append((item, out as URL))
                }
            }
            await self?.didTrashContents(node, moves: moves, before: before)
        }
    }

    private func didTrashContents(_ node: FileNode, moves: [(URL, URL)], before: Int64) {
        busy = false
        if !moves.isEmpty {
            undoStack.append(TrashRecord(moves: moves.map { (from: $0.0, to: $0.1) }, node: node, parent: node.parent, contentsOnly: true))
        }
        refresh(node) { [weak self] in
            guard let self else { return }
            let freed = max(before - node.size, 0)
            self.trashSize += freed
            self.show(Toast(message: "Emptied \(node.displayName) into the Trash, \(Bytes.format(freed))", canUndo: !moves.isEmpty))
        }
    }

    func trash(target: CleanTarget) {
        if target.contentsOnly { trashContents(target.node) } else { trash(target.node) }
    }

    func cleanAll() {
        confirmingCleanAll = false
        let targets = quickWins
        guard !targets.isEmpty, !busy else { return }
        busy = true
        Task.detached(priority: .userInitiated) { [weak self] in
            var total: Int64 = 0
            for t in targets {
                let url = t.node.url
                let urls = t.contentsOnly
                    ? ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [])
                    : [url]
                var ok = false
                for u in urls where (try? FileManager.default.trashItem(at: u, resultingItemURL: nil)) != nil { ok = true }
                if ok { total += t.node.size }
            }
            await self?.didCleanAll(total: total, count: targets.count)
        }
    }

    private func didCleanAll(total: Int64, count: Int) {
        busy = false
        trashSize += total
        show(Toast(message: "Moved \(count) rebuildable items to the Trash, \(Bytes.format(total)). Empty the Trash to free the space.", canUndo: false))
        // Several subtrees changed; a rescan keeps every number honest.
        scan()
    }

    /// Deletes right away, skipping the Trash. Always confirmed first.
    func deletePermanently(_ node: FileNode) {
        pendingPermanentDelete = nil
        guard isDeletable(node), !busy else { return }
        busy = true
        let url = node.url
        Task.detached(priority: .userInitiated) { [weak self] in
            let error: Error?
            do { try FileManager.default.removeItem(at: url); error = nil } catch let e { error = e }
            await self?.didDelete(node, error: error)
        }
    }

    private func didDelete(_ node: FileNode, error: Error?) {
        busy = false
        if let error {
            show(Toast(message: "Could not delete \(node.displayName): \(error.localizedDescription)", canUndo: false, isError: true))
        } else {
            detach(node)
            show(Toast(message: "Deleted \(node.displayName), freed \(Bytes.format(node.size))", canUndo: false))
        }
        afterChange()
    }

    func undo() {
        guard let record = undoStack.popLast() else { return }
        toast = nil
        var failed = 0
        for move in record.moves.reversed() {
            do { try FileManager.default.moveItem(at: move.to, to: move.from) } catch { failed += 1 }
        }
        if record.contentsOnly {
            refresh(record.node)
        } else if let parent = record.parent, failed == 0 {
            record.node.parent = parent
            parent.children.append(record.node)
            parent.adjust(size: record.node.size, items: record.node.itemCount)
            trashSize = max(trashSize - record.node.size, 0)
        }
        if failed > 0 {
            show(Toast(message: "Could not put back \(failed) item\(failed == 1 ? "" : "s")", canUndo: false, isError: true))
        } else {
            show(Toast(message: "Put back \(record.node.displayName)", canUndo: false))
        }
        afterChange()
    }

    func emptyTrash() {
        confirmingEmptyTrash = false
        guard !busy else { return }
        busy = true
        let before = volume.available
        Task.detached(priority: .userInitiated) { [weak self] in
            let trash = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".Trash")
            let items = (try? FileManager.default.contentsOfDirectory(at: trash, includingPropertiesForKeys: nil)) ?? []
            var failed = 0
            for item in items where (try? FileManager.default.removeItem(at: item)) == nil { failed += 1 }
            await self?.didEmptyTrash(before: before, failed: failed)
        }
    }

    private func didEmptyTrash(before: Int64, failed: Int) {
        busy = false
        undoStack.removeAll()
        refreshVolume()
        let freed = max(volume.available - before, 0)
        var message = "Emptied the Trash, \(Bytes.format(freed)) available again"
        if failed > 0 { message += ". \(failed) item\(failed == 1 ? " was" : "s were") locked." }
        show(Toast(message: message, canUndo: false, isError: failed > 0))
        measureTrash()
    }

    func measureTrash() {
        Task.detached(priority: .utility) { [weak self] in
            let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".Trash")
            let node = await Scanner.scan(url: url, name: "Trash", skip: [], counter: ScanCounter())
            await self?.setTrashSize(node.size)
        }
    }

    private func setTrashSize(_ size: Int64) { trashSize = size }

    // MARK: Tree upkeep

    private func detach(_ node: FileNode) {
        guard let parent = node.parent else { return }
        parent.children.removeAll { $0 === node }
        parent.adjust(size: -node.size, items: -node.itemCount)
        if let focus, focus.isDescendant(of: node) { self.focus = parent }
        if let selected, selected.isDescendant(of: node) { self.selected = nil }
    }

    /// Rescans one folder in place and fixes every total above it.
    func refresh(_ node: FileNode, then done: (() -> Void)? = nil) {
        guard node.isContainer else { return }
        let url = node.url
        let name = node.name
        let kind = node.kind
        let locked = lockedForScan
        Task.detached(priority: .userInitiated) { [weak self] in
            let fresh = await Scanner.scanDirectory(url, name: name, kind: kind, depth: 3, skip: Scanner.defaultSkips, counter: ScanCounter(locked: locked))
            await self?.apply(fresh, to: node, then: done)
        }
    }

    private func apply(_ fresh: FileNode, to node: FileNode, then done: (() -> Void)?) {
        let sizeDelta = fresh.size - node.size
        let itemDelta = fresh.itemCount - node.itemCount
        node.children = fresh.children
        for c in node.children { c.parent = node }
        node.size = fresh.size
        node.itemCount = fresh.itemCount
        node.parent?.adjust(size: sizeDelta, items: itemDelta)
        if let focus, focus !== node, focus.isDescendant(of: node) { self.focus = node }
        afterChange()
        done?()
    }

    private func afterChange() {
        if let root { quickWins = Cleanup.find(in: root) }
        refreshVolume()
        revision += 1
    }

    private func show(_ t: Toast) {
        toast = t
        toastWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            if self?.toast?.id == t.id { self?.toast = nil }
        }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (t.canUndo ? 8 : 5), execute: work)
    }
}
