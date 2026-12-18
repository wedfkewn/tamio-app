//
//  TmuxModels.swift
//  TamioModule
//
//  Value types for the tmux session browser. tmux is optional: everything
//  here works from the output of `tmux list-*` and nothing requires a server
//  to have tmux installed.
//

import Foundation

/// Whether the server has tmux, and which version.
public struct TmuxAvailability: Equatable, Sendable {
    public let isInstalled: Bool
    public let version: String?

    public init(isInstalled: Bool, version: String? = nil) {
        self.isInstalled = isInstalled
        self.version = version
    }

    public static let missing = TmuxAvailability(isInstalled: false)

    /// "tmux 3.4" or "Not installed".
    public var displayName: String {
        guard isInstalled else { return String(localized: "Not installed") }
        if let version, !version.isEmpty { return "tmux \(version)" }
        return "tmux"
    }
}

public struct TmuxSession: Identifiable, Equatable, Sendable, Codable {
    public let name: String
    public let windowCount: Int
    public let attachedCount: Int
    public let created: Date?
    public let lastActivity: Date?

    public var id: String { name }
    public var isAttached: Bool { attachedCount > 0 }

    public init(
        name: String,
        windowCount: Int = 0,
        attachedCount: Int = 0,
        created: Date? = nil,
        lastActivity: Date? = nil
    ) {
        self.name = name
        self.windowCount = windowCount
        self.attachedCount = attachedCount
        self.created = created
        self.lastActivity = lastActivity
    }
}

public struct TmuxWindow: Identifiable, Equatable, Sendable, Codable {
    public let sessionName: String
    public let index: Int
    public let name: String
    public let isActive: Bool
    public let paneCount: Int

    public var id: String { "\(sessionName):\(index)" }

    public init(sessionName: String, index: Int, name: String, isActive: Bool, paneCount: Int) {
        self.sessionName = sessionName
        self.index = index
        self.name = name
        self.isActive = isActive
        self.paneCount = paneCount
    }

    /// What tmux accepts as a target: `session:index`.
    public var target: String { "\(sessionName):\(index)" }
}

public struct TmuxPane: Identifiable, Equatable, Sendable, Codable {
    public let sessionName: String
    public let windowIndex: Int
    public let index: Int
    /// tmux's own id for the pane, e.g. `%3`.
    public let paneID: String
    public let title: String
    public let currentCommand: String
    public let currentPath: String
    public let isActive: Bool
    public let width: Int
    public let height: Int
    public let pid: Int

    public var id: String { paneID }

    public init(
        sessionName: String,
        windowIndex: Int,
        index: Int,
        paneID: String,
        title: String,
        currentCommand: String,
        currentPath: String,
        isActive: Bool,
        width: Int,
        height: Int,
        pid: Int
    ) {
        self.sessionName = sessionName
        self.windowIndex = windowIndex
        self.index = index
        self.paneID = paneID
        self.title = title
        self.currentCommand = currentCommand
        self.currentPath = currentPath
        self.isActive = isActive
        self.width = width
        self.height = height
        self.pid = pid
    }

    /// `session:window.index`
    public var target: String { "\(sessionName):\(windowIndex).\(index)" }
}

/// How a terminal enters a tmux session.
public enum TmuxAttachMode: Equatable, Sendable {
    /// Attach to an existing session: the terminal shows what is running there.
    case attach
    /// Create the session when it is missing and attach: a persistent session
    /// that survives a dropped connection and is re-attached by the next one.
    case newOrAttach

    public func command(session: String) -> String {
        switch self {
        case .attach:
            TmuxCommands.attach(session: session)
        case .newOrAttach:
            TmuxCommands.newSessionOrAttach(session: session)
        }
    }
}
