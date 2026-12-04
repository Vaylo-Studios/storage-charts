import AppKit
import Foundation

/// Folders that must never be removed as a whole. Everything inside most of
/// them is fair game; it is the folder itself that macOS or the user's
/// account depends on.
enum Protected {
    private static let home = NSHomeDirectory()

    private static let exact: Set<String> = [
        "/", "/Applications", "/Library", "/System", "/Users", "/private", "/usr", "/bin",
        "/sbin", "/opt", "/etc", "/var", "/tmp", "/cores", "/Volumes", "/opt/homebrew",
        home, home + "/Library", home + "/Desktop", home + "/Documents", home + "/Downloads",
        home + "/Pictures", home + "/Movies", home + "/Music", home + "/Applications",
        home + "/Library/Application Support", home + "/Library/Containers",
        home + "/Library/Group Containers", home + "/Library/Preferences",
        home + "/Library/Keychains", home + "/Library/Mobile Documents",
    ]

    /// Anything under these is part of macOS itself (most is locked by System
    /// Integrity Protection anyway).
    private static let prefixes: [String] = [
        "/System/", "/usr/bin/", "/usr/lib/", "/usr/libexec/", "/usr/sbin/", "/usr/share/",
        "/bin/", "/sbin/", "/private/var/db/", "/private/var/vm", "/private/etc/",
        home + "/Library/Keychains/",
    ]

    static func isProtected(_ url: URL) -> Bool {
        let p = url.standardizedFileURL.path
        if exact.contains(p) { return true }
        return prefixes.contains { p.hasPrefix($0) }
    }
}

enum Permissions {
    /// Reading the TCC database only succeeds with Full Disk Access.
    static var hasFullDiskAccess: Bool {
        let probes = [
            "/Library/Application Support/com.apple.TCC/TCC.db",
            NSHomeDirectory() + "/Library/Safari/Bookmarks.plist",
        ]
        return probes.contains { FileHandle(forReadingAtPath: $0) != nil }
    }

    /// Opens the Full Disk Access list and shows the app in Finder beside it,
    /// so it can be dragged straight into the list.
    static func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
        }
    }

    /// Folders macOS guards with its own privacy prompt ("would like to
    /// access your Desktop", "data from other apps", Apple Music, Photos and
    /// so on). Without Full Disk Access the scanner never opens these, so the
    /// app asks once, in its own window, instead of macOS asking per folder.
    static let privateFolders: [String] = {
        let h = NSHomeDirectory()
        let lib = h + "/Library"
        return [
            h + "/Desktop", h + "/Documents", h + "/Downloads", h + "/Music", h + "/Pictures", h + "/Movies",
            lib + "/Mobile Documents", lib + "/Containers", lib + "/Group Containers", lib + "/Daemon Containers",
            lib + "/Mail", lib + "/Messages", lib + "/Safari", lib + "/Calendars", lib + "/Reminders",
            lib + "/Photos", lib + "/HomeKit", lib + "/Cookies", lib + "/Accounts", lib + "/IdentityServices",
            lib + "/Suggestions", lib + "/Biome", lib + "/Sharing", lib + "/Metadata/CoreSpotlight",
            lib + "/Application Support/AddressBook", lib + "/Application Support/CallHistoryDB",
            lib + "/Application Support/CallHistoryTransactions", lib + "/Application Support/MobileSync",
            lib + "/Application Support/Knowledge", lib + "/Application Support/com.apple.TCC",
            "/Library/Application Support/com.apple.TCC",
        ]
    }()

    /// True when `url` is one of the private folders or inside one.
    static func isInsidePrivateFolder(_ url: URL) -> Bool {
        let p = url.standardizedFileURL.path
        return privateFolders.contains { p == $0 || p.hasPrefix($0 + "/") }
    }
}

struct VolumeInfo {
    var name = "Macintosh HD"
    var total: Int64 = 0
    var available: Int64 = 0
    var used: Int64 { max(total - available, 0) }

    static func current() -> VolumeInfo {
        let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        guard let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys) else { return VolumeInfo() }
        return VolumeInfo(
            name: v.volumeName ?? "Macintosh HD",
            total: Int64(v.volumeTotalCapacity ?? 0),
            available: v.volumeAvailableCapacityForImportantUsage ?? 0
        )
    }
}

enum Bytes {
    private static let formatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowedUnits = [.useKB, .useMB, .useGB, .useTB]
        return f
    }()

    static func format(_ value: Int64) -> String { formatter.string(fromByteCount: value) }
}
