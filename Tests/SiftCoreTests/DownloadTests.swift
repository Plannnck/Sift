import Darwin
import Foundation
import XCTest
@testable import SiftCore

final class DownloadTests: XCTestCase {
    private var root: URL!
    private var scanner: DownloadScanner!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        scanner = DownloadScanner(downloads: root)
        scanner.clamScan = { _ in ClamResult(ran: false, note: "Disabled in test.") }
    }

    override func tearDownWithError() throws {
        if let root { try FileManager.default.removeItem(at: root) }
    }

    @discardableResult
    private func write(_ name: String, _ value: String = "sample") throws -> URL {
        let url = root.appendingPathComponent(name)
        try Data(value.utf8).write(to: url)
        return url
    }

    func testReviewWarningsAreNotMalwareDetections() throws {
        try write("photo.JPG")
        try write("photo-👩‍💻.jpg")
        try write("invoice.pdf.CoMmAnD")
        try write("tool.sh")
        try write("image.dmg")
        try write("source\u{202e}gpj.bin")
        try write("name\nwith breaks.txt")
        try write("ongoing.crdownload")
        try write("unrelated.zip")
        let report = try scanner.scan()
        XCTAssertEqual(report.inspected, 8)
        XCTAssertEqual(report.skipped, 1)
        XCTAssertEqual(report.items.count, 5)
        XCTAssertTrue(report.items.allSatisfy { !$0.detected })
        XCTAssertTrue(report.items.contains { $0.reason.contains("Double extension") })
        XCTAssertFalse(report.items.contains { $0.displayName.contains("\u{202e}") || $0.displayName.contains("\n") })
        for item in report.items { XCTAssertTrue(try scanner.revalidate(item)) }
    }

    func testSkipsLinksFoldersAndSpecialFiles() throws {
        let regular = try write("file.txt")
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("fake.app"),
                                                   withDestinationURL: regular)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("folder"), withIntermediateDirectories: false)
        try write("folder/hidden.command")
        XCTAssertEqual(mkfifo(root.appendingPathComponent("pipe.sh").path, 0o600), 0)
        let report = try scanner.scan()
        XCTAssertEqual(report.inspected, 1)
        XCTAssertEqual(report.skipped, 3)
        XCTAssertTrue(report.items.isEmpty)
        let alias = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: root)
        XCTAssertThrowsError(try DownloadScanner(downloads: alias).scan())
    }

    func testRejectsReplacementsAndItemsWithoutScanIdentity() throws {
        let url = try write("test.command")
        let original = try XCTUnwrap(scanner.scan().items.first)
        XCTAssertTrue(try scanner.revalidate(original))
        let constructed = DownloadItem(url: url, bytes: original.bytes, reason: "Test")
        XCTAssertFalse(try scanner.revalidate(constructed))
        try Data("sample".utf8).write(to: url, options: .atomic)
        XCTAssertFalse(try scanner.revalidate(original))
        let replaced = try XCTUnwrap(scanner.scan().items.first)
        try FileManager.default.removeItem(at: url)
        XCTAssertFalse(try scanner.revalidate(replaced))
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: root)
        XCTAssertFalse(try scanner.revalidate(replaced))
    }

    func testChangedBundleContentsPreventTrash() throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("test.app/Contents"),
                                                withIntermediateDirectories: true)
        try write("test.app/Contents/data")
        let item = try XCTUnwrap(scanner.scan().items.first)
        XCTAssertFalse(item.detected)
        XCTAssertEqual(item.bytes, 6)
        XCTAssertTrue(try scanner.revalidate(item))
        try write("test.app/Contents/data", "replacement")
        XCTAssertFalse(try scanner.revalidate(item))
    }

    func testSeparateLocalAndClamAVDetections() throws {
        try write("matched.pdf")
        try write("flagged.txt")
        try write("review.command")
        scanner.fingerprint = { url in url.lastPathComponent == "matched.pdf" ? "Test family" : nil }
        scanner.clamScan = { files in
            let url = try XCTUnwrap(files.first { $0.lastPathComponent == "flagged.txt" })
            return ClamResult(ran: true, note: "Fixture.", hits: [url: "Test.Signature"])
        }
        let report = try scanner.scan()
        XCTAssertEqual(report.items.map(\.detected), [true, true, false])
        XCTAssertTrue(report.items.contains { $0.reason.contains("Test family") })
        XCTAssertTrue(report.items.contains { $0.reason.contains("Test.Signature") })
        XCTAssertTrue(report.engine.contains("ClamAV"))
    }

    func testAppBinaryMatchSelectsOnlyTheWholeBundle() throws {
        let app = root.appendingPathComponent("Example.app", isDirectory: true)
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/MacOS"),
                                                withIntermediateDirectories: true)
        let binary = try write("Example.app/Contents/MacOS/Example")
        try write("Example.app/Contents/resource")
        try FileManager.default.createSymbolicLink(at: app.appendingPathComponent("Contents/MacOS/alias"),
                                                   withDestinationURL: binary)
        scanner.fingerprint = { url in
            XCTAssertEqual(url.path, binary.path)
            return "Sample"
        }
        scanner.clamScan = { urls in
            XCTAssertEqual(urls.map(\.path), [binary.path])
            return ClamResult(ran: false, note: "Fixture")
        }
        let result = try scanner.scan()
        XCTAssertEqual(result.items.count, 1)
        let item = try XCTUnwrap(result.items.first)
        XCTAssertTrue(item.detected)
        XCTAssertEqual(item.url.path, app.path)
        XCTAssertTrue(try scanner.revalidate(item))
        try Data("different".utf8).write(to: binary)
        XCTAssertFalse(try scanner.revalidate(item))
    }

    func testClamOutputRequiresExactFileAndResult() {
        let test = root.appendingPathComponent("filename: with spaces.pdf")
        let other = root.appendingPathComponent("unrelated.zip")
        let text = """
        \(test.path): Sample.Signature FOUND
        \(other.path): OK
        \(other.path).tmp: Another.Signature FOUND
        /unlisted/file: Other.Signature FOUND
        """
        let result = ClamResult.parse(text, files: [test, other])
        XCTAssertEqual(result.hits, [test: "Sample.Signature"])
        XCTAssertTrue(result.ran)
    }

    func testScanCancellationIsPropagated() throws {
        try write("example.bin")
        scanner.fingerprint = { _ in throw CancellationError() }
        XCTAssertThrowsError(try scanner.scan()) { XCTAssertTrue($0 is CancellationError) }
    }

    func testFingerprintAndClamCoverageLimits() throws {
        try write("check.txt")
        try write("skip\nlist.txt")
        let big = try FileHandle(forWritingTo: write("large.dat"))
        try big.truncate(atOffset: 129 << 20)
        try big.close()
        scanner.fingerprint = { url in
            XCTAssertNotEqual(url.lastPathComponent, "large.dat")
            return nil
        }
        scanner.clamScan = { files in
            XCTAssertEqual(files.map(\.lastPathComponent), ["check.txt"])
            return ClamResult(ran: false, note: "Disabled in test.")
        }
        let report = try scanner.scan()
        XCTAssertTrue(report.note.contains("2 of 3 files"))
        XCTAssertTrue(report.items.allSatisfy { !$0.detected })
    }

    func testLargeDownloadsAreMetadataOnlyAndRevalidated() throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("ignored.app"),
                                                withIntermediateDirectories: false)
        for (name, size) in [("large.zip", 130_000_000), ("cutoff.mp4", 100_000_000),
                             ("small.mov", 99_999_999), ("incomplete.crdownload", 140_000_000),
                             ("ignored.app/child", 150_000_000)] {
            let file = try FileHandle(forWritingTo: write(name))
            try file.truncate(atOffset: UInt64(size))
            try file.close()
        }
        scanner.fingerprint = { _ in XCTFail("No content reads expected"); return nil }
        scanner.clamScan = { _ in XCTFail("ClamAV should stay idle"); throw CancellationError() }
        let report = try scanner.largeFiles()
        XCTAssertEqual(report.items.map(\.displayName), ["large.zip", "cutoff.mp4"])
        XCTAssertEqual(report.items.map(\.bytes), [130_000_000, 100_000_000])
        let item = try XCTUnwrap(report.items.first)
        XCTAssertTrue(try scanner.revalidate(item))
        try write("large.zip")
        XCTAssertFalse(try scanner.revalidate(item))
    }
}
