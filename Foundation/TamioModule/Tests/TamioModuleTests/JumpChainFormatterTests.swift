//
//  JumpChainFormatterTests.swift
//  TamioModuleTests
//
//  The jump-host chain as shown to the user.
//

import XCTest
@testable import TamioModule

final class JumpChainFormatterTests: XCTestCase {
    private var hop1 = RDMachine(remoteAddress: "10.0.0.1", remotePort: "22", name: "jump-1")
    private var hop2 = RDMachine(remoteAddress: "10.0.0.2", remotePort: "2222", name: "jump-2")
    private var leaf = RDMachine(remoteAddress: "10.0.0.3", remotePort: "22", name: "target")

    private func lookup(_ id: RDMachine.ID) -> RDMachine? {
        [hop1.id: hop1, hop2.id: hop2, leaf.id: leaf][id]
    }

    func testPathListsEveryHopThenTheTarget() {
        hop2.jumpHostIDs = [hop1.id]
        leaf.jumpHostIDs = [hop2.id]
        // The chain starts from this device's name, not a fixed label.
        XCTAssertEqual(JumpChainFormatter.path(for: leaf, lookup: lookup), "\(JumpChainFormatter.localDeviceName) → jump-1 → jump-2 → target")
        XCTAssertEqual(JumpChainFormatter.path(for: leaf, lookup: lookup, localName: "local"), "local → jump-1 → jump-2 → target")
        XCTAssertFalse(JumpChainFormatter.localDeviceName.isEmpty)
        XCTAssertTrue(JumpChainFormatter.hasJumpHosts(leaf))
    }

    func testAServerWithoutJumpHostsIsJustItsName() {
        XCTAssertEqual(JumpChainFormatter.path(for: leaf, lookup: lookup), "target")
        XCTAssertFalse(JumpChainFormatter.hasJumpHosts(leaf))
        let hops = JumpChainFormatter.hops(for: leaf, lookup: lookup)
        XCTAssertEqual(hops?.map(\.name), ["target"])
        XCTAssertEqual(hops?.first?.address, "10.0.0.3:22")
    }

    func testHopsCarryAddressesInConnectionOrder() {
        hop2.jumpHostIDs = [hop1.id]
        leaf.jumpHostIDs = [hop2.id]
        let hops = JumpChainFormatter.hops(for: leaf, lookup: lookup)
        XCTAssertEqual(hops?.map(\.name), ["jump-1", "jump-2", "target"])
        XCTAssertEqual(hops?.map(\.address), ["10.0.0.1:22", "10.0.0.2:2222", "10.0.0.3:22"])
        XCTAssertEqual(hops?.last?.id, leaf.id)
    }

    func testABrokenChainHasNoPath() {
        hop2.jumpHostIDs = [hop1.id]
        leaf.jumpHostIDs = [hop2.id]
        hop1.jumpHostIDs = [hop2.id] // cycle
        XCTAssertNil(JumpChainFormatter.path(for: leaf, lookup: lookup))
        XCTAssertNil(JumpChainFormatter.hops(for: leaf, lookup: lookup))

        hop1.jumpHostIDs = []
        leaf.jumpHostIDs = [UUID()] // a hop that no longer exists
        XCTAssertNil(JumpChainFormatter.path(for: leaf, lookup: lookup))
    }
}
