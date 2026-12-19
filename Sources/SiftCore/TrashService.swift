import Foundation

/// A review consists solely of objects issued by a scanner. A URL copied from
/// a view or a new item at a previously scanned path cannot authorize a move.
public enum Candidate: Identifiable, Sendable {
    case storage(StorageGroup, StorageItem)
    case download(DownloadItem)

    public var id: String { url.path }
    public var url: URL {
        switch self {
        case let .storage(_, item): return item.url
        case let .download(item): return item.url
        }
    }

    public var bytes: Int64 {
        switch self {
        case let .storage(_, item): return item.bytes
        case let .download(item): return item.bytes
        }
    }

    public var owners: [String] {
        if case let .storage(group, _) = self { return group.bundleIDs }
        return []
    }

    public var name: String {
        switch self {
        case let .download(item): return item.displayName
        case let .storage(group, item):
            let label = item.url.lastPathComponent.components(separatedBy: .controlCharacters.union(.newlines))
                .joined(separator: "�")
            if group.kind != .browser { return label }
            return "\(group.name) • \(item.url.deletingLastPathComponent().lastPathComponent) • \(label)"
        }
    }
}

public struct TrashReceipt: Sendable {
    public private(set) var moved: [URL] = []
    public private(set) var bytes: Int64 = 0
    public private(set) var skipped: [String] = []
    public init() {}

    fileprivate mutating func record(_ candidate: Candidate, destination: URL) {
        moved.append(destination)
        bytes += candidate.bytes
    }

    fileprivate mutating func skip(_ candidate: Candidate, _ reason: String) {
        skipped.append("\(candidate.name) — \(reason)")
    }
}

public struct TrashService: Sendable {
    private let storage: StorageScanner
    private let downloads: DownloadScanner
    private let move: @Sendable (URL) throws -> URL

    public init() {
        self.init(storage: StorageScanner(), downloads: DownloadScanner()) { url in
            var destination: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &destination)
            guard let destination else { throw CocoaError(.fileWriteUnknown) }
            return destination as URL
        }
    }

    init(storage: StorageScanner, downloads: DownloadScanner, move: @escaping @Sendable (URL) throws -> URL) {
        self.storage = storage
        self.downloads = downloads
        self.move = move
    }

    public func perform(_ confirmed: [Candidate],
                        inUse: @Sendable (Candidate) async -> Bool) async -> TrashReceipt {
        var receipt = TrashReceipt()
        var handled = Set<String>()
        for item in confirmed where handled.insert(item.id).inserted {
            do {
                guard !(await inUse(item)) else {
                    receipt.skip(item, "The app is open. Quit it and scan again.")
                    continue
                }
                let current: Bool
                switch item {
                case let .storage(group, file):
                    current = try group.items.contains { $0.url == file.url } && storage.revalidate(file)
                case let .download(file):
                    current = try downloads.revalidate(file)
                }
                guard current else {
                    receipt.skip(item, "Changed or unavailable. Scan again.")
                    continue
                }
                try Task.checkCancellation()
                receipt.record(item, destination: try move(item.url))
            } catch is CancellationError {
                receipt.skip(item, "Cancelled.")
            } catch {
                receipt.skip(item, error.localizedDescription)
            }
        }
        return receipt
    }
}
