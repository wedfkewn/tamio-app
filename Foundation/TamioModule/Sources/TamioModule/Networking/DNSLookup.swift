//
//  DNSLookup.swift
//  TamioModule
//
//  Resolves a host name with the system resolver (getaddrinfo) and reports
//  every IPv4 and IPv6 address it answered with. Read-only: it changes
//  nothing and works inside the iOS sandbox.
//

import Darwin
import Foundation

public struct DNSLookupResult: Equatable, Sendable {
    public let host: String
    public let canonicalName: String?
    public let ipv4: [String]
    public let ipv6: [String]
    public let failure: String?

    public init(host: String, canonicalName: String? = nil, ipv4: [String] = [], ipv6: [String] = [], failure: String? = nil) {
        self.host = host
        self.canonicalName = canonicalName
        self.ipv4 = ipv4
        self.ipv6 = ipv6
        self.failure = failure
    }

    public var isEmpty: Bool { ipv4.isEmpty && ipv6.isEmpty }
    public var addresses: [String] { ipv4 + ipv6 }
}

public enum DNSLookup {
    public static func lookup(host raw: String, timeout: TimeInterval = 3) -> DNSLookupResult {
        let host = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else {
            return DNSLookupResult(host: host, failure: String(localized: "Enter a host name or IP address."))
        }
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        hints.ai_flags = AI_CANONNAME
        var resolved: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(host, nil, &hints, &resolved)
        guard status == 0, let first = resolved else {
            return DNSLookupResult(host: host, failure: String(cString: gai_strerror(status)))
        }
        defer { freeaddrinfo(resolved) }

        var ipv4: [String] = []
        var ipv6: [String] = []
        var canonical: String?
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let info = cursor {
            if canonical == nil, let name = info.pointee.ai_canonname {
                let text = String(cString: name)
                if !text.isEmpty, text.caseInsensitiveCompare(host) != .orderedSame { canonical = text }
            }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if let address = info.pointee.ai_addr,
               getnameinfo(address, info.pointee.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0
            {
                let text = String(cString: buffer)
                switch info.pointee.ai_family {
                case AF_INET: if !ipv4.contains(text) { ipv4.append(text) }
                case AF_INET6: if !ipv6.contains(text) { ipv6.append(text) }
                default: break
                }
            }
            cursor = info.pointee.ai_next
        }
        return DNSLookupResult(host: host, canonicalName: canonical, ipv4: ipv4, ipv6: ipv6, failure: nil)
    }
}
