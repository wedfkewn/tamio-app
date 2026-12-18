//
//  LocalNetworkInfo.swift
//  TamioModule
//
//  What this device's own network looks like: its host name and the
//  addresses bound to its interfaces (getifaddrs). No network traffic.
//

import Darwin
import Foundation

public struct LocalNetworkInterface: Identifiable, Equatable, Sendable {
    public let name: String
    public let address: String
    /// "IPv4" or "IPv6".
    public let family: String
    public let isLoopback: Bool
    public let isUp: Bool

    public var id: String { "\(name)|\(family)|\(address)" }
}

public struct LocalNetworkSnapshot: Equatable, Sendable {
    public let hostname: String
    public let interfaces: [LocalNetworkInterface]
}

public enum LocalNetworkInfo {
    public static func snapshot() -> LocalNetworkSnapshot {
        let hostname = ProcessInfo.processInfo.hostName
        var interfaces: [LocalNetworkInterface] = []
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else {
            return LocalNetworkSnapshot(hostname: hostname, interfaces: [])
        }
        defer { freeifaddrs(head) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let pointer = cursor {
            defer { cursor = pointer.pointee.ifa_next }
            guard let address = pointer.pointee.ifa_addr else { continue }
            let family = address.pointee.sa_family
            let isIPv4 = family == UInt8(AF_INET)
            let isIPv6 = family == UInt8(AF_INET6)
            guard isIPv4 || isIPv6 else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let flags = pointer.pointee.ifa_flags
            interfaces.append(LocalNetworkInterface(
                name: String(cString: pointer.pointee.ifa_name),
                address: String(cString: buffer),
                family: isIPv4 ? "IPv4" : "IPv6",
                isLoopback: (flags & UInt32(IFF_LOOPBACK)) != 0,
                isUp: (flags & UInt32(IFF_UP)) != 0
            ))
        }
        return LocalNetworkSnapshot(hostname: hostname, interfaces: interfaces)
    }
}
