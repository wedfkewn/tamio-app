//
//  TamioShortcuts.swift
//  TamioMobile
//
//  Apple Shortcuts & Siri AppIntents integration inspired by iGhostVT:
//  - Open a Ghostty terminal tab on any saved server
//  - Run a one-shot SSH command and return its output to Shortcuts
//  - Read live screen / transcript text from an active terminal tab
//  - Send text / keystrokes to an active terminal tab
//

import AppIntents
import Foundation
import MachineStatus
import MachineStatusView
import NSRemoteShell
import TamioModule

// MARK: - App Entities

struct ServerAppEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Server")
    static let defaultQuery = ServerEntityQuery()

    let id: UUID
    let name: String
    let address: String
    let group: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(name)",
            subtitle: group.isEmpty ? "\(address)" : "\(group) · \(address)",
            image: .init(systemName: "server.rack")
        )
    }
}

struct ServerEntityQuery: EntityStringQuery {
    func entities(for identifiers: [UUID]) async throws -> [ServerAppEntity] {
        await MainActor.run {
            let store = TamioStore.shared
            return identifiers.compactMap { id in
                let m = store.machineGroup[id]
                guard m.isNotPlaceholder() else { return nil }
                return ServerAppEntity(id: m.id, name: m.name, address: m.remoteAddress, group: m.group)
            }
        }
    }

    func entities(matching string: String) async throws -> [ServerAppEntity] {
        await MainActor.run {
            let machines = TamioStore.shared.machineGroup.machines
            let matched = string.isEmpty ? machines : machines.filter { $0.isQualifiedForSearch(text: string) }
            return matched.map { ServerAppEntity(id: $0.id, name: $0.name, address: $0.remoteAddress, group: $0.group) }
        }
    }

    func suggestedEntities() async throws -> [ServerAppEntity] {
        await MainActor.run {
            TamioStore.shared.machineGroup.machines
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                .map { ServerAppEntity(id: $0.id, name: $0.name, address: $0.remoteAddress, group: $0.group) }
        }
    }
}

struct TerminalSessionAppEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Terminal Session")
    static let defaultQuery = TerminalSessionEntityQuery()

    let id: UUID
    let title: String
    let isClosed: Bool

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: isClosed ? "Closed" : "Active",
            image: .init(systemName: "terminal")
        )
    }
}

struct TerminalSessionEntityQuery: EntityQuery {
    func entities(for identifiers: [UUID]) async throws -> [TerminalSessionAppEntity] {
        await MainActor.run {
            TerminalManager.shared.terminals
                .filter { identifiers.contains($0.id) }
                .map { term in
                    TerminalSessionAppEntity(
                        id: term.id,
                        title: term.machine.isNotPlaceholder() ? term.machine.name : term.navigationTitle,
                        isClosed: term.closed
                    )
                }
        }
    }

    func suggestedEntities() async throws -> [TerminalSessionAppEntity] {
        await MainActor.run {
            TerminalManager.shared.terminals.map { term in
                TerminalSessionAppEntity(
                    id: term.id,
                    title: term.machine.isNotPlaceholder() ? term.machine.name : term.navigationTitle,
                    isClosed: term.closed
                )
            }
        }
    }
}

// MARK: - Shortcut Errors

enum TamioShortcutError: Error, CustomLocalizedStringResourceConvertible {
    case serverNotFound
    case sessionNotFound
    case connectionFailed(String)
    case invalidPath

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .serverNotFound:
            "The selected server could not be found."
        case .sessionNotFound:
            "The selected terminal session is no longer open."
        case let .connectionFailed(reason):
            "Could not connect to the server: \(reason)"
        case .invalidPath:
            "Enter an absolute path that starts with /."
        }
    }
}

// MARK: - Intents

struct OpenServerTerminalIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Server Terminal"
    static let description = IntentDescription("Opens a Ghostty SSH terminal tab for the chosen server in Tamio.")
    static let openAppWhenRun = true

    @Parameter(title: "Server")
    var server: ServerAppEntity

    @Parameter(title: "Startup Command", default: "")
    var command: String

    @MainActor
    func perform() async throws -> some IntentResult {
        let machine = TamioStore.shared.machineGroup[server.id]
        guard machine.isNotPlaceholder() else { throw TamioShortcutError.serverNotFound }
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            TerminalManager.shared.begin(for: server.id, force: true)
        } else {
            TerminalManager.shared.begin(for: server.id, running: trimmed)
        }
        return .result()
    }
}

/// One-shot SSH run shared by the command and snippet intents.
private func runOneShotSSH(server: ServerAppEntity, command: String, timeoutSeconds: Int) async throws -> String {
    let store = TamioStore.shared
    let machine = store.workerMachine(for: server.id)
    guard machine.isNotPlaceholder() else { throw TamioShortcutError.serverNotFound }

    let identity = store.workerAssociatedIdentity(for: machine)
    let autoIdentities = store.workerIdentitiesForAutoAuth
    let connectTimeout = store.workerTimeoutNumber
    let execTimeout = Double(max(5, min(120, timeoutSeconds)))
    let cmd = command

    return try await withCheckedThrowingContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
            let shell = NSRemoteShell.configured(for: machine, timeout: connectTimeout)
            defer { shell.destroyPermanently() }

            let result = shell.connectAndAuthenticate(
                identity: identity,
                autoIdentities: autoIdentities,
                for: machine
            )
            guard result == .success else {
                let message = shell.hostKeyRefusal ?? shell.getLastError() ?? "Authentication failed."
                continuation.resume(throwing: TamioShortcutError.connectionFailed(message))
                return
            }
            let text = ServerStatus.downloadResultFrom(shell: shell, command: cmd, timeout: execTimeout)
            continuation.resume(returning: text)
        }
    }
}

struct RunSSHCommandIntent: AppIntent {
    static let title: LocalizedStringResource = "Run SSH Command"
    static let description = IntentDescription("Runs a shell command on a saved server over SSH and returns its output.")
    static let openAppWhenRun = false

    @Parameter(title: "Server")
    var server: ServerAppEntity

    @Parameter(title: "Command")
    var command: String

    @Parameter(title: "Timeout (seconds)", default: 20)
    var timeoutSeconds: Int

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let output = try await runOneShotSSH(server: server, command: command, timeoutSeconds: timeoutSeconds)
        return .result(value: output)
    }
}

// MARK: - Saved snippet (favourite command)

struct SnippetAppEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Snippet")
    static let defaultQuery = SnippetEntityQuery()

    let id: UUID
    let name: String
    let group: String
    let code: String

    init(_ snippet: RDSnippet) {
        id = snippet.id
        name = snippet.name
        group = snippet.group
        code = snippet.code
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(name)",
            subtitle: group.isEmpty ? "\(code)" : "\(group) · \(code)",
            image: .init(systemName: "chevron.left.forwardslash.chevron.right")
        )
    }
}

struct SnippetEntityQuery: EntityStringQuery {
    func entities(for identifiers: [UUID]) async throws -> [SnippetAppEntity] {
        await MainActor.run {
            TamioStore.shared.snippetGroup.snippets
                .filter { identifiers.contains($0.id) }
                .map(SnippetAppEntity.init)
        }
    }

    func entities(matching string: String) async throws -> [SnippetAppEntity] {
        await MainActor.run {
            let all = TamioStore.shared.snippetGroup.snippets
            let matched = string.isEmpty ? all : all.filter { $0.isQualifiedForSearch(text: string) }
            return matched.map(SnippetAppEntity.init)
        }
    }

    func suggestedEntities() async throws -> [SnippetAppEntity] {
        await MainActor.run {
            let all = TamioStore.shared.snippetGroup.snippets
            return (all.filter(\.isPinned) + all.filter { !$0.isPinned }).map(SnippetAppEntity.init)
        }
    }
}

struct RunFavoriteSnippetIntent: AppIntent {
    static let title: LocalizedStringResource = "Run Favorite Snippet"
    static let description = IntentDescription("Runs a saved snippet (a starred command) on a server over SSH and returns its output.")
    static let openAppWhenRun = false

    @Parameter(title: "Snippet")
    var snippet: SnippetAppEntity

    @Parameter(title: "Server")
    var server: ServerAppEntity

    @Parameter(title: "Timeout (seconds)", default: 30)
    var timeoutSeconds: Int

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let output = try await runOneShotSSH(server: server, command: snippet.code, timeoutSeconds: timeoutSeconds)
        return .result(value: output)
    }
}

// MARK: - Server status

struct GetServerStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Server Status"
    static let description = IntentDescription("Returns the latest live CPU, memory, disk and load readings for a saved server.")
    static let openAppWhenRun = false

    @Parameter(title: "Server")
    var server: ServerAppEntity

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard TamioStore.shared.machineGroup[server.id].isNotPlaceholder() else {
            throw TamioShortcutError.serverNotFound
        }
        guard let session = LiveStatusCenter.shared.session(for: server.id), session.status.hasData else {
            return .result(value: String(localized: "No live status is available for this server yet. Open Tamio and enable Live Server Status."))
        }
        let status = session.status
        let host = status.system.hostname.isEmpty ? server.address : status.system.hostname
        let lines: [String] = [
            String(format: String(localized: "Host: %@"), host),
            String(format: String(localized: "CPU %.0f%%"), Double(status.processor.summary.sumUsed)),
            String(format: String(localized: "Memory %.0f%%"), status.memoryUsedPercent),
            String(format: String(localized: "Disk %.0f%%"), status.primaryDiskUsedPercent),
            String(format: String(localized: "Load average: %.2f %.2f %.2f"), status.system.load1, status.system.load5, status.system.load15),
        ]
        return .result(value: lines.joined(separator: "\n"))
    }
}

// MARK: - Open a remote directory

struct OpenRemoteDirectoryIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Remote Directory"
    static let description = IntentDescription("Opens the SFTP file browser at a folder on a saved server.")
    static let openAppWhenRun = true

    @Parameter(title: "Server")
    var server: ServerAppEntity

    @Parameter(title: "Path", default: "/")
    var path: String

    @MainActor
    func perform() async throws -> some IntentResult {
        guard TamioStore.shared.machineGroup[server.id].isNotPlaceholder() else {
            throw TamioShortcutError.serverNotFound
        }
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved = trimmed.isEmpty ? "/" : trimmed
        guard resolved.hasPrefix("/"), !resolved.contains("\n"), !resolved.contains("\u{0}") else {
            throw TamioShortcutError.invalidPath
        }
        ServerActions.openFiles(server.id, initialPath: resolved)
        return .result()
    }
}

struct ReadTerminalOutputIntent: AppIntent {
    static let title: LocalizedStringResource = "Read Terminal Output"
    static let description = IntentDescription("Captures visible screen text or scrollback transcript from an open Tamio terminal.")
    static let openAppWhenRun = false

    @Parameter(title: "Terminal Session")
    var session: TerminalSessionAppEntity

    @Parameter(title: "Include Full Scrollback", default: false)
    var fullTranscript: Bool

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let term = TerminalManager.shared.terminals.first(where: { $0.id == session.id }) else {
            throw TamioShortcutError.sessionNotFound
        }
        let text: String = if fullTranscript {
            term.termInterface.readTranscript()
        } else {
            term.termInterface.readViewportText() ?? term.termInterface.readTranscript()
        }
        return .result(value: text)
    }
}

struct SendTerminalInputIntent: AppIntent {
    static let title: LocalizedStringResource = "Send Input to Terminal"
    static let description = IntentDescription("Sends text to an active Tamio terminal session.")
    static let openAppWhenRun = false

    @Parameter(title: "Terminal Session")
    var session: TerminalSessionAppEntity

    @Parameter(title: "Text")
    var text: String

    @Parameter(title: "Press Return", default: true)
    var pressReturn: Bool

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let term = TerminalManager.shared.terminals.first(where: { $0.id == session.id }) else {
            throw TamioShortcutError.sessionNotFound
        }
        let payload = pressReturn ? text + "\n" : text
        term.termInterface.sendInputText(payload)
        return .result()
    }
}

// MARK: - App Shortcuts Provider

struct TamioAppShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenServerTerminalIntent(),
            phrases: [
                "Open terminal in \(.applicationName)",
                "Connect to \(\.$server) in \(.applicationName)",
            ],
            shortTitle: "Open Terminal",
            systemImageName: "terminal"
        )
        AppShortcut(
            intent: RunSSHCommandIntent(),
            phrases: [
                "Run SSH command in \(.applicationName)",
                "Run command on \(\.$server) in \(.applicationName)",
            ],
            shortTitle: "Run SSH Command",
            systemImageName: "chevron.left.forwardslash.chevron.right"
        )
        AppShortcut(
            intent: ReadTerminalOutputIntent(),
            phrases: [
                "Read terminal output in \(.applicationName)",
            ],
            shortTitle: "Read Terminal Output",
            systemImageName: "doc.text.magnifyingglass"
        )
        AppShortcut(
            intent: RunFavoriteSnippetIntent(),
            phrases: [
                "Run favorite snippet in \(.applicationName)",
                "Run \(\.$snippet) on \(\.$server) in \(.applicationName)",
            ],
            shortTitle: "Run Favorite Snippet",
            systemImageName: "star.fill"
        )
        AppShortcut(
            intent: GetServerStatusIntent(),
            phrases: [
                "Get server status in \(.applicationName)",
                "Check \(\.$server) status in \(.applicationName)",
            ],
            shortTitle: "Get Server Status",
            systemImageName: "waveform.path.ecg"
        )
        AppShortcut(
            intent: OpenRemoteDirectoryIntent(),
            phrases: [
                "Open remote directory in \(.applicationName)",
                "Browse files on \(\.$server) in \(.applicationName)",
            ],
            shortTitle: "Open Remote Directory",
            systemImageName: "folder"
        )
    }
}
