import CryptoKit
import Darwin
import Foundation

/// Offline comparison against a small fixed set of indicators. A miss is inconclusive.
public struct Fingerprints: Sendable {
    private let names: [String: String]
    public var count: Int { names.count }
    public static let bundled = Fingerprints(table: macIndicators)

    init(table: String) {
        var entries: [String: String] = [:]
        for row in table.split(separator: "\n") {
            let parts = row.split(separator: "\t")
            guard parts.count == 2, parts[0].count == 64,
                  parts[0].allSatisfy(\.isHexDigit) else { continue }
            entries[parts[0].lowercased()] = String(parts[1])
        }
        names = entries
    }

    public func match(_ url: URL) throws -> String? {
        try Task.checkCancellation()
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY)
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size <= 128 * 1_024 * 1_024 else { throw CocoaError(.fileReadUnknown) }
        var digest = SHA256()
        var buffer = [UInt8](repeating: 0, count: 128 * 1_024)
        var size: Int64 = 0
        while size < info.st_size {
            try Task.checkCancellation()
            let amount = read(fd, &buffer, min(buffer.count, Int(info.st_size - size)))
            if amount == -1 && errno == EINTR { continue }
            guard amount > 0 else { throw CocoaError(.fileReadUnknown) }
            size += Int64(amount)
            buffer.withUnsafeBytes { digest.update(bufferPointer: .init(rebasing: $0[..<amount])) }
        }
        var end = stat()
        guard fstat(fd, &end) == 0, end.st_size == info.st_size,
              end.st_ctimespec.tv_sec == info.st_ctimespec.tv_sec,
              end.st_ctimespec.tv_nsec == info.st_ctimespec.tv_nsec else {
            throw CocoaError(.fileReadUnknown)
        }
        return names[digest.finalize().map { String(format: "%02x", $0) }.joined()]
    }
}
