import Darwin
import Foundation

public enum StorageKind: String, Sendable { case cache, logs, browser }

/// Only the scanner can issue an item. Browser caches move as units so their
/// indexes stay with their contents, including when the user restores one.
public struct StorageItem: Identifiable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let bytes: Int64
    public let fileCount: Int
    fileprivate let home: URL
    fileprivate let stamp: Int
}

public struct StorageGroup: Identifiable, Sendable {
    public let id: String
    public let kind: StorageKind
    public let name: String
    public let bundleIDs: [String]
    public let location: URL
    public fileprivate(set) var items: [StorageItem] = []
    public var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    public var fileCount: Int { items.reduce(0) { $0 + $1.fileCount } }
}

public struct StorageReport: Sendable {
    public let groups: [StorageGroup]
    public let warnings: [String]

    public init(groups: [StorageGroup] = [], warnings: [String] = []) {
        self.groups = groups
        self.warnings = warnings
    }
}

public struct StorageScanner: Sendable {
    private let home: URL

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
    }

    public func scan(includingBrowsers: Bool = true, includingStorage: Bool = true) throws -> StorageReport {
        try Task.checkCancellation()
        guard includingBrowsers || includingStorage else { return StorageReport() }
        let device = try Folder(home).info.st_dev
        let caches = home.appending(path: "Library/Caches", directoryHint: .isDirectory)
        var groups = [String: StorageGroup]()
        var warnings = Set<String>()

        func inspect(_ url: URL, label: String, _ work: (Folder) throws -> Void) throws {
            do {
                let folder: Folder
                do { folder = try Folder(url, device: device) }
                catch ReadError.missing { return } // Not installed, or no cache yet.
                try work(folder)
            } catch is ReadError {
                warnings.insert("Some \(label) files were inaccessible, linked or changing and were skipped.")
            }
        }

        func include(_ group: StorageGroup, _ item: StorageItem) {
            guard item.bytes > 0 else { return }
            groups[group.id, default: group].items.append(item)
        }

        // Stay outside Application Support. Do not move profiles, service
        // worker storage, cookies, local databases or offline web apps.
        let browsers = [
            ("Google Chrome", "com.google.Chrome", "Google/Chrome"),
            ("Brave", "com.brave.Browser", "BraveSoftware/Brave-Browser"),
            ("Microsoft Edge", "com.microsoft.edgemac", "Microsoft Edge"),
            ("Chromium", "org.chromium.Chromium", "Chromium"),
            ("Firefox", "org.mozilla.firefox", "Firefox/Profiles"),
            ("Safari", "com.apple.Safari", "com.apple.Safari/WebKitCache"),
            ("Safari", "com.apple.Safari", "Containers/com.apple.Safari/Data/Library/Caches/com.apple.Safari/WebKitCache")
        ]
        for (name, bundleID, path) in browsers where includingBrowsers {
            let base = path.hasPrefix("Containers/") ? home.appending(path: "Library") : caches
            let location = base.appending(path: path, directoryHint: .isDirectory)
            let group = StorageGroup(id: bundleID, kind: .browser, name: name,
                                     bundleIDs: [bundleID], location: location)
            try inspect(location, label: name) { root in
                try root.forEachName(foldersOnly: true) { profile in
                    guard !profile.hasPrefix("."), profile.rangeOfCharacter(from: .controlCharacters) == nil else { return }
                    let paths: [String]
                    switch bundleID {
                    case "com.apple.Safari":
                        guard numbered(profile, prefix: "Version ") else { return }
                        paths = [profile]
                    case "org.mozilla.firefox":
                        paths = ["\(profile)/cache2"]
                    default:
                        guard profile == "Default" || profile == "Guest Profile" ||
                              numbered(profile, prefix: "Profile ") else { return }
                        paths = ["\(profile)/Cache", "\(profile)/Media Cache"]
                    }
                    for path in paths {
                        try inspect(location.appending(path: path, directoryHint: .isDirectory), label: name) {
                            include(group, try cacheItem($0))
                        }
                    }
                }
            }
        }

        func report() throws -> StorageReport {
            try Task.checkCancellation()
            return StorageReport(groups: groups.values.sorted { $0.bytes == $1.bytes ? $0.id < $1.id : $0.bytes > $1.bytes },
                                 warnings: warnings.sorted())
        }
        guard includingStorage else { return try report() }

        // Keep each review manageable and bound the number of Finder moves.
        var candidates = [(StorageGroup, StorageItem)]()
        let limit = 100
        func trim(_ category: String) {
            guard candidates.count > limit else { return }
            candidates.sort { $0.1.bytes == $1.1.bytes ? $0.1.id < $1.1.id : $0.1.bytes > $1.1.bytes }
            candidates.removeSubrange(limit...)
            warnings.insert("Showing the \(limit) largest old \(category) files. Scan again after cleanup to see more.")
        }
        func finish(_ category: String) {
            trim(category)
            for (group, item) in candidates { include(group, item) }
            candidates.removeAll()
        }
        let cutoff = Int(Date().timeIntervalSince1970) - 30 * 86_400
        func collect(_ group: StorageGroup, depth: Int, label: String, matches: (String) -> Bool) throws {
            func visit(_ url: URL, _ remaining: Int) throws {
                try inspect(url, label: label) { folder in
                    try folder.forEachName { name in
                        guard !name.hasPrefix(".") else { return }
                        do {
                            let info = try folder.metadata(name)
                            if info.st_mode & S_IFMT == S_IFDIR {
                                guard remaining > 0, !["app", "bundle", "framework", "pkg", "logarchive"]
                                    .contains((name as NSString).pathExtension.lowercased()) else { return }
                                try visit(url.appending(component: name, directoryHint: .isDirectory), remaining - 1)
                            } else if matches(name), info.st_mtimespec.tv_sec < cutoff,
                                      info.st_size > 0, info.st_blocks > 0 {
                                let item = try fileItem(folder, name: name, info: info)
                                candidates.append((group, item))
                                if candidates.count >= limit * 2 { trim(group.kind == .logs ? "log" : "cache") }
                            }
                        } catch is ReadError {
                            warnings.insert("Some \(label) files were inaccessible, linked or changing and were skipped.")
                        }
                    }
                }
            }
            try visit(group.location, depth)
        }

        let logs = StorageGroup(id: "logs", kind: .logs, name: "Old logs", bundleIDs: [],
                                location: home.appending(path: "Library/Logs", directoryHint: .isDirectory))
        try collect(logs, depth: 8, label: "log") { name in
            [".log", ".log.gz", ".crash", ".ips"].contains { name.lowercased().hasSuffix($0) }
        }
        finish("log")

        let brew = StorageGroup(id: "brew", kind: .cache, name: "Homebrew downloads", bundleIDs: [],
                                location: caches.appending(path: "Homebrew/downloads", directoryHint: .isDirectory))
        try collect(brew, depth: 0, label: "Homebrew") { name in
            name.utf8.count > 66 && name.prefix(64).allSatisfy(\.isHexDigit) &&
            name.dropFirst(64).hasPrefix("--") && !name.hasSuffix(".incomplete")
        }
        let pip = StorageGroup(id: "pip", kind: .cache, name: "Python wheels", bundleIDs: [],
                               location: caches.appending(path: "pip/wheels", directoryHint: .isDirectory))
        try collect(pip, depth: 5, label: "Python") { $0.hasSuffix(".whl") }

        // Only UUID-named cached HTTP responses in an app's URLCache.
        try inspect(caches, label: "app cache") { folder in
            try folder.forEachName(foldersOnly: true) { id in
                guard !id.hasPrefix("."), id.split(separator: ".").count >= 3, !id.hasPrefix("com.apple."),
                      !browsers.contains(where: { $0.1 == id }),
                      id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".-".contains($0)) }) else { return }
                let group = StorageGroup(id: "app.\(id)", kind: .cache, name: id, bundleIDs: [id],
                                         location: caches.appending(path: "\(id)/fsCachedData", directoryHint: .isDirectory))
                try collect(group, depth: 0, label: "app cache") { UUID(uuidString: $0) != nil }
            }
        }
        finish("cache")
        return try report()
    }

    /// Call immediately before moving the item. The snapshot covers every
    /// descendant, even changes that don't affect the top-level folder's date.
    public func revalidate(_ item: StorageItem) throws -> Bool {
        try Task.checkCancellation()
        guard item.home == home else { return false }
        do {
            let device = try Folder(home).info.st_dev
            let current: StorageItem
            if item.url.hasDirectoryPath {
                current = try cacheItem(Folder(item.url, device: device))
            } else {
                let folder = try Folder(item.url.deletingLastPathComponent(), device: device)
                let name = item.url.lastPathComponent
                current = try fileItem(folder, name: name, info: folder.metadata(name))
            }
            return current.stamp == item.stamp && current.bytes == item.bytes && current.fileCount == item.fileCount
        } catch is ReadError {
            return false
        }
    }

    private func fileItem(_ folder: Folder, name: String, info: stat) throws -> StorageItem {
        guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else { throw ReadError.unsafe }
        var digest = Hasher()
        record(info, in: &digest)
        return StorageItem(url: folder.url.appending(component: name, directoryHint: .notDirectory),
                           bytes: info.st_blocks * 512, fileCount: 1, home: home, stamp: digest.finalize())
    }

    private func cacheItem(_ root: Folder) throws -> StorageItem {
        var digest = Hasher()
        var bytes: Int64 = 0
        var count = 0
        var links = [ino_t: Int]()
        func visit(_ folder: Folder, _ depth: Int) throws {
            guard depth < 32 else { throw ReadError.unsafe }
            record(folder.info, in: &digest)
            try folder.forEachName { name in
                let info = try folder.metadata(name)
                digest.combine(name)
                switch info.st_mode & S_IFMT {
                case S_IFDIR:
                    try visit(Folder(folder.url.appending(component: name, directoryHint: .isDirectory),
                                     device: root.info.st_dev), depth + 1)
                case S_IFREG:
                    record(info, in: &digest)
                    // WebKit can use multiple links to the same response blob.
                    if info.st_nlink > 1 {
                        if let remaining = links[info.st_ino] {
                            links[info.st_ino] = remaining - 1
                            return
                        }
                        links[info.st_ino] = Int(info.st_nlink) - 1
                    }
                    count += 1
                    bytes += info.st_blocks * 512
                default:
                    throw ReadError.unsafe
                }
            }
        }
        try visit(root, 0)
        guard links.values.allSatisfy({ $0 == 0 }) else { throw ReadError.unsafe }
        return StorageItem(url: root.url, bytes: bytes, fileCount: count, home: home, stamp: digest.finalize())
    }
}

private func numbered(_ name: String, prefix: String) -> Bool {
    name.hasPrefix(prefix) && name.count > prefix.count && name.dropFirst(prefix.count).allSatisfy { $0.isASCII && $0.isNumber }
}

private func record(_ info: stat, in digest: inout Hasher) {
    digest.combine(info.st_dev)
    digest.combine(info.st_ino)
    digest.combine(info.st_size)
    digest.combine(info.st_ctimespec.tv_sec)
    digest.combine(info.st_ctimespec.tv_nsec)
    digest.combine(info.st_mtimespec.tv_sec)
    digest.combine(info.st_mtimespec.tv_nsec)
}

private enum ReadError: LocalizedError {
    case missing, unsafe
    var errorDescription: String? { "Your home folder couldn’t be opened safely. Check its location and permissions." }
}

/// Read metadata only. Opening with O_NOFOLLOW_ANY rejects symlinks anywhere
/// in the path. fstatat keeps per-entry lookups relative to this open folder.
private final class Folder {
    let url: URL
    let info: stat
    private let stream: UnsafeMutablePointer<DIR>

    init(_ url: URL, device: dev_t? = nil) throws {
        let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard fd >= 0 else { throw errno == ENOENT ? ReadError.missing : ReadError.unsafe }
        var info = stat()
        guard fstat(fd, &info) == 0, Self.allowed(info, device: device),
              info.st_mode & S_IXUSR != 0, let stream = fdopendir(fd) else {
            close(fd)
            throw ReadError.unsafe
        }
        self.stream = stream
        self.info = info
        self.url = url
    }

    deinit { closedir(stream) }

    private static func allowed(_ info: stat, device: dev_t?) -> Bool {
        let locked = UF_IMMUTABLE | SF_IMMUTABLE | UF_APPEND | SF_APPEND | SF_NOUNLINK | SF_RESTRICTED | SF_DATALESS
        return info.st_uid == geteuid() && (device == nil || info.st_dev == device) &&
            info.st_flags & UInt32(locked) == 0 && info.st_mode & S_IRUSR != 0 && info.st_mode & S_IWUSR != 0
    }

    func metadata(_ name: String) throws -> stat {
        var result = stat()
        guard fstatat(dirfd(stream), name, &result, AT_SYMLINK_NOFOLLOW) == 0,
              Self.allowed(result, device: info.st_dev), result.st_mode & S_IFMT != S_IFLNK else {
            throw ReadError.unsafe
        }
        return result
    }

    func forEachName(foldersOnly: Bool = false, _ body: (String) throws -> Void) throws {
        while true {
            try Task.checkCancellation()
            errno = 0
            guard let entry = readdir(stream) else {
                if errno != 0 { throw ReadError.unsafe }
                return
            }
            // Let the no-follow open report links as unsafe, but skip normal
            // files (e.g. a bundle-named plist alongside cache directories).
            let type = Int32(entry.pointee.d_type)
            if foldersOnly && type != DT_DIR && type != DT_UNKNOWN && type != DT_LNK { continue }
            let length = Int(entry.pointee.d_namlen)
            let name = withUnsafeBytes(of: entry.pointee.d_name) { String(bytes: $0.prefix(length), encoding: .utf8) }
            guard let name else { throw ReadError.unsafe }
            if name != "." && name != ".." { try body(name) }
        }
    }
}
