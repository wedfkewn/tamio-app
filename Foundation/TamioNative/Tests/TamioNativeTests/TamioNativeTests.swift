//
//  TamioNativeTests.swift
//  TamioNativeTests
//
//  Pure tests for the Apple-native building blocks: deep links the widgets
//  and intents emit, the redacted widget snapshot (serialisation + store),
//  the Spotlight host record and the Live Activity state mapping.
//

import Foundation
import XCTest
@testable import TamioNative

final class TamioDeepLinkTests: XCTestCase {
    func testRoundTripEveryRoute() throws {
        let id = UUID()
        let links: [TamioDeepLink] = [
            .serverDetail(id),
            .serverTerminal(id),
            .serverFiles(id, path: "/var/log"),
            .serverFiles(id, path: nil),
            .terminalSession(id),
            .assistantConversation(id),
        ]
        for link in links {
            let url = try XCTUnwrap(link.url)
            XCTAssertEqual(TamioDeepLink(url: url), link, "round trip failed for \(url)")
        }
    }

    func testURLShapes() throws {
        let id = UUID()
        XCTAssertEqual(TamioDeepLink.serverDetail(id).url?.absoluteString,
                       "tamio://server/\(id.uuidString)/detail")
        XCTAssertEqual(TamioDeepLink.serverTerminal(id).url?.absoluteString,
                       "tamio://server/\(id.uuidString)")
        XCTAssertEqual(TamioDeepLink.terminalSession(id).url?.absoluteString,
                       "tamio://session/\(id.uuidString)")
        XCTAssertEqual(TamioDeepLink.assistantConversation(id).url?.absoluteString,
                       "tamio://assistant/\(id.uuidString)")
    }

    func testFilesLinkCarriesPath() throws {
        let id = UUID()
        let url = try XCTUnwrap(URL(string: "tamio://server/\(id.uuidString)/files?path=%2Fetc%2Fnginx"))
        guard case let .serverFiles(parsedID, path) = try XCTUnwrap(TamioDeepLink(url: url)) else {
            return XCTFail("expected a files link")
        }
        XCTAssertEqual(parsedID, id)
        XCTAssertEqual(path, "/etc/nginx")
    }

    func testRejectsUnknownOrMalformedLinks() {
        XCTAssertNil(TamioDeepLink(url: URL(string: "https://server/\(UUID().uuidString)/detail")!))
        XCTAssertNil(TamioDeepLink(url: URL(string: "tamio://server/not-a-uuid/detail")!))
        XCTAssertNil(TamioDeepLink(url: URL(string: "tamio://unknown/\(UUID().uuidString)")!))
        XCTAssertNil(TamioDeepLink(url: URL(string: "tamio://server/\(UUID().uuidString)/bogus")!))
        XCTAssertNil(TamioDeepLink(url: URL(string: "tamio://")!))
    }
}

final class TamioWidgetSnapshotTests: XCTestCase {
    private func sample(now: Date = Date(timeIntervalSince1970: 1_700_000_000)) -> TamioWidgetSnapshot {
        let a = UUID(), b = UUID(), c = UUID()
        return TamioWidgetSnapshot(
            generatedAt: now,
            servers: [
                TamioWidgetServer(id: a, name: "zeta", address: "10.0.0.2:22", isOnline: true,
                                  cpuPercent: 12, memoryPercent: 40, diskPercent: 71, lastUpdated: now),
                TamioWidgetServer(id: b, name: "alpha", address: "alpha.example.com:2222", isOnline: false),
                TamioWidgetServer(id: c, name: "beta", address: "100.64.0.7:22", isOnline: true,
                                  cpuPercent: nil, memoryPercent: 55, diskPercent: nil, lastUpdated: nil),
            ],
            recentServerIDs: [b, c, a]
        )
    }

    func testCodecRoundTripsExactly() throws {
        let snapshot = sample()
        let data = try XCTUnwrap(TamioWidgetSnapshotCodec.encode(snapshot))
        XCTAssertEqual(TamioWidgetSnapshotCodec.decode(data), snapshot)
        // A Date keeps its precision with the default encoder strategy.
        XCTAssertEqual(TamioWidgetSnapshotCodec.decode(data)?.generatedAt, snapshot.generatedAt)
    }

    func testSnapshotIsRedacted() throws {
        let data = try XCTUnwrap(TamioWidgetSnapshotCodec.encode(sample()))
        let json = String(decoding: data, as: UTF8.self).lowercased()
        for forbidden in ["password", "privatekey", "private_key", "token", "secret", "username", "passwd", "identity"] {
            XCTAssertFalse(json.contains(forbidden), "snapshot JSON must not mention \(forbidden)")
        }
    }

    func testOrderingAndRecentServers() {
        let snapshot = sample()
        XCTAssertEqual(snapshot.onlineCount, 2)
        XCTAssertEqual(snapshot.orderedServers.map(\.name), ["beta", "zeta", "alpha"])
        XCTAssertTrue(snapshot.orderedServers.first?.isOnline ?? false)
        XCTAssertEqual(snapshot.recentServers(limit: 2).map(\.name), ["alpha", "beta"])
        XCTAssertEqual(snapshot.recentServers(limit: 10).count, 3)
        XCTAssertTrue(snapshot.recentServers(limit: 0).isEmpty)
        // Unknown ids in the recent order are skipped, not invented.
        let patched = TamioWidgetSnapshot(generatedAt: snapshot.generatedAt, servers: snapshot.servers,
                                          recentServerIDs: [UUID(), snapshot.servers[0].id])
        XCTAssertEqual(patched.recentServers().map(\.name), ["zeta"])
    }

    func testStoreSavesLoadsAndClearsInASuite() throws {
        let suite = "tamio.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertNil(TamioWidgetSnapshotStore.load(defaults: defaults))
        let snapshot = sample()
        TamioWidgetSnapshotStore.save(snapshot, defaults: defaults)
        XCTAssertEqual(TamioWidgetSnapshotStore.load(defaults: defaults), snapshot)
        TamioWidgetSnapshotStore.clear(defaults: defaults)
        XCTAssertNil(TamioWidgetSnapshotStore.load(defaults: defaults))
    }

    func testAppGroupIdentityIsStable() {
        XCTAssertEqual(TamioWidgetSnapshotStore.appGroupID, "group.sb.moe.tamio")
        XCTAssertEqual(TamioWidgetSnapshotStore.defaultsKey, "tamio.widget.snapshot.v1")
    }
}

final class SpotlightHostRecordTests: XCTestCase {
    func testIdentifierRoundTrip() throws {
        let id = UUID()
        let record = SpotlightHostRecord(id: id, title: "Prod web", address: "10.0.0.2:22", group: "Infra")
        XCTAssertEqual(record.uniqueIdentifier, "sb.moe.tamio.host.\(id.uuidString)")
        XCTAssertEqual(SpotlightHostRecord.hostID(fromUniqueIdentifier: record.uniqueIdentifier), id)
        XCTAssertNil(SpotlightHostRecord.hostID(fromUniqueIdentifier: "someone.else.\(id.uuidString)"))
        XCTAssertNil(SpotlightHostRecord.hostID(fromUniqueIdentifier: "sb.moe.tamio.host.nope"))
    }

    func testContentDescriptionAndKeywords() {
        let record = SpotlightHostRecord(id: UUID(), title: "Prod web-01", address: "10.0.0.2:22", group: "Infra")
        XCTAssertEqual(record.contentDescription, "Infra · 10.0.0.2:22")
        XCTAssertTrue(record.keywords.contains("ssh"))
        XCTAssertTrue(record.keywords.contains("Infra"))
        XCTAssertTrue(record.keywords.contains("Prod web-01"))
        XCTAssertTrue(record.keywords.contains("Prod"))
        XCTAssertTrue(record.keywords.contains("web"))
        XCTAssertTrue(record.keywords.contains("01"))
        // Case-insensitive dedupe keeps one copy.
        let dupes = SpotlightHostRecord.defaultKeywords(title: "SSH ssh", group: "")
        XCTAssertEqual(dupes.filter { $0.lowercased() == "ssh" }.count, 1)
        let bare = SpotlightHostRecord(id: UUID(), title: "Box", address: "box:22")
        XCTAssertEqual(bare.contentDescription, "box:22")
    }

    func testRecordsSkipUnnamedPlaceholders() {
        let inputs = [
            SpotlightHostInput(id: UUID(), name: "  prod  ", address: "10.0.0.1:22", group: "A"),
            SpotlightHostInput(id: UUID(), name: "", address: "10.0.0.2:22"),
            SpotlightHostInput(id: UUID(), name: "empty", address: "   "),
        ]
        let records = SpotlightHostRecord.records(for: inputs)
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.title, "prod")
    }
}

final class NativeActivityModelTests: XCTestCase {
    func testTransferFractions() {
        var progress = TransferActivityProgress(hostName: "h", title: "t", completedFiles: 1, totalFiles: 4,
                                                bytesDone: 50, totalBytes: 200)
        XCTAssertEqual(progress.fraction, 0.25, accuracy: 0.0001)
        XCTAssertEqual(progress.percent, 25)
        progress.bytesDone = 999
        XCTAssertEqual(progress.fraction, 1)
        progress.bytesDone = -5
        XCTAssertEqual(progress.fraction, 0)

        // No byte count: fall back to the file count.
        let byFiles = TransferActivityProgress(hostName: "h", title: "t", completedFiles: 2, totalFiles: 8)
        XCTAssertEqual(byFiles.fraction, 0.25, accuracy: 0.0001)
        // Nothing known at all: completed means done, otherwise zero.
        let unknown = TransferActivityProgress(hostName: "h", title: "t")
        XCTAssertEqual(unknown.fraction, 0)
        XCTAssertEqual(TransferActivityProgress(hostName: "h", title: "t", phase: .completed).fraction, 1)
    }

    func testBatchAndOpsFractions() {
        var batch = BatchActivityProgress(title: "Deploy", completed: 3, total: 10, failed: 1, phase: .running)
        XCTAssertEqual(batch.fraction, 0.3, accuracy: 0.0001)
        XCTAssertEqual(batch.remaining, 7)
        batch.completed = 42
        XCTAssertEqual(batch.fraction, 1)
        XCTAssertEqual(BatchActivityProgress(title: "x").fraction, 0)

        let ops = OpsActivityProgress(title: "Firewall rollback", detail: "Rollback in 42s", step: 18, steps: 60)
        XCTAssertEqual(ops.fraction ?? -1, 0.3, accuracy: 0.0001)
        XCTAssertNil(OpsActivityProgress(title: "x").fraction, "no steps means unknown, not zero")
    }

    func testPhaseMapping() {
        XCTAssertTrue(NativeActivityPhase.running.isActive)
        XCTAssertTrue(NativeActivityPhase.paused.isActive)
        XCTAssertFalse(NativeActivityPhase.completed.isActive)
        XCTAssertFalse(NativeActivityPhase.failed.isActive)
        XCTAssertTrue(NativeActivityPhase.completed.isFinished)
        XCTAssertTrue(NativeActivityPhase.failed.isFinished)
        XCTAssertFalse(NativeActivityPhase.running.isFinished)
        for phase in [NativeActivityPhase.running, .paused, .completed, .failed] {
            XCTAssertEqual(NativeActivityPhase(rawValue: phase.rawValue), phase)
        }
    }
}
