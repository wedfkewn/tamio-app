//
//  NetworkPathWatcher.swift
//  TamioModule
//
//  Detects Wi-Fi / cellular handovers and VPN changes with a settle delay,
//  so dropped SSH sessions recover promptly. Shared by the iOS and macOS
//  apps: it previously lived in the iOS app only.
//

import Foundation
import Network

public final class NetworkPathWatcher: @unchecked Sendable {
    public static let shared = NetworkPathWatcher()

    public static let pathDidChange = Notification.Name("sb.moe.tamio.network-path-changed")
    public static let isSatisfiedKey = "isSatisfied"

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "sb.moe.tamio.network-path")
    private let lock = NSLock()
    private var satisfied = true
    private var signature: String?
    private var settleGeneration = 0
    private static let settleDelay: TimeInterval = 0.4

    /// Whether the current path is usable (true until the monitor says otherwise).
    public var isSatisfied: Bool {
        lock.withLock { satisfied }
    }

    private init() {}

    /// Starts the monitor; subsequent path changes post `pathDidChange` on the
    /// main thread after the settle delay. Safe to call repeatedly.
    public func start() {
        lock.withLock {
            guard monitor.pathUpdateHandler == nil else { return }
            monitor.pathUpdateHandler = { [weak self] path in
                self?.pathChanged(path)
            }
            monitor.start(queue: queue)
        }
    }

    /// Stops the monitor (used by tests and by the app when it is torn down).
    public func stop() {
        lock.withLock {
            monitor.cancel()
        }
    }

    private func pathChanged(_ path: NWPath) {
        let isSatisfied = path.status == .satisfied
        let signature = isSatisfied
            ? path.availableInterfaces.map(\.name).joined(separator: ",")
            : "unsatisfied"
        let previous = lock.withLock { () -> String? in
            defer {
                self.signature = signature
                satisfied = isSatisfied
            }
            return self.signature
        }
        guard let previous, previous != signature else { return }
        settleGeneration += 1
        let generation = settleGeneration
        queue.asyncAfter(deadline: .now() + Self.settleDelay) { [weak self] in
            guard let self, settleGeneration == generation else { return }
            let settled = self.isSatisfied
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: Self.pathDidChange,
                    object: nil,
                    userInfo: [Self.isSatisfiedKey: settled]
                )
            }
        }
    }
}
