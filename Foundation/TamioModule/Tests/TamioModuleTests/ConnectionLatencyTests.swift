//
//  ConnectionLatencyTests.swift
//  TamioModuleTests
//
//  TCPLatencyProbe against a local listener, and the per-server sample store.
//

import Darwin
import XCTest
@testable import TamioModule

final class TCPLatencyProbeTests: XCTestCase {
    func testMeasureReturnsMillisecondsForAListeningPort() throws {
        guard let listener = Self.makeListener() else { throw XCTSkip("could not bind a local listener") }
        defer { close(listener.fd) }
        let milliseconds = TCPLatencyProbe.measure(host: "127.0.0.1", port: listener.port, timeout: 2)
        let value = try XCTUnwrap(milliseconds, "a listening local port must be reachable")
        XCTAssertGreaterThanOrEqual(value, 0)
        XCTAssertLessThan(value, 2000)
    }

    func testMeasureReturnsNilWhenNothingListens() throws {
        guard let listener = Self.makeListener() else { throw XCTSkip("could not bind a local listener") }
        let port = listener.port
        close(listener.fd)
        XCTAssertNil(TCPLatencyProbe.measure(host: "127.0.0.1", port: port, timeout: 1))
    }

    func testMeasureRejectsNonsenseInput() {
        XCTAssertNil(TCPLatencyProbe.measure(host: "", port: 22))
        XCTAssertNil(TCPLatencyProbe.measure(host: "127.0.0.1", port: 0))
        XCTAssertNil(TCPLatencyProbe.measure(host: "127.0.0.1", port: 70000))
    }

    private static func makeListener() -> (fd: Int32, port: Int)? {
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
        guard bound == 0, listen(fd, 8) == 0 else {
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

@MainActor
final class ConnectionLatencyStoreTests: XCTestCase {
    func testLatestAndAveragePerMachine() {
        let store = ConnectionLatencyStore.shared
        let machine = UUID()
        store.clear(for: machine)
        defer { store.clear(for: machine) }

        XCTAssertNil(store.latest(for: machine))
        store.record(machine: machine, milliseconds: 40, kind: .tcp)
        store.record(machine: machine, milliseconds: 60, kind: .sshHandshake)
        store.record(machine: machine, milliseconds: 100, kind: .sshHandshake)

        XCTAssertEqual(store.latest(for: machine)?.milliseconds, 100)
        XCTAssertEqual(store.latest(for: machine, kind: .tcp)?.milliseconds, 40)
        XCTAssertEqual(store.average(for: machine, kind: .sshHandshake, last: 2) ?? 0, 80, accuracy: 0.0001)
        XCTAssertEqual(store.average(for: machine, kind: .tcp) ?? 0, 40, accuracy: 0.0001)
    }

    func testSamplesAreCappedPerMachine() {
        let store = ConnectionLatencyStore.shared
        let machine = UUID()
        store.clear(for: machine)
        defer { store.clear(for: machine) }
        for index in 0 ..< (store.capacity + 5) {
            store.record(machine: machine, milliseconds: Double(index), kind: .tcp)
        }
        XCTAssertEqual(store.samples[machine]?.count, store.capacity)
        XCTAssertEqual(store.latest(for: machine)?.milliseconds, Double(store.capacity + 4))
        XCTAssertEqual(store.samples[machine]?.first?.milliseconds, 5)
    }

    func testInvalidValuesAreIgnored() {
        let store = ConnectionLatencyStore.shared
        let machine = UUID()
        store.clear(for: machine)
        defer { store.clear(for: machine) }
        store.record(machine: machine, milliseconds: -1, kind: .tcp)
        store.record(machine: machine, milliseconds: .nan, kind: .tcp)
        store.record(machine: machine, milliseconds: .infinity, kind: .tcp)
        XCTAssertNil(store.latest(for: machine))
    }
}
