//
//  ContainerModels.swift
//  TamioModule
//
//  Docker and Podman containers, images, networks, volumes and compose
//  projects as plain values. Nothing here talks to a server: ContainerParser
//  reads what the CLI prints and ContainerCommands builds what it runs.
//

import Foundation

public enum ContainerEngineKind: String, CaseIterable, Sendable, Codable {
    case docker
    case podman
}

/// Whether the host has a container CLI, and which one. `unknown` is an
/// unanswered question (not connected, empty output); it is never `missing`.
public enum ContainerEngineAvailability: Equatable, Sendable {
    case available(engine: ContainerEngineKind, version: String?)
    case missing
    case unknown

    public var engine: ContainerEngineKind? {
        if case let .available(engine, _) = self { return engine }
        return nil
    }
}

/// One row of `<engine> ps -a`.
public struct ContainerSummary: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let image: String
    /// "running", "exited", "paused", "created", "restarting", "dead".
    public let state: String
    /// The human line, e.g. "Up 2 hours" or "Exited (0) 3 minutes ago".
    public let status: String
    public let ports: String

    public init(id: String, name: String, image: String, state: String, status: String = "", ports: String = "") {
        self.id = id
        self.name = name
        self.image = image
        self.state = state
        self.status = status
        self.ports = ports
    }

    public var isRunning: Bool { state.lowercased() == "running" }
}

/// One row of `<engine> stats --no-stream`.
public struct ContainerStats: Equatable, Sendable {
    public let containerID: String
    public let name: String
    /// 0...100 (or more on multi-core hosts, as the CLI reports it).
    public let cpuPercent: Double
    public let memoryBytes: Double?
    public let memoryLimitBytes: Double?
    public let networkInBytes: Double?
    public let networkOutBytes: Double?
    public let blockReadBytes: Double?
    public let blockWriteBytes: Double?

    public init(
        containerID: String,
        name: String,
        cpuPercent: Double,
        memoryBytes: Double? = nil,
        memoryLimitBytes: Double? = nil,
        networkInBytes: Double? = nil,
        networkOutBytes: Double? = nil,
        blockReadBytes: Double? = nil,
        blockWriteBytes: Double? = nil
    ) {
        self.containerID = containerID
        self.name = name
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
        self.memoryLimitBytes = memoryLimitBytes
        self.networkInBytes = networkInBytes
        self.networkOutBytes = networkOutBytes
        self.blockReadBytes = blockReadBytes
        self.blockWriteBytes = blockWriteBytes
    }

    /// nil when the limit is unknown or zero, never a made-up percentage.
    public var memoryPercent: Double? {
        guard let memoryBytes, let memoryLimitBytes, memoryLimitBytes > 0 else { return nil }
        return memoryBytes / memoryLimitBytes * 100
    }
}

public struct ContainerImage: Identifiable, Equatable, Sendable {
    public let repository: String
    public let tag: String
    public let imageID: String
    public let size: String
    public let created: String

    public var id: String { "\(repository):\(tag)@\(imageID)" }
    public var reference: String { tag.isEmpty ? repository : "\(repository):\(tag)" }
}

public struct ContainerNetwork: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let driver: String
    public let scope: String
}

public struct ContainerVolume: Identifiable, Equatable, Sendable {
    public let name: String
    public let driver: String

    public var id: String { name }
}

public struct ComposeProject: Identifiable, Equatable, Sendable {
    public let name: String
    public let status: String
    public let configFiles: String

    public var id: String { name }
}

/// What `inspect` tells about one container. Environment values are not
/// kept (they often hold passwords); only how many there are.
public struct ContainerDetail: Equatable, Sendable {
    public let id: String
    public let name: String
    public let image: String
    public let command: [String]
    public let state: String
    public let startedAt: String?
    public let finishedAt: String?
    public let restartPolicy: String?
    public let health: String?
    public let mounts: [String]
    public let networks: [String]
    public let environmentCount: Int
    public let created: String?

    public init(
        id: String,
        name: String,
        image: String,
        command: [String] = [],
        state: String = "",
        startedAt: String? = nil,
        finishedAt: String? = nil,
        restartPolicy: String? = nil,
        health: String? = nil,
        mounts: [String] = [],
        networks: [String] = [],
        environmentCount: Int = 0,
        created: String? = nil
    ) {
        self.id = id
        self.name = name
        self.image = image
        self.command = command
        self.state = state
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.restartPolicy = restartPolicy
        self.health = health
        self.mounts = mounts
        self.networks = networks
        self.environmentCount = environmentCount
        self.created = created
    }
}
