//
//  MonitorHistoryStoreTests.swift
//  MachineStatusViewTests
//
//  The persisted monitor trend: optional temperature series, the on-disk
//  round trip, the age / capacity limits, and the sampling cadence.
//

@testable import MachineStatusView
import MachineStatus
import XCTest

final class MonitorHistoryStoreTests: XCTestCase {
    private func makeStatus(cpu: Float = 25, memoryPercent: Double = 50, diskPercent: Float = 40,
                            temperature: Double? = nil) -> ServerStatus {
        let status = ServerStatus()
        status.processor = .init(summary: .init(system: 0, user: cpu, iowait: 0, nice: 0, sum: cpu), cores: [:])
        let total = 1000.0
        let free = total * (1 - memoryPercent / 100)
        status.memory = .init(total: total, free: free, buffers: 0, cached: 0, swapTotal: 0, swapFree: 0)
        status.fileSystem = .init(elements: [.init(mountPoint: "/", size: "100G", used: "40G", free: "60G", percent: diskPercent)])
        status.system = .init(release: "Ubuntu 24.04", uptimeInSec: 100, hostname: "host", runningProcs: 1, totalProcs: 50, load1: 0.1, load5: 0.1, load15: 0.1)
        status.extended = ServerStatus.ExtendedMetrics(cpuTemperatureCelsius: temperature, cpuFrequencyMHz: 3200)
        return status
    }

    func testRecordKeepsTheTemperatureSeriesAligned() {
        var history = MonitorHistory()
        history.record(makeStatus(temperature: 52), at: Date(timeIntervalSince1970: 100))
        history.record(makeStatus(temperature: nil), at: Date(timeIntervalSince1970: 103))
        history.record(makeStatus(temperature: 55), at: Date(timeIntervalSince1970: 106))
        XCTAssertEqual(history.timestamps.count, 3)
        XCTAssertEqual(history.cpuTemperature, [52, nil, 55])
        XCTAssertEqual(history.cpuFrequencyMHz, [3200, 3200, 3200])
        XCTAssertEqual(history.cpu.count, 3)
    }

    func testHistoryIsCappedAtItsCapacity() {
        var history = MonitorHistory()
        for i in 0 ..< (MonitorHistory.capacity + 25) {
            history.record(makeStatus(), at: Date(timeIntervalSince1970: Double(i)))
        }
        XCTAssertEqual(history.timestamps.count, MonitorHistory.capacity)
        XCTAssertEqual(history.cpu.count, MonitorHistory.capacity)
        XCTAssertEqual(history.cpuTemperature.count, MonitorHistory.capacity)
        // The oldest points are the ones dropped.
        XCTAssertEqual(history.timestamps.first, Date(timeIntervalSince1970: 25))
    }

    func testPruneDropsOldPointsAndKeepsSeriesInStep() {
        var history = MonitorHistory()
        for i in 0 ..< 10 {
            history.record(makeStatus(temperature: Double(i)), at: Date(timeIntervalSince1970: Double(i) * 60))
        }
        history.prune(olderThan: Date(timeIntervalSince1970: 300))
        XCTAssertEqual(history.timestamps.count, 5)
        XCTAssertEqual(history.cpuTemperature.first ?? nil, 5)
        XCTAssertEqual(history.cpu.count, 5)
        history.prune(olderThan: .distantPast, capacity: 2)
        XCTAssertEqual(history.timestamps.count, 2)
        XCTAssertEqual(history.cpuTemperature.last ?? nil, 9)
    }

    func testStoreRoundTripsThroughDisk() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("tamio-history-\(UUID().uuidString)")
        let store = MonitorHistoryStore(directory: directory)
        let id = UUID()
        var history = MonitorHistory()
        let now = Date()
        for i in 0 ..< 5 {
            history.record(makeStatus(temperature: 50 + Double(i)), at: now.addingTimeInterval(Double(i - 4) * 3))
        }
        store.save(history, for: id)
        store.flush()

        let loaded = MonitorHistoryStore(directory: directory).load(for: id)
        XCTAssertEqual(loaded.timestamps, history.timestamps)
        XCTAssertEqual(loaded.cpu, history.cpu)
        XCTAssertEqual(loaded.cpuTemperature, history.cpuTemperature)

        // Another machine has no file: an empty history, not an error.
        XCTAssertTrue(MonitorHistoryStore(directory: directory).load(for: UUID()).timestamps.isEmpty)
        try? FileManager.default.removeItem(at: directory)
    }

    func testStoreDropsRecordsOlderThanRetention() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("tamio-history-\(UUID().uuidString)")
        let store = MonitorHistoryStore(directory: directory)
        let id = UUID()
        var history = MonitorHistory()
        let old = Date().addingTimeInterval(-MonitorHistory.retention - 100)
        history.record(makeStatus(), at: old)
        history.record(makeStatus(), at: Date())
        store.save(history, for: id)
        store.flush()
        let loaded = MonitorHistoryStore(directory: directory).load(for: id)
        XCTAssertEqual(loaded.timestamps.count, 1)
        try? FileManager.default.removeItem(at: directory)
    }

    func testDecodingAFileFromAnOlderBuildKeepsWhatItHas() throws {
        let json = #"{"timestamps":[100],"cpu":[12.5],"memory":[50]}"#
        let history = try JSONDecoder().decode(MonitorHistory.self, from: Data(json.utf8))
        XCTAssertEqual(history.timestamps.count, 1)
        XCTAssertEqual(history.cpu.first, 12.5)
        XCTAssertTrue(history.cpuTemperature.isEmpty)
    }

    func testCadenceClampsAndSpacing() {
        XCTAssertEqual(MonitorCadence.clampedExtended(1), 5)
        XCTAssertEqual(MonitorCadence.clampedExtended(99999), 3600)
        XCTAssertEqual(MonitorCadence.clampedSmart(1), 30)
        XCTAssertEqual(MonitorCadence.clampedSmart(999999), 86400)
        let now = Date(timeIntervalSince1970: 1000)
        XCTAssertTrue(MonitorCadence.isDue(last: nil, now: now, interval: 30))
        XCTAssertTrue(MonitorCadence.isDue(last: now.addingTimeInterval(-31), now: now, interval: 30))
        XCTAssertFalse(MonitorCadence.isDue(last: now.addingTimeInterval(-29), now: now, interval: 30))
        let defaults = UserDefaults(suiteName: "tamio-cadence-\(UUID().uuidString)")!
        XCTAssertEqual(MonitorCadence.extendedInterval(defaults: defaults), 30)
        XCTAssertEqual(MonitorCadence.smartInterval(defaults: defaults), 300)
        MonitorCadence.setExtendedInterval(0, defaults: defaults)
        XCTAssertEqual(MonitorCadence.extendedInterval(defaults: defaults), 5)
        MonitorCadence.setSmartInterval(600, defaults: defaults)
        XCTAssertEqual(MonitorCadence.smartInterval(defaults: defaults), 600)
        // A slow probe that came back empty backs off: 5 s, 10 s, … up to its interval.
        XCTAssertEqual(MonitorCadence.retryDelay(failures: 1, interval: 30), 5)
        XCTAssertEqual(MonitorCadence.retryDelay(failures: 2, interval: 30), 10)
        XCTAssertEqual(MonitorCadence.retryDelay(failures: 9, interval: 30), 30)
        XCTAssertEqual(MonitorCadence.retryDelay(failures: 1, interval: 300), 5)
        XCTAssertEqual(MonitorCadence.retryDelay(failures: 100, interval: 300), 60)
    }
}
