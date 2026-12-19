import Darwin
import Foundation
import Security

public struct DownloadReport: Sendable {
    public let items: [DownloadItem]
    public let inspected: Int
    public let skipped: Int
    public let engine: String
    public let note: String
    public let scannedAt: Date

    public init(items: [DownloadItem], inspected: Int, skipped: Int,
                engine: String, note: String, scannedAt: Date = Date()) {
        self.items = items
        self.inspected = inspected
        self.skipped = skipped
        self.engine = engine
        self.note = note
        self.scannedAt = scannedAt
    }
}

public struct DownloadItem: Identifiable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let bytes: Int64
    public let reason: String
    public let detected: Bool
    fileprivate var snapshot: DownloadSnapshot?

    // Joiners are common in natural-language names and emoji.
    fileprivate static let unsafeNameCharacters = CharacterSet.controlCharacters
        .union(.newlines).subtracting(CharacterSet(charactersIn: "\u{200C}\u{200D}"))

    /// Avoid allowing bidi overrides or newlines to disguise the extension in the UI.
    public var displayName: String {
        url.lastPathComponent.components(separatedBy: Self.unsafeNameCharacters)
            .joined(separator: "�")
    }

    public init(url: URL, bytes: Int64, reason: String, detected: Bool = false) {
        self.url = url
        self.bytes = bytes
        self.reason = reason
        self.detected = detected
    }
}

/// A read-only review of direct children. Ordinary folders are outside its scope.
/// File type and signature warnings are kept separate from actual pattern matches.
public struct DownloadScanner: Sendable {
    private let downloads: URL
    var clamScan: @Sendable ([URL]) throws -> ClamResult = { try ClamResult.scan($0) }
    var fingerprint: @Sendable (URL) throws -> String? = { try Fingerprints.bundled.match($0) }

    public init(downloads: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Downloads", isDirectory: true)) {
        self.downloads = downloads
    }

    private func collect(includeBundles: Bool) throws -> (files: [URL: DownloadSnapshot], skipped: Int) {
        try Task.checkCancellation()
        let root = try checkedRoot()
        let files = try FileManager.default.contentsOfDirectory(at: downloads, includingPropertiesForKeys: nil)
        var candidates: [URL: DownloadSnapshot] = [:]
        var skipped = 0
        for url in files {
            try Task.checkCancellation()
            guard ![".DS_Store", ".localized"].contains(url.lastPathComponent) else { continue }
            guard !["crdownload", "part", "download"].contains(url.pathExtension.lowercased()),
                  let snapshot = try? DownloadSnapshot(url, root: root, includeBundles: includeBundles) else {
                skipped += 1
                continue
            }
            candidates[url] = snapshot
        }

        try Task.checkCancellation()
        return (candidates, skipped)
    }

    /// Storage review is metadata-only. Avoid hashing files, opening bundles
    /// or starting an antivirus process when the user only requests file sizes.
    public func largeFiles() throws -> DownloadReport {
        let (files, skipped) = try collect(includeBundles: false)
        let large = files.compactMap { url, file -> DownloadItem? in
            guard file.bytes >= 100_000_000 else { return nil }
            var item = DownloadItem(url: url, bytes: file.bytes, reason: "Large download")
            item.snapshot = file
            return item
        }.sorted { $0.bytes > $1.bytes }
        return DownloadReport(items: large, inspected: files.count, skipped: skipped,
                              engine: "File sizes", note: "Top-level downloads of 100 MB or more.")
    }

    public func scan() throws -> DownloadReport {
        let (candidates, skipped) = try collect(includeBundles: true)
        // A hit on an app binary belongs to the reviewed bundle. Never offer
        // to trash an individual binary out of an app.
        var targets = [URL: (owner: URL, bytes: Int64)]()
        var binaries = 0
        for (url, file) in candidates {
            if !file.isBundle {
                targets[url] = (url, file.bytes)
            } else if url.pathExtension.lowercased() == "app" {
                for (binary, size) in file.appBinaries(in: url) {
                    targets[binary] = (url, size)
                    binaries += 1
                }
            }
        }
        let regular = targets.sorted {
            $0.value.bytes == $1.value.bytes ? $0.key.path < $1.key.path : $0.value.bytes < $1.value.bytes
        }
        var hits: [URL: String] = [:]
        var checked = 0
        var budget: Int64 = 1 << 30
        for (url, file) in regular {
            try Task.checkCancellation()
            guard file.bytes <= min(128 << 20, budget), Fingerprints.bundled.count > 0 else { break }
            budget -= file.bytes
            do {
                if let family = try fingerprint(url) { hits[file.owner] = "Known file match · \(family)" }
                checked += 1
            } catch is CancellationError { throw CancellationError() }
            catch { continue } // Coverage below counts only successfully read files.
        }
        try Task.checkCancellation()
        let clam = try clamScan(regular.compactMap { url, file in
            guard file.bytes > 0, file.bytes <= 100 << 20,
                  url.path.rangeOfCharacter(from: .newlines) == nil else { return nil }
            return url
        })
        for (url, name) in clam.hits {
            if let owner = targets[url]?.owner { hits[owner] = "ClamAV · \(name)" }
        }

        var items: [DownloadItem] = []
        for (url, file) in candidates {
            try Task.checkCancellation()
            guard let reason = hits[url] ?? reviewReason(url, file: file) else { continue }
            var item = DownloadItem(url: url, bytes: file.bytes, reason: reason, detected: hits[url] != nil)
            item.snapshot = file
            items.append(item)
        }
        try Task.checkCancellation()
        items.sort {
            if $0.detected != $1.detected { return $0.detected }
            return $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
        let scope = binaries == 0 ? "Top level only." : "Top level plus \(binaries) app binaries."
        let coverage = "\(checked) of \(regular.count) files checked against \(Fingerprints.bundled.count) fingerprints."
        return DownloadReport(items: items, inspected: candidates.count, skipped: skipped,
                              engine: clam.ran ? "Local + ClamAV" : "Local checks",
                              note: "\(scope) \(coverage) \(clam.note)")
    }

    /// Immediately before moving the selected item, check its origin, identity,
    /// metadata, and (for packages) the complete set of descendants.
    public func revalidate(_ item: DownloadItem) throws -> Bool {
        try Task.checkCancellation()
        guard item.url.deletingLastPathComponent().path == downloads.path,
              let original = item.snapshot, let root = try? checkedRoot(),
              let current = try? DownloadSnapshot(item.url, root: root, includeBundles: original.isBundle) else {
            try Task.checkCancellation()
            return false
        }
        return current == original
    }

    private func checkedRoot() throws -> stat {
        let fd = open(downloads.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        defer { close(fd) }
        var info = stat()
        var volume = statfs()
        guard fstat(fd, &info) == 0, fstatfs(fd, &volume) == 0,
              volume.f_flags & UInt32(MNT_LOCAL) != 0 else { throw CocoaError(.fileReadNoPermission) }
        return info
    }

    private func reviewReason(_ url: URL, file: DownloadSnapshot) -> String? {
        let ext = url.pathExtension.lowercased()
        let previous = url.deletingPathExtension().pathExtension.lowercased()
        let name = url.lastPathComponent
        if name.rangeOfCharacter(from: DownloadItem.unsafeNameCharacters) != nil {
            return "Hidden characters can disguise the file type."
        }
        let scripts = ["command", "sh", "bash", "zsh", "scpt", "applescript", "js", "jse", "vbs", "py", "pl", "rb", "ps1"]
        let installers = ["pkg", "mpkg", "dmg", "iso"]
        let executable = ["app", "exe", "jar", "workflow", "action", "mobileconfig", "tool"]
        if (scripts + installers + executable).contains(ext),
           ["pdf", "doc", "docx", "xls", "xlsx", "png", "jpg", "jpeg", "gif", "txt", "mp4", "zip"].contains(previous) {
            return "Double extension · ends in .\(ext)"
        }
        if file.isBundle && ext == "app" {
            var code: SecStaticCode?
            let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSRestrictSymlinks)
            guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
                  SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess else {
                return "App signature could not be verified locally."
            }
            return "Downloaded app · confirm its publisher before opening."
        }
        if scripts.contains(ext) { return "Script · can run commands." }
        if installers.contains(ext) { return "Installer or disk image · confirm the source." }
        if ext == "mobileconfig" { return "Profile · can change system settings." }
        if executable.contains(ext) || file.isExecutable { return "Executable file · confirm the source." }
        return nil
    }
}

private struct DownloadSnapshot: Equatable, Sendable {
    private struct Entry: Equatable, Sendable {
        let inode: ino_t
        let size: Int64
        let seconds: Int
        let nanoseconds: Int
        let mode: mode_t

        init(_ info: stat) {
            inode = info.st_ino
            size = info.st_size
            seconds = info.st_ctimespec.tv_sec
            nanoseconds = info.st_ctimespec.tv_nsec
            mode = info.st_mode
        }
    }

    private let device: dev_t
    private let parent: ino_t
    private let top: Entry
    private var contents: [String: Entry] = [:]
    private(set) var bytes: Int64 = 0
    var isBundle: Bool { top.mode & S_IFMT == S_IFDIR }
    var isExecutable: Bool { top.mode & 0o111 != 0 }

    func appBinaries(in url: URL) -> [(URL, Int64)] {
        let folder = url.appending(path: "Contents/MacOS", directoryHint: .isDirectory).path
        return contents.compactMap { path, entry in
            guard entry.mode & S_IFMT == S_IFREG else { return nil }
            let binary = URL(filePath: path, directoryHint: .notDirectory)
            guard binary.deletingLastPathComponent().path == folder else { return nil }
            return (binary, entry.size)
        }
    }

    init(_ url: URL, root: stat, includeBundles: Bool) throws {
        device = root.st_dev
        parent = root.st_ino
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_dev == device,
              info.st_flags & UInt32(SF_DATALESS) == 0 else { throw CocoaError(.fileReadUnknown) }
        top = Entry(info)
        if top.mode & S_IFMT == S_IFREG, info.st_nlink == 1 {
            bytes = top.size
            return
        }
        guard includeBundles, isBundle, ["app", "pkg", "mpkg", "workflow"].contains(url.pathExtension.lowercased()) else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        var queue = [url]
        while let dir = queue.popLast() {
            try Task.checkCancellation()
            for child in try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                try Task.checkCancellation()
                guard lstat(child.path, &info) == 0, info.st_dev == device,
                      info.st_flags & UInt32(SF_DATALESS) == 0 else { throw CocoaError(.fileReadUnknown) }
                contents[child.path] = Entry(info)
                switch info.st_mode & S_IFMT {
                case S_IFDIR: queue.append(child)
                case S_IFREG:
                    guard info.st_size <= Int64.max - bytes else { throw CocoaError(.fileReadTooLarge) }
                    bytes += info.st_size
                case S_IFLNK: break // Record the link, never walk its target.
                default: throw CocoaError(.fileReadUnknown)
                }
            }
        }
    }
}

/// Optional one-shot scanning. Never look up a program via PATH or pass a filename
/// through a shell. The child receives no deletion or quarantine options.
struct ClamResult: Sendable {
    let ran: Bool
    let note: String
    var hits: [URL: String] = [:]

    private static var installed: URL? {
        for prefix in ["/opt/homebrew", "/usr/local", "/usr/local/clamav"] {
            let tool = URL(fileURLWithPath: prefix + "/bin/clamscan").resolvingSymlinksInPath()
            let isBrew = prefix != "/usr/local/clamav" && tool.deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().path == prefix + "/Cellar/clamav"
            let isPackage = tool.path == "/usr/local/clamav/bin/clamscan"
            var info = stat()
            guard (isBrew || isPackage), tool.path.hasSuffix("/bin/clamscan"),
                  lstat(tool.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  info.st_mode & 0o022 == 0, info.st_uid == 0 || (isBrew && info.st_uid == geteuid()),
                  access(tool.path, X_OK) == 0 else { continue }
            return tool
        }
        return nil
    }

    static func scan(_ files: [URL]) throws -> ClamResult {
        guard let tool = installed else { return ClamResult(ran: false, note: "ClamAV unavailable.") }
        guard !files.isEmpty else { return ClamResult(ran: false, note: "No eligible files for ClamAV.") }
        let failure = ClamResult(ran: false, note: "ClamAV failed. Check the installation and update definitions.")
        // Anonymous temporary files avoid leaking paths via argv or leaving logs
        // behind, and allow cancellation without blocking on a full output pipe.
        guard let input = tmpfile() else { return failure }
        defer { fclose(input) }
        guard let output = tmpfile() else { return failure }
        defer { fclose(output) }
        let list = FileHandle(fileDescriptor: fileno(input), closeOnDealloc: false)
        let log = FileHandle(fileDescriptor: fileno(output), closeOnDealloc: false)
        let process = Process()
        process.executableURL = tool
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "C"]
        process.arguments = [
            "--official-db-only=yes", "--fail-if-cvd-older-than=7", "--no-summary",
            "--follow-file-symlinks=0", "--follow-dir-symlinks=0", "--max-filesize=100M",
            "--file-list=/dev/stdin"
        ]
        process.standardInput = list
        process.standardOutput = log
        process.standardError = FileHandle.nullDevice
        do {
            try list.write(contentsOf: Data((files.map(\.path).joined(separator: "\n") + "\n").utf8))
            try list.seek(toOffset: 0)
            try process.run()
            let deadline = ProcessInfo.processInfo.systemUptime + 180
            while process.isRunning {
                if Task.isCancelled || ProcessInfo.processInfo.systemUptime >= deadline {
                    process.terminate()
                    try Task.checkCancellation()
                    return ClamResult(ran: false, note: "ClamAV timed out.")
                }
                Thread.sleep(forTimeInterval: 0.1)
            }
            try Task.checkCancellation()
            guard process.terminationReason == .exit, [0, 1].contains(process.terminationStatus) else {
                return failure
            }
            try log.seek(toOffset: 0)
            let text = String(decoding: try log.readToEnd() ?? Data(), as: UTF8.self)
            let result = parse(text, files: files)
            guard (process.terminationStatus == 1) == !result.hits.isEmpty else { return failure }
            return result
        } catch is CancellationError { throw CancellationError() }
        catch { return failure }
    }

    static func parse(_ text: String, files: [URL]) -> ClamResult {
        let allowed = Dictionary(uniqueKeysWithValues: files.map { ($0.path, $0) })
        var hits: [URL: String] = [:]
        var checked: Set<URL> = []
        for line in text.split(separator: "\n") {
            guard let separator = line.range(of: ": ", options: .backwards),
                  let url = allowed[String(line[..<separator.lowerBound])] else { continue }
            let status = line[separator.upperBound...]
            if status.hasSuffix(" FOUND") {
                let signature = status.dropLast(6)
                guard !signature.isEmpty, !signature.contains(where: \.isWhitespace) else { continue }
                hits[url] = String(signature)
            } else if status != "OK" { continue }
            checked.insert(url)
        }
        return ClamResult(ran: !checked.isEmpty, note: "ClamAV returned \(checked.count) of \(files.count) eligible results.", hits: hits)
    }
}
