//
//  TerminalManager.swift
//  TamioMobile
//
//  Manages active SSH terminal sessions, network-recovery auto-reconnect,
//  custom keyboard bar updates, background grace, and Live Activities sync.
//

import Combine
import SwiftUI
import TamioModule

@MainActor
class TerminalManager: ObservableObject {
    static let shared = TerminalManager()

    @Published var terminals: [TerminalContext] = [] {
        didSet {
            BackgroundGraceController.noteSessionsChanged()
            SessionActivityController.shared.sync()
        }
    }

    @Published var activeTerminalID: UUID? {
        didSet {
            guard activeTerminalID != oldValue else { return }
            SessionActivityController.shared.sync()
        }
    }

    private var observers: [NSObjectProtocol] = []
    /// Servers whose addresses are being probed before their terminal opens.
    private var autoSelecting: Set<RDMachine.ID> = []

    private init() {
        TerminalInterface.uiHandler = IOSTerminalUIHandler()
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: KeyboardBarStore.didChange, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    for term in TerminalManager.shared.terminals {
                        term.applyKeyboardBar()
                    }
                }
            },
            center.addObserver(forName: NetworkPathWatcher.pathDidChange, object: nil, queue: .main) { note in
                let satisfied = (note.userInfo?[NetworkPathWatcher.isSatisfiedKey] as? Bool) ?? true
                MainActor.assumeIsolated {
                    guard satisfied, MobileTerminalPreferences.autoReconnect else { return }
                    TerminalManager.shared.reconnectDroppedSessions()
                }
            },
        ]
    }

    func begin(for machineId: RDMachine.ID, force: Bool = false) {
        assert(Thread.isMainThread, "accessing to property terminals requires main thread")
        if !force {
            for terminal in terminals where terminal.machine.id == machineId {
                UIBridge.requiresConfirmation(
                    message: String(localized: "Another terminal for this machine is already running")
                ) { confirmed in
                    guard confirmed else { return }
                    self.begin(for: machineId, force: true)
                }
                return
            }
        }
        let machine = TamioStore.shared.machineGroup[machineId]
        guard machine.isNotPlaceholder() else {
            UIBridge.presentError(with: String(localized: "Unknown Bad Data"))
            return
        }
        // A server with several addresses (public / LAN / Tailscale) first
        // probes them all and dials the fastest that answers.
        if machine.endpointCandidates().count > 1, AddressSelectionStore.shared.selection(for: machineId) == nil {
            guard !autoSelecting.contains(machineId) else { return }
            autoSelecting.insert(machineId)
            Task { [weak self] in
                let selection = await Task.detached(priority: .userInitiated) {
                    AddressAutoSelector.select(machine: machine, timeout: 1.0)
                }.value
                if let selection {
                    AddressSelectionStore.shared.record(selection, for: machineId)
                }
                self?.autoSelecting.remove(machineId)
                self?.startTerminal(for: machine)
            }
            return
        }
        startTerminal(for: machine)
    }

    private func startTerminal(for machine: RDMachine) {
        let object = TerminalContext(machine: machine)
        SSHFlightCoordinator.shared.launch(for: machine, contextID: object.id)
        TamioStore.shared.storeRecentIfNeeded(from: machine.id)
        terminals.append(object)
        activeTerminalID = object.id
    }

    func begin(for machineId: RDMachine.ID, running command: String) {
        let machine = TamioStore.shared.machineGroup[machineId]
        guard machine.isNotPlaceholder() else {
            UIBridge.presentError(with: String(localized: "Unknown Bad Data"))
            return
        }
        let object = TerminalContext(machine: machine)
        object.initialCommand = command
        SSHFlightCoordinator.shared.launch(for: machine, contextID: object.id)
        TamioStore.shared.storeRecentIfNeeded(from: machineId)
        terminals.append(object)
        activeTerminalID = object.id
    }

    func begin(for command: SSHCommandReader, force: Bool = false) {
        assert(Thread.isMainThread, "accessing to property terminals requires main thread")
        if !force {
            for terminal in terminals where terminal.command == command {
                UIBridge.requiresConfirmation(
                    message: String(localized: "Another terminal for this command is already running")
                ) { confirmed in
                    guard confirmed else { return }
                    self.begin(for: command, force: true)
                }
                return
            }
        }
        let object = TerminalContext(command: command)
        terminals.append(object)
        activeTerminalID = object.id
    }

    func end(for contextId: UUID) {
        onMainThread { [self] in
            SSHFlightCoordinator.shared.dismiss(contextID: contextId)
            guard let index = terminals.firstIndex(where: { $0.id == contextId }) else { return }
            let term = terminals.remove(at: index)
            term.processShutdown()
            term.destroyedSession = true
            if activeTerminalID == contextId {
                activeTerminalID = terminals.last?.id
            }
        }
    }

    func reconnectDroppedSessions() {
        for terminal in terminals where terminal.closed && !terminal.destroyedSession {
            terminal.reconnect()
        }
    }

    func neighbor(of id: UUID, delta: Int) -> TerminalContext? {
        guard terminals.count > 1, let idx = terminals.firstIndex(where: { $0.id == id }) else { return nil }
        let next = (idx + delta + terminals.count) % terminals.count
        return terminals[next]
    }
}
