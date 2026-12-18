//
//  PortForwardValidatorTests.swift
//  TamioModuleTests
//
//  Conflicting port-forward rules and a local port that is already bound.
//

import Darwin
import XCTest
@testable import TamioModule

final class PortForwardValidatorTests: XCTestCase {
    private let hostA = UUID()
    private let hostB = UUID()

    private func forward(
        _ orientation: RDPortForward.ForwardOrientation = .listenLocal,
        bind: Int,
        machine: UUID,
        id: UUID = UUID(),
        targetHost: String = "127.0.0.1",
        targetPort: Int = 80
    ) -> RDPortForward {
        RDPortForward(
            id: id,
            forwardOrientation: orientation,
            bindPort: bind,
            targetHost: targetHost,
            targetPort: targetPort,
            usingMachine: machine
        )
    }

    func testDuplicateRuleOnTheSameServerAndPortConflicts() {
        let existing = forward(.listenLocal, bind: 8080, machine: hostA)
        let candidate = forward(.listenLocal, bind: 8080, machine: hostA)
        let conflict = PortForwardValidator.conflict(for: candidate, among: [existing, candidate], probeLocalPort: false)
        XCTAssertEqual(conflict?.kind, .localPortInUse)
        XCTAssertEqual(conflict?.port, 8080)
        XCTAssertEqual(conflict?.other, existing.id)
        XCTAssertNotNil(conflict?.message)
    }

    func testTheCandidateItselfIsNotAConflict() {
        let candidate = forward(.listenLocal, bind: 8080, machine: hostA)
        XCTAssertNil(PortForwardValidator.conflict(for: candidate, among: [candidate], probeLocalPort: false))
    }

    func testRemoteRuleOnTheSameServerAndPortConflicts() {
        let existing = forward(.listenRemote, bind: 9000, machine: hostA)
        let candidate = forward(.listenRemote, bind: 9000, machine: hostA)
        let conflict = PortForwardValidator.conflict(for: candidate, among: [existing, candidate], probeLocalPort: false)
        XCTAssertEqual(conflict?.kind, .remotePortTaken)
        XCTAssertEqual(conflict?.other, existing.id)
    }

    func testADifferentPortOrServerDoesNotConflict() {
        let existing = forward(.listenLocal, bind: 8080, machine: hostA)
        let otherPort = forward(.listenLocal, bind: 8081, machine: hostA)
        let otherHost = forward(.listenLocal, bind: 8080, machine: hostB)
        XCTAssertNil(PortForwardValidator.conflict(for: otherPort, among: [existing, otherPort], probeLocalPort: false))
        XCTAssertNil(PortForwardValidator.conflict(for: otherHost, among: [existing, otherHost], probeLocalPort: false))
    }

    func testTheSameLocalPortOnAnotherServerOnlyConflictsWhileThatForwardRuns() {
        let running = forward(.listenLocal, bind: 8080, machine: hostA)
        let candidate = forward(.listenLocal, bind: 8080, machine: hostB)
        XCTAssertNil(PortForwardValidator.conflict(for: candidate, among: [running, candidate], running: [], probeLocalPort: false))
        let conflict = PortForwardValidator.conflict(for: candidate, among: [running, candidate], running: [running.id], probeLocalPort: false)
        XCTAssertEqual(conflict?.kind, .localPortInUse)
        XCTAssertEqual(conflict?.other, running.id)
    }

    func testALocalListeningPortInUseIsDetected() throws {
        guard let listener = Self.bindListener() else { throw XCTSkip("could not bind a local listener") }
        defer { close(listener.fd) }
        XCTAssertFalse(PortForwardValidator.isLocalPortAvailable(listener.port))
        let candidate = forward(.listenLocal, bind: listener.port, machine: hostA)
        let conflict = PortForwardValidator.conflict(for: candidate, among: [candidate], probeLocalPort: true)
        XCTAssertEqual(conflict?.kind, .localPortInUse)
        XCTAssertNil(conflict?.other)
        // A remote-forward candidate does not bind a local port, so the busy
        // local port is irrelevant to it.
        let remote = forward(.listenRemote, bind: listener.port, machine: hostA)
        XCTAssertNil(PortForwardValidator.conflict(for: remote, among: [remote], probeLocalPort: true))
    }

    func testInvalidPortsAreNeverAvailable() {
        XCTAssertFalse(PortForwardValidator.isLocalPortAvailable(0))
        XCTAssertFalse(PortForwardValidator.isLocalPortAvailable(70000))
    }

    private static func bindListener() -> (fd: Int32, port: Int)? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(fd, 4) == 0 else {
            close(fd)
            return nil
        }
        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let got = withUnsafeMutablePointer(to: &actual) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        guard got == 0 else {
            close(fd)
            return nil
        }
        return (fd, Int(UInt16(bigEndian: actual.sin_port)))
    }
}
