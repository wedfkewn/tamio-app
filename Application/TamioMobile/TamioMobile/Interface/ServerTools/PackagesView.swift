//
//  PackagesView.swift
//  TamioMobile
//
//  Software packages: apt (dpkg), pacman and dnf (rpm) are detected on the
//  server. Reading distinguishes "asked, empty" from "could not ask" (the
//  tool's own message is shown); installing, removing and upgrading run
//  non-interactively, and when a tool asks a question the command is handed
//  to a terminal instead of being reported as done.
//

import MachineStatusView
import NSRemoteShell
import SwiftUI
import TamioModule

private struct PackageLoad: Sendable {
    let availability: PackageManagerAvailability
    let installed: [InstalledPackage]?
    let upgradable: [PackageUpdate]?
    let error: String?
}

@MainActor
private final class PackagesModel: ObservableObject {
    enum State: Equatable {
        case loading
        case unknown
        case missing
        case failed(String)
        case ready(kind: PackageManagerKind)
    }

    enum Tab: String, CaseIterable, Identifiable {
        case installed
        case upgradable

        var id: String { rawValue }
        var title: String { self == .installed ? String(localized: "Installed") : String(localized: "Upgradable") }
    }

    @Published private(set) var state: State = .loading
    @Published var tab: Tab = .installed
    @Published private(set) var installed: [InstalledPackage]?
    @Published private(set) var upgradable: [PackageUpdate]?
    @Published private(set) var readError: String?
    @Published var query = ""
    @Published private(set) var busy = false
    @Published private(set) var notice: OpsNotice?
    /// A command the tool refused to finish unattended; offer it in a terminal.
    @Published private(set) var terminalCommand: String?

    var kind: PackageManagerKind? {
        if case let .ready(kind) = state { return kind }
        return nil
    }

    func load(_ session: MonitorSession) async {
        if kind == nil { state = .loading }
        let load = await opsWithShell(session) { shell -> PackageLoad in
            let controller = PackageController(shell: shell)
            let availability = controller.availability()
            guard case let .available(aKind) = availability else {
                return PackageLoad(availability: availability, installed: nil, upgradable: nil, error: nil)
            }
            let installed = controller.installed(aKind)
            let installedError = installed == nil ? controller.lastError : nil
            let upgradable = controller.upgradable(aKind)
            let upgradableError = upgradable == nil ? controller.lastError : nil
            return PackageLoad(availability: availability, installed: installed, upgradable: upgradable, error: installedError ?? upgradableError)
        }
        guard let load else {
            state = .failed(String(localized: "The server did not answer."))
            return
        }
        switch load.availability {
        case let .available(aKind):
            state = .ready(kind: aKind)
            installed = load.installed
            upgradable = load.upgradable
            readError = load.error
        case .missing:
            state = .missing
        case .unknown:
            state = .unknown
        }
    }

    func filteredInstalled() -> [InstalledPackage] {
        let list = installed ?? []
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return list }
        return list.filter { $0.name.lowercased().contains(needle) }
    }

    func filteredUpgradable() -> [PackageUpdate] {
        let list = upgradable ?? []
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return list }
        return list.filter { $0.name.lowercased().contains(needle) }
    }

    // MARK: - Actions

    func install(_ names: [String], session: MonitorSession) async {
        guard let kind else { return }
        let command = PackageCommands.install(kind, names)
        await act(command: command, session: session) { shell in
            PackageController(shell: shell).install(kind, names)
        }
    }

    func remove(_ name: String, session: MonitorSession) async {
        guard let kind else { return }
        let command = PackageCommands.remove(kind, [name])
        await act(command: command, session: session) { shell in
            PackageController(shell: shell).remove(kind, [name])
        }
    }

    func upgradeAll(session: MonitorSession) async {
        guard let kind else { return }
        let command = PackageCommands.upgradeAll(kind)
        await act(command: command, session: session) { shell in
            PackageController(shell: shell).upgradeAll(kind)
        }
    }

    func refreshIndex(session: MonitorSession) async {
        guard let kind, let command = PackageCommands.refreshIndex(kind) else { return }
        await act(command: command, session: session) { shell in
            PackageController(shell: shell).refreshIndex(kind)
        }
    }

    private func act(command: String?, session: MonitorSession, _ work: @escaping @Sendable (NSRemoteShell) -> String?) async {
        guard !busy, let command else {
            notice = OpsNotice(text: String(localized: "This package tool does not offer that action."), isError: true)
            return
        }
        busy = true
        defer { busy = false }
        terminalCommand = nil
        let opsToken = OpsLiveActivityCenter.shared.begin(title: String(localized: "Package operation"), detail: command, step: 0, steps: 0)
        var opsOK = true
        defer {
            OpsLiveActivityCenter.shared.finish(token: opsToken,
                                                detail: String(localized: "Package operation finished"),
                                                phase: opsOK ? .completed : .failed)
        }
        let output = await opsWithShell(session) { shell -> String in work(shell) ?? "" }
        guard let output else {
            opsOK = false
            notice = OpsNotice(text: String(localized: "The server did not answer."), isError: true)
            return
        }
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if PackageParser.needsTerminal(output) {
            opsOK = false
            terminalCommand = command
            notice = OpsNotice(text: String(localized: "The tool stopped to ask a question. Run the command in a terminal to answer it.") + "\n" + text, isError: true)
            return
        }
        let failed = text.lowercased().contains("e: ") && text.lowercased().contains("unable")
        if failed { opsOK = false }
        if text.isEmpty {
            notice = OpsNotice(text: String(localized: "The server did not answer."), isError: true)
        } else {
            notice = OpsNotice(text: text, isError: failed)
        }
        await load(session)
    }
}

struct PackagesView: View {
    let session: MonitorSession
    @StateObject private var model = PackagesModel()
    @Environment(\.serverActions) private var actions
    @State private var pendingRemove: InstalledPackage?
    @State private var confirmingUpgradeAll = false
    @State private var installName = ""

    var body: some View {
        Group {
            switch model.state {
            case .loading:
                ProgressView("Looking for a package manager…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .appleGroupedBackground()
            case .missing:
                OpsStateView(
                    systemImage: "shippingbox",
                    title: "No Package Manager",
                    message: String(localized: "apt, pacman and dnf were not found on this server.")
                )
                .appleGroupedBackground()
            case .unknown:
                OpsStateView(
                    systemImage: "questionmark.circle",
                    title: "Unknown",
                    message: String(localized: "Could not tell which package manager this server uses. Check the connection and try again."),
                    retry: { Task { await model.load(session) } }
                )
                .appleGroupedBackground()
            case let .failed(message):
                OpsStateView(
                    systemImage: "exclamationmark.triangle",
                    title: "Could Not Read Packages",
                    message: message,
                    retry: { Task { await model.load(session) } }
                )
                .appleGroupedBackground()
            case let .ready(kind):
                content(kind: kind)
            }
        }
        .navigationTitle("Packages")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $model.query, prompt: Text("Search packages"))
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    Task { await model.refreshIndex(session: session) }
                } label: {
                    Label("Refresh Index", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(model.kind == nil || model.busy)
                Button {
                    Task { await model.load(session) }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
        }
        .confirmationDialog(
            pendingRemove.map { String(format: String(localized: "Remove %@?"), $0.name) } ?? "",
            isPresented: Binding(get: { pendingRemove != nil }, set: { if !$0 { pendingRemove = nil } }),
            titleVisibility: .visible
        ) {
            if let package = pendingRemove {
                Button("Remove", role: .destructive) {
                    pendingRemove = nil
                    Task { await model.remove(package.name, session: session) }
                }
            }
            Button("Cancel", role: .cancel) { pendingRemove = nil }
        } message: {
            if let package = pendingRemove {
                Text(String(format: String(localized: "%@ %@ will be uninstalled. Packages that depend on it may be removed as well."), package.name, package.version))
            }
        }
        .confirmationDialog(
            String(localized: "Upgrade all packages?"),
            isPresented: $confirmingUpgradeAll,
            titleVisibility: .visible
        ) {
            Button("Upgrade All") { Task { await model.upgradeAll(session: session) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            let count = model.upgradable?.count ?? 0
            Text(String(format: String(localized: "This upgrades %lld packages to their newest versions. Services using them may restart."), Int64(count)))
        }
        .task { await model.load(session) }
    }

    @ViewBuilder
    private func content(kind: PackageManagerKind) -> some View {
        List {
            Section {
                Picker("Section", selection: $model.tab) {
                    ForEach(PackagesModel.Tab.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .listRowBackground(Color.clear)
            } header: {
                Text(kind.rawValue)
            }

            if let notice = model.notice {
                Section {
                    OpsNoticeBar(notice: notice)
                    if let command = model.terminalCommand {
                        Button {
                            actions.openTerminalRunning(session.machine.id, command)
                        } label: {
                            Label("Open in Terminal", systemImage: "terminal")
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
            }

            if let readError = model.readError {
                Section {
                    OpsNoticeBar(notice: OpsNotice(text: readError, isError: true))
                }
            }

            Section {
                HStack(spacing: 8) {
                    TextField("Package name", text: $installName)
                        .font(.body.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button {
                        let names = installName.split(whereSeparator: \.isWhitespace).map(String.init)
                        guard !names.isEmpty, names.allSatisfy(PackageCommands.isValidPackageName) else {
                            return
                        }
                        installName = ""
                        Task { await model.install(names, session: session) }
                    } label: {
                        Text("Install")
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.busy || installName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } footer: {
                Text("Names only: letters, digits and + . _ - : @. A name that starts with - is refused.")
            }

            switch model.tab {
            case .installed:
                installedSection
            case .upgradable:
                upgradableSection
            }
        }
        .listStyle(.insetGrouped)
    }

    @ViewBuilder
    private var installedSection: some View {
        if let installed = model.installed {
            let rows = model.filteredInstalled()
            if installed.isEmpty {
                Section { Text("No packages are reported as installed.").font(.footnote).foregroundStyle(.secondary) }
            } else if rows.isEmpty {
                Section { Text("No results").font(.footnote).foregroundStyle(.secondary) }
            } else {
                Section {
                    ForEach(rows) { package in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(package.name)
                                    .font(.caption.monospaced().weight(.semibold))
                                    .lineLimit(1)
                                Text(package.version + (package.details.map { "  ·  \($0)" } ?? ""))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Button(role: .destructive) {
                                pendingRemove = package
                            } label: {
                                Image(systemName: "trash").font(.caption)
                            }
                            .buttonStyle(.borderless)
                            .disabled(model.busy)
                        }
                    }
                } header: {
                    Text(String(format: String(localized: "%lld of %lld"), Int64(rows.count), Int64(installed.count)))
                        .font(.caption.monospacedDigit())
                }
            }
        }
    }

    @ViewBuilder
    private var upgradableSection: some View {
        if let upgradable = model.upgradable {
            let rows = model.filteredUpgradable()
            Section {
                Button {
                    confirmingUpgradeAll = true
                } label: {
                    Label("Upgrade All", systemImage: "arrow.up.circle")
                }
                .disabled(model.busy || upgradable.isEmpty)
            } footer: {
                Text(String(format: String(localized: "%lld packages can be upgraded on this server."), Int64(upgradable.count)))
            }
            if rows.isEmpty {
                Section { Text(upgradable.isEmpty ? String(localized: "Everything is up to date.") : String(localized: "No results")).font(.footnote).foregroundStyle(.secondary) }
            } else {
                Section {
                    ForEach(rows) { update in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(update.name)
                                .font(.caption.monospaced().weight(.semibold))
                                .lineLimit(1)
                            Text(verbatim: "\(update.currentVersion ?? "—") → \(update.candidateVersion)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
    }
}
