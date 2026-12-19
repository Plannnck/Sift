import XCTest
@testable import SiftCore

final class StorageTests: XCTestCase {
    private let files = FileManager.default
    private var home: URL!
    private var scanner: StorageScanner { StorageScanner(home: home) }

    override func setUpWithError() throws {
        home = URL(filePath: "/private/tmp", directoryHint: .isDirectory)
            .appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: home, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        if let home { try files.removeItem(at: home) }
    }

    @discardableResult
    private func write(_ path: String, old: Bool = false, size: Int = 4096) throws -> URL {
        let url = home.appending(path: path)
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 88, count: size).write(to: url)
        if old {
            try files.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -31 * 86400)], ofItemAtPath: url.path)
        }
        return url
    }

    func testBrowserProfilesAndOfflineDataStayOutsideThePlan() throws {
        let paths = [
            "Library/Caches/Google/Chrome/Default/Cache",
            "Library/Caches/Google/Chrome/Profile 2/Media Cache",
            "Library/Caches/Microsoft Edge/Profile 1/Cache",
            "Library/Caches/BraveSoftware/Brave-Browser/Default/Cache",
            "Library/Caches/Chromium/Guest Profile/Cache",
            "Library/Caches/Firefox/Profiles/abc123.default-release/cache2",
            "Library/Containers/com.apple.Safari/Data/Library/Caches/com.apple.Safari/WebKitCache/Version 17"
        ]
        for path in paths { try write(path + "/nested/content") }
        for path in [
            "Library/Application Support/Google/Chrome/Default/Cache/data",
            "Library/Caches/Google/Chrome/Default/Service Worker/CacheStorage/offline",
            "Library/Caches/Google/Chrome/Default/Cookies",
            "Library/Caches/Google/Chrome/Personal/Cache/document",
            "Library/Caches/Firefox/Profiles/abc123.default-release/places.sqlite",
            "Library/Caches/com.apple.Safari/WebKitCache/OfflineWebApplicationCache/files",
            "Library/Logs/App/old.log"
        ] { try write(path, old: true) }

        let report = try scanner.scan(includingStorage: false)
        XCTAssertTrue(report.warnings.isEmpty, report.warnings.description)
        XCTAssertEqual(report.groups.count, 6)
        XCTAssertTrue(report.groups.allSatisfy { $0.kind == .browser && $0.bundleIDs.count == 1 })
        let items = report.groups.flatMap(\.items)
        XCTAssertEqual(Set(items.map(\.id)), Set(paths.map { home.appending(path: $0).path }))
        for item in items {
            XCTAssertEqual(item.fileCount, 1)
            XCTAssertTrue(try scanner.revalidate(item))
        }
        let storage = try scanner.scan(includingBrowsers: false)
        XCTAssertEqual(storage.groups.map(\.kind), [.logs])
    }

    func testStorageUsesAllowlistAndAgeCutoff() throws {
        let brew = "Library/Caches/Homebrew/downloads/" + String(repeating: "a", count: 64) + "--"
        let cache = "Library/Caches/com.example.MyApp/fsCachedData/"
        let expected = try [
            write("Library/Logs/Application/2024.log", old: true),
            write("Library/Logs/App.log.gz", old: true),
            write("Library/Logs/DiagnosticReports/app.ips", old: true),
            write(brew + "sample.tar.gz", old: true),
            write("Library/Caches/pip/wheels/01/02/03/abc/package.whl", old: true),
            write(cache + UUID().uuidString, old: true)
        ]
        try write("Library/Logs/now.log")
        try write("Library/Logs/old.txt", old: true)
        try write("Library/Logs/Bundle.app/Contents/old.log", old: true)
        try write("Library/Caches/com.example.App.plist", old: true)
        try write("Library/Caches/com.example.MyApp/Archive.db", old: true)
        try write("Library/Caches/custom/app.cache", old: true)
        try write("Library/Caches/pip/wheels/package.whl")
        try write(cache + "unknown", old: true)
        try write(brew + "current.tar.gz.incomplete", old: true)
        let report = try scanner.scan()
        XCTAssertTrue(report.warnings.isEmpty, report.warnings.description)
        let items = report.groups.flatMap(\.items)
        XCTAssertEqual(Set(items.map(\.id)), Set(expected.map(\.path)))
        XCTAssertEqual(report.groups.first { $0.kind == .logs }?.fileCount, 3)
        XCTAssertEqual(report.groups.first { $0.name == "com.example.MyApp" }?.bundleIDs, ["com.example.MyApp"])
        for item in items { XCTAssertTrue(try scanner.revalidate(item)) }
        try write("Library/Logs/Application/2024.log", size: 8000)
        let changed = try XCTUnwrap(items.first { $0.url == expected[0] })
        XCTAssertFalse(try scanner.revalidate(changed))
    }

    func testChangedDescendantsCrossHomeAndSymlinkSwapsInvalidatePlan() throws {
        let path = "Library/Caches/Google/Chrome/Default/Cache/Cache_Data/entry"
        let cache = try write(path)
        let logs = try write("Library/Logs/old.log", old: true)
        let plan = try scanner.scan()
        let directory = try XCTUnwrap(plan.groups.first { $0.kind == .browser }?.items.first)
        let file = try XCTUnwrap(plan.groups.first { $0.kind == .logs }?.items.first)
        XCTAssertFalse(try StorageScanner(home: home.appending(path: "Library")).revalidate(file))
        try Data(repeating: 42, count: 4096).write(to: cache)
        XCTAssertFalse(try scanner.revalidate(directory))

        let moved = home.appending(path: "Elsewhere")
        try files.moveItem(at: logs.deletingLastPathComponent(), to: moved)
        try files.createSymbolicLink(at: logs.deletingLastPathComponent(), withDestinationURL: moved)
        XCTAssertFalse(try scanner.revalidate(file))
        let next = try scanner.scan(includingBrowsers: false)
        XCTAssertTrue(next.groups.isEmpty)
        XCTAssertFalse(next.warnings.isEmpty)
    }

    func testSkipLinksAndReadOnlyFilesWithoutSuppressingOtherResults() throws {
        let outside = try write("Documents/personal.log", old: true)
        let locked = try write("Library/Logs/readonly.log", old: true)
        try files.setAttributes([.posixPermissions: 0o444], ofItemAtPath: locked.path)
        let safe = try write("Library/Logs/ordinary.log", old: true)
        try files.linkItem(at: outside, to: home.appending(path: "Library/Logs/alias.log"))
        let cache = try write("Library/Caches/Google/Chrome/Default/Cache/entry")
        try files.createSymbolicLink(at: cache.deletingLastPathComponent().appending(path: "link"),
                                     withDestinationURL: outside)
        let report = try scanner.scan()
        XCTAssertEqual(report.groups.flatMap(\.items).map(\.id), [safe.path])
        XCTAssertFalse(report.warnings.isEmpty)
    }

    func testWebKitInternalHardLinksCountOnce() throws {
        let base = "Library/Caches/com.apple.Safari/WebKitCache/Version 17/"
        let blob = try write(base + "Blobs/key")
        try files.linkItem(at: blob, to: home.appending(path: base + "record"))
        let item = try XCTUnwrap(scanner.scan().groups.first?.items.first)
        XCTAssertEqual(item.fileCount, 1)
        XCTAssertTrue(try scanner.revalidate(item))
        try files.linkItem(at: blob, to: home.appending(path: "external"))
        XCTAssertFalse(try scanner.revalidate(item))
        XCTAssertTrue(try scanner.scan().groups.isEmpty)
    }

    func testStaleFilesAreBatchedLargestFirst() throws {
        for i in 0..<201 { try write("Library/Logs/\(i).log", old: true) }
        let largest = try write("Library/Logs/largest.log", old: true, size: 65536)
        let report = try scanner.scan()
        XCTAssertEqual(report.groups.first?.items.first?.url, largest)
        XCTAssertEqual(report.groups.first?.fileCount, 100)
        XCTAssertEqual(report.warnings.count, 1)
    }

    func testCancelledScanDoesNotReturnPartialReport() async throws {
        let scanner = scanner
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try scanner.scan()
        }
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError { }
    }
}
