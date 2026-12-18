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

    public func containers(_ engine: ContainerEngineKind) -> [ContainerSummary]? {
        guard reachable else { return nil }
        return ContainerParser.parseContainers(run(ContainerCommands.list(engine), timeout: 20))
    }

    /// `docker stats --no-stream` waits a moment for a reading; give it time.
    public func stats(_ engine: ContainerEngineKind) -> [ContainerStats]? {
        guard reachable else { return nil }
        return ContainerParser.parseStats(run(ContainerCommands.stats(engine), timeout: 40))
    }

    public func images(_ engine: ContainerEngineKind) -> [ContainerImage]? {
        guard reachable else { return nil }
        return ContainerParser.parseImages(run(ContainerCommands.images(engine), timeout: 20))
    }

    public func networks(_ engine: ContainerEngineKind) -> [ContainerNetwork]? {
        guard reachable else { return nil }
        return ContainerParser.parseNetworks(run(ContainerCommands.networks(engine), timeout: 20))
    }

    public func volumes(_ engine: ContainerEngineKind) -> [ContainerVolume]? {
        guard reachable else { return nil }
        return ContainerParser.parseVolumes(run(ContainerCommands.volumes(engine), timeout: 20))
    }

    public func composeProjects(_ engine: ContainerEngineKind) -> [ComposeProject]? {
        guard reachable else { return nil }
        return ContainerParser.parseComposeProjects(run(ContainerCommands.composeProjects(engine), timeout: 20))
    }

    /// nil when the shell is gone, the reference is not a container name or
    /// ID, or the output is not the expected JSON.
    public func inspect(_ engine: ContainerEngineKind, container: String) -> ContainerDetail? {
        guard reachable, let command = ContainerCommands.inspect(engine, container: container) else { return nil }
        return ContainerParser.parseInspect(run(command, timeout: 20))
    }

    public func logs(_ engine: ContainerEngineKind, container: String, lines: Int = 200, timestamps: Bool = false) -> String? {
        guard reachable, let command = ContainerCommands.logs(engine, container: container, lines: lines, timestamps: timestamps) else { return nil }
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
