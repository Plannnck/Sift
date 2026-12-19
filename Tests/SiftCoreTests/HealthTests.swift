import Darwin
import XCTest
@testable import SiftCore

final class HealthTests: XCTestCase {
    func testCPUUsesDeltasAndIncludesNiceTicks() {
        let start = HealthMonitor.Ticks(user: 670, system: 230, idle: 103, nice: 5)
        let end = HealthMonitor.Ticks(user: 678, system: 240, idle: 183, nice: 7)
        XCTAssertEqual(end.usage(since: start), 0.20)
        XCTAssertNil(start.usage(since: start))
    }

    func testTicksWrapIndependently() {
        let start = HealthMonitor.Ticks(user: .max, system: 0, idle: 0, nice: 0)
        let end = HealthMonitor.Ticks(user: 1, system: 0, idle: 2, nice: 0)
        XCTAssertEqual(end.usage(since: start), 0.50)
    }

    func testMemorySkipsFileCacheAndPurgeablePages() {
        var stats = vm_statistics64_data_t()
        stats.internal_page_count = 100
        stats.purgeable_count = 20
        stats.external_page_count = 1_000
        stats.wire_count = 10
        stats.compressor_page_count = 10
        stats.total_uncompressed_pages_in_compressor = 40
        XCTAssertEqual(HealthMonitor.estimatedRAM(stats, pageSize: 16_384, total: 2_000_000), 1_638_400)
        stats.purgeable_count = 110
        XCTAssertEqual(HealthMonitor.estimatedRAM(stats, pageSize: 4_096, total: 2_000_000), 81_920)
    }

    func testUnavailableOrInvalidValuesDoNotTriggerAdvice() {
        let snapshot = HealthSnapshot(
            cpuUsage: nil, memoryUsed: nil, memoryTotal: 0,
            diskAvailable: 8, diskTotal: 0, thermalState: .nominal, uptime: 0
        )
        XCTAssertNil(snapshot.diskUsage)
        XCTAssertNil(snapshot.memoryUsage)
        XCTAssertTrue(snapshot.advice.isEmpty)
    }

    func testUsageAndAdvice() {
        let snapshot = HealthSnapshot(
            cpuUsage: 0.92, memoryUsed: 30, memoryTotal: 32,
            diskAvailable: 1, diskTotal: 20, thermalState: .critical, uptime: 23
        )
        XCTAssertEqual(snapshot.diskUsage, 0.95)
        XCTAssertEqual(snapshot.memoryUsage, 0.9375)
        XCTAssertEqual(snapshot.thermalLabel, "Critical")
        XCTAssertEqual(snapshot.advice.count, 4)
    }
}
