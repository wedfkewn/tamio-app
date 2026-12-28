//
//  MobileAppConnectivityDetailView.swift
//  TamioMobile
//
//  Full breakdown of external application connectivity results (TCP handshake,
//  TLS handshake, TTFB, total duration, HTTP status, failure reason, and
//  Telegram DC1–DC5) plus management for custom targets, enable/disable toggles
//  and reset to defaults.
//

import MachineStatus
import MachineStatusView
import SwiftUI
import TamioDesign
import TamioModule

struct MobileAppConnectivityDetailView: View {
    let machines: [RDMachine]
    let sessions: [MonitorSession]

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var live = LiveStatusCenter.shared
    @ObservedObject private var store = AppConnectivityStore.shared
    @ObservedObject private var controller = MobileAppConnectivityController.shared

    @State private var editingTarget: AppConnectivityTarget?
    @State private var showAddSheet = false
    @State private var showResetConfirm = false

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

    private var canRunProbe: Bool {
        live.isEnabled && selectedSession != nil && !store.enabledTargets.isEmpty
    }

    var body: some View {
        NavigationStack {
            List {
                exitNodeSection
                if let report = currentReport {
                    resultsSections(report)
                }
                manageTargetsSection
            }
            .listStyle(.insetGrouped)
            .navigationTitle(String(localized: "App Connectivity"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(String(localized: "Close")) { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showAddSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(String(localized: "Add Target"))

                    if isProbingSelected {
                        Button(String(localized: "Cancel")) {
                            controller.cancel()
                        }
                    } else {
                        Button {
                            guard let session = selectedSession else { return }
                            HapticsPreference.impact()
                            store.selectedMachineID = session.machine.id
                            controller.runProbe(for: session, store: store)
                        } label: {
                            Text(currentReport == nil ? String(localized: "Test") : String(localized: "Retest"))
                        }
                        .disabled(!canRunProbe)
                    }
                }
            }
            .sheet(isPresented: $showAddSheet) {
                MobileAppConnectivityTargetEditorSheet(existing: nil)
            }
            .sheet(item: $editingTarget) { target in
                MobileAppConnectivityTargetEditorSheet(existing: target)
            }
            .confirmationDialog(
                String(localized: "Reset targets to defaults?"),
                isPresented: $showResetConfirm,
                titleVisibility: .visible
            ) {
                Button(String(localized: "Reset to Defaults"), role: .destructive) {
                    HapticsPreference.impact()
                    store.resetToDefaults()
                }
                Button(String(localized: "Cancel"), role: .cancel) {}
            } message: {
                Text(String(localized: "Custom targets will be removed and all built-in targets will be re-enabled."))
            }
        }
    }

    // MARK: - Exit Node & Summary Section

    private var exitNodeSection: some View {
        Section {
            if !machines.isEmpty {
                Picker(
                    String(localized: "Exit Node"),
                    selection: Binding<RDMachine.ID?>(
                        get: { selectedMachine?.id },
                        set: { store.selectedMachineID = $0 }
                    )
                ) {
                    ForEach(machines) { machine in
                        let prefix = machine.countryFlag.map { "\($0) " } ?? ""
                        Text("\(prefix)\(machine.name)")
                            .tag(Optional(machine.id))
                    }
                }
            }

            if !live.isEnabled {
                VStack(alignment: .leading, spacing: 8) {
                    Text(String(localized: "Live Server Status is off. Enable it to test external app connectivity from your SSH nodes."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(String(localized: "Enable Live Server Status")) {
                        live.isEnabled = true
                    }
                    .appleProminentButton()
                }
                .padding(.vertical, 4)
            } else if selectedSession == nil {
                Text(String(localized: "No active SSH monitor session for this node. Assign credentials and ensure the server is reachable."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if isProbingSelected {
                let nodeName = selectedMachine?.name ?? ""
                HStack(spacing: 10) {
                    ProgressView()
                    Text(String(localized: "Probing external targets from \(nodeName)…"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if controller.isProbing && !isProbingSelected, let activeName = controller.probingMachineName {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(String(localized: "Probing external targets from \(activeName)…"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button(String(localized: "Cancel")) {
                        HapticsPreference.impact()
                        controller.cancel()
                    }
                    .font(.footnote.weight(.semibold))
                }
            }

            if let report = currentReport {
                if let warning = AppConnectivityPresentation.toolWarning(for: report) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.rxWarning)
                        Text(warning)
                            .font(.footnote)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                LabeledContent(
                    String(localized: "Summary"),
                    value: String(localized: "\(report.reachableCount)/\(report.totalCount) reachable")
                )

                if report.restrictedCount > 0 || report.failedCount > 0 || report.unknownCount > 0 {
                    HStack(spacing: 8) {
                        if report.restrictedCount > 0 {
                            OpsPill(
                                text: String(localized: "\(report.restrictedCount) restricted"),
                                tint: .rxWarning
                            )
                        }
                        if report.failedCount > 0 {
                            OpsPill(
                                text: String(localized: "\(report.failedCount) failed"),
                                tint: .rxDanger
                            )
                        }
                        if report.unknownCount > 0 {
                            OpsPill(
                                text: String(localized: "\(report.unknownCount) unknown"),
                                tint: .secondary
                            )
                        }
                        Spacer(minLength: 0)
                    }
                }

                LabeledContent(String(localized: "Last Checked")) {
                    Text(OpsFormat.time(report.measuredAt))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if let hasCurl = report.hasCurl {
                    let curlText = hasCurl ? "curl" : String(localized: "curl missing")
                    let tcpText = report.tcpTool ?? "none"
                    LabeledContent(String(localized: "Remote Tools")) {
                        Text("\(curlText) · TCP: \(tcpText)")
                            .font(.footnote.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text(String(localized: "Probe Node"))
        } footer: {
            Text(String(localized: "Probes run directly on the selected SSH server without installing an agent. AI service domains check web reachability only and never call AI APIs."))
        }
    }

    // MARK: - Results Sections

    @ViewBuilder
    private func resultsSections(_ report: AppConnectivityReport) -> some View {
        let categories: [AppConnectivityCategory] = [.general, .aiServices, .telegram, .custom]
        ForEach(categories, id: \.self) { category in
            let items = report.samples.filter { $0.category == category }
            if !items.isEmpty {
                Section(AppConnectivityPresentation.categoryTitle(category)) {
                    ForEach(items) { sample in
                        sampleDetailRow(sample)
                    }
                }
            }
        }
    }

    private func sampleDetailRow(_ sample: AppConnectivitySample) -> some View {
        let tint = AppConnectivityPresentation.statusColor(sample.status)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle()
                    .fill(tint)
                    .frame(width: 8, height: 8)
                Text(sample.targetName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if let method = sample.usedMethod, method != "NO_CURL", method != "NO_TOOL" {
                    Text(method)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 4)
                OpsPill(text: AppConnectivityPresentation.compactBadge(for: sample), tint: tint)
            }

            Text(sample.endpoint)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            // Measured timing breakdown — only actual measured values, never fabricated.
            let metrics = timingPairs(for: sample)
            if !metrics.isEmpty {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 84, maximum: 140), spacing: 6)],
                    alignment: .leading,
                    spacing: 6
                ) {
                    ForEach(metrics, id: \.label) { item in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.label)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.tertiary)
                            Text(item.value)
                                .font(.caption.weight(.medium).monospacedDigit())
                                .foregroundStyle(.primary)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                }
            }

            if let failure = sample.failureKind {
                Text(AppConnectivityPresentation.failureDescription(failure))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(tint)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let detail = sample.errorDetail, !detail.isEmpty {
                Text(detail)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 3)
    }

    private func timingPairs(for sample: AppConnectivitySample) -> [(label: String, value: String)] {
        guard sample.status != .unknown else { return [] }
        var pairs: [(String, String)] = []
        if let tcp = sample.tcpMs {
            pairs.append((String(localized: "TCP"), AppConnectivityPresentation.latencyText(tcp)))
        }
        if sample.kind == .https, let tls = sample.tlsMs {
            pairs.append((String(localized: "TLS"), AppConnectivityPresentation.latencyText(tls)))
        }
        if sample.kind == .https, let ttfb = sample.ttfbMs {
            pairs.append((String(localized: "TTFB"), AppConnectivityPresentation.latencyText(ttfb)))
        }
        if let total = sample.totalMs {
            pairs.append((String(localized: "Total"), AppConnectivityPresentation.latencyText(total)))
        }
        if let dns = sample.dnsMs {
            pairs.append((String(localized: "DNS"), AppConnectivityPresentation.latencyText(dns)))
        }
        return pairs
    }

    // MARK: - Target Management Section

    private var manageTargetsSection: some View {
        Section {
            ForEach(store.targets) { target in
                HStack(alignment: .center, spacing: 10) {
                    Button {
                        editingTarget = target
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(target.name)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(target.kind == .https ? "HTTPS" : "TCP")
                                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(Color(uiColor: .tertiarySystemGroupedBackground), in: Capsule())
                            }
                            Text(target.target)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Toggle(
                        "",
                        isOn: Binding(
                            get: { target.isEnabled },
                            set: { store.setEnabled($0, for: target.id) }
                        )
                    )
                    .labelsHidden()
                    .accessibilityLabel(target.name)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) {
                        store.removeTarget(id: target.id)
                    } label: {
                        Label(String(localized: "Delete"), systemImage: "trash")
                    }
                }
            }

            Button {
                showAddSheet = true
            } label: {
                Label(String(localized: "Add Custom Target"), systemImage: "plus.circle")
            }

            Button(role: .destructive) {
                showResetConfirm = true
            } label: {
                Label(String(localized: "Reset to Defaults"), systemImage: "arrow.counterclockwise")
            }
        } header: {
            Text(String(localized: "Manage Targets"))
        } footer: {
            Text(String(localized: "Tap any target to edit it, toggle switches to include or exclude it from probes, or swipe left to delete."))
        }
    }
}

// MARK: - Add / Edit Target Sheet

private struct MobileAppConnectivityTargetEditorSheet: View {
    let existing: AppConnectivityTarget?

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = AppConnectivityStore.shared

    @State private var name: String
    @State private var kind: AppConnectivityProbeKind
    @State private var targetText: String
    @State private var isEnabled: Bool
    @State private var showDeleteConfirm = false

    init(existing: AppConnectivityTarget?) {
        self.existing = existing
        _name = State(initialValue: existing?.name ?? "")
        _kind = State(initialValue: existing?.kind ?? .https)
        _targetText = State(initialValue: existing?.target ?? "")
        _isEnabled = State(initialValue: existing?.isEnabled ?? true)
    }

    private var candidate: AppConnectivityTarget {
        AppConnectivityTarget(
            id: existing?.id ?? "custom-preview",
            name: name,
            kind: kind,
            target: targetText,
            category: existing?.category ?? .custom,
            isEnabled: isEnabled,
            isBuiltIn: existing?.isBuiltIn ?? false,
            expectedStatusCodes: existing?.expectedStatusCodes
        )
    }

    private var validationResult: Result<AppConnectivityTarget, AppConnectivityValidationError> {
        AppConnectivityValidator.validate(candidate)
    }

    private var validationErrorText: String? {
        switch validationResult {
        case .success:
            return nil
        case let .failure(error):
            return AppConnectivityPresentation.validationMessage(error)
        }
    }

    private var hasInput: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !targetText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(String(localized: "Name"), text: $name)
                    Picker(String(localized: "Probe Type"), selection: $kind) {
                        Text("HTTPS").tag(AppConnectivityProbeKind.https)
                        Text("TCP").tag(AppConnectivityProbeKind.tcp)
                    }
                    .pickerStyle(.segmented)

                    TextField(
                        text: $targetText,
                        prompt: Text(verbatim: kind == .https ? "https://example.com/" : "149.154.175.53:443")
                    ) {
                        Text(String(localized: "Target"))
                    }
                    .font(.callout.monospaced())
                    .disableAutocorrection(true)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)

                    Toggle(String(localized: "Enabled"), isOn: $isEnabled)
                } header: {
                    Text(String(localized: "Target"))
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if hasInput, let errorText = validationErrorText {
                            Text(errorText)
                                .foregroundStyle(.rxDanger)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text(
                            kind == .https
                                ? String(localized: "Enter a valid http:// or https:// URL. Non-HTTP schemes and shell metacharacters are rejected.")
                                : String(localized: "Enter host:port (or [IPv6]:port) with port 1–65535.")
                        )
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if let existing {
                    Section {
                        Button(role: .destructive) {
                            showDeleteConfirm = true
                        } label: {
                            Label(String(localized: "Delete Target"), systemImage: "trash")
                        }
                    }
                    .confirmationDialog(
                        String(localized: "Delete \(existing.name)?"),
                        isPresented: $showDeleteConfirm,
                        titleVisibility: .visible
                    ) {
                        Button(String(localized: "Delete"), role: .destructive) {
                            store.removeTarget(id: existing.id)
                            dismiss()
                        }
                        Button(String(localized: "Cancel"), role: .cancel) {}
                    }
                }
            }
            .navigationTitle(existing == nil ? String(localized: "Add Target") : String(localized: "Edit Target"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Save")) {
                        save()
                    }
                    .disabled(validationErrorText != nil)
                }
            }
        }
    }

    private func save() {
        if let existing {
            var updated = existing
            updated.name = name
            updated.kind = kind
            updated.target = targetText
            updated.isEnabled = isEnabled
            if case .success = store.updateTarget(updated) {
                HapticsPreference.impact()
                dismiss()
            }
        } else {
            if case .success = store.addTarget(
                name: name,
                kind: kind,
                target: targetText,
                category: .custom,
                isEnabled: isEnabled
            ) {
                HapticsPreference.impact()
                dismiss()
            }
        }
    }
}
