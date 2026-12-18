//
//  Phase5NetworkTests.swift
//  TamioModuleTests
//
//  Phase 5 network & Tailscale: address rules, multi-address endpoints,
//  auto-selection, the Tailscale device API, DNS / port / probe helpers,
//  remote network info parsing and the diagnostics report shape.
//

import Darwin
import XCTest
@testable import TamioModule

final class Phase5NetworkTests: XCTestCase {
    // MARK: Address rules

    func testTailscaleIPv4Range() {
        XCTAssertTrue(TailscaleAddress.isTailscaleIPv4("100.64.0.1"))
        XCTAssertTrue(TailscaleAddress.isTailscaleIPv4("100.127.255.254"))
        XCTAssertFalse(TailscaleAddress.isTailscaleIPv4("100.63.255.255"))
        XCTAssertFalse(TailscaleAddress.isTailscaleIPv4("100.128.0.1"))
        XCTAssertFalse(TailscaleAddress.isTailscaleIPv4("101.64.0.1"))
        XCTAssertFalse(TailscaleAddress.isTailscaleIPv4("192.168.1.1"))
        XCTAssertFalse(TailscaleAddress.isTailscaleIPv4("100.64.0.256"))
        XCTAssertFalse(TailscaleAddress.isTailscaleIPv4("100.64.0"))
        XCTAssertFalse(TailscaleAddress.isTailscaleIPv4("100.064.0.1"))
    }

    func testMagicDNSNames() {
        XCTAssertEqual(TailscaleAddress.normalizedMagicDNSName("Host.Tailnet-1234.ts.net."), "host.tailnet-1234.ts.net")
        XCTAssertTrue(TailscaleAddress.isMagicDNSName("my-mac.tail1234.ts.net"))
        XCTAssertFalse(TailscaleAddress.isMagicDNSName("ts.net"))
        XCTAssertFalse(TailscaleAddress.isMagicDNSName("host.ts.net.evil.com"))
        XCTAssertFalse(TailscaleAddress.isMagicDNSName("evilts.net"))
        XCTAssertFalse(TailscaleAddress.isMagicDNSName("host name.ts.net"))
        XCTAssertFalse(TailscaleAddress.isMagicDNSName("host..ts.net"))
        XCTAssertTrue(TailscaleAddress.isTailscaleHost("100.100.1.2"))
        XCTAssertTrue(TailscaleAddress.isTailscaleHost("box.tailnet.ts.net"))
        XCTAssertFalse(TailscaleAddress.isTailscaleHost("box.example.com"))
    }

    func testHostnameAndIPv4Rules() {
        XCTAssertTrue(HostnameRules.isValid("example.com"))
        XCTAssertTrue(HostnameRules.isValid("my-host_1"))
        XCTAssertTrue(HostnameRules.isValid("example.com."))
        XCTAssertFalse(HostnameRules.isValid(""))
        XCTAssertFalse(HostnameRules.isValid("-bad.com"))
        XCTAssertFalse(HostnameRules.isValid("bad-.com"))
        XCTAssertFalse(HostnameRules.isValid("has space.com"))
        XCTAssertFalse(HostnameRules.isValid("semi;colon"))
        XCTAssertTrue(IPv4Address.isValid("192.168.1.1"))
        XCTAssertFalse(IPv4Address.isValid("192.168.1"))
        XCTAssertFalse(IPv4Address.isValid("192.168.1.1.1"))
        XCTAssertTrue(IPv4Address.isPrivate("10.1.2.3"))
        XCTAssertTrue(IPv4Address.isPrivate("172.20.0.1"))
        XCTAssertFalse(IPv4Address.isPrivate("172.32.0.1"))
        XCTAssertTrue(IPv4Address.isPrivate("192.168.0.1"))
        XCTAssertFalse(IPv4Address.isPrivate("8.8.8.8"))
    }

    // MARK: Multi-address endpoints

    func testEndpointsRoundTripThroughAttachmentAndCandidates() throws {
        var machine = RDMachine(remoteAddress: "10.0.0.5", remotePort: "2222", name: "box")
        XCTAssertEqual(machine.primaryEndpointKind, .lan)
        machine.alternateEndpoints = [
            MachineEndpoint(kind: .tailscale, host: "box.tailnet.ts.net", port: nil),
            MachineEndpoint(kind: .publicNetwork, host: "203.0.113.7", port: 22),
            MachineEndpoint(kind: .lan, host: "10.0.0.5", port: 2222), // duplicate of the main address
            MachineEndpoint(kind: .lan, host: "not a host"),
        ]
        let encoded = try JSONEncoder().encode(machine)
        let decoded = try JSONDecoder().decode(RDMachine.self, from: encoded)
        XCTAssertEqual(decoded.alternateEndpoints, machine.alternateEndpoints)
        // The invalid host is dropped; the entry that repeats the main address is kept
        // in storage but skipped by endpointCandidates() below.
        XCTAssertEqual(decoded.alternateEndpoints.count, 3)

        let candidates = decoded.endpointCandidates()
        XCTAssertEqual(candidates.count, 3)
        XCTAssertEqual(candidates[0].host, "10.0.0.5")
        XCTAssertEqual(candidates[0].port, 2222)
        XCTAssertTrue(candidates[0].isPrimary)
        XCTAssertEqual(candidates[0].kind, .lan)
        XCTAssertEqual(candidates[1].host, "box.tailnet.ts.net")
        XCTAssertEqual(candidates[1].port, 2222)
        XCTAssertEqual(candidates[1].kind, .tailscale)
        XCTAssertFalse(candidates[1].isPrimary)
        XCTAssertEqual(candidates[2].host, "203.0.113.7")
        XCTAssertEqual(candidates[2].port, 22)
    }

    func testPrimaryEndpointKindInfersTailscaleAndPublic() {
        XCTAssertEqual(RDMachine(remoteAddress: "100.64.3.4", remotePort: "22").primaryEndpointKind, .tailscale)
        XCTAssertEqual(RDMachine(remoteAddress: "mybox.tailnet.ts.net", remotePort: "22").primaryEndpointKind, .tailscale)
        XCTAssertEqual(RDMachine(remoteAddress: "203.0.113.7", remotePort: "22").primaryEndpointKind, .publicNetwork)
        XCTAssertEqual(RDMachine(remoteAddress: "serv.internal", remotePort: "22").primaryEndpointKind, .publicNetwork)
    }

    func testAddressSelectionStoreExpiresAndResolverUsesThePick() {
        let store = AddressSelectionStore(maxAge: 60)
        let id = UUID()
        let candidate = MachineEndpointCandidate(kind: .tailscale, host: "box.tailnet.ts.net", port: 22, isPrimary: false)
        let at = Date(timeIntervalSince1970: 1000)
        store.record(AddressSelection(candidate: candidate, milliseconds: 12, measuredAt: at), for: id)
        XCTAssertEqual(store.selection(for: id, now: at.addingTimeInterval(30))?.candidate, candidate)
        XCTAssertNil(store.selection(for: id, now: at.addingTimeInterval(61)))
        store.clear(for: id)
        XCTAssertNil(store.selection(for: id, now: at))
    }

    func testResolverDialsTheSelectedAlternateOnlyWhileItIsConfigured() {
        var machine = RDMachine(remoteAddress: "203.0.113.7", remotePort: "22", name: "box")
        machine.alternateEndpoints = [MachineEndpoint(kind: .tailscale, host: "box.tailnet.ts.net")]
        let pick = machine.endpointCandidates()[1]
        AddressSelectionStore.shared.record(AddressSelection(candidate: pick, milliseconds: 5), for: machine.id)
        defer { AddressSelectionStore.shared.clear(for: machine.id) }

        let target = MachineEndpointResolver.dialTarget(for: machine)
        XCTAssertEqual(target.host, "box.tailnet.ts.net")
        XCTAssertEqual(target.port, "22")

        // Removing the endpoint makes the stale pick unusable again.
        machine.alternateEndpoints = []
        XCTAssertEqual(MachineEndpointResolver.dialTarget(for: machine).host, "203.0.113.7")
    }

    func testAutoSelectorPicksAReachableCandidate() throws {
        guard let listener = Self.makeListener() else { throw XCTSkip("could not bind a local listener") }
        defer { close(listener.fd) }
        let dead = MachineEndpointCandidate(kind: .lan, host: "127.0.0.1", port: 1, isPrimary: true)
        let live = MachineEndpointCandidate(kind: .tailscale, host: "127.0.0.1", port: listener.port, isPrimary: false)
        let selection = AddressAutoSelector.select(candidates: [dead, live], timeout: 0.7)
        XCTAssertEqual(selection?.candidate, live)
        XCTAssertNil(AddressAutoSelector.select(candidates: [dead], timeout: 0.3))
        XCTAssertNil(AddressAutoSelector.select(candidates: [], timeout: 0.3))
    }

    // MARK: Tailscale

    private let tailscaleJSON = """
    {"devices":[
      {"nodeId":"n1","addresses":["100.101.102.103","fd7a:115c:a1e0::1"],"hostname":"prod-box","name":"prod-box.tail1234.ts.net.","os":"linux","user":"me@example.com","tags":["tag:server"],"lastSeen":"2026-12-18T10:00:00Z","online":true},
      {"nodeId":"n2","addresses":["100.101.102.104"],"hostname":"laptop","name":"laptop.tail1234.ts.net","online":false},
      {"nodeId":"","hostname":"broken"}
    ]}
    """

    func testTailscaleDeviceParser() throws {
        let devices = try TailscaleDeviceParser.parse(json: tailscaleJSON)
        XCTAssertEqual(devices.count, 2)
        XCTAssertEqual(devices[0].id, "n1")
        XCTAssertEqual(devices[0].displayName, "prod-box")
        XCTAssertEqual(devices[0].dnsName, "prod-box.tail1234.ts.net")
        XCTAssertEqual(devices[0].ipv4, "100.101.102.103")
        XCTAssertEqual(devices[0].magicDNSName, "prod-box.tail1234.ts.net")
        XCTAssertTrue(devices[0].online)
        XCTAssertEqual(devices[0].tags, ["tag:server"])
        XCTAssertEqual(devices[1].displayName, "laptop")
        XCTAssertFalse(devices[1].online)
        XCTAssertNil(devices[1].os)
        XCTAssertThrowsError(try TailscaleDeviceParser.parse(json: "not json")) { error in
            XCTAssertEqual(error as? TailscaleAPIError, .invalidResponse)
        }
    }

    func testTailscaleImporterBuildsAMachineWithMagicDNSAlternate() throws {
        let devices = try TailscaleDeviceParser.parse(json: tailscaleJSON)
        let machine = try XCTUnwrap(TailscaleImporter.machine(from: devices[0]))
        XCTAssertEqual(machine.remoteAddress, "100.101.102.103")
        XCTAssertEqual(machine.remotePort, "22")
        XCTAssertEqual(machine.name, "prod-box")
        XCTAssertEqual(TailscaleImporter.deviceID(of: machine), "n1")
        XCTAssertEqual(machine.alternateEndpoints.count, 1)
        XCTAssertEqual(machine.alternateEndpoints[0].kind, .tailscale)
        XCTAssertEqual(machine.alternateEndpoints[0].host, "prod-box.tail1234.ts.net")
        XCTAssertTrue(machine.tags.contains("tailscale"))
    }

    func testTailscaleAPIClientURLHeadersAndParsing() async throws {
        let transport = MockTailscaleTransport(status: 200, body: Data(tailscaleJSON.utf8))
        let client = TailscaleAPIClient(token: "tskey-secret", transport: transport)
        let devices = try await client.listDevices()
        XCTAssertEqual(devices.count, 2)
        XCTAssertEqual(transport.lastRequest?.url?.absoluteString, "https://api.tailscale.com/api/v2/tailnet/-/devices")
        XCTAssertEqual(transport.lastRequest?.value(forHTTPHeaderField: "Authorization"), "Bearer tskey-secret")
        XCTAssertEqual(transport.lastRequest?.httpMethod, "GET")
    }

    func testTailscaleAPIClientStatusMapping() async {
        let unauthorized = TailscaleAPIClient(token: "x", transport: MockTailscaleTransport(status: 401, body: Data()))
        do { _ = try await unauthorized.listDevices(); XCTFail("expected 401 to throw") } catch {
            XCTAssertEqual(error as? TailscaleAPIError, .unauthorized)
        }
        let serverError = TailscaleAPIClient(token: "x", transport: MockTailscaleTransport(status: 500, body: Data()))
        do { _ = try await serverError.listDevices(); XCTFail("expected 500 to throw") } catch {
            XCTAssertEqual(error as? TailscaleAPIError, .http(500))
        }
        let badBody = TailscaleAPIClient(token: "x", transport: MockTailscaleTransport(status: 200, body: Data("{}".utf8)))
        do { _ = try await badBody.listDevices(); XCTFail("expected missing devices to throw") } catch {
            XCTAssertEqual(error as? TailscaleAPIError, .invalidResponse)
        }
        let emptyToken = TailscaleAPIClient(token: "  ", transport: MockTailscaleTransport(status: 200, body: Data(tailscaleJSON.utf8)))
        do { _ = try await emptyToken.listDevices(); XCTFail("expected an empty token to throw") } catch {
            XCTAssertEqual(error as? TailscaleAPIError, .unauthorized)
        }
    }

    // MARK: Network tools

    func testDNSLookupResolvesLocalhostAndRejectsEmpty() {
        let result = DNSLookup.lookup(host: "localhost")
        XCTAssertFalse(result.isEmpty)
        XCTAssertTrue(result.ipv4.contains("127.0.0.1"))
        XCTAssertNil(result.failure)
        let empty = DNSLookup.lookup(host: "   ")
        XCTAssertNotNil(empty.failure)
        XCTAssertTrue(empty.isEmpty)
    }

    func testPortConnectivityOutcomes() throws {
        guard let listener = Self.makeListener() else { throw XCTSkip("could not bind a local listener") }
        defer { close(listener.fd) }
        if case let .open(milliseconds) = PortConnectivity.check(host: "127.0.0.1", port: listener.port, timeout: 2) {
            XCTAssertGreaterThanOrEqual(milliseconds, 0)
        } else {
            XCTFail("expected the local listener to be open")
        }
        XCTAssertEqual(PortConnectivity.parsePort("22"), 22)
        XCTAssertNil(PortConnectivity.parsePort("0"))
        XCTAssertNil(PortConnectivity.parsePort("70000"))
        XCTAssertNil(PortConnectivity.parsePort("22a"))
        if case .invalid = PortConnectivity.check(host: "", port: 22) {} else { XCTFail("empty host must be invalid") }
    }

    func testProbeCommandsValidateAndQuote() {
        XCTAssertEqual(NetworkProbeCommands.ping(host: "example.com"), "LC_ALL=C ping -c 4 'example.com' 2>&1")
        XCTAssertEqual(NetworkProbeCommands.ping(host: "example.com", count: 999), "LC_ALL=C ping -c 20 'example.com' 2>&1")
        XCTAssertEqual(NetworkProbeCommands.traceroute(host: "100.64.0.1"), "LC_ALL=C traceroute -m 16 -w 3 '100.64.0.1' 2>&1")
        XCTAssertNil(NetworkProbeCommands.ping(host: "example.com; rm -rf /"))
        XCTAssertNil(NetworkProbeCommands.traceroute(host: "bad host"))
        XCTAssertTrue(NetworkProbeCommands.isValidTarget("::1"))
        XCTAssertTrue(NetworkProbeCommands.isValidTarget("box.tailnet.ts.net"))
    }

    func testRemoteNetworkInfoParsesIPAddrOutput() {
        let output = """
        prod-box
        @@TAMIO-ADDR@@
        2: eth0    inet 192.168.1.5/24 brd 192.168.1.255 scope global eth0
        3: wg0    inet 100.64.1.2/32 scope global wg0
        @@TAMIO-ROUTE@@
        default via 192.168.1.1 dev eth0
        192.168.1.0/24 dev eth0 proto kernel scope link src 192.168.1.5
        """
        let info = RemoteNetworkInfoReader.parse(output)
        XCTAssertEqual(info.hostname, "prod-box")
        XCTAssertEqual(info.addresses.count, 2)
        XCTAssertEqual(info.addresses[0], RemoteInterfaceAddress(name: "eth0", family: "inet", address: "192.168.1.5", prefixLength: 24))
        XCTAssertEqual(info.addresses[1].name, "wg0")
        XCTAssertEqual(info.addresses[1].address, "100.64.1.2")
        XCTAssertEqual(info.routes.count, 2)
        XCTAssertTrue(info.routes[0].hasPrefix("default via"))
    }

    func testRemoteNetworkInfoParsesIfconfigOutput() {
        let output = "MacBook\n@@TAMIO-ADDR@@\nlo0: flags=8049<UP,LOOPBACK,RUNNING,MULTICAST> mtu 16384\n\tinet 127.0.0.1 netmask 0xff000000\nen0: flags=8863<UP,BROADCAST,SMART,RUNNING,SIMPLEX,MULTICAST> mtu 1500\n\tinet 192.168.1.20 netmask 0xffffff00 broadcast 192.168.1.255\n\tinet6 fe80::1%en0 prefixlen 64 secured scopeid 0x4\n@@TAMIO-ROUTE@@\ndefault 192.168.1.1 UGScg en0\n"
        let info = RemoteNetworkInfoReader.parse(output)
        XCTAssertEqual(info.hostname, "MacBook")
        XCTAssertEqual(info.addresses.count, 3)
        XCTAssertEqual(info.addresses[0].name, "lo0")
        XCTAssertEqual(info.addresses[0].prefixLength, 8)
        XCTAssertEqual(info.addresses[1].name, "en0")
        XCTAssertEqual(info.addresses[1].address, "192.168.1.20")
        XCTAssertEqual(info.addresses[1].prefixLength, 24)
        XCTAssertEqual(info.addresses[2].family, "inet6")
        XCTAssertEqual(info.addresses[2].prefixLength, 64)
        XCTAssertEqual(info.routes.count, 1)
    }

    func testLocalNetworkSnapshotHasInterfaces() {
        let snapshot = LocalNetworkInfo.snapshot()
        XCTAssertFalse(snapshot.hostname.isEmpty)
        XCTAssertFalse(snapshot.interfaces.isEmpty)
        XCTAssertTrue(snapshot.interfaces.contains { $0.family == "IPv4" || $0.family == "IPv6" })
    }

    func testDiagnosticReportShape() {
        let steps = [
            SSHDiagnosticStep(id: "dns", title: "Name resolution", state: .passed, detail: "1.2.3.4"),
            SSHDiagnosticStep(id: "tcp", title: "TCP connection", state: .failed, detail: "timed out"),
            SSHDiagnosticStep(id: "auth", title: "Sign-in", state: .skipped, detail: "skipped"),
        ]
        let report = SSHDiagnosticReport(target: "example.com:22", steps: steps, diagnosis: SSHErrorClassifier.diagnose("connection timed out"))
        XCTAssertFalse(report.passed)
        XCTAssertEqual(report.failedStep?.id, "tcp")
        XCTAssertEqual(report.diagnosis?.category, .timedOut)
        let ok = SSHDiagnosticReport(target: "example.com:22", steps: [steps[0]], diagnosis: nil)
        XCTAssertTrue(ok.passed)
    }

    // MARK: Helpers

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

private final class MockTailscaleTransport: TailscaleHTTPTransport, @unchecked Sendable {
    let status: Int
    let body: Data
    var lastRequest: URLRequest?

    init(status: Int, body: Data) {
        self.status = status
        self.body = body
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lastRequest = request
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (body, response)
    }
}
