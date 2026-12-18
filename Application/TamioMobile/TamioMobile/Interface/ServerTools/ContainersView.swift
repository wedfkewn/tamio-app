//
//  ContainersView.swift
//  TamioMobile
//
//  Docker / Podman on the server: containers (start, stop, restart, remove
//  with a confirmation, logs, inspect), images, networks, volumes and
//  Compose projects. The engine is detected on the host; a daemon that
//  cannot be reached is an error with the engine's own words, not an empty
//  list.
//

import MachineStatusView
import SwiftUI
import TamioModule

private struct ContainersSnapshot: Sendable {
    let availability: ContainerEngineAvailability
    let containers: [ContainerSummary]?
    let containersError: String?
    let images: [ContainerImage]?
    let networks: [ContainerNetwork]?
    let volumes: [ContainerVolume]?
    let compose: [ComposeProject]?
}

@MainActor
private final class ContainersModel: ObservableObject {
    enum State: Equatable {
        case loading
        case unknown
        case missing
        case failed(String)
        case ready(engine: ContainerEngineKind, version: String?)
    }

    enum Tab: String, CaseIterable, Identifiable {
        case containers
        case images
        case networks
        case volumes
        case compose

        var id: String { rawValue }

        var title: String {
            switch self {
            case .containers: String(localized: "Containers")
            case .images: String(localized: "Images")
            case .networks: String(localized: "Networks")
            case .volumes: String(localized: "Volumes")
            case .compose: String(localized: "Compose")
            }
        }
    }

    @Published private(set) var state: State = .loading
    @Published var tab: Tab = .containers
    @Published private(set) var containers: [ContainerSummary] = []
    @Published private(set) var containersError: String?
    @Published private(set) var images: [ContainerImage] = []
    @Published private(set) var networks: [ContainerNetwork] = []
    @Published private(set) var volumes: [ContainerVolume] = []
    @Published private(set) var compose: [ComposeProject] = []
    @Published private(set) var notice: OpsNotice?
    @Published private(set) var busy: String?

    var engine: ContainerEngineKind? {
        if case let .ready(engine, _) = state { return engine }
        return nil
    }

    func load(_ session: MonitorSession) async {
        if engine == nil { state = .loading }
        let snapshot = await opsWithShell(session) { shell -> ContainersSnapshot in
            let controller = ContainerController(shell: shell)
            let availability = controller.availability()
            guard case let .available(engine, version) = availability else {
                return ContainersSnapshot(availability: availability, containers: nil, containersError: nil, images: nil, networks: nil, volumes: nil, compose: nil)
            }
            let containers = controller.containers(engine)
            let error = controller.lastError
            return ContainersSnapshot(
                availability: availability,
                containers: containers,
                containersError: error,
                images: controller.images(engine),
                networks: controller.networks(engine),
                volumes: controller.volumes(engine),
                compose: controller.composeProjects(engine)
            )
        }
        guard let snapshot else {
            state = .failed(String(localized: "The server did not answer."))
            return
        }
        switch snapshot.availability {
        case let .available(engine, version):
            state = .ready(engine: engine, version: version)
            containers = snapshot.containers ?? []
            containersError = snapshot.containersError
            images = snapshot.images ?? []
            networks = snapshot.networks ?? []
            volumes = snapshot.volumes ?? []
            compose = snapshot.compose ?? []
        case .missing:
            state = .missing
        case .unknown:
            state = .unknown
        }
    }

    /// Runs one container action and reports what the engine printed.
    func perform(_ verb: ContainerVerb, on container: ContainerSummary, session: MonitorSession, force: Bool = false) async {
        guard busy == nil, let engine else { return }
        busy = container.id
        defer { busy = nil }
        let name = container.name
        let reply = await opsWithShell(session) { shell -> OpsReply in
            let controller = ContainerController(shell: shell)
            switch verb {
            case .start: return OpsReply(output: controller.start(engine, container: name))
            case .stop: return OpsReply(output: controller.stop(engine, container: name))
            case .restart: return OpsReply(output: controller.restart(engine, container: name))
            case .remove: return OpsReply(output: controller.remove(engine, container: name, force: force))
            }
        }
        guard let reply, let output = reply.output else {
            notice = OpsNotice(text: String(localized: "The server did not answer."), isError: true)
            return
        }
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        let failed = text.contains("Error response from daemon") || text.contains("permission denied") || text.contains("command not found")
        notice = OpsNotice(text: text.isEmpty ? "\(verb.title) \(name)" : text, isError: failed)
        await load(session)
    }
}

enum ContainerVerb: String, CaseIterable, Identifiable, Sendable {
    case start
    case stop
    case restart
    case remove

    var id: String { rawValue }

    var title: String {
        switch self {
        case .start: String(localized: "Start")
        case .stop: String(localized: "Stop")
        case .restart: String(localized: "Restart")
        case .remove: String(localized: "Remove")
        }
    }
}

struct ContainersView: View {
    let session: MonitorSession
    @StateObject private var model = ContainersModel()
    @State private var pendingVerb: ContainerVerb?
    @State private var pendingContainer: ContainerSummary?

    var body: some View {
        Group {
            switch model.state {
            case .loading:
                ProgressView("Looking for Docker or Podman…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .appleGroupedBackground()
            case .missing:
                OpsStateView(
                    systemImage: "shippingbox",
                    title: "No Container Engine",
                    message: String(localized: "Docker and Podman are not installed on this server.")
                )
                .appleGroupedBackground()
            case .unknown:
                OpsStateView(
                    systemImage: "questionmark.circle",
                    title: "Unknown",
                    message: String(localized: "Could not tell whether this server has Docker or Podman. Check the connection and try again."),
                    retry: { Task { await model.load(session) } }
                )
                .appleGroupedBackground()
            case let .failed(message):
                OpsStateView(
                    systemImage: "exclamationmark.triangle",
                    title: "Could Not Read Containers",
                    message: message,
                    retry: { Task { await model.load(session) } }
                )
                .appleGroupedBackground()
            case let .ready(engine, version):
                content(engine: engine, version: version)
            }
        }
        .navigationTitle("Containers")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await model.load(session) }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
        }
        .task { await model.load(session) }
        .confirmationDialog(
            pendingVerb == .remove && pendingContainer != nil
                ? String(localized: "Remove this container?")
                : "",
            isPresented: Binding(get: { pendingVerb != nil && pendingContainer != nil }, set: { if !$0 { pendingVerb = nil; pendingContainer = nil } }),
            titleVisibility: .visible,
            presenting: pendingContainer
        ) { container in
            if pendingVerb == .remove {
                Button("Remove", role: .destructive) { run(.remove, container, force: false) }
                Button("Force Remove", role: .destructive) { run(.remove, container, force: true) }
            } else if let verb = pendingVerb {
                Button(verb.title) { run(verb, container) }
            }
            Button("Cancel", role: .cancel) { pendingVerb = nil; pendingContainer = nil }
        } message: { container in
            if pendingVerb == .remove {
                Text(String(localized: "The container is deleted. Its image and volumes stay unless you remove them. Force also kills a running container."))
            } else {
                Text(container.name)
            }
        }
    }

    @ViewBuilder
    private func content(engine: ContainerEngineKind, version: String?) -> some View {
        let header = engine.rawValue.capitalized + (version.map { " \($0)" } ?? "")
        List {
            Section {
                Picker("Section", selection: $model.tab) {
                    ForEach(ContainersModel.Tab.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .listRowBackground(Color.clear)
            } header: {
                Text(header)
            }

            if let notice = model.notice {
                Section { OpsNoticeBar(notice: notice) }
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
            }

            switch model.tab {
            case .containers:
                containersSection(engine: engine)
            case .images:
                plainSection(model.images.map { "\($0.reference)  ·  \($0.size)" }, empty: String(localized: "No images on this server."))
            case .networks:
                plainSection(model.networks.map { "\($0.name)  ·  \($0.driver)  ·  \($0.scope)" }, empty: String(localized: "No networks on this server."))
            case .volumes:
                plainSection(model.volumes.map { "\($0.name)  ·  \($0.driver)" }, empty: String(localized: "No volumes on this server."))
            case .compose:
                plainSection(model.compose.map { "\($0.name)  ·  \($0.status)" }, empty: String(localized: "No Compose projects on this server."))
            }
        }
        .listStyle(.insetGrouped)
    }

    @ViewBuilder
    private func containersSection(engine: ContainerEngineKind) -> some View {
        if let error = model.containersError {
            Section {
                OpsNoticeBar(notice: OpsNotice(text: error, isError: true))
            }
        } else if model.containers.isEmpty {
            Section {
                Text("No containers on this server.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } else {
            Section {
                ForEach(model.containers) { container in
                    containerRow(container, engine: engine)
                }
            }
        }
    }

    @ViewBuilder
    private func plainSection(_ lines: [String], empty: String) -> some View {
        if lines.isEmpty {
            Section {
                Text(empty)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } else {
            Section {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }
        }
    }

    private func containerRow(_ container: ContainerSummary, engine: ContainerEngineKind) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(container.isRunning ? Color.green : Color.secondary)
                    .frame(width: 8, height: 8)
                NavigationLink {
                    ContainerDetailView(session: session, engine: engine, container: container)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(container.name)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        Text(verbatim: "\(container.image) · \(container.status)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 4)
                if model.busy == container.id {
                    ProgressView().controlSize(.small)
                }
            }
            HStack(spacing: 8) {
                if container.isRunning {
                    Button("Stop") { ask(.stop, container) }
                    Button("Restart") { ask(.restart, container) }
                } else {
                    Button("Start") { run(.start, container) }
                }
                NavigationLink {
                    ContainerLogsView(session: session, engine: engine, container: container)
                } label: {
                    Text("Logs")
                }
                Spacer(minLength: 0)
                Button("Remove", role: .destructive) { ask(.remove, container) }
            }
            .font(.caption)
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.vertical, 2)
    }

    private func ask(_ verb: ContainerVerb, _ container: ContainerSummary) {
        pendingVerb = verb
        pendingContainer = container
    }

    private func run(_ verb: ContainerVerb, _ container: ContainerSummary, force: Bool = false) {
        pendingVerb = nil
        pendingContainer = nil
        Task { await model.perform(verb, on: container, session: session, force: force) }
    }
}

struct ContainerDetailView: View {
    let session: MonitorSession
    let engine: ContainerEngineKind
    let container: ContainerSummary

    @State private var detail: ContainerDetail?
    @State private var loaded = false
    @State private var errorText: String?

    var body: some View {
        List {
            Section("Container") {
                LabeledContent("Name", value: container.name)
                LabeledContent("ID", value: String(container.id.prefix(12)))
                LabeledContent("Image", value: container.image)
                LabeledContent("State", value: container.state)
                LabeledContent("Status", value: container.status)
                if !container.ports.isEmpty {
                    LabeledContent("Ports", value: container.ports)
                }
            }
            if !loaded {
                Section { ProgressView() }
            } else if let errorText {
                Section {
                    OpsNoticeBar(notice: OpsNotice(text: errorText, isError: true))
                }
            } else if let detail {
                Section("Inspect") {
                    if !detail.command.isEmpty {
                        LabeledContent("Command", value: detail.command.joined(separator: " "))
                    }
                    if let started = detail.startedAt, !started.isEmpty {
                        LabeledContent("Started", value: started)
                    }
                    if let finished = detail.finishedAt, !finished.isEmpty {
                        LabeledContent("Finished", value: finished)
                    }
                    if let policy = detail.restartPolicy, !policy.isEmpty {
                        LabeledContent("Restart Policy", value: policy)
                    }
                    if let health = detail.health, !health.isEmpty {
                        LabeledContent("Health", value: health)
                    }
                    LabeledContent("Environment", value: "\(detail.environmentCount)")
                }
                if !detail.mounts.isEmpty {
                    Section("Mounts") {
                        ForEach(Array(detail.mounts.enumerated()), id: \.offset) { _, mount in
                            Text(mount).font(.caption.monospaced()).textSelection(.enabled)
                        }
                    }
                }
                if !detail.networks.isEmpty {
                    Section("Networks") {
                        ForEach(Array(detail.networks.enumerated()), id: \.offset) { _, network in
                            Text(network).font(.caption.monospaced()).textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(container.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        let name = container.name
        let result = await opsWithShell(session) { shell -> ContainerDetailLoad in
            let controller = ContainerController(shell: shell)
            let detail = controller.inspect(engine, container: name)
            return ContainerDetailLoad(detail: detail, error: controller.lastError)
        }
        guard let result else {
            loaded = true
            errorText = String(localized: "The server did not answer.")
            return
        }
        detail = result.detail
        errorText = result.detail == nil ? (result.error ?? String(localized: "Could not inspect this container.")) : nil
        loaded = true
    }
}

private struct ContainerDetailLoad: Sendable {
    let detail: ContainerDetail?
    let error: String?
}

struct ContainerLogsView: View {
    let session: MonitorSession
    let engine: ContainerEngineKind
    let container: ContainerSummary

    @State private var text: String?
    @State private var loaded = false

    var body: some View {
        Group {
            if !loaded {
                ProgressView("Loading logs…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .appleGroupedBackground()
            } else if let text, !text.isEmpty {
                ScrollView {
                    Text(text)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .appleGroupedBackground()
            } else {
                OpsStateView(
                    systemImage: "doc.text",
                    title: "No Logs",
                    message: String(localized: "The engine printed no log lines for this container."),
                    retry: { Task { await load() } }
                )
                .appleGroupedBackground()
            }
        }
        .navigationTitle(container.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await load() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        let name = container.name
        let output = await opsWithShell(session) { shell -> String in
            ContainerController(shell: shell).logs(engine, container: name, lines: 300) ?? ""
        }
        text = output
        loaded = true
    }
}
