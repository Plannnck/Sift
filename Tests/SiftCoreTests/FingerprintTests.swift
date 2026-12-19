import XCTest
@testable import SiftCore

final class FingerprintTests: XCTestCase {
    func testExactMatchesOnly() throws {
        let temp = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: temp) }
        let file = temp.appendingPathComponent("fixture")
        let alias = temp.appendingPathComponent("alias")
        let table = Fingerprints(table: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad\tFixture")
        try Data("abc".utf8).write(to: file)
        XCTAssertEqual(try table.match(file), "Fixture")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: file)
        XCTAssertThrowsError(try table.match(alias))
        XCTAssertThrowsError(try table.match(temp))
        try Data("abcd".utf8).write(to: file)
        XCTAssertNil(try table.match(file))
        XCTAssertGreaterThan(Fingerprints.bundled.count, 250)
        XCTAssertNil(try Fingerprints.bundled.match(file))
    }
}
