//
//  TailscaleModels.swift
//  TamioModule
//
//  Devices of a Tailscale tailnet as its authorized API returns them, and
//  the single mapping from a device to an SSH server entry. The API token
//  itself lives in the Keychain (TailscaleTokenStore) and is never logged.
//

import Foundation

public enum TailscaleAPIError: Error, Equatable, LocalizedError, Sendable {
    case unauthorized
    case forbidden
    case http(Int)
    case invalidResponse
    case transport(String)

    public var errorDescription: String? {
        switch self {
        case .unauthorized: return String(localized: "The Tailscale API token was not accepted.")
        case .forbidden: return String(localized: "This token is not allowed to list the tailnet devices.")
        case let .http(code): return String(format: String(localized: "The Tailscale API answered with status %lld."), Int64(code))
        case .invalidResponse: return String(localized: "The Tailscale API answered with something that is not a device list.")
        case let .transport(message): return message
        }
    }
}

public struct TailscaleDevice: Codable, Equatable, Identifiable, Sendable {
    /// Tailscale's node id.
    public let id: String
    public let hostname: String
    /// The MagicDNS fully qualified name, without the trailing dot.
    public let dnsName: String
    public let addresses: [String]
    public let online: Bool
    public let os: String?
    public let user: String?
    public let tags: [String]
    public let lastSeen: String?

    public init(id: String, hostname: String, dnsName: String, addresses: [String], online: Bool,
                os: String? = nil, user: String? = nil, tags: [String] = [], lastSeen: String? = nil)
    {
        self.id = id
        self.hostname = hostname
        self.dnsName = dnsName
        self.addresses = addresses
        self.online = online
        self.os = os
        self.user = user
        self.tags = tags
        self.lastSeen = lastSeen
    }

    /// The first IPv4 address in the tailnet range, if the device has one.
    public var ipv4: String? { addresses.first { TailscaleAddress.isTailscaleIPv4($0) } }

    /// The MagicDNS name when it is a valid `*.ts.net` name.
    public var magicDNSName: String? { TailscaleAddress.normalizedMagicDNSName(dnsName) }

    public var displayName: String {
        if !hostname.isEmpty { return hostname }
        if let magicDNSName { return magicDNSName }
        return ipv4 ?? id
    }

    /// What to dial: the Tailscale IPv4 address when present, else MagicDNS.
    public var preferredHost: String? { ipv4 ?? magicDNSName }
}

public enum TailscaleDeviceParser {
    private struct Envelope: Decodable {
        let devices: [RawDevice]?
    }

    private struct RawDevice: Decodable {
        let nodeId: String?
        let name: String?
        let hostname: String?
        let addresses: [String]?
        let online: Bool?
        let os: String?
        let user: String?
        let tags: [String]?
        let lastSeen: String?
    }

    public static func parse(_ data: Data) throws -> [TailscaleDevice] {
        let envelope: Envelope
        do {
            envelope = try JSONDecoder().decode(Envelope.self, from: data)
        } catch {
            throw TailscaleAPIError.invalidResponse
        }
        guard let raw = envelope.devices else { throw TailscaleAPIError.invalidResponse }
        return raw.compactMap { device in
            let id = device.nodeId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !id.isEmpty else { return nil }
            var name = device.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if name.hasSuffix(".") { name.removeLast() }
            let hostname = device.hostname?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return TailscaleDevice(
                id: id,
                hostname: hostname,
                dnsName: name,
                addresses: device.addresses ?? [],
                online: device.online ?? false,
                os: device.os,
                user: device.user,
                tags: device.tags ?? [],
                lastSeen: device.lastSeen
            )
        }
    }

    public static func parse(json: String) throws -> [TailscaleDevice] {
        guard let data = json.data(using: .utf8) else { throw TailscaleAPIError.invalidResponse }
        return try parse(data)
    }
}

public enum TailscaleImporter {
    /// Builds the SSH server entry for a Tailscale device: the Tailscale IP
    /// as the main address plus the MagicDNS name as an alternate address
    /// (or the name as main when there is no IPv4 address).
    public static func machine(from device: TailscaleDevice, port: String = "22") -> RDMachine? {
        guard let host = device.preferredHost, !host.isEmpty else { return nil }
        var machine = RDMachine(remoteAddress: host, remotePort: port, name: device.displayName)
        machine.tags = ["tailscale"] + (device.tags.isEmpty ? [] : device.tags.map { $0.replacingOccurrences(of: "tag:", with: "") })
        machine.attachment["tailscale.deviceId"] = device.id
        if let ipv4 = device.ipv4, let dns = device.magicDNSName, dns.caseInsensitiveCompare(ipv4) != .orderedSame {
            machine.alternateEndpoints = [MachineEndpoint(kind: .tailscale, host: dns)]
        }
        return machine
    }

    /// The device id an already imported server came from, if any.
    public static func deviceID(of machine: RDMachine) -> String? {
        machine.attachment["tailscale.deviceId"]
    }
}
