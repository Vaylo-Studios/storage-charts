import Foundation

struct ScanProgress {
    var files = 0
    var bytes: Int64 = 0
    var currentPath = ""
}

/// Thread-safe running totals the UI polls while a scan is in flight.
final class ScanCounter: @unchecked Sendable {
    private let lock = NSLock()
    /// Folders not to open on this scan (private folders when the app has no
    /// Full Disk Access). Set once, read from many tasks.
    let locked: Set<String>
    private var lockedHits: [String] = []

    init(locked: Set<String> = []) {
        self.locked = locked
    }

    func noteLocked(_ path: String) {
        lock.lock(); lockedHits.append(path); lock.unlock()
    }

    var lockedSkipped: [String] {
        lock.lock(); defer { lock.unlock() }
        return lockedHits.sorted()
    }

    private var files = 0
    private var bytes: Int64 = 0
    private var current = ""

    func add(files f: Int, bytes b: Int64) {
        lock.lock(); files += f; bytes += b; lock.unlock()
    }

    private var seenInodes = Set<UInt64>()

    /// True the first time a hard-linked file is seen. Later links to the
    /// same data take no extra space, so they are not counted again.
    func firstSighting(of path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0 else { return true }
        let key = (UInt64(UInt32(bitPattern: st.st_dev)) << 48) ^ UInt64(st.st_ino)
        lock.lock(); defer { lock.unlock() }
        return seenInodes.insert(key).inserted
    }

    func setCurrent(_ path: String) {
        lock.lock(); current = path; lock.unlock()
    }

    func snapshot() -> ScanProgress {
        lock.lock(); defer { lock.unlock() }
        return ScanProgress(files: files, bytes: bytes, currentPath: current)
    }
}

enum Scanner {
    /// Items smaller than this are rolled into "Smaller items".
    static let minNodeSize: Int64 = 1_000_000

    /// Paths never walked. /System/Volumes holds the firmlinked data volume,
    /// which "/" already reaches through /Users, /Applications and friends,
    /// so walking it would count everything twice. /.nofollow and /.resolve
    /// are macOS views of the whole root filesystem (visible once the app
    /// has Full Disk Access), and /.vol and /.file are lookup-by-id entries;
    /// walking any of them counts the disk again.
    static let defaultSkips: Set<String> = [
        "/System/Volumes", "/Volumes", "/dev", "/net", "/home", "/automount",
        "/.nofollow", "/.resolve", "/.vol", "/.file",
    ]

    private static let keys: [URLResourceKey] = [
        .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey,
        .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .linkCountKey,
    ]
    private static let keySet = Set(keys)

    static func scan(url: URL, name: String, skip: Set<String>, counter: ScanCounter) async -> FileNode {
        await scanDirectory(url, name: name, kind: .folder, depth: 0, skip: skip, counter: counter)
    }

    static func scanDirectory(
        _ url: URL, name: String, kind: FileNode.Kind, depth: Int,
        skip: Set<String>, counter: ScanCounter
    ) async -> FileNode {
        let node = FileNode(url: url, name: name, kind: kind)
        if Task.isCancelled { return node }
        if depth <= 5 { counter.setCurrent(url.path) }

        // Read this directory inside an autorelease pool: async tasks do not
        // drain one on their own, and a disk-wide walk creates millions of
        // temporary Foundation objects.
        struct Listing {
            var ok = true
            var dirs: [(URL, Bool)] = []
            var kept: [FileNode] = []
            var smallSize: Int64 = 0
            var smallCount = 0
        }
        let listing: Listing = autoreleasepool {
            var l = Listing()
            guard let items = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: []) else {
                l.ok = false
                return l
            }
            var fileCount = 0
            var fileBytes: Int64 = 0
            for item in items {
                if skip.contains(item.path) { continue }
                if !counter.locked.isEmpty, counter.locked.contains(item.path) {
                    counter.noteLocked(item.path)
                    continue
                }
                guard let v = try? item.resourceValues(forKeys: keySet) else { continue }
                if v.isSymbolicLink == true { continue }
                if v.isDirectory == true {
                    l.dirs.append((item, v.isPackage == true))
                    continue
                }
                if (v.linkCount ?? 1) > 1, !counter.firstSighting(of: item.path) { continue }
                let size = Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
                fileCount += 1
                fileBytes += size
                if size >= minNodeSize {
                    l.kept.append(FileNode(url: item, name: item.lastPathComponent, kind: .file, size: size, itemCount: 1))
                } else {
                    l.smallSize += size
                    l.smallCount += 1
                }
            }
            counter.add(files: fileCount, bytes: fileBytes)
            return l
        }
        if !listing.ok {
            node.unreadable = true
            return node
        }
        let dirs = listing.dirs
        var kept = listing.kept
        var smallSize = listing.smallSize
        var smallCount = listing.smallCount

        var subs: [FileNode] = []
        if depth < 3 && dirs.count > 1 {
            subs = await withTaskGroup(of: FileNode.self) { group in
                for (u, pkg) in dirs {
                    group.addTask {
                        await scanDirectory(u, name: u.lastPathComponent, kind: pkg ? .package : .folder,
                                            depth: depth + 1, skip: skip, counter: counter)
                    }
                }
                var out: [FileNode] = []
                for await n in group { out.append(n) }
                return out
            }
        } else {
            for (u, pkg) in dirs {
                subs.append(await scanDirectory(u, name: u.lastPathComponent, kind: pkg ? .package : .folder,
                                                depth: depth + 1, skip: skip, counter: counter))
            }
        }

        for s in subs {
            if s.size >= minNodeSize {
                kept.append(s)
            } else {
                smallSize += s.size
                smallCount += max(s.itemCount, 1)
            }
        }
        if smallSize > 0 {
            kept.append(FileNode(url: url, name: "Smaller items", kind: .smallItems, size: smallSize, itemCount: smallCount))
        }

        for k in kept { k.parent = node }
        node.children = kept
        node.size = kept.reduce(0) { $0 + $1.size }
        node.itemCount = kept.reduce(0) { $0 + $1.itemCount }
        node.sortChildren()
        return node
    }

    struct ShallowResult: Sendable {
        var exists = true
        var readable = true
        /// Files over the size floor, plus folders that were new or too small
        /// to have their own node before (scanned in full, they are cheap).
        var fresh: [FileNode] = []
        /// Names of existing child folders that are still there, kept as is.
        var reused: Set<String> = []
        var smallSize: Int64 = 0
        var smallCount = 0
    }

    /// Re-reads one folder's own entries after a change inside it. Child
    /// folders the tree already holds are kept untouched (their own changes
    /// arrive as separate events), so a change in the home folder does not
    /// mean rescanning the whole home folder.
    static func rescanShallow(_ url: URL, keeping existing: Set<String>, counter: ScanCounter) async -> ShallowResult {
        var r = ShallowResult()
        var newDirs: [(URL, Bool)] = []
        let ok: Bool = autoreleasepool {
            guard let items = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: []) else {
                return false
            }
            for item in items {
                if defaultSkips.contains(item.path) { continue }
                if !counter.locked.isEmpty, counter.locked.contains(item.path) { continue }
                guard let v = try? item.resourceValues(forKeys: keySet) else { continue }
                if v.isSymbolicLink == true { continue }
                if v.isDirectory == true {
                    if existing.contains(item.lastPathComponent) {
                        r.reused.insert(item.lastPathComponent)
                    } else {
                        newDirs.append((item, v.isPackage == true))
                    }
                    continue
                }
                let size = Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
                if size >= minNodeSize {
                    r.fresh.append(FileNode(url: item, name: item.lastPathComponent, kind: .file, size: size, itemCount: 1))
                } else {
                    r.smallSize += size
                    r.smallCount += 1
                }
            }
            return true
        }
        if !ok {
            r.readable = false
            r.exists = FileManager.default.fileExists(atPath: url.path)
            return r
        }
        for (u, pkg) in newDirs {
            r.fresh.append(await scanDirectory(u, name: u.lastPathComponent, kind: pkg ? .package : .folder,
                                               depth: 3, skip: defaultSkips, counter: counter))
        }
        return r
    }
}
