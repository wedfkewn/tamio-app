//
//  TamioWidgetSnapshot.swift
//  TamioNative
//
//  The redacted snapshot the app writes into the App Group for its widgets:
//  server name, address, online state, CPU / memory / disk percentages and
//  the recent-server order. It deliberately has no username, password, key,
//  token or remote path — nothing a widget cannot safely show on a lock
//  screen.
//

import Foundation

public struct TamioWidgetServer: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let name: String
    /// host:port only — no user, no credentials.
    public let address: String
    public let isOnline: Bool
    /// 0…100, nil when the reading is unknown.
    public let cpuPercent: Int?
    public let memoryPercent: Int?
    public let diskPercent: Int?
    public let lastUpdated: Date?

    public init(
        id: UUID,
        name: String,
        address: String,
        isOnline: Bool,
        cpuPercent: Int? = nil,
        memoryPercent: Int? = nil,
        diskPercent: Int? = nil,
        lastUpdated: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.address = address
        self.isOnline = isOnline
        self.cpuPercent = cpuPercent
        self.memoryPercent = memoryPercent
        self.diskPercent = diskPercent
        self.lastUpdated = lastUpdated
    }
}

public struct TamioWidgetSnapshot: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public let version: Int
    public let generatedAt: Date
    public let servers: [TamioWidgetServer]
    /// Most recently connected servers first.
    public let recentServerIDs: [UUID]

    public init(
        generatedAt: Date = Date(),
        servers: [TamioWidgetServer],
        recentServerIDs: [UUID] = [],
        version: Int = TamioWidgetSnapshot.currentVersion
    ) {
        self.version = version
        self.generatedAt = generatedAt
        self.servers = servers
        self.recentServerIDs = recentServerIDs
    }

    public var onlineCount: Int { servers.filter(\.isOnline).count }

    public func server(id: UUID) -> TamioWidgetServer? {
        servers.first { $0.id == id }
    }

    /// Online servers first, then by name.
    public var orderedServers: [TamioWidgetServer] {
        servers.sorted { left, right in
            if left.isOnline != right.isOnline { return left.isOnline && !right.isOnline }
            return left.name.localizedStandardCompare(right.name) == .orderedAscending
        }
    }

    /// The most recently connected servers that are still in the snapshot.
    public func recentServers(limit: Int = 3) -> [TamioWidgetServer] {
        guard limit > 0 else { return [] }
        var result: [TamioWidgetServer] = []
        for id in recentServerIDs where result.count < limit {
            guard let match = server(id: id), !result.contains(where: { $0.id == match.id }) else { continue }
            result.append(match)
        }
        return result
    }
}

public enum TamioWidgetSnapshotCodec {
    /// JSON with the default date strategy so a Date survives exactly.
    public static func encode(_ snapshot: TamioWidgetSnapshot) -> Data? {
        try? JSONEncoder().encode(snapshot)
    }

    public static func decode(_ data: Data) -> TamioWidgetSnapshot? {
        try? JSONDecoder().decode(TamioWidgetSnapshot.self, from: data)
    }
}

/// The App Group hand-off between the app and its widget extension.
public enum TamioWidgetSnapshotStore {
    public static let appGroupID = "group.sb.moe.tamio"
    public static let defaultsKey = "tamio.widget.snapshot.v1"

    public static var sharedDefaults: UserDefaults? {
        UserDefaults(suiteName: appGroupID)
    }

    public static func save(_ snapshot: TamioWidgetSnapshot, defaults: UserDefaults? = nil) {
        guard let data = TamioWidgetSnapshotCodec.encode(snapshot) else { return }
        (defaults ?? sharedDefaults)?.set(data, forKey: defaultsKey)
    }

    public static func load(defaults: UserDefaults? = nil) -> TamioWidgetSnapshot? {
        guard let data = (defaults ?? sharedDefaults)?.data(forKey: defaultsKey) else { return nil }
        return TamioWidgetSnapshotCodec.decode(data)
    }

    public static func clear(defaults: UserDefaults? = nil) {
        (defaults ?? sharedDefaults)?.removeObject(forKey: defaultsKey)
    }
}
