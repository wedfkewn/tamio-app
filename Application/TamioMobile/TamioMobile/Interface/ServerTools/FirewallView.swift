//
//  FirewallView.swift
//  TamioMobile
//
//  The host firewall: ufw, firewalld or nftables, detected on the server.
//  Reading rules has three answers — the rules (possibly none), an inactive
//  firewall, or a refusal — and each is shown as what it is. Changes are
//  checked against the SSH port this session runs on, and (where an undo
//  can be built) armed with a 60-second automatic rollback that does not
//  depend on this connection: keep the change or it puts the old state back.
//

import MachineStatusView
import SwiftUI
import TamioModule

private struct FirewallLoad: Sendable {
    let availability: FirewallAvailability
    let rules: FirewallRulesRead?
    let sshPort: Int?
}

private struct FirewallApplyResult: Sendable {
    let output: String?
    let armed: Bool
}

@MainActor
private final class FirewallModel: ObservableObject {
    enum State: Equatable {
        case loading
        case unknown
        case missing
        case noPermission
        case failed(String)
        case ready(kind: FirewallKind)
    }

    struct ArmedChange: Equatable {
        let token: String
        let what: String
        let secondsTotal: Int
        var secondsLeft: Int
    }

    @Published private(set) var state: State = .loading
    @Published private(set) var rulesRead: FirewallRulesRead?
    @Published private(set) var sshPort: Int?
    @Published private(set) var notice: OpsNotice?
    @Published private(set) var busy = false
    @Published private(set) var armed: ArmedChange?

    private var countdown: Task<Void, Never>?
    /// Handle of the ops Live Activity for this rollback window.
    private var opsToken: UUID?

    var kind: FirewallKind? {
        if case let .ready(kind) = state { return kind }
        return nil
    }

    var rules: [FirewallRule] {
        if case let .rules(list)? = rulesRead { return list }
        return []
    }

    func load(_ session: MonitorSession) async {
        if kind == nil { state = .loading }
        let load = await opsWithShell(session) { shell -> FirewallLoad in
            let controller = FirewallController(shell: shell)
            let availability = controller.availability()
            guard case let .available(aFirewallKind) = availability else {
                return FirewallLoad(availability: availability, rules: nil, sshPort: nil)
            }
            return FirewallLoad(availability: availability, rules: controller.rules(aFirewallKind), sshPort: controller.sshPort())
        }
        guard let load else {
            state = .failed(String(localized: "The server did not answer."))
            return
        }
        rulesRead = load.rules
        sshPort = load.sshPort
        switch load.availability {
        case let .available(aFirewallKind):
            state = .ready(kind: aFirewallKind)
        case .missing:
            state = .missing
        case .noPermission:
            state = .noPermission
        case .unknown:
            state = .unknown
        }
    }

    // MARK: - Undo commands

    /// The command that takes back a rule we just added. nil when it cannot
    /// be built (nftables has no handle to delete before the rule exists).
    static func undo(forAdd kind: FirewallKind, action: FirewallAction, port: Int, transport: TransportProtocol, source: String?) -> String? {
        switch kind {
        case .ufw:
            if let source {
                return "LC_ALL=C ufw --force delete \(action.rawValue) proto \(transport.rawValue) from \(source) to any port \(port) 2>&1"
            }
            return "LC_ALL=C ufw --force delete \(action.rawValue) \(port)/\(transport.rawValue) 2>&1"
        case .firewalld:
            if action == .allow, source == nil {
                return "LC_ALL=C firewall-cmd --permanent --remove-port=\(port)/\(transport.rawValue) 2>&1 && LC_ALL=C firewall-cmd --reload 2>&1"
            }
            let rich: String
            if let source {
                rich = "rule family=\"ipv4\" source address=\"\(source)\" port port=\"\(port)\" protocol=\"\(transport.rawValue)\" \(action == .allow ? "accept" : "drop")"
            } else {
                rich = "rule family=\"ipv4\" port port=\"\(port)\" protocol=\"\(transport.rawValue)\" drop"
            }
            return "LC_ALL=C firewall-cmd --permanent --remove-rich-rule=\(ShellQuote.single(rich)) 2>&1 && LC_ALL=C firewall-cmd --reload 2>&1"
        case .nftables:
            return nil
        }
    }

    /// The command that puts back a rule we just removed, built from what
    /// the rule said it was. nil when the rule does not name a single port.
    static func undo(forRemoving rule: FirewallRule, kind: FirewallKind) -> String? {
        guard let port = rule.port, let transport = TransportProtocol(rawValue: rule.transport ?? "tcp") else { return nil }
        return FirewallCommands.rule(
            kind,
            action: rule.isAllow ? .allow : .deny,
            port: port,
            transport: transport,
            source: rule.source,
            target: rule.nftTarget
        )
    }

    // MARK: - Changing

    func add(action: FirewallAction, port: Int, transport: TransportProtocol, source: String?, session: MonitorSession) async {
        guard let kind, !busy else { return }
        let target: NFTTarget? = kind == .nftables ? rules.compactMap(\.nftTarget).first : nil
        guard let command = FirewallCommands.rule(kind, action: action, port: port, transport: transport, source: source, target: target) else {
            notice = OpsNotice(text: String(localized: "This rule cannot be built for the detected firewall."), isError: true)
            return
        }
        let undo = Self.undo(forAdd: kind, action: action, port: port, transport: transport, source: source)
        let what = "\(action.rawValue) \(port)/\(transport.rawValue)\(source.map { " from \($0)" } ?? "")"
        await apply(kind: kind, apply: command, undo: undo, what: what, session: session)
    }

    func remove(_ rule: FirewallRule, session: MonitorSession) async {
        guard let kind, !busy else { return }
        guard let command = FirewallCommands.removeRule(kind, rule: rule) else {
            notice = OpsNotice(text: String(localized: "This rule cannot be removed from here."), isError: true)
            return
        }
        let undo = Self.undo(forRemoving: rule, kind: kind)
        await apply(kind: kind, apply: command, undo: undo, what: rule.raw.isEmpty ? rule.id : rule.raw, session: session)
    }

    private func apply(kind: FirewallKind, apply command: String, undo: String?, what: String, session: MonitorSession) async {
        busy = true
        defer { busy = false }
        let token = OpsFormat.token()
        let result = await opsWithShell(session) { shell -> FirewallApplyResult in
            let controller = FirewallController(shell: shell)
            controller.snapshot(kind, token: token)
            if let undo {
                let output = controller.apply(apply: command, undo: undo, token: token, seconds: 60)
                return FirewallApplyResult(output: output, armed: true)
            }
            return FirewallApplyResult(output: controller.run(command, timeout: controller.actionTimeout), armed: false)
        }
        guard let result, let output = result.output else {
            notice = OpsNotice(text: String(localized: "The server did not answer."), isError: true)
            return
        }
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.armed {
            startCountdown(token: token, what: what)
            notice = OpsNotice(text: text.isEmpty
                ? String(localized: "The change is live. It will be rolled back automatically unless you keep it.")
                : text, isError: false)
        } else {
            notice = OpsNotice(text: text.isEmpty ? String(localized: "The server did not answer.") : text, isError: text.isEmpty)
            await load(session)
        }
    }

    // MARK: - Rollback countdown

    private func startCountdown(token: String, what: String) {
        countdown?.cancel()
        let total = 60
        armed = ArmedChange(token: token, what: what, secondsTotal: total, secondsLeft: total)
        opsToken = OpsLiveActivityCenter.shared.begin(title: String(localized: "Firewall change"), detail: what, step: 0, steps: total)
        countdown = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, let current = self.armed, current.token == token else { return }
                let left = current.secondsLeft - 1
                if left <= 0 {
                    self.armed = nil
                    self.notice = OpsNotice(text: String(localized: "The 60 seconds passed without a confirmation: the change was rolled back automatically."), isError: false)
                    self.armedExpired = token
                    OpsLiveActivityCenter.shared.finish(token: self.opsToken, detail: String(localized: "Rolled back automatically"), phase: .completed)
                    self.opsToken = nil
                    return
                }
                self.armed = ArmedChange(token: token, what: what, secondsTotal: total, secondsLeft: left)
                OpsLiveActivityCenter.shared.update(token: self.opsToken, detail: String(format: String(localized: "Rollback in %llds"), Int64(left)), step: total - left, steps: total)
            }
        }
    }

    /// Set when the countdown ran out, so the view reloads the rules once.
    @Published var armedExpired: String?

    /// Keeps the change: the rollback script is deleted before it fires.
    func keepChanges(session: MonitorSession) async {
        guard let armed else { return }
        let token = armed.token
        countdown?.cancel()
        self.armed = nil
        OpsLiveActivityCenter.shared.finish(token: opsToken, detail: String(localized: "Change kept"), phase: .completed)
        opsToken = nil
        let reply = await opsWithShell(session) { shell -> OpsReply in
            OpsReply(output: FirewallController(shell: shell).confirm(token: token))
        }
        guard let reply, let output = reply.output else {
            notice = OpsNotice(text: String(localized: "The server did not answer."), isError: true)
            return
        }
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        notice = OpsNotice(text: text.isEmpty ? String(localized: "The change was kept.") : text, isError: false)
        await load(session)
    }

    func reloadAfterExpiry(session: MonitorSession) async {
        armedExpired = nil
        await load(session)
    }
}

struct FirewallView: View {
    let session: MonitorSession
    @StateObject private var model = FirewallModel()
    @State private var adding = false
    @State private var pendingRemove: FirewallRule?

    var body: some View {
        Group {
            switch model.state {
            case .loading:
                ProgressView("Looking for a firewall…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .appleGroupedBackground()
            case .missing:
                OpsStateView(
                    systemImage: "shield.slash",
                    title: "No Firewall CLI",
                    message: String(localized: "ufw, firewalld and nft were not found on this server.")
                )
                .appleGroupedBackground()
            case .noPermission:
                OpsStateView(
                    systemImage: "lock",
                    title: "No Permission",
                    message: String(localized: "A firewall is installed but this user may not read or change it. Tamio never configures passwordless sudo."),
                    retry: { Task { await model.load(session) } }
                )
                .appleGroupedBackground()
            case .unknown:
                OpsStateView(
                    systemImage: "questionmark.circle",
                    title: "Unknown",
                    message: String(localized: "Could not tell whether this server runs a firewall. Check the connection and try again."),
                    retry: { Task { await model.load(session) } }
                )
                .appleGroupedBackground()
            case let .failed(message):
                OpsStateView(
                    systemImage: "exclamationmark.triangle",
                    title: "Could Not Read Firewall Rules",
                    message: message,
                    retry: { Task { await model.load(session) } }
                )
                .appleGroupedBackground()
            case let .ready(kind):
                content(kind: kind)
            }
        }
        .navigationTitle("Firewall")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    adding = true
                } label: {
                    Label("Add Rule", systemImage: "plus")
                }
                .disabled(model.kind == nil || model.busy || model.armed != nil)
                Button {
                    Task { await model.load(session) }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
        }
        .sheet(isPresented: $adding) {
            NavigationStack {
                FirewallRuleEditor(kind: model.kind ?? .ufw, sshPort: model.sshPort, hasNFTTarget: model.rules.contains { $0.nftTarget != nil }) { action, port, transport, source in
                    Task { await model.add(action: action, port: port, transport: transport, source: source, session: session) }
                }
            }
        }
        .task { await model.load(session) }
        .task(id: model.armedExpired) {
            if model.armedExpired != nil { await model.reloadAfterExpiry(session: session) }
        }
        .confirmationDialog(
            pendingRemove.map { String(localized: "Remove this rule?") + " " + $0.raw } ?? "",
            isPresented: Binding(get: { pendingRemove != nil }, set: { if !$0 { pendingRemove = nil } }),
            titleVisibility: .visible
        ) {
            if let rule = pendingRemove {
                Button("Remove", role: .destructive) {
                    pendingRemove = nil
                    Task { await model.remove(rule, session: session) }
                }
            }
            Button("Cancel", role: .cancel) { pendingRemove = nil }
        } message: {
            if let rule = pendingRemove {
                Text(removeMessage(rule))
            }
        }
    }

    private func removeMessage(_ rule: FirewallRule) -> String {
        switch FirewallGuard.risk(removing: rule, currentSSHPort: model.sshPort) {
        case let .closesCurrentSSH(port):
            return String(format: String(localized: "This is the allow rule of port %lld, the port this SSH session uses. Removing it would cut the connection; Tamio refuses."), Int64(port))
        case .unknownCurrentPort:
            return String(localized: "The SSH port of this session could not be read ($SSH_CONNECTION was empty), so it could not be checked that this rule is safe to remove.")
        case .safe:
            return String(localized: "Where an undo can be built, the change is rolled back after 60 seconds unless you keep it.")
        }
    }

    @ViewBuilder
    private func content(kind: FirewallKind) -> some View {
        List {
            if let armed = model.armed {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: "timer")
                                .foregroundStyle(.orange)
                            Text(String(format: String(localized: "Rollback in %llds"), Int64(armed.secondsLeft)))
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                            Spacer()
                        }
                        Text(armed.what)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        ProgressView(value: Double(armed.secondsTotal - armed.secondsLeft), total: Double(armed.secondsTotal))
                            .tint(.orange)
                        Button {
                            Task { await model.keepChanges(session: session) }
                        } label: {
                            Label("Keep Changes", systemImage: "checkmark.shield")
                                .frame(maxWidth: .infinity)
                        }
                        .appleProminentButton()
                    }
                    .padding(.vertical, 4)
                } footer: {
                    Text("The change is live now. If you do not keep it, the previous rules are put back automatically after 60 seconds by a timer on the server that does not depend on this connection.")
                }
            }

            if let notice = model.notice {
                Section { OpsNoticeBar(notice: notice) }
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
            }

            switch model.rulesRead {
            case .none:
                Section { ProgressView() }
            case .some(.noPermission):
                Section {
                    OpsNoticeBar(notice: OpsNotice(text: String(localized: "A firewall is installed but this user may not read or change it. Tamio never configures passwordless sudo."), isError: true))
                }
            case .some(.inactive):
                Section {
                    OpsNoticeBar(notice: OpsNotice(text: String(localized: "The firewall is installed but switched off."), isError: false))
                }
            case let .some(.failed(message)):
                Section {
                    OpsNoticeBar(notice: OpsNotice(text: message, isError: true))
                }
            case let .some(.rules(rules)):
                Section {
                    if rules.isEmpty {
                        Text("No rules.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(rules) { rule in
                            ruleRow(rule)
                        }
                    }
                } header: {
                    Text(verbatim: "\(kind.rawValue) · \(rules.count)")
                        .font(.caption.monospacedDigit())
                } footer: {
                    if let sshPort = model.sshPort {
                        Text(String(format: String(localized: "This SSH session runs on port %lld. Tamio refuses changes that would cut it."), Int64(sshPort)))
                    } else {
                        Text("The port of this SSH session could not be read ($SSH_CONNECTION was empty), so Tamio cannot tell whether a change would cut it.")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func ruleRow(_ rule: FirewallRule) -> some View {
        HStack(alignment: .top, spacing: 8) {
            OpsPill(text: rule.action, tint: rule.isAllow ? .green : .red)
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.raw.isEmpty ? rule.id : rule.raw)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                if let port = rule.port {
                    Text(verbatim: "\(port)\(rule.transport.map { "/\($0)" } ?? "")\(rule.source.map { " ← \($0)" } ?? "")")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            Button(role: .destructive) {
                askRemove(rule)
            } label: {
                Image(systemName: "trash")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .disabled(model.busy || model.armed != nil)
        }
        .padding(.vertical, 2)
    }

    private func askRemove(_ rule: FirewallRule) {
        switch FirewallGuard.risk(removing: rule, currentSSHPort: model.sshPort) {
        case let .closesCurrentSSH(port):
            model.refuse(port: port)
        case .unknownCurrentPort, .safe:
            pendingRemove = rule
        }
    }
}

extension FirewallModel {
    /// Shows the refusal for a change that would cut this SSH session.
    func refuse(port: Int) {
        notice = OpsNotice(
            text: String(format: String(localized: "Refused: this is the allow rule of port %lld, the port this SSH session uses. Removing it would cut the connection."), Int64(port)),
            isError: true
        )
    }
}

/// Add-rule form: port and address are checked here and by
/// FirewallCommands; a rule that would cut this SSH session is refused
/// before anything reaches the server.
private struct FirewallRuleEditor: View {
    let kind: FirewallKind
    let sshPort: Int?
    let hasNFTTarget: Bool
    let onApply: (FirewallAction, Int, TransportProtocol, String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var action: FirewallAction = .allow
    @State private var portText = ""
    @State private var transport: TransportProtocol = .tcp
    @State private var source = ""
    @State private var errorText: String?
    @State private var warnedUnknownPort = false

    private var trimmedSource: String? {
        let value = source.trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }

    var body: some View {
        Form {
            Section("Rule") {
                Picker("Action", selection: $action) {
                    Text("Allow").tag(FirewallAction.allow)
                    Text("Deny").tag(FirewallAction.deny)
                }
                .pickerStyle(.segmented)
                TextField("Port", text: $portText)
                    .keyboardType(.numberPad)
                Picker("Protocol", selection: $transport) {
                    Text("TCP").tag(TransportProtocol.tcp)
                    Text("UDP").tag(TransportProtocol.udp)
                }
                .pickerStyle(.segmented)
                TextField("Source address or subnet (optional)", text: $source)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }
            if let errorText {
                Section { OpsNoticeBar(notice: OpsNotice(text: errorText, isError: true)) }
            }
            Section {
                Button(action: apply) {
                    Label(warnedUnknownPort ? "Apply Anyway" : "Apply", systemImage: "plus.circle")
                        .frame(maxWidth: .infinity)
                }
                .appleProminentButton()
                .disabled(kind == .nftables && !hasNFTTarget)
            } footer: {
                if kind == .nftables && !hasNFTTarget {
                    Text("nftables: no table and chain were read, so a new rule cannot be placed. Nothing is guessed.")
                } else if let sshPort {
                    Text(verbatim: "\(kind.rawValue) · this SSH session runs on port \(sshPort)")
                } else {
                    Text(verbatim: "\(kind.rawValue) · the port of this SSH session could not be read")
                }
            }
        }
        .navigationTitle("Add Rule")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
    }

    private func apply() {
        errorText = nil
        guard let port = Int(portText.trimmingCharacters(in: .whitespaces)), (1 ... 65535).contains(port) else {
            errorText = String(localized: "A port is a whole number from 1 to 65535.")
            return
        }
        if let source = trimmedSource, !FirewallParser.isValidIPv4OrCIDR(source) {
            errorText = String(localized: "The source must be an IPv4 address or a subnet such as 10.0.0.0/8.")
            return
        }
        switch FirewallGuard.risk(adding: action, port: port, transport: transport, currentSSHPort: sshPort) {
        case let .closesCurrentSSH(current):
            errorText = String(format: String(localized: "Refused: denying port %lld would cut this SSH session."), Int64(current))
            return
        case .unknownCurrentPort:
            if !warnedUnknownPort {
                warnedUnknownPort = true
                errorText = String(localized: "The SSH port of this session could not be read ($SSH_CONNECTION was empty). Check the rule before applying; tap again to proceed.")
                return
            }
        case .safe:
            break
        }
        onApply(action, port, transport, trimmedSource)
        dismiss()
    }
}
