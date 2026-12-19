import XCTest
@testable import SiftCore

final class TrashTests: XCTestCase {
    func testFileChangingDuringAppCheckIsSkipped() async throws {
        let fm = FileManager.default
        let base = URL(filePath: "/private/tmp").appending(path: UUID().uuidString)
        try fm.createDirectory(at: base, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: base) }
        let file = base.appending(path: "test.command")
        try Data("before".utf8).write(to: file)
        var scanner = DownloadScanner(downloads: base)
        scanner.clamScan = { _ in ClamResult(ran: false, note: "Fixture") }
        let item = try XCTUnwrap(scanner.scan().items.first)
        let service = TrashService(storage: StorageScanner(home: base), downloads: scanner) { url in
            XCTFail("Changed files must be skipped")
            return url
        }
        let receipt = await service.perform([.download(item)]) { _ in
            do { try Data("after".utf8).write(to: file, options: .atomic) }
            catch { XCTFail("Fixture update failed") }
            return false
        }
        XCTAssertTrue(receipt.moved.isEmpty)
        XCTAssertEqual(receipt.skipped.count, 1)
    }

    func testOnlyConfirmedUnchangedAndUnusedItemsMoveOnce() async throws {
        let fm = FileManager.default
        let base = URL(filePath: "/private/tmp", directoryHint: .isDirectory).appending(path: UUID().uuidString)
        let cache = base.appending(path: "Library/Caches/Google/Chrome/Default/Cache")
        let downloads = base.appending(path: "Downloads")
        let trash = base.appending(path: "MockTrash")
        defer { try? fm.removeItem(at: base) }
        for dir in [downloads, cache, trash] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        try Data(repeating: 1, count: 8192).write(to: cache.appending(path: "cache-blob"))
        for name in ["one", "two", "three"] {
            try Data("test".utf8).write(to: downloads.appending(path: name + ".command"))
        }
        let scanner = StorageScanner(home: base)
        var review = DownloadScanner(downloads: downloads)
        review.clamScan = { _ in ClamResult(ran: false, note: "Fixture") }
        let group = try XCTUnwrap(scanner.scan().groups.first)
        let browser = Candidate.storage(group, try XCTUnwrap(group.items.first))
        let files = try review.scan().items
        let one = Candidate.download(try XCTUnwrap(files.first { $0.displayName == "one.command" }))
        let two = Candidate.download(try XCTUnwrap(files.first { $0.displayName == "two.command" }))
        try Data("updated".utf8).write(to: two.url)
        let service = TrashService(storage: scanner, downloads: review) { url in
            let dest = trash.appending(path: url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: dest)
            return dest
        }
        let receipt = await service.perform([one, one, two, browser]) { $0.owners.contains("com.google.Chrome") }
        XCTAssertEqual(receipt.moved.count, 1)
        XCTAssertEqual(receipt.bytes, one.bytes)
        XCTAssertEqual(receipt.skipped.count, 2)
        XCTAssertTrue(fm.fileExists(atPath: cache.path))
        XCTAssertTrue(fm.fileExists(atPath: two.url.path))
        XCTAssertTrue(fm.fileExists(atPath: downloads.appending(path: "three.command").path))
        XCTAssertFalse(fm.fileExists(atPath: one.url.path))
        let second = await service.perform([browser]) { _ in false }
        XCTAssertEqual(second.moved.count, 1)
        XCTAssertEqual(second.bytes, browser.bytes)
        XCTAssertFalse(fm.fileExists(atPath: cache.path))
    }
}
