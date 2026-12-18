//
//  PortForwardValidator.swift
//  TamioModule
//
//  Stops a port forward from starting when its port is already taken:
//  a duplicate rule for the same server and port, the same local port used
//  by another running forward, or the local port already bound on this
//  device by something else.
//

import Darwin
import Foundation

public struct PortForwardConflict: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// A local listening port (Local or SOCKS5 forward) is taken.
        case localPortInUse
        /// A remote listening port (-R) is already bound on the server.
        case remotePortTaken
    }

    public let kind: Kind
    public let port: Int
    /// The other rule that holds the port, when one does.
    public let other: RDPortForward.ID?

    public init(kind: Kind, port: Int, other: RDPortForward.ID? = nil) {
        self.kind = kind
        self.port = port
        self.other = other
    }

    public var message: String {
        switch kind {
        case .localPortInUse:
            if other != nil {
                return String(localized: "Local port \(port) is already used by another port forward.")
            }
            return String(localized: "Local port \(port) is already in use on this device.")
        case .remotePortTaken:
            return String(localized: "Remote port \(port) is already bound by another port forward on this server.")
        }
    }
}

public enum PortForwardValidator {
    /// The first conflict that would stop `forward` from starting, or nil.
    /// - Parameters:
    ///   - existing: every saved forward (the candidate included, skipped by id).
    ///   - running: ids of forwards currently running.
    ///   - probeLocalPort: try to bind the local port to see whether this
    ///     device can (turn off in tests that do not need the socket).
    public static func conflict(
        for forward: RDPortForward,
        among existing: [RDPortForward],
        running: Set<RDPortForward.ID> = [],
        probeLocalPort: Bool = true
    ) -> PortForwardConflict? {
        let forwardIsLocal = forward.forwardOrientation != .listenRemote
        for other in existing where other.id != forward.id {
            let otherIsLocal = other.forwardOrientation != .listenRemote
            guard other.bindPort == forward.bindPort, otherIsLocal == forwardIsLocal else { continue }
            if other.usingMachine == forward.usingMachine {
                return PortForwardConflict(
                    kind: forwardIsLocal ? .localPortInUse : .remotePortTaken,
                    port: forward.bindPort,
                    other: other.id
                )
            }
            // The same local port on another server only clashes while that
            // forward is running: both would bind 127.0.0.1.
            if forwardIsLocal, running.contains(other.id) {
                return PortForwardConflict(kind: .localPortInUse, port: forward.bindPort, other: other.id)
            }
        }
        if probeLocalPort, forwardIsLocal, !isLocalPortAvailable(forward.bindPort) {
            return PortForwardConflict(kind: .localPortInUse, port: forward.bindPort)
        }
        return nil
    }

    /// Whether this device can bind `port` on the loopback interface now.
    public static func isLocalPortAvailable(_ port: Int) -> Bool {
        guard port > 0, port <= 65535 else { return false }
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var reuse: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(UInt16(port).bigEndian)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return bound == 0
    }
}
