//
//  PackageController.swift
//  TamioModule
//
//  Reads installed / upgradable packages and runs install, remove and
//  upgrade over an already connected NSRemoteShell. Synchronous like the
//  other ops controllers; call it from a background queue. Queries answer
//  nil for "could not ask" and [] for "asked, nothing there".
//

import Foundation
import NSRemoteShell

public final class PackageController {
    public let shell: NSRemoteShell
    public let queryTimeout: TimeInterval
    /// Installs and upgrades can take minutes.
    public let actionTimeout: TimeInterval
    /// Why the last read came back nil when the tool said something.
    public private(set) var lastError: String?

    public init(shell: NSRemoteShell, queryTimeout: TimeInterval = 30, actionTimeout: TimeInterval = 600) {
        self.shell = shell
        self.queryTimeout = queryTimeout
        self.actionTimeout = actionTimeout
    }

    @discardableResult
    public func run(_ command: String, timeout: TimeInterval = 30) -> String {
        guard shell.isConnected, shell.isAuthenticated else { return "" }
        var output = ""
        shell.beginExecute(
            withCommand: command,
            withTimeout: NSNumber(value: timeout),
            withOnCreate: {},
            withOutput: { output.append($0) },
            withContinuationHandler: nil
        )
        return output
    }

    private var reachable: Bool {
        shell.isConnected && shell.isAuthenticated
    }

    public func availability() -> PackageManagerAvailability {
        guard reachable else { return .unknown }
        return PackageParser.parseAvailability(run(PackageCommands.detect, timeout: 15))
    }

    public func installed(_ kind: PackageManagerKind) -> [InstalledPackage]? {
        guard reachable, case let .ok(text) = read(PackageCommands.list(kind)) else { return nil }
        return PackageParser.parseInstalled(kind, text)
    }

    public func upgradable(_ kind: PackageManagerKind) -> [PackageUpdate]? {
        guard reachable, case let .ok(text) = read(PackageCommands.upgradable(kind)) else { return nil }
        return PackageParser.parseUpgradable(kind, text)
    }

    /// A read answers `packages-ok` + output or `packages-error` + message:
    /// a failure sets lastError and returns nil, never an empty list.
    private func read(_ command: String) -> PackageParser.Probe {
        switch PackageParser.parseProbe(run(command, timeout: queryTimeout)) {
        case let .ok(text):
            lastError = nil
            return .ok(text)
        case let .failed(message):
            lastError = message
            return .failed(message)
        }
    }

    // MARK: - Actions (the caller confirms remove / upgrade-all first)

    @discardableResult
    public func install(_ kind: PackageManagerKind, _ names: [String]) -> String? {
        perform(PackageCommands.install(kind, names))
    }

    @discardableResult
    public func remove(_ kind: PackageManagerKind, _ names: [String]) -> String? {
        perform(PackageCommands.remove(kind, names))
    }

    @discardableResult
    public func upgradeAll(_ kind: PackageManagerKind) -> String? {
        perform(PackageCommands.upgradeAll(kind))
    }

    @discardableResult
    public func refreshIndex(_ kind: PackageManagerKind) -> String? {
        guard let command = PackageCommands.refreshIndex(kind) else { return nil }
        return perform(command)
    }

    /// Whether the tool stopped to ask something: the caller then hands the
    /// command to the terminal instead of reporting success.
    public func needsTerminal(_ output: String) -> Bool {
        PackageParser.needsTerminal(output)
    }

    private func perform(_ command: String?) -> String? {
        guard reachable, let command else { return nil }
        return run(command, timeout: actionTimeout)
    }
}
