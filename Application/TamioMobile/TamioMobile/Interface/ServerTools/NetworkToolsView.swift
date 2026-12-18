//
//  NetworkToolsView.swift
//  TamioMobile
//
//  The network toolbox for one server: its addresses and which one is
//  fastest, DNS lookup, a TCP port test, latency monitoring, a four-step
//  SSH connection diagnosis, the local device network, the remote server's
//  interfaces and routes, and ping / traceroute run on the server itself.
//

import Charts
import MachineStatusView
import SwiftUI
import TamioModule

struct NetworkToolsView: View {
    let machineID: RDMachine.ID
    var onClose: (() -> Void)?

    @EnvironmentObject private var store: TamioStore
    @ObservedObject private var live = LiveStatusCenter.shared
    @ObservedObject private var latencyStore = ConnectionLatencyStore.shared
    @ObservedObject private var latencyCenter = LatencyMonitorCenter.shared

    private var machine: RDMachine { store.machineGroup[machineID] }
    private var session: MonitorSession? { live.session(for: machineID) }
    private var candidates: [MachineEndpointCandidate] { machine.endpointCandidates() }
    private var latencySamples: [ConnectionLatencySample] {
        (latencyStore.samples[machineID] ?? []).filter { $0.kind == .tcp }
    }

    @State private var initialized = false

    @State private var selecting = false
    @State private var selectingNote: OpsNotice?

    @State private var dnsHost = ""
    @State private var dnsResult: DNSLookupResult?
    @State private var dnsBusy = false

    @State private var portHost = ""
    @State private var portText = "22"
    @State private var portOutcome: PortCheckOutcome?
    @State private var portBusy = false

    @State private var report: SSHDiagnosticReport?
    @State private var diagnosing = false

    @State private var localSnapshot: LocalNetworkSnapshot?

    @State private var remoteInfo: RemoteNetworkInfo?
    @State private var remoteMessage: String?
    @State private var remoteBusy = false

    @State private var probeTarget = ""
    @State private var probeOutput: String?
    @State private var probeMessage: String?
    @State private var probeBusy = false

    var body: some View {
        List {
            addressSection
            dnsSection
            portSection
            latencySection
            diagnosticsSection
            remoteSection
            localSection
            probeSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Network Tools")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let onClose {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close", action: onClose)
                }
            }
        }
        .task {
            guard !initialized else { return }
            initialized = true
            dnsHost = machine.remoteAddress
            portHost = machine.remoteAddress
            portText = machine.remotePort.isEmpty ? "22" : machine.remotePort
            probeTarget = machine.remoteAddress
            localSnapshot = LocalNetworkInfo.snapshot()
        }
        .onDisappear {
            latencyCenter.stop(machineID: machineID)
        }
    }

    // MARK: Addresses

    @ViewBuilder private var addressSection: some View {
        Section {
            ForEach(candidates) { candidate in
                HStack(spacing: 8) {
                    Image(systemName: endpointIcon(candidate.kind))
                        .foregroundStyle(.tint)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(candidate.label)
                            .font(.callout.monospaced())
                        Text(endpointLabel(candidate.kind))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if candidate.isPrimary {
                        OpsPill(text: String(localized: "Main"), tint: .secondary)
                    }
                    if let selection = AddressSelectionStore.shared.selection(for: machineID), selection.candidate == candidate {
                        OpsPill(text: String(localized: "Selected"), tint: .green)
                    }
                }
            }
            Button {
                autoSelect()
            } label: {
                HStack {
                    Label("Auto-select the fastest address", systemImage: "speedometer")
                    Spacer()
                    if selecting { ProgressView() }
                }
            }
            .disabled(selecting || candidates.count < 2)
            if let selectingNote { OpsNoticeBar(notice: selectingNote) }
        } header: {
            Text("Addresses")
        } footer: {
            Text("All addresses are probed with a TCP connect and the fastest answer is used for terminals, files and the monitor. With one address the main one is always used.")
        }
    }

    private func endpointIcon(_ kind: MachineEndpointKind) -> String {
        switch kind {
        case .publicNetwork: return "globe"
        case .lan: return "house"
        case .tailscale: return "point.3.connected.trianglepath.dotted"
        }
    }

    private func endpointLabel(_ kind: MachineEndpointKind) -> LocalizedStringKey {
        switch kind {
        case .publicNetwork: return "Public"
        case .lan: return "LAN"
        case .tailscale: return "Tailscale"
        }
    }

    private func autoSelect() {
        guard !selecting else { return }
        selecting = true
        selectingNote = nil
        let machine = self.machine
        Task {
            let selection = await Task.detached(priority: .userInitiated) {
                AddressAutoSelector.select(machine: machine, timeout: 1.5)
            }.value
            if let selection {
                AddressSelectionStore.shared.record(selection, for: machineID)
                selectingNote = OpsNotice(text: String(format: String(localized: "Using %@ — answered in %lld ms."), selection.candidate.label, Int64(selection.milliseconds.rounded())), isError: false)
            } else {
                selectingNote = OpsNotice(text: String(localized: "No address answered a TCP probe. The main address is used."), isError: true)
            }
            selecting = false
        }
    }

    // MARK: DNS

    @ViewBuilder private var dnsSection: some View {
        Section {
            HStack {
                TextField("Host name or IP", text: $dnsHost)
                    .font(.callout.monospaced())
                    .disableAutocorrection(true)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                Button("Look Up") { lookupDNS() }
                    .disabled(dnsBusy || dnsHost.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if dnsBusy { ProgressView() }
            if let dnsResult {
                if let failure = dnsResult.failure, dnsResult.isEmpty {
                    Text(failure).font(.footnote).foregroundStyle(.orange)
                } else {
                    if let canonical = dnsResult.canonicalName {
                        LabeledContent("Canonical name", value: canonical)
                    }
                    ForEach(dnsResult.ipv4, id: \.self) { address in
                        LabeledContent("IPv4", value: address)
                    }
                    ForEach(dnsResult.ipv6, id: \.self) { address in
                        LabeledContent("IPv6", value: address)
                    }
                    if dnsResult.isEmpty, dnsResult.failure == nil {
                        Text("No addresses were returned.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("DNS Lookup")
        } footer: {
            Text("Resolves the name with this device's system resolver (getaddrinfo).")
        }
    }

    private func lookupDNS() {
        guard !dnsBusy else { return }
        dnsBusy = true
        dnsResult = nil
        let host = dnsHost
        Task {
            dnsResult = await Task.detached(priority: .userInitiated) { DNSLookup.lookup(host: host) }.value
            dnsBusy = false
        }
    }

    // MARK: Port test

    @ViewBuilder private var portSection: some View {
        Section {
            HStack {
                TextField("Host", text: $portHost)
                    .font(.callout.monospaced())
                    .disableAutocorrection(true)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                TextField("Port", text: $portText)
                    .font(.callout.monospaced())
                    .keyboardType(.numberPad)
                    .frame(width: 70)
                Button("Test") { testPort() }
                    .disabled(portBusy || portHost.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if portBusy { ProgressView() }
            if let portOutcome {
                switch portOutcome {
                case let .open(milliseconds):
                    Label(String(format: String(localized: "Open — TCP connected in %lld ms."), Int64(milliseconds.rounded())), systemImage: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.green)
                case let .closed(reason):
                    Label(reason, systemImage: "xmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                case let .invalid(reason):
                    Text(reason).font(.footnote).foregroundStyle(.orange)
                }
            }
        } header: {
            Text("TCP Port Test")
        } footer: {
            Text("Opens a TCP connection and closes it — it never signs in.")
        }
    }

    private func testPort() {
        guard !portBusy else { return }
        guard let port = PortConnectivity.parsePort(portText) else {
            portOutcome = .invalid(String(localized: "Port must be between 1 and 65535."))
            return
        }
        portBusy = true
        portOutcome = nil
        let host = portHost
        Task {
            portOutcome = await Task.detached(priority: .userInitiated) {
                PortConnectivity.check(host: host, port: port, timeout: 3)
            }.value
            portBusy = false
        }
    }

    // MARK: Latency

    @ViewBuilder private var latencySection: some View {
        Section {
            if let latest = latencyStore.latest(for: machineID, kind: .tcp) {
                LabeledContent("Latest", value: String(format: "%.1f ms", latest.milliseconds))
            } else {
                Text("No latency sample yet.").font(.footnote).foregroundStyle(.secondary)
            }
            if let average = latencyStore.average(for: machineID, kind: .tcp, last: 5), latencySamples.count > 1 {
                LabeledContent("Average of last 5", value: String(format: "%.1f ms", average))
            }
            if latencySamples.count > 1 {
                Chart {
                    ForEach(latencySamples.indices, id: \.self) { index in
                        LineMark(
                            x: .value("Time", latencySamples[index].measuredAt),
                            y: .value("Latency", latencySamples[index].milliseconds)
                        )
                    }
                }
                .frame(height: 110)
            }
            HStack {
                Button(latencyCenter.isRunning(machineID) ? "Stop Monitoring" : "Start Monitoring") {
                    if latencyCenter.isRunning(machineID) {
                        latencyCenter.stop(machineID: machineID)
                    } else {
                        latencyCenter.start(machine: machine, interval: 3)
                    }
                }
                Spacer()
                Button("Probe Once") { probeLatencyOnce() }
                    .disabled(latencyCenter.isRunning(machineID))
            }
        } header: {
            Text("Latency Monitor")
        } footer: {
            Text("A TCP connect to the server's port every 3 seconds while this page is open. Every answer is added to the server's latency history.")
        }
    }

    private func probeLatencyOnce() {
        let target = MachineEndpointResolver.dialTarget(for: machine)
        let port = Int(target.port) ?? 22
        let host = target.host
        Task {
            let milliseconds = await Task.detached(priority: .userInitiated) {
                TCPLatencyProbe.measure(host: host, port: port, timeout: 3)
            }.value
            if let milliseconds {
                ConnectionLatencyStore.shared.record(machine: machineID, milliseconds: milliseconds, kind: .tcp)
            }
        }
    }

    // MARK: SSH diagnostics

    @ViewBuilder private var diagnosticsSection: some View {
        Section {
            Button {
                runDiagnostics()
            } label: {
                HStack {
                    Label("Run connection diagnostics", systemImage: "stethoscope")
                    Spacer()
                    if diagnosing { ProgressView() }
                }
            }
            .disabled(diagnosing)
            if let report {
                Text(String(format: String(localized: "Target: %@"), report.target))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                ForEach(report.steps) { step in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: stepIcon(step.state))
                            .foregroundStyle(stepColor(step.state))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(step.title).font(.subheadline.weight(.medium))
                            Text(step.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if let diagnosis = report.diagnosis {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(diagnosis.summary).font(.footnote.weight(.semibold))
                        Text(diagnosis.suggestion).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            }
        } header: {
            Text("SSH Connection Diagnosis")
        } footer: {
            Text("Checks DNS resolution, the TCP handshake, the host key on file and a real sign-in, in that order — all against the same address a connection would dial.")
        }
    }

    private func stepIcon(_ state: DiagnosticStepState) -> String {
        switch state {
        case .passed: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .info: return "info.circle.fill"
        case .skipped: return "minus.circle"
        }
    }

    private func stepColor(_ state: DiagnosticStepState) -> Color {
        switch state {
        case .passed: return .green
        case .failed: return .red
        case .info: return .blue
        case .skipped: return .secondary
        }
    }

    private func runDiagnostics() {
        guard !diagnosing else { return }
        diagnosing = true
        report = nil
        let machine = self.machine
        Task {
            report = await Task.detached(priority: .userInitiated) {
                SSHConnectionDiagnostics.run(machine: machine)
            }.value
            diagnosing = false
        }
    }

    // MARK: Remote network info

    @ViewBuilder private var remoteSection: some View {
        Section {
            if session == nil {
                Text("Enable Live Server Status and assign credentials to read the server's network over its SSH session.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Button {
                    readRemoteNetwork()
                } label: {
                    HStack {
                        Label("Read remote interfaces and routes", systemImage: "network")
                        Spacer()
                        if remoteBusy { ProgressView() }
                    }
                }
                .disabled(remoteBusy)
                if let remoteMessage {
                    Text(remoteMessage).font(.footnote).foregroundStyle(.orange)
                }
                if let remoteInfo {
                    if let hostname = remoteInfo.hostname {
                        LabeledContent("Host name", value: hostname)
                    }
                    ForEach(remoteInfo.addresses, id: \.self) { address in
                        LabeledContent(address.name, value: "\(address.family) \(address.address)\(address.prefixLength.map { "/\($0)" } ?? "")")
                            .font(.caption.monospaced())
                    }
                    ForEach(remoteInfo.routes.prefix(8), id: \.self) { route in
                        Text(route).font(.caption.monospaced()).textSelection(.enabled)
                    }
                    if remoteInfo.isEmpty {
                        Text("The server printed nothing.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Remote Network")
        } footer: {
            Text("Read with ip (or ifconfig / netstat) over the monitor session's existing SSH connection.")
        }
    }

    private func readRemoteNetwork() {
        guard !remoteBusy, let session else { return }
        remoteBusy = true
        remoteMessage = nil
        Task {
            let output = await opsWithShell(session) { shell -> String in
                OpsRun.run(shell, RemoteNetworkInfoReader.command, timeout: 15)
            }
            remoteBusy = false
            guard let output else {
                remoteMessage = String(localized: "The server did not answer.")
                return
            }
            let parsed = RemoteNetworkInfoReader.parse(output)
            if parsed.isEmpty {
                remoteMessage = String(localized: "The server printed nothing.")
            }
            remoteInfo = parsed
        }
    }

    // MARK: Local network

    @ViewBuilder private var localSection: some View {
        Section {
            if let localSnapshot {
                LabeledContent("Host name", value: localSnapshot.hostname)
                LabeledContent("Path", value: NetworkPathWatcher.shared.isSatisfied ? String(localized: "Available") : String(localized: "Unavailable"))
                ForEach(localSnapshot.interfaces) { interface in
                    HStack {
                        Text(interface.name).font(.caption.monospaced())
                        Spacer()
                        Text("\(interface.family) \(interface.address)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Button("Refresh") { localSnapshot = LocalNetworkInfo.snapshot() }
        } header: {
            Text("This Device")
        }
    }

    // MARK: Remote ping / traceroute

    @ViewBuilder private var probeSection: some View {
        Section {
            TextField("Host name or IP", text: $probeTarget)
                .font(.callout.monospaced())
                .disableAutocorrection(true)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
            HStack {
                Button("Ping") { runProbe(traceroute: false) }
                Spacer()
                Button("Traceroute") { runProbe(traceroute: true) }
            }
            .disabled(probeBusy || session == nil || probeTarget.trimmingCharacters(in: .whitespaces).isEmpty)
            if probeBusy { ProgressView() }
            if let probeMessage {
                Text(probeMessage).font(.footnote).foregroundStyle(.orange)
            }
            if let probeOutput, !probeOutput.isEmpty {
                ScrollView {
                    Text(probeOutput)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 220)
            }
        } header: {
            Text("Ping / Traceroute on the Server")
        } footer: {
            Text("iOS cannot send ICMP from the sandbox, so these commands run on the server over SSH. The target is validated and quoted first.")
        }
    }

    private func runProbe(traceroute: Bool) {
        guard !probeBusy, let session else { return }
        let target = probeTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let command = traceroute
            ? NetworkProbeCommands.traceroute(host: target)
            : NetworkProbeCommands.ping(host: target)
        else {
            probeMessage = String(localized: "Enter a valid host name or IP address.")
            return
        }
        probeBusy = true
        probeMessage = nil
        probeOutput = nil
        Task {
            let output = await opsWithShell(session, timeout: 40) { shell -> String in
                OpsRun.run(shell, command, timeout: 30)
            }
            probeBusy = false
            let text = (output ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                probeMessage = String(localized: "The server did not answer.")
            } else {
                probeOutput = text
            }
        }
    }
}
