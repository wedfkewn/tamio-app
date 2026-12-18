//
//  ServicesView.swift
//  TamioMobile
//
//  systemd services on the server: what is running, what failed, and what
//  each unit prints in the journal. Everything comes from systemctl on the
//  host; a host without systemd says so instead of showing an empty list.
//

import MachineStatusView
import SwiftUI
import TamioModule

private struct ServicesSnapshot: Sendable {
    let availability: SystemdAvailability
    let units: [SystemdUnit]
}

@MainActor
final class ServicesModel: ObservableObject {
    enum State: Equatable {
        case loading
        case unavailable(SystemdAvailability)
        case ready([SystemdUnit])
        case failed(String)
    }

    @Published private(set) var state: State = .loading
    @Published var query = ""
    @Published private(set) var notice: OpsNotice?
    @Published private(set) var busyUnit: String?

    func load(_ session: MonitorSession) async {
        if case .ready = state {} else { state = .loading }
        let result = await opsWithShell(session) { shell -> ServicesSnapshot in
            let controller = SystemdController(shell: shell)
            let availability = controller.availability()
            let units = availability.isAvailable ? controller.units() : []
            return ServicesSnapshot(availability: availability, units: units)
        }
        guard let result else {
            state = .failed(String(localized: "The server did not answer."))
            return
        }
        switch result.availability {
        case .available:
            state = .ready(result.units)
        case .missing, .unknown:
            state = .unavailable(result.availability)
        }
    }

    func filtered(_ units: [SystemdUnit]) -> [SystemdUnit] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        let matching = needle.isEmpty ? units : units.filter {
            $0.name.lowercased().contains(needle) || $0.summary.lowercased().contains(needle) || $0.activeState.lowercased().contains(needle)
        }
        return matching.sorted { lhs, rhs in
            if lhs.isFailed != rhs.isFailed { return lhs.isFailed }
            if lhs.isRunning != rhs.isRunning { return lhs.isRunning }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// Runs one unit action and reports what systemctl printed.
    func perform(_ verb: ServiceVerb, on unit: SystemdUnit, session: MonitorSession) async {
        guard busyUnit == nil else { return }
        busyUnit = unit.name
        defer { busyUnit = nil }
        let name = unit.name
        let reply = await opsWithShell(session) { shell -> OpsReply in
            let controller = SystemdController(shell: shell)
            switch verb {
            case .start: return OpsReply(output: controller.start(name))
            case .stop: return OpsReply(output: controller.stop(name))
            case .restart: return OpsReply(output: controller.restart(name))
            case .reload: return OpsReply(output: controller.reload(name))
            case .enable: return OpsReply(output: controller.enable(name))
            case .disable: return OpsReply(output: controller.disable(name))
            }
        }
        guard let reply else {
            notice = OpsNotice(text: String(localized: "The server did not answer."), isError: true)
            return
        }
        guard let output = reply.output else {
            notice = OpsNotice(text: String(localized: "The server did not answer."), isError: true)
            return
        }
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        notice = OpsNotice(text: text.isEmpty ? "\(verb.title) \(name)" : text, isError: false)
        await load(session)
    }
}

enum ServiceVerb: String, CaseIterable, Identifiable, Sendable {
    case start
    case stop
    case restart
    case reload
    case enable
    case disable

    var id: String { rawValue }

    var title: String {
        switch self {
        case .start: String(localized: "Start")
        case .stop: String(localized: "Stop")
        case .restart: String(localized: "Restart")
        case .reload: String(localized: "Reload")
        case .enable: String(localized: "Enable at Boot")
        case .disable: String(localized: "Disable at Boot")
        }
    }

    var isDestructive: Bool { self == .stop || self == .disable }
    var needsConfirmation: Bool { isDestructive || self == .restart }
}

struct ServicesView: View {
    let session: MonitorSession
    @StateObject private var model = ServicesModel()

    var body: some View {
        Group {
            switch model.state {
            case .loading:
                ProgressView("Loading services…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .appleGroupedBackground()
            case let .unavailable(availability):
                if availability == .missing {
                    OpsStateView(
                        systemImage: "gearshape.2",
                        title: "systemd Is Not Available",
                        message: String(localized: "This server does not run systemd, so there are no services to manage here.")
                    )
                    .appleGroupedBackground()
                } else {
                    OpsStateView(
                        systemImage: "questionmark.circle",
                        title: "Unknown",
                        message: String(localized: "Could not tell whether this server runs systemd. Check the connection and try again."),
                        retry: { Task { await model.load(session) } }
                    )
                    .appleGroupedBackground()
                }
            case let .failed(message):
                OpsStateView(
                    systemImage: "exclamationmark.triangle",
                    title: "Could Not Read Services",
                    message: message,
                    retry: { Task { await model.load(session) } }
                )
                .appleGroupedBackground()
            case let .ready(units):
                list(units)
            }
        }
        .navigationTitle("Services")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $model.query, prompt: Text("Search services"))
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
    }

    @ViewBuilder
    private func list(_ units: [SystemdUnit]) -> some View {
        let rows = model.filtered(units)
        List {
            if let notice = model.notice {
                Section { OpsNoticeBar(notice: notice) }
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
            }
            if rows.isEmpty {
                Section {
                    Text(units.isEmpty ? String(localized: "The server listed no services.") : String(localized: "No results"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    ForEach(rows) { unit in
                        NavigationLink {
                            ServiceDetailView(session: session, unit: unit, model: model)
                        } label: {
                            row(unit)
                        }
                    }
                } header: {
                    Text(String(format: String(localized: "%lld of %lld"), Int64(rows.count), Int64(units.count)))
                        .font(.caption.monospacedDigit())
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func row(_ unit: SystemdUnit) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(tint(unit))
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(unit.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                if !unit.summary.isEmpty {
                    Text(unit.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if model.busyUnit == unit.name {
                ProgressView().controlSize(.small)
            } else {
                OpsPill(text: unit.activeState, tint: tint(unit))
            }
        }
    }

    private func tint(_ unit: SystemdUnit) -> Color {
        if unit.isFailed { return .red }
        if unit.isRunning { return .green }
        return .secondary
    }
}

struct ServiceDetailView: View {
    let session: MonitorSession
    let unit: SystemdUnit
    @ObservedObject var model: ServicesModel
    @State private var pending: ServiceVerb?
    @State private var statusText: String?

    var body: some View {
        List {
            Section {
                LabeledContent("Unit", value: unit.name)
                LabeledContent("Load", value: unit.loadState)
                LabeledContent("Active", value: unit.activeState)
                LabeledContent("Sub", value: unit.subState)
                if !unit.summary.isEmpty {
                    LabeledContent("Description", value: unit.summary)
                }
            }
            if let notice = model.notice {
                Section { OpsNoticeBar(notice: notice) }
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
            }
            Section {
                ForEach(ServiceVerb.allCases) { verb in
                    Button(role: verb.isDestructive ? .destructive : nil) {
                        if verb.needsConfirmation {
                            pending = verb
                        } else {
                            Task { await model.perform(verb, on: unit, session: session) }
                        }
                    } label: {
                        HStack {
                            Text(verb.title)
                            Spacer()
                            if model.busyUnit == unit.name { ProgressView().controlSize(.small) }
                        }
                    }
                    .disabled(!unit.isLoaded || model.busyUnit != nil)
                }
            } header: {
                Text("Actions")
            } footer: {
                if !unit.isLoaded {
                    Text("This unit is not loaded, so it cannot be started or stopped.")
                }
            }
            Section("Journal") {
                NavigationLink {
                    JournalView(session: session, unit: unit.name)
                } label: {
                    Label("Open Journal", systemImage: "doc.text.magnifyingglass")
                }
            }
            Section("Status") {
                Button {
                    Task {
                        let text = await opsWithShell(session) { shell -> String in
                            SystemdController(shell: shell).status(unit.name) ?? ""
                        }
                        statusText = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                } label: {
                    Label("Show systemctl status", systemImage: "text.alignleft")
                }
                if let statusText {
                    Text(statusText.isEmpty ? String(localized: "The server did not answer.") : statusText)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(unit.name)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            pending.map { "\($0.title) \(unit.name)?" } ?? "",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            titleVisibility: .visible
        ) {
            if let verb = pending {
                Button(verb.title, role: verb.isDestructive ? .destructive : nil) {
                    let chosen = verb
                    pending = nil
                    Task { await model.perform(chosen, on: unit, session: session) }
                }
            }
            Button("Cancel", role: .cancel) { pending = nil }
        } message: {
            if let verb = pending, verb == .stop {
                Text("The service stops running until it is started again.")
            } else if pending == .restart {
                Text("The service restarts; open connections may drop briefly.")
            } else if pending == .disable {
                Text("The service will no longer start at boot.")
            }
        }
    }
}
