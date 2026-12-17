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
    /// More items trashed in the same step, as when uninstalling an app.
    var others: [(node: FileNode, parent: FileNode?)] = []
    var label: String? = nil
}

/// The main area of the panel.
enum ViewMode: String, CaseIterable, Identifiable {
    case overview, apps, folders, files, chart
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: return "Overview"
        case .chart: return "Chart"
        case .apps: return "Apps"
        case .folders: return "Folders"
        case .files: return "Files"
        }
    }
}

/// An inline confirmation in the footer.
struct PendingConfirm {
    let message: String
    let action: String
    let destructive: Bool
    let perform: () -> Void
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
            switchScope(.folder)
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
    @Published var mode: ViewMode = .overview
    @Published var pendingConfirm: PendingConfirm?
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
        refreshing = false
        pollTimer?.invalidate()
        scanning = true
        progress = ScanProgress()
        root = nil
        focus = nil
        selected = nil
        undoStack.removeAll()
        refreshVolume()

        stopWatching()
        scanStartEventId = ChangeWatcher.currentEventId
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
        scannedAt = Date()
        lastEventId = scanStartEventId
        saveNow()
        startWatching(since: scanStartEventId)
    }

    /// macOS lost track of changes somewhere in the scanned tree (it drops
    /// events when a burst, like emptying a big Trash, outruns it). Rescans
    /// everything in the background and swaps the result in, keeping the
    /// current view, instead of blanking the screen for a full scan.
    private func refreshAll() {
        guard root != nil, !scanning, !refreshing else { return }
        NSLog("Storage Charts: change log lost events, rechecking in the background")
        stopWatching()
        refreshing = true
        scanStartEventId = ChangeWatcher.currentEventId
        let counter = ScanCounter(locked: lockedForScan)
        let scope = self.scope
        let url = scopeURL
        let name = scopeName
        scanTask = Task.detached(priority: .utility) { [weak self] in
            let node = await Scanner.scan(url: url, name: name, skip: Scanner.defaultSkips, counter: counter)
            if Task.isCancelled { return }
            let skipped = counter.lockedSkipped
            await self?.finishRefresh(node, scope: scope, lockedSkipped: skipped)
        }
    }

    private func finishRefresh(_ node: FileNode, scope: Scope, lockedSkipped: [String]) {
        guard refreshing, scope == self.scope else { return }
        let focusPath = focus?.path
        let selectedPath = selected?.path
        refreshing = false
        finishScan(node, scope: scope, lockedSkipped: lockedSkipped)
        undoStack.removeAll()
        if let focusPath, let match = deepestNode(for: focusPath) { focus = match.canDrill ? match : (match.parent ?? node) }
        if let selectedPath, let match = deepestNode(for: selectedPath), match.path == selectedPath { selected = match }
    }

    // MARK: Remembering scans

    /// When the last full scan of this scope ran.
    @Published private(set) var scannedAt: Date?
    /// Replaying changes made since the saved scan.
    @Published private(set) var catchingUp = false
    /// Rescanning in the background while the last result stays on screen.
    @Published private(set) var refreshing = false

    private var watcher: ChangeWatcher?
    private var watchGeneration = 0
    private var scanStartEventId: UInt64 = 0
    private var lastEventId: UInt64 = 0
    private var pendingShallow = Set<String>()
    private var pendingDeep = Set<String>()
    private var applyingChanges = false
    private var saveWork: DispatchWorkItem?
    private var processWork: DispatchWorkItem?
    private var quickWinsWork: DispatchWorkItem?

    /// Shows this scope: the saved scan if there is a usable one (then only
    /// what changed is rescanned), otherwise a full scan.
    func open() {
        guard !scanning else { return }
        if root != nil, root?.path == scopeURL.path { return }
        if loadSaved() { return }
        if needsAccessFirst {
            root = nil
            focus = nil
            return
        }
        scan()
    }

    func switchScope(_ newScope: Scope) {
        saveNow()
        scope = newScope
        stopWatching()
        root = nil
        focus = nil
        selected = nil
        open()
    }

    private func loadSaved() -> Bool {
        let rootPath = scopeURL.path
        guard let saved = ScanCache.load(rootPath: rootPath) else { return false }
        refreshVolume()
        guard saved.hadFullDiskAccess == hasFullDiskAccess,
              saved.volumeUUID == ScanCache.volumeUUID(for: rootPath),
              saved.eventId <= ChangeWatcher.currentEventId
        else { return false }

        let node = ScanCache.decode(saved.tree, url: URL(fileURLWithPath: rootPath, isDirectory: true))
        if !hasFullDiskAccess { scanAnyway = true }
        lockedSkipped = saved.lockedSkipped
        root = node
        focus = node
        selected = nil
        undoStack.removeAll()
        scannedAt = saved.scannedAt
        lastEventId = saved.eventId
        updateSystemData()
        quickWins = Cleanup.find(in: node)
        revision += 1
        measureTrash()
        catchingUp = true
        startWatching(since: saved.eventId)
        NSLog("Storage Charts: loaded saved scan of %@ from %@, catching up on changes", rootPath, saved.scannedAt.description)
        return true
    }

    private func startWatching(since eventId: UInt64) {
        stopWatching()
        watchGeneration += 1
        let generation = watchGeneration
        watcher = ChangeWatcher(path: scopeURL.path, since: eventId) { [weak self] batch in
            MainActor.assumeIsolated {
                // Batches already in flight when a watcher stopped are dropped.
                guard let self, self.watchGeneration == generation else { return }
                self.receive(batch)
            }
        }
    }

    private func stopWatching() {
        watchGeneration += 1
        watcher?.stop()
        watcher = nil
        processWork?.cancel()
        processWork = nil
        pendingShallow.removeAll()
        pendingDeep.removeAll()
        catchingUp = false
    }

    private func receive(_ batch: ChangeWatcher.Batch) {
        guard root != nil, !scanning, !refreshing else { return }
        if batch.needsFullScan {
            refreshAll()
            return
        }
        let rootPath = scopeURL.path
        for path in batch.deep where isRelevant(path) {
            // Lost track at or above the scanned folder: only a full scan is safe.
            if path == rootPath || rootPath.hasPrefix(path == "/" ? "/" : path + "/") {
                refreshAll()
                return
            }
            pendingDeep.insert(path)
        }
        for path in batch.shallow where isRelevant(path) { pendingShallow.insert(path) }
        if batch.lastEventId > lastEventId { lastEventId = batch.lastEventId }
        if batch.historyDone && pendingShallow.isEmpty && pendingDeep.isEmpty { catchingUp = false }
        // Replayed history is applied at once; live changes are gathered for a
        // few seconds, since a whole disk changes constantly.
        if catchingUp {
            processPending()
        } else if processWork == nil {
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    self?.processWork = nil
                    self?.processPending()
                }
            }
            processWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
        }
    }

    private func isRelevant(_ path: String) -> Bool {
        let rootPath = scopeURL.path
        guard rootPath == "/" || path == rootPath || path.hasPrefix(rootPath + "/") else { return false }
        // Our own saved scans changing must not trigger more updates.
        let own = ScanCache.directory.deletingLastPathComponent().path
        if path == own || path.hasPrefix(own + "/") { return false }
        if Scanner.defaultSkips.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { return false }
        if !hasFullDiskAccess && Permissions.isInsidePrivateFolder(URL(fileURLWithPath: path)) { return false }
        return true
    }

    /// The deepest folder in the tree at or above `path`. Folders too small
    /// to have their own node are covered by their nearest kept ancestor.
    private func deepestNode(for path: String) -> FileNode? {
        guard let root else { return nil }
        let rootPath = root.path
        var rest: Substring
        if path == rootPath {
            return root
        } else if rootPath == "/" {
            rest = path.dropFirst()
        } else if path.hasPrefix(rootPath + "/") {
            rest = path.dropFirst(rootPath.count + 1)
        } else {
            return nil
        }
        var cursor = root
        for part in rest.split(separator: "/") {
            guard let next = cursor.children.first(where: { $0.isContainer && $0.name == part }) else { break }
            cursor = next
        }
        return cursor
    }

    /// Applies queued changes one folder at a time, deepest first, so each
    /// parent is rebuilt from children that are already up to date.
    private func processPending() {
        guard !applyingChanges, !scanning, let root else { return }
        if pendingShallow.isEmpty && pendingDeep.isEmpty { return }

        var deepTargets: [FileNode] = []
        for path in pendingDeep { if let n = deepestNode(for: path) { deepTargets.append(n) } }
        var shallowTargets: [FileNode] = []
        for path in pendingShallow { if let n = deepestNode(for: path) { shallowTargets.append(n) } }
        pendingDeep.removeAll()
        pendingShallow.removeAll()

        // A deep rescan of a folder covers everything below it.
        deepTargets = unique(deepTargets).filter { n in !deepTargets.contains { $0 !== n && n.isDescendant(of: $0) } }
        shallowTargets = unique(shallowTargets).filter { n in
            !deepTargets.contains { n === $0 || n.isDescendant(of: $0) }
        }
        let jobs: [(FileNode, Bool)] = (deepTargets.map { ($0, true) } + shallowTargets.map { ($0, false) })
            .sorted { $0.0.lineage.count > $1.0.lineage.count }

        applyingChanges = true
        let locked = lockedForScan
        Task { @MainActor [weak self] in
            for (node, deep) in jobs {
                guard let self, let current = self.root, current === root,
                      node === current || node.isDescendant(of: current) else { break }
                if deep {
                    await self.rescanDeep(node, locked: locked)
                } else {
                    await self.rescanShallow(node, locked: locked)
                }
            }
            guard let self else { return }
            self.applyingChanges = false
            self.updateSystemData()
            self.refreshVolume()
            self.revision += 1
            self.scheduleQuickWins()
            self.scheduleSave()
            if self.pendingShallow.isEmpty && self.pendingDeep.isEmpty {
                self.catchingUp = false
            } else {
                self.processPending()
            }
        }
    }

    private func unique(_ nodes: [FileNode]) -> [FileNode] {
        var seen = Set<ObjectIdentifier>()
        return nodes.filter { seen.insert(ObjectIdentifier($0)).inserted }
    }

    private func rescanDeep(_ node: FileNode, locked: Set<String>) async {
        let url = node.url, name = node.name, kind = node.kind
        let fresh = await Task.detached(priority: .utility) {
            await Scanner.scanDirectory(url, name: name, kind: kind, depth: 3, skip: Scanner.defaultSkips, counter: ScanCounter(locked: locked))
        }.value
        if fresh.unreadable && !FileManager.default.fileExists(atPath: url.path) {
            removeVanished(node)
        } else {
            replaceChildren(of: node, with: fresh.children)
        }
    }

    private func rescanShallow(_ node: FileNode, locked: Set<String>) async {
        let url = node.url
        let existing = Set(node.children.filter { $0.isContainer }.map(\.name))
        let result = await Task.detached(priority: .utility) {
            await Scanner.rescanShallow(url, keeping: existing, counter: ScanCounter(locked: locked))
        }.value
        if !result.exists {
            removeVanished(node)
            return
        }
        guard result.readable else { return }

        var children = node.children.filter { $0.isContainer && result.reused.contains($0.name) }
        children += result.fresh
        var smallSize = result.smallSize
        var smallCount = result.smallCount
        children = children.filter { c in
            if c.size >= Scanner.minNodeSize { return true }
            smallSize += c.size
            smallCount += max(c.itemCount, 1)
            return false
        }
        if smallSize > 0 {
            children.append(FileNode(url: url, name: "Smaller items", kind: .smallItems, size: smallSize, itemCount: smallCount))
        }
        replaceChildren(of: node, with: children)
    }

    private func replaceChildren(of node: FileNode, with children: [FileNode]) {
        let newSize = children.reduce(Int64(0)) { $0 + $1.size }
        let newCount = children.reduce(0) { $0 + $1.itemCount }
        let sizeDelta = newSize - node.size
        let itemDelta = newCount - node.itemCount
        for c in children { c.parent = node }
        node.children = children
        node.size = newSize
        node.itemCount = newCount
        node.sortChildren()
        node.parent?.adjust(size: sizeDelta, items: itemDelta)
        if let focus, focus !== node, focus.isDescendant(of: node), !children.contains(where: { focus === $0 || focus.isDescendant(of: $0) }) {
            self.focus = node
        }
        if let selected, selected.isDescendant(of: node), !children.contains(where: { selected === $0 || selected.isDescendant(of: $0) }) {
            self.selected = nil
        }
    }

    private func removeVanished(_ node: FileNode) {
        guard node !== root else { return }
        detach(node)
    }

    /// For a whole-disk scan, "System Data" is whatever the volume uses that
    /// the walk could not see. Recomputed whenever totals change.
    private func updateSystemData() {
        guard scope == .disk, let root else { return }
        let sys = root.children.first { $0.kind == .systemData }
        let seen = root.size - (sys?.size ?? 0)
        let hidden = max(volume.used - seen, 0)
        if let sys {
            root.size += hidden - sys.size
            sys.size = hidden
        } else if hidden > 0 {
            let n = FileNode(url: URL(fileURLWithPath: "/System/Volumes"), name: "System Data", kind: .systemData, size: hidden, itemCount: 0)
            n.parent = root
            root.children.append(n)
            root.size += hidden
        }
        root.sortChildren()
    }

    /// Finding Quick wins walks the whole tree, so live changes refresh it
    /// at most every 30 seconds.
    private func scheduleQuickWins() {
        guard quickWinsWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.quickWinsWork = nil
                if let root = self.root { self.quickWins = Cleanup.find(in: root) }
            }
        }
        quickWinsWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: work)
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.saveNow() }
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    /// `wait` writes before returning, for quitting.
    func saveNow(wait: Bool = false) {
        saveWork?.cancel()
        guard let root, !scanning else { return }
        let rootPath = root.path
        let saved = SavedScan(
            rootPath: rootPath, name: root.name, scannedAt: scannedAt ?? Date(),
            eventId: lastEventId, volumeUUID: ScanCache.volumeUUID(for: rootPath),
            hadFullDiskAccess: hasFullDiskAccess, lockedSkipped: lockedSkipped,
            tree: ScanCache.encode(root)
        )
        if wait {
            ScanCache.save(saved)
        } else {
            DispatchQueue.global(qos: .utility).async { ScanCache.save(saved) }
        }
    }

    // MARK: Navigation

    func drill(_ node: FileNode) {
        guard node.canDrill else { return }
        focus = node
        selected = nil
        hoveredKey = nil
        mode = .chart
    }

    /// Shows `node` highlighted inside its folder's chart.
    func reveal(_ node: FileNode, loose: Bool = false) {
        mode = .chart
        hoveredKey = nil
        if loose || node.parent == nil {
            focus = node
            selected = nil
        } else {
            focus = node.parent
            selected = node
        }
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
        pendingConfirm = nil
    }

    // MARK: Breakdown

    private var breakdownStamp: (Int, ObjectIdentifier)?
    private var cachedBreakdown = Breakdown()

    /// Apps, folders and files, rebuilt only when the tree changed.
    var breakdown: Breakdown {
        guard let root else { return Breakdown() }
        let stamp = (revision, ObjectIdentifier(root))
        if breakdownStamp == nil || breakdownStamp! != stamp {
            cachedBreakdown = BreakdownBuilder.build(root: root)
            breakdownStamp = stamp
        }
        return cachedBreakdown
    }

    private var overviewStamp: (Int, ObjectIdentifier)?
    private var cachedOverview = Overview()

    /// The disk split into areas, rebuilt only when the tree changed.
    var overview: Overview {
        guard let root else { return Overview() }
        let stamp = (revision, ObjectIdentifier(root))
        if overviewStamp == nil || overviewStamp! != stamp {
            cachedOverview = OverviewBuilder.build(root: root)
            overviewStamp = stamp
        }
        return cachedOverview
    }

    // MARK: Deleting

    /// Moves several items to the Trash as one undoable step.
    func trashAll(_ nodes: [FileNode], label: String) {
        let nodes = nodes.filter { isDeletable($0) }
        guard !nodes.isEmpty, !busy else { return }
        busy = true
        let urls = nodes.map(\.url)
        Task.detached(priority: .userInitiated) { [weak self] in
            var results: [URL?] = []
            for url in urls {
                var out: NSURL?
                if (try? FileManager.default.trashItem(at: url, resultingItemURL: &out)) != nil {
                    results.append((out as URL?) ?? url)
                } else {
                    results.append(nil)
                }
            }
            await self?.didTrashAll(nodes, results: results, label: label)
        }
    }

    private func didTrashAll(_ nodes: [FileNode], results: [URL?], label: String) {
        busy = false
        var moves: [(from: URL, to: URL)] = []
        var done: [(node: FileNode, parent: FileNode?)] = []
        var freed: Int64 = 0
        for (node, result) in zip(nodes, results) {
            guard let to = result else { continue }
            moves.append((node.url, to))
            done.append((node, node.parent))
            freed += node.size
            detach(node)
        }
        let failed = nodes.count - done.count
        if let first = done.first {
            undoStack.append(TrashRecord(moves: moves, node: first.node, parent: first.parent, contentsOnly: false,
                                         others: Array(done.dropFirst()), label: label))
            trashSize += freed
            var message = "Moved \(label) to the Trash, \(Bytes.format(freed))"
            if failed > 0 { message += ". \(failed) item\(failed == 1 ? " was" : "s were") locked." }
            show(Toast(message: message, canUndo: true, isError: failed > 0))
        } else {
            show(Toast(message: "Could not move \(label) to the Trash", canUndo: false, isError: true))
        }
        afterChange()
    }

    /// Deletes simulators whose iOS version is no longer installed, the same
    /// as `xcrun simctl delete unavailable`.
    func removeUnusedSimulators(_ devices: FileNode) {
        pendingConfirm = nil
        guard !busy else { return }
        busy = true
        Task.detached(priority: .userInitiated) { [weak self] in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
            p.arguments = ["simctl", "delete", "unavailable"]
            var ok = false
            if (try? p.run()) != nil { p.waitUntilExit(); ok = p.terminationStatus == 0 }
            await self?.didRemoveSimulators(devices, ok: ok)
        }
    }

    private func didRemoveSimulators(_ devices: FileNode, ok: Bool) {
        busy = false
        guard ok else {
            show(Toast(message: "Could not remove simulators. Is Xcode installed?", canUndo: false, isError: true))
            return
        }
        let before = devices.size
        refresh(devices) { [weak self] in
            let freed = max(before - devices.size, 0)
            self?.show(Toast(message: freed > 0 ? "Removed unused simulators, \(Bytes.format(freed)) freed" : "No unused simulators to remove", canUndo: false))
        }
    }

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
        } else if failed == 0 {
            for (node, parent) in [(record.node, record.parent)] + record.others.map({ ($0.node, $0.parent) }) {
                guard let parent else { continue }
                node.parent = parent
                parent.children.append(node)
                parent.sortChildren()
                parent.adjust(size: node.size, items: node.itemCount)
                trashSize = max(trashSize - node.size, 0)
            }
        }
        if failed > 0 {
            show(Toast(message: "Could not put back \(failed) item\(failed == 1 ? "" : "s")", canUndo: false, isError: true))
        } else {
            show(Toast(message: "Put back \(record.label ?? record.node.displayName)", canUndo: false))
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
        // Cut loose so queued change updates no longer see it as in the tree.
        // Undo keeps its own reference to the parent.
        node.parent = nil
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
