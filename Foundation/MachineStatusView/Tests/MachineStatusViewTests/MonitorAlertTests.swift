//
//  MonitorAlertTests.swift
//  MachineStatusViewTests
//
//  Threshold evaluation and its per-server storage.
//

@testable import MachineStatusView
import MachineStatus
import XCTest

final class MonitorAlertTests: XCTestCase {
    private func makeStatus(cpu: Float, memoryPercent: Double, diskPercent: Float, temperature: Double?) -> ServerStatus {
        let status = ServerStatus()
        status.processor = .init(summary: .init(system: 0, user: cpu, iowait: 0, nice: 0, sum: cpu), cores: [:])
        let total = 1000.0
        let free = total * (1 - memoryPercent / 100)
        status.memory = .init(total: total, free: free, buffers: 0, cached: 0, swapTotal: 0, swapFree: 0)
        status.fileSystem = .init(elements: [.init(mountPoint: "/", size: "100G", used: "40G", free: "60G", percent: diskPercent)])
        status.extended = ServerStatus.ExtendedMetrics(sensors: [], cpuTemperatureCelsius: temperature)
        return status
    }

    func testEvaluateReturnsOneAlertPerCrossedThreshold() {
        let thresholds = MonitorThresholds(cpuPercent: 80, memoryPercent: 70, diskPercent: 90, cpuTemperatureCelsius: 75)
        let alerts = MonitorAlertEvaluator.evaluate(status: makeStatus(cpu: 92, memoryPercent: 75, diskPercent: 50, temperature: 80), thresholds: thresholds)
        XCTAssertEqual(Set(alerts.map(\.metric)), [.cpu, .memory, .temperature])
        XCTAssertEqual(alerts.first(where: { $0.metric == .cpu })?.value ?? 0, 92, accuracy: 0.001)
        XCTAssertFalse(alerts.contains { $0.metric == .disk })
    }

    func testNoAlertsBelowThresholdsOrWhenDisabled() {
        let status = makeStatus(cpu: 10, memoryPercent: 10, diskPercent: 10, temperature: 40)
        XCTAssertTrue(MonitorAlertEvaluator.evaluate(status: status, thresholds: MonitorThresholds(cpuPercent: 80)).isEmpty)
        XCTAssertTrue(MonitorAlertEvaluator.evaluate(status: status, thresholds: MonitorThresholds()).isEmpty)
        XCTAssertFalse(MonitorThresholds().isEnabled)
        XCTAssertTrue(MonitorThresholds(cpuPercent: 1).isEnabled)
    }

    func testTemperatureAlertNeedsAReading() {
        let thresholds = MonitorThresholds(cpuTemperatureCelsius: 50)
        // No extended reading at all: unknown, not a made-up zero.
        let noExtended = makeStatus(cpu: 1, memoryPercent: 1, diskPercent: 1, temperature: nil)
        noExtended.extended = nil
        XCTAssertTrue(MonitorAlertEvaluator.evaluate(status: noExtended, thresholds: thresholds).isEmpty)
    }

    func testThresholdStoreRoundTripsPerMachine() {
        let defaults = UserDefaults(suiteName: "tamio-alerts-\(UUID().uuidString)")!
        let id = UUID()
        XCTAssertEqual(MonitorThresholdStore.load(for: id, defaults: defaults), MonitorThresholds())
        let thresholds = MonitorThresholds(cpuPercent: 85, memoryPercent: 70, diskPercent: 90, cpuTemperatureCelsius: 72)
        MonitorThresholdStore.save(thresholds, for: id, defaults: defaults)
        XCTAssertEqual(MonitorThresholdStore.load(for: id, defaults: defaults), thresholds)
        XCTAssertNotEqual(MonitorThresholdStore.load(for: UUID(), defaults: defaults), thresholds)
    }
}
