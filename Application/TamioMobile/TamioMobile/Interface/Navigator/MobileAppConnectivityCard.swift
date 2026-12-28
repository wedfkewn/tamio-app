//
//  MobileAppConnectivityCard.swift
//  TamioMobile
//
//  Home Overview card showing external application reachability and TCP/HTTPS
//  latency probed agentlessly from a selected SSH server over its active
//  MonitorSession. Never probes the local device network and never fabricates
//  latency when a tool or SSH session is unavailable.
//

import Combine
import MachineStatus
import MachineStatusView
import os
import SwiftUI
import TamioDesign
import TamioModule

// MARK: - Shared Probe Controller

@MainActor
final class MobileAppConnectivityController: ObservableObject {
    static let shared = MobileAppConnectivityController()

    @Published private(set) var probingMachineID: RDMachine.ID?
    @Published private(set) var probingMachineName: String?
    private var activeRunID: UUID?
    private var activeCancelFlag: OSAllocatedUnfairLock<Bool>?
    private var activeTask: Task<Void, Never>?

    var isProbing: Bool { probingMachineID != nil }

    func isProbing(_ machineID: RDMachine.ID) -> Bool {
        probingMachineID == machineID
    }

    func runProbe(for session: MonitorSession, store: AppConnectivityStore = .shared) {
        cancel()

        let runID = UUID()
        let cancelFlag = OSAllocatedUnfairLock(initialState: false)
        let machineID = session.machine.id
        let machineName = session.machine.name
        let targets = store.targets
        let options = AppConnectivityProbeOptions.default
        activeRunID = runID
        activeCancelFlag = cancelFlag
        probingMachineID = machineID
        probingMachineName = machineName

        activeTask = Task { [weak self] in
            let report = await opsWithShell(session, timeout: options.overallTimeoutSeconds + 5) { shell in
                AppConnectivityRunner.run(
                    on: shell,
                    targets: targets,
                    machineID: machineID,
                    machineName: machineName,
                    options: options,
                    shouldContinue: { !cancelFlag.withLock { $0 } }
                )
            }

            guard let self, self.activeRunID == runID else { return }

            let wasCancelled = Task.isCancelled || cancelFlag.withLock { $0 }
            if !wasCancelled {
                if let report {
                    store.recordReport(report)
                } else {
                    let reason: String
                    switch session.phase {
                    case let .failed(message) where !message.isEmpty:
                        reason = message
                    case .connecting:
                        reason = String(localized: "SSH monitor session is still connecting.")
                    case .closed:
                        reason = String(localized: "SSH monitor session is closed.")
                    default:
                        reason = String(localized: "SSH server did not answer in time.")
                    }
                    store.recordReport(
                        AppConnectivityParser.unavailableReport(
                            targets: targets,
                            machineID: machineID,
                            machineName: machineName,
                            reason: reason
                        )
                    )
                }
            }

            self.activeRunID = nil
            self.activeCancelFlag = nil
            self.activeTask = nil
            self.probingMachineID = nil
            self.probingMachineName = nil
        }
    }

    func cancel() {
        activeCancelFlag?.withLock { $0 = true }
        activeCancelFlag = nil
        activeTask?.cancel()
        activeTask = nil
        activeRunID = nil
        probingMachineID = nil
        probingMachineName = nil
    }
}

// MARK: - Shared Presentation Helpers

enum AppConnectivityPresentation {
    static func statusColor(_ status: AppConnectivityStatus) -> Color {
        switch status {
        case .reachable: .rxSuccess
        case .restricted: .rxWarning
        case .failed: .rxDanger
        case .unknown: .secondary
        }
    }

    static func latencyText(_ milliseconds: Double?) -> String {
        guard let milliseconds, milliseconds.isFinite, milliseconds >= 0 else { return "—" }
        if milliseconds < 1 {
            return "<1 ms"
        }
        if milliseconds < 1000 {
            return "\(Int(milliseconds.rounded())) ms"
        }
        return String(format: "%.2f s", milliseconds / 1000)
    }

    static func compactBadge(for sample: AppConnectivitySample) -> String {
        switch sample.status {
        case .reachable:
            if let code = sample.httpStatusCode {
                return "\(code)"
            }
            return "TCP"
        case .restricted:
            if let code = sample.httpStatusCode {
                return "\(code)"
            }
            return String(localized: "Restricted")
        case .failed:
            return sample.failureKind?.shortTag ?? AppConnectivityFailureKind.networkError.shortTag
        case .unknown:
            if let kind = sample.failureKind {
                return kind.shortTag
            }
            return String(localized: "Unknown")
        }
    }

    static func statusTitle(_ status: AppConnectivityStatus) -> String {
        switch status {
        case .reachable: String(localized: "Reachable")
        case .restricted: String(localized: "Restricted")
        case .failed: String(localized: "Failed")
        case .unknown: String(localized: "Unknown")
        }
    }

    static func failureDescription(_ kind: AppConnectivityFailureKind) -> String {
        switch kind {
        case .dns: String(localized: "DNS resolution failed")
        case .refused: String(localized: "Connection refused")
        case .tls: String(localized: "TLS / certificate error")
        case .timeout: String(localized: "Connection timed out")
        case .toolMissing: String(localized: "Remote probe tool missing")
        case .disconnected: String(localized: "SSH session unavailable")
        case .networkError: String(localized: "Network error")
        }
    }

    static func categoryTitle(_ category: AppConnectivityCategory) -> String {
        switch category {
        case .general: String(localized: "External Apps")
        case .aiServices: String(localized: "AI Service Domains")
        case .telegram: String(localized: "Telegram DC1–DC5")
        case .custom: String(localized: "Custom Targets")
        }
    }

    static func toolWarning(for report: AppConnectivityReport) -> String? {
        switch report.remoteToolStatus {
        case .available:
            return nil
        case .curlMissing:
            return String(localized: "curl is not installed on this server. HTTPS checks are reported as unknown.")
        case .noProbeTool:
            return String(localized: "No supported probe tool (curl, python3, nc, bash) was found on this server.")
        case .sshUnavailable:
            return String(localized: "SSH session was unavailable; no latency values were fabricated.")
        case .emptyResponse:
            return String(localized: "The server returned no probe output.")
        }
    }

    static func validationMessage(_ error: AppConnectivityValidationError) -> String {
        switch error {
        case .emptyName:
            String(localized: "Enter a display name.")
        case .nameTooLong:
            String(localized: "Display name is too long (maximum 48 characters).")
        case .invalidNameCharacters:
            String(localized: "Display name cannot contain control characters or line breaks.")
        case .emptyTarget:
            String(localized: "Enter a probe URL or host:port.")
        case .targetTooLong:
            String(localized: "Target address is too long.")
        case .containsUnsafeCharacters:
            String(localized: "Target cannot contain spaces, line breaks, quotes or shell metacharacters.")
        case .unsupportedScheme:
            String(localized: "Only http:// and https:// URLs are allowed.")
        case .userinfoNotAllowed:
            String(localized: "Embedded credentials in URLs are not allowed.")
        case .missingHost:
            String(localized: "Enter a host name or IP address.")
        case .invalidHost:
            String(localized: "Host name or IP address is invalid.")
        case .missingPort:
            String(localized: "TCP targets require a port (host:port).")
        case .invalidPort:
            String(localized: "Port must be between 1 and 65535.")
        case .invalidTargetID:
            String(localized: "Target identifier is invalid.")
        }
    }

    static func shortTelegramName(_ name: String) -> String {
        if name.hasPrefix("Telegram ") {
            return String(name.dropFirst("Telegram ".count))
        }
        return name
    }

    static func resolveSelectedMachine(
        preferredID: RDMachine.ID?,
        machines: [RDMachine],
        sessions: [MonitorSession]
    ) -> RDMachine? {
        if let preferredID, let exact = machines.first(where: { $0.id == preferredID }) {
            return exact
        }
        let sessionByMachine = Dictionary(
            sessions.map { ($0.machine.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let connected = machines
            .compactMap { machine -> (RDMachine, MonitorSession)? in
                guard let session = sessionByMachine[machine.id], session.phase == .connected else { return nil }
                return (machine, session)
            }
            .sorted { lhs, rhs in
                let lDate = lhs.1.lastUpdate ?? lhs.0.lastConnection
                let rDate = rhs.1.lastUpdate ?? rhs.0.lastConnection
                return lDate > rDate
            }
        if let best = connected.first?.0 {
            return best
        }
        if let anySession = sessions.first?.machine, machines.contains(where: { $0.id == anySession.id }) {
            return anySession
        }
        return machines.first
    }
}

// MARK: - Home Overview Card

struct MobileAppConnectivityCard: View {
    let machines: [RDMachine]
    let sessions: [MonitorSession]
    let isWide: Bool

    @ObservedObject private var live = LiveStatusCenter.shared
    @ObservedObject private var store = AppConnectivityStore.shared
    @ObservedObject private var controller = MobileAppConnectivityController.shared
    @Environment(\.colorScheme) private var colorScheme
    @State private var showDetail = false

    private var selectedMachine: RDMachine? {
        AppConnectivityPresentation.resolveSelectedMachine(
            preferredID: store.selectedMachineID,
            machines: machines,
            sessions: sessions
        )
    }

    private var selectedSession: MonitorSession? {
        guard let machine = selectedMachine else { return nil }
        return sessions.first(where: { $0.machine.id == machine.id }) ?? live.session(for: machine.id)
    }

    private var currentReport: AppConnectivityReport? {
        guard let machine = selectedMachine else { return nil }
        return store.report(for: machine.id)
    }

    private var isProbingSelected: Bool {
        guard let machine = selectedMachine else { return false }
        return controller.isProbing(machine.id)
    }

    private var appColumns: [GridItem] {
        if isWide {
            return [GridItem(.adaptive(minimum: 156, maximum: 230), spacing: 8)]
        }
        return [
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8),
        ]
    }

    private var telegramColumns: [GridItem] {
        if isWide {
            return Array(repeating: GridItem(.flexible(), spacing: 6), count: 5)
        }
        return [
            GridItem(.adaptive(minimum: 94, maximum: 150), spacing: 6),
        ]
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            headerRow
            nodeSelectorRow
            if controller.isProbing && !isProbingSelected, let activeName = controller.probingMachineName {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.mini)
                    Text(String(localized: "Probing external targets from \(activeName)…"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button(String(localized: "Cancel")) {
                        HapticsPreference.impact()
                        controller.cancel()
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            cardBody
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: shape)
        .overlay(
            shape.strokeBorder(
                Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.07),
                lineWidth: 0.5
            )
        )
        .sheet(isPresented: $showDetail) {
            MobileAppConnectivityDetailView(
                machines: machines,
                sessions: sessions
            )
        }
    }

    // MARK: - Header

    private var headerRow: some View {
        HStack(spacing: 8) {
            Button {
                HapticsPreference.impact()
                showDetail = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.rxSuccess)
                        .frame(width: 22, height: 22)
                        .background(Color.rxSuccess.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    Text(String(localized: "App Connectivity"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            if isProbingSelected {
                Button {
                    HapticsPreference.impact()
                    controller.cancel()
                } label: {
                    HStack(spacing: 5) {
                        ProgressView()
                            .controlSize(.mini)
                        Text(String(localized: "Cancel"))
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color(uiColor: .tertiarySystemGroupedBackground), in: Capsule())
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    guard let session = selectedSession else { return }
                    HapticsPreference.impact()
                    store.selectedMachineID = session.machine.id
                    controller.runProbe(for: session, store: store)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: currentReport == nil ? "play.fill" : "arrow.clockwise")
                            .font(.system(size: 10, weight: .semibold))
                        Text(currentReport == nil ? String(localized: "Test") : String(localized: "Retest"))
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(canRunProbe ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        canRunProbe
                            ? Color.accentColor.opacity(colorScheme == .dark ? 0.20 : 0.12)
                            : Color(uiColor: .tertiarySystemGroupedBackground),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .disabled(!canRunProbe)
            }
        }
    }

    private var canRunProbe: Bool {
        live.isEnabled && selectedSession != nil && !store.enabledTargets.isEmpty
    }

    // MARK: - SSH Node Selector Row

    private var nodeSelectorRow: some View {
        HStack(alignment: .center, spacing: 8) {
            if !machines.isEmpty {
                Menu {
                    ForEach(machines) { machine in
                        let session = sessions.first(where: { $0.machine.id == machine.id }) ?? live.session(for: machine.id)
                        Button {
                            HapticsPreference.impact()
                            store.selectedMachineID = machine.id
                        } label: {
                            let prefix = machine.countryFlag.map { "\($0) " } ?? ""
                            let stateSuffix = sessionStateLabel(session)
                            if selectedMachine?.id == machine.id {
                                Label("\(prefix)\(machine.name) · \(stateSuffix)", systemImage: "checkmark")
                            } else {
                                Text("\(prefix)\(machine.name) · \(stateSuffix)")
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(sessionDotColor(selectedSession))
                            .frame(width: 6, height: 6)
                        if let flag = selectedMachine?.countryFlag {
                            Text(flag)
                                .font(.caption2)
                        }
                        Text(selectedMachine?.name ?? String(localized: "Select Server"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 4)

            if let report = currentReport {
                HStack(spacing: 6) {
                    Text(String(localized: "\(report.reachableCount)/\(report.totalCount) reachable"))
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(summaryTint(for: report))
                    Text("·")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Text(report.measuredAt, style: .relative)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    // MARK: - Body

    @ViewBuilder
    private var cardBody: some View {
        if !live.isEnabled {
            VStack(alignment: .leading, spacing: 8) {
                Text(String(localized: "Live Server Status is off. Enable it to test external app connectivity from your SSH nodes."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    HapticsPreference.impact()
                    live.isEnabled = true
                } label: {
                    Label(String(localized: "Enable Live Server Status"), systemImage: "bolt.horizontal.circle.fill")
                        .font(.caption.weight(.semibold))
                }
                .appleGlassButton()
            }
            .padding(.top, 2)
        } else if selectedSession == nil {
            VStack(alignment: .leading, spacing: 6) {
                Text(String(localized: "No active SSH monitor session for this node. Assign credentials and ensure the server is reachable."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 2)
        } else if store.enabledTargets.isEmpty {
            HStack {
                Text(String(localized: "All probe targets are disabled."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(String(localized: "Manage Targets")) {
                    showDetail = true
                }
                .font(.caption.weight(.semibold))
            }
            .padding(.top, 2)
        } else if let report = currentReport {
            VStack(alignment: .leading, spacing: 8) {
                if let warning = AppConnectivityPresentation.toolWarning(for: report) {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.rxWarning)
                        Text(warning)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.rxWarning.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                let appSamples = report.samples.filter { $0.category != .telegram }
                let telegramSamples = report.samples.filter { $0.category == .telegram }

                if !appSamples.isEmpty {
                    LazyVGrid(columns: appColumns, spacing: 7) {
                        ForEach(appSamples) { sample in
                            compactSampleTile(sample)
                        }
                    }
                }

                if !telegramSamples.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(String(localized: "Telegram DC"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        LazyVGrid(columns: telegramColumns, spacing: 6) {
                            ForEach(telegramSamples) { sample in
                                compactTelegramTile(sample)
                            }
                        }
                    }
                    .padding(.top, appSamples.isEmpty ? 0 : 2)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                HapticsPreference.impact()
                showDetail = true
            }
        } else {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(String(localized: "\(store.enabledTargets.count) targets ready"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(String(localized: "Runs agentlessly on the selected SSH node to check TCP latency and HTTPS reachability."))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Button(String(localized: "Targets")) {
                    HapticsPreference.impact()
                    showDetail = true
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color(uiColor: .tertiarySystemGroupedBackground), in: Capsule())
                .buttonStyle(.plain)
            }
            .padding(.top, 2)
        }
    }

    private func compactSampleTile(_ sample: AppConnectivitySample) -> some View {
        let tint = AppConnectivityPresentation.statusColor(sample.status)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 5) {
                Circle()
                    .fill(tint)
                    .frame(width: 6.5, height: 6.5)
                Text(sample.targetName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 2)
                Text(AppConnectivityPresentation.compactBadge(for: sample))
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(tint.opacity(0.14), in: Capsule())
            }

            HStack(spacing: 6) {
                Text(sample.primaryLatencyMs != nil ? AppConnectivityPresentation.latencyText(sample.primaryLatencyMs) : "—")
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if sample.kind == .https, let totalMs = sample.totalMs, sample.tcpMs != nil, sample.status == .reachable {
                    let totalFormatted = AppConnectivityPresentation.latencyText(totalMs)
                    Text(String(localized: "Total \(totalFormatted)"))
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func compactTelegramTile(_ sample: AppConnectivitySample) -> some View {
        let tint = AppConnectivityPresentation.statusColor(sample.status)
        return HStack(spacing: 4) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
            Text(AppConnectivityPresentation.shortTelegramName(sample.targetName))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.primary)
            Spacer(minLength: 2)
            if sample.status == .reachable, let tcpMs = sample.tcpMs {
                Text(AppConnectivityPresentation.latencyText(tcpMs))
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
            } else {
                Text(AppConnectivityPresentation.compactBadge(for: sample))
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(tint)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func sessionDotColor(_ session: MonitorSession?) -> Color {
        guard let session else { return .secondary.opacity(0.5) }
        switch session.phase {
        case .connected: return .rxSuccess
        case .connecting: return .rxWarning
        case .failed, .closed: return .rxDanger
        }
    }

    private func sessionStateLabel(_ session: MonitorSession?) -> String {
        guard let session else { return String(localized: "Inactive") }
        switch session.phase {
        case .connected: return String(localized: "Online")
        case .connecting: return String(localized: "Connecting")
        case .failed: return String(localized: "Offline")
        case .closed: return String(localized: "Closed")
        }
    }

    private func summaryTint(for report: AppConnectivityReport) -> Color {
        if report.totalCount == 0 || report.unknownCount == report.totalCount {
            return .secondary
        }
        if report.reachableCount == report.totalCount {
            return .rxSuccess
        }
        if report.reachableCount > 0 {
            return .rxWarning
        }
        return .rxDanger
    }
}
