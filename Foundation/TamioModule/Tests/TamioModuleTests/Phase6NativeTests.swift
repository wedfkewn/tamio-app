//
//  Phase6NativeTests.swift
//  TamioModuleTests
//
//  Phase 6: regression coverage for the phase-5 P2 fixes that live in the
//  shared layer (the latency monitor task token) plus the Apple-native
//  building blocks kept pure in TamioNative (widget snapshot, deep links,
//  Spotlight records, activity state mapping).
//

import XCTest
@testable import TamioModule

@MainActor
final class Phase6NativeTests: XCTestCase {
    /// A stop → start replaces the monitoring slot's token; the old task's
    /// late cleanup must not clear the new run's bookkeeping (P2-1).
    func testStaleLatencyTaskDoesNotClearNewRun() {
        let center = LatencyMonitorCenter()
        let id = UUID()

        center.start(machineID: id, host: "127.0.0.1", port: 1, interval: 60)
        let first = center.tokens[id]
        XCTAssertNotNil(first)
        XCTAssertTrue(center.isRunning(id))

        center.stop(machineID: id)
        XCTAssertFalse(center.isRunning(id))
        XCTAssertNil(center.tokens[id])

        center.start(machineID: id, host: "127.0.0.1", port: 1, interval: 60)
        let second = center.tokens[id]
        XCTAssertNotNil(second)
        XCTAssertNotEqual(first, second)

        center.taskDidEnd(machineID: id, token: first!)
        XCTAssertTrue(center.isRunning(id), "a stale task must not clear the new run")
        XCTAssertEqual(center.tokens[id], second)

        center.taskDidEnd(machineID: id, token: second!)
        XCTAssertFalse(center.isRunning(id))
        XCTAssertNil(center.tokens[id])
    }

    func testLatencyMonitorRejectsInvalidTargets() {
        let center = LatencyMonitorCenter()
        let id = UUID()
        center.start(machineID: id, host: "", port: 22)
        XCTAssertFalse(center.isRunning(id))
        center.start(machineID: id, host: "127.0.0.1", port: 0)
        XCTAssertFalse(center.isRunning(id))
        center.start(machineID: id, host: "127.0.0.1", port: 70000)
        XCTAssertFalse(center.isRunning(id))
        XCTAssertNil(center.tokens[id])
    }

    func testTargetDescriptionBracketsIPv6() {
        XCTAssertEqual(SSHConnectionDiagnostics.targetDescription(host: "2001:db8::1", port: 22), "[2001:db8::1]:22")
        XCTAssertEqual(SSHConnectionDiagnostics.targetDescription(host: "[2001:db8::1]", port: 2222), "[2001:db8::1]:2222")
        XCTAssertEqual(SSHConnectionDiagnostics.targetDescription(host: " example.com ", port: 22), "example.com:22")
    }
}
