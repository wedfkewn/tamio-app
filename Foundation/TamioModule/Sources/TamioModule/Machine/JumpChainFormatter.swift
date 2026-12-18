//
//  JumpChainFormatter.swift
//  TamioModule
//
//  The jump-host chain as a person reads it: "My-Mac → bastion → jump-2 →
//  target". The chain itself is resolved by RDMachine.resolvedJumpChain
//  (cycle detection, missing hops, 8-hop cap); this only shapes the result.
//

import Foundation

public struct JumpChainHop: Equatable, Sendable, Identifiable {
    public let id: RDMachine.ID
    public let name: String
    public let address: String

    public init(id: RDMachine.ID, name: String, address: String) {
        self.id = id
        self.name = name
        self.address = address
    }
}

public enum JumpChainFormatter {
    /// Where a chain starts: this device's own name (the same one the agent
    /// activity log shows), or "This Mac" when it cannot be read.
    public static var localDeviceName: String {
        #if DEBUG
            if let name = ProcessInfo.processInfo.environment["TAMIO_DEVICE_NAME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !name.isEmpty { return name }
        #endif
        let host = ProcessInfo.processInfo.hostName
        let name = (host.hasSuffix(".local") ? String(host.dropLast(6)) : host).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? String(localized: "This Mac") : name
    }

    /// Jump hosts in connection order, then the target itself. `nil` when
    /// the chain cannot be resolved (cycle, missing host, too many hops).
    public static func hops(
        for machine: RDMachine,
        lookup: (RDMachine.ID) -> RDMachine?
    ) -> [JumpChainHop]? {
        guard let chain = try? machine.resolvedJumpChain(lookup: lookup) else { return nil }
        var result = chain.map { hop in
            JumpChainHop(id: hop.id, name: hop.name, address: "\(hop.remoteAddress):\(hop.remotePort)")
        }
        result.append(JumpChainHop(id: machine.id, name: machine.name, address: "\(machine.remoteAddress):\(machine.remotePort)"))
        return result
    }

    /// "My-Mac → jump-1 → jump-2 → target" (`localName` defaults to this
    /// device's name); the target's name alone when there is no jump host;
    /// nil when the chain is broken.
    public static func path(
        for machine: RDMachine,
        lookup: (RDMachine.ID) -> RDMachine?,
        localName: String = JumpChainFormatter.localDeviceName
    ) -> String? {
        guard let hops = hops(for: machine, lookup: lookup) else { return nil }
        guard hops.count > 1 else { return machine.name }
        return ([localName] + hops.map(\.name)).joined(separator: " → ")
    }

    /// True when the server is reached through at least one jump host.
    public static func hasJumpHosts(_ machine: RDMachine) -> Bool {
        !machine.jumpHostIDs.isEmpty
    }
}
