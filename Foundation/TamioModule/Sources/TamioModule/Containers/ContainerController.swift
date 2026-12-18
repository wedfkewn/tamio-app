//
//  ContainerController.swift
//  TamioModule
//
//  Talks to docker or podman over an already connected and authenticated
//  NSRemoteShell (the monitor session's warm shell). Synchronous, like
//  TmuxController and SystemdController: drive it from a background queue.
//
//  A host without docker and podman answers `.missing`; an unanswered check
//  is `.unknown`, never `.missing`. Query methods return nil for "could not
//  ask" and an empty array for "asked and nothing there".
//

import Foundation
import NSRemoteShell

public final class ContainerController {
    public let shell: NSRemoteShell
    public let actionTimeout: TimeInterval
    /// Why the last query came back nil when the engine said something
    /// (daemon unreachable, permission denied, …). nil after a good answer.
    public private(set) var lastError: String?

    public init(shell: NSRemoteShell, actionTimeout: TimeInterval = 60) {
        self.shell = shell
        self.actionTimeout = actionTimeout
    }

    @discardableResult
    public func run(_ command: String, timeout: TimeInterval = 15) -> String {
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

    public func availability() -> ContainerEngineAvailability {
        guard reachable else { return .unknown }
        return ContainerParser.parseAvailability(run(ContainerCommands.detect, timeout: 15))
    }

    // MARK: - Reading (nil: could not ask)

    /// Runs a query and answers its output, or nil when the engine printed an
    /// error (daemon down, permission denied): an error is "could not ask",
    /// never an empty list.
    private func query(_ command: String, timeout: TimeInterval) -> String? {
        let output = run(command, timeout: timeout)
        if let error = ContainerParser.engineError(in: output) {
            lastError = error
            return nil
        }
        lastError = nil
        return output
    }

    public func containers(_ engine: ContainerEngineKind) -> [ContainerSummary]? {
        guard reachable, let output = query(ContainerCommands.list(engine), timeout: 20) else { return nil }
        return ContainerParser.parseContainers(output)
    }

    /// `docker stats --no-stream` waits a moment for a reading; give it time.
    public func stats(_ engine: ContainerEngineKind) -> [ContainerStats]? {
        guard reachable, let output = query(ContainerCommands.stats(engine), timeout: 40) else { return nil }
        return ContainerParser.parseStats(output)
    }

    public func images(_ engine: ContainerEngineKind) -> [ContainerImage]? {
        guard reachable, let output = query(ContainerCommands.images(engine), timeout: 20) else { return nil }
        return ContainerParser.parseImages(output)
    }

    public func networks(_ engine: ContainerEngineKind) -> [ContainerNetwork]? {
        guard reachable, let output = query(ContainerCommands.networks(engine), timeout: 20) else { return nil }
        return ContainerParser.parseNetworks(output)
    }

    public func volumes(_ engine: ContainerEngineKind) -> [ContainerVolume]? {
        guard reachable, let output = query(ContainerCommands.volumes(engine), timeout: 20) else { return nil }
        return ContainerParser.parseVolumes(output)
    }

    public func composeProjects(_ engine: ContainerEngineKind) -> [ComposeProject]? {
        guard reachable, let output = query(ContainerCommands.composeProjects(engine), timeout: 20) else { return nil }
        return ContainerParser.parseComposeProjects(output)
    }

    /// nil when the shell is gone, the reference is not a container name or
    /// ID, or the output is not the expected JSON.
    public func inspect(_ engine: ContainerEngineKind, container: String) -> ContainerDetail? {
        guard reachable, let command = ContainerCommands.inspect(engine, container: container),
              let output = query(command, timeout: 20)
        else { return nil }
        return ContainerParser.parseInspect(output)
    }

    /// Logs are the container's own output: text that looks like an error
    /// there is still the answer and is returned as it came.
    public func logs(_ engine: ContainerEngineKind, container: String, lines: Int = 200, timestamps: Bool = false) -> String? {
        guard reachable, let command = ContainerCommands.logs(engine, container: container, lines: lines, timestamps: timestamps) else { return nil }
        lastError = nil
        return run(command, timeout: 30)
    }

    // MARK: - Changing (the caller confirms destructive ones first)

    @discardableResult
    public func start(_ engine: ContainerEngineKind, container: String) -> String? {
        perform(ContainerCommands.start(engine, container: container))
    }

    @discardableResult
    public func stop(_ engine: ContainerEngineKind, container: String) -> String? {
        perform(ContainerCommands.stop(engine, container: container))
    }

    @discardableResult
    public func restart(_ engine: ContainerEngineKind, container: String) -> String? {
        perform(ContainerCommands.restart(engine, container: container))
    }

    /// Removing a container is destructive: callers ask first.
    @discardableResult
    public func remove(_ engine: ContainerEngineKind, container: String, force: Bool = false) -> String? {
        perform(ContainerCommands.remove(engine, container: container, force: force))
    }

    private func perform(_ command: String?) -> String? {
        guard reachable, let command else { return nil }
        return run(command, timeout: actionTimeout)
    }
}
