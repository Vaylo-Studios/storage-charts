import CoreServices
import Foundation

/// Follows the macOS file change log (FSEvents) for one folder tree.
///
/// Started with the event id saved alongside a scan, it first replays every
/// change made since then, even while the app was closed, then keeps
/// reporting new changes live. Reports are per directory: "something inside
/// this folder changed", which is exactly what a targeted rescan needs.
final class ChangeWatcher {
    struct Batch {
        /// Folders whose own entries changed.
        var shallow: [String] = []
        /// Folders whose whole subtree must be rescanned (events were
        /// coalesced or dropped below them).
        var deep: [String] = []
        /// The log cannot be trusted any more; only a full scan is safe.
        var needsFullScan = false
        /// The replay of past changes has finished.
        var historyDone = false
        var lastEventId: FSEventStreamEventId = 0
    }

    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "com.vaylostudios.storagecharts.changes")
    private let handler: (Batch) -> Void

    init(path: String, since: FSEventStreamEventId, handler: @escaping (Batch) -> Void) {
        self.handler = handler
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, ids in
            guard let info else { return }
            let me = Unmanaged<ChangeWatcher>.fromOpaque(info).takeUnretainedValue()
            let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            me.deliver(count: count, paths: list, flags: flags, ids: ids)
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot)
        stream = FSEventStreamCreate(nil, callback, &context, [path] as CFArray, since, 2.0, flags)
        if let stream {
            // Off the main thread, so a busy UI never makes macOS drop events
            // (which would force a full recheck).
            FSEventStreamSetDispatchQueue(stream, queue)
            FSEventStreamStart(stream)
        }
    }

    func stop() {
        guard let stream else { return }
        // On the stream's own queue, so no callback is running meanwhile.
        queue.sync {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        self.stream = nil
    }

    deinit { stop() }

    static var currentEventId: FSEventStreamEventId { FSEventsGetCurrentEventId() }

    private func deliver(count: Int, paths: [String], flags: UnsafePointer<FSEventStreamEventFlags>,
                         ids: UnsafePointer<FSEventStreamEventId>) {
        var batch = Batch()
        for i in 0..<min(count, paths.count) {
            let f = Int(flags[i])
            batch.lastEventId = max(batch.lastEventId, ids[i])
            if f & kFSEventStreamEventFlagHistoryDone != 0 {
                batch.historyDone = true
                continue
            }
            if f & (kFSEventStreamEventFlagEventIdsWrapped | kFSEventStreamEventFlagRootChanged) != 0 {
                batch.needsFullScan = true
                continue
            }
            let path = Self.normalize(paths[i])
            if f & (kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped) != 0 {
                batch.deep.append(path)
            } else {
                batch.shallow.append(path)
            }
        }
        let handler = self.handler
        DispatchQueue.main.async { handler(batch) }
    }

    /// Events on the data volume can arrive under its real mount point;
    /// the scanned tree uses the firmlinked paths ("/Users/...").
    private static func normalize(_ path: String) -> String {
        var p = path
        let data = "/System/Volumes/Data"
        if p.hasPrefix(data + "/") { p.removeFirst(data.count) }
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }
}
