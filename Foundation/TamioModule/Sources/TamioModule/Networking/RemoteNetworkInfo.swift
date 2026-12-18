//
//  RemoteNetworkInfo.swift
//  TamioModule
//
//  Reads the remote server's interfaces and routing table over the SSH
//  session that is already open: one fixed shell fragment, printed
//  addresses parsed back into a structure for display.
//

import Foundation

public struct RemoteInterfaceAddress: Equatable, Hashable, Sendable {
    public let name: String
    /// "inet" (IPv4) or "inet6".
    public let family: String
    public let address: String
    public let prefixLength: Int?
}

public struct RemoteNetworkInfo: Equatable, Sendable {
    public let hostname: String?
    public let addresses: [RemoteInterfaceAddress]
    public let routes: [String]

    public var isEmpty: Bool { (hostname ?? "").isEmpty && addresses.isEmpty && routes.isEmpty }
}

public enum RemoteNetworkInfoReader {
    /// Fixed text; contains no user input. `ip` when available, otherwise
    /// ifconfig / netstat (macOS, BSD).
    public static let command = "LC_ALL=C sh -c 'uname -n 2>/dev/null; echo @@TAMIO-ADDR@@; (ip -o addr show 2>/dev/null || ifconfig -a 2>/dev/null); echo @@TAMIO-ROUTE@@; (ip route show 2>/dev/null || netstat -rn 2>/dev/null)'"

    public static func parse(_ output: String) -> RemoteNetworkInfo {
        var hostname: String?
        var addresses: [RemoteInterfaceAddress] = []
        var routes: [String] = []
        var section = 0
        var currentInterface: String?

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line == "@@TAMIO-ADDR@@" { section = 1; continue }
            if line == "@@TAMIO-ROUTE@@" { section = 2; continue }
            if line.isEmpty { continue }
            switch section {
            case 0:
                if hostname == nil { hostname = line }
            case 1:
                if let name = ifconfigInterfaceName(line) {
                    currentInterface = name
                }
                if let parsed = parseIPAddrLine(line) {
                    addresses.append(parsed)
                } else if let parsed = parseIfconfigAddressLine(line, interfaceName: currentInterface) {
                    addresses.append(parsed)
                }
            case 2:
                routes.append(line)
            default:
                break
            }
        }
        return RemoteNetworkInfo(hostname: hostname, addresses: addresses, routes: routes)
    }

    /// `2: eth0    inet 192.168.1.5/24 brd ...` (ip -o addr show)
    private static func parseIPAddrLine(_ line: String) -> RemoteInterfaceAddress? {
        let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard let familyIndex = tokens.firstIndex(where: { $0 == "inet" || $0 == "inet6" }), familyIndex >= 1,
              familyIndex + 1 < tokens.count
        else { return nil }
        let name = tokens[familyIndex - 1].replacingOccurrences(of: ":", with: "")
        guard !name.isEmpty, name.allSatisfy(\.isNumber) == false else { return nil }
        let family = tokens[familyIndex]
        let addressToken = tokens[familyIndex + 1]
        let parts = addressToken.split(separator: "/", maxSplits: 1)
        guard let address = parts.first.map(String.init), !address.isEmpty else { return nil }
        let prefix = parts.count == 2 ? Int(parts[1]) : nil
        return RemoteInterfaceAddress(name: name, family: family, address: address, prefixLength: prefix)
    }

    /// `eth0: flags=...` (ifconfig header)
    private static func ifconfigInterfaceName(_ line: String) -> String? {
        guard line.contains("flags="), let colon = line.firstIndex(of: ":") else { return nil }
        let name = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !name.contains(" ") else { return nil }
        return name
    }

    /// `inet 192.168.1.5  netmask 0xffffff00 broadcast ...` (ifconfig)
    private static func parseIfconfigAddressLine(_ line: String, interfaceName: String?) -> RemoteInterfaceAddress? {
        guard let name = interfaceName else { return nil }
        let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard let first = tokens.first, first == "inet" || first == "inet6", tokens.count >= 2 else { return nil }
        var address = tokens[1]
        if let colonRange = address.range(of: "addr:", options: .backwards), address.hasPrefix("addr:") {
            address = String(address[colonRange.upperBound...])
        }
        var prefix: Int?
        if let index = tokens.firstIndex(of: "prefixlen"), index + 1 < tokens.count { prefix = Int(tokens[index + 1]) }
        if prefix == nil, let index = tokens.firstIndex(of: "netmask"), index + 1 < tokens.count {
            prefix = netmaskPrefix(tokens[index + 1])
        }
        return RemoteInterfaceAddress(name: name, family: first, address: address, prefixLength: prefix)
    }

    private static func netmaskPrefix(_ netmask: String) -> Int? {
        if netmask.hasPrefix("0x"), let value = UInt32(netmask.dropFirst(2), radix: 16) {
            return value.nonzeroBitCount
        }
        if let octets = IPv4Address.octets(netmask) {
            return octets.reduce(0) { $0 + $1.nonzeroBitCount }
        }
        return nil
    }
}
