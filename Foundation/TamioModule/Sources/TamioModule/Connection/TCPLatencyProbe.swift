//
//  TCPLatencyProbe.swift
//  TamioModule
//
//  Measures how long a TCP connection takes to establish, without logging
//  in: a cheap reachability and latency check for a server.
//

import Darwin
import Foundation

public enum TCPLatencyProbe {
    /// Time to establish a TCP connection to `host:port`, in milliseconds.
    /// Returns nil when the name cannot be resolved or the connection is not
    /// accepted within `timeout`.
    public static func measure(host: String, port: Int, timeout: TimeInterval = 3) -> Double? {
        guard !host.isEmpty, port > 0, port <= 65535 else { return nil }
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        hints.ai_protocol = IPPROTO_TCP
        var resolved: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &resolved) == 0, let first = resolved else {
            return nil
        }
        defer { freeaddrinfo(resolved) }
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let info = cursor {
            if let milliseconds = attempt(info, timeout: timeout) { return milliseconds }
            cursor = info.pointee.ai_next
        }
        return nil
    }

    private static func attempt(_ info: UnsafeMutablePointer<addrinfo>, timeout: TimeInterval) -> Double? {
        let descriptor = socket(info.pointee.ai_family, info.pointee.ai_socktype, info.pointee.ai_protocol)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        let flags = fcntl(descriptor, F_GETFL, 0)
        guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) >= 0 else { return nil }
        let started = DispatchTime.now().uptimeNanoseconds
        if connect(descriptor, info.pointee.ai_addr, info.pointee.ai_addrlen) == 0 {
            return elapsed(since: started)
        }
        guard errno == EINPROGRESS else { return nil }
        var event = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
        let milliseconds = Int32(min(max(timeout, 0.001) * 1000, 60_000))
        guard poll(&event, 1, milliseconds) > 0 else { return nil }
        var socketError: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &socketError, &length) == 0, socketError == 0 else {
            return nil
        }
        return elapsed(since: started)
    }

    private static func elapsed(since start: UInt64) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }
}
