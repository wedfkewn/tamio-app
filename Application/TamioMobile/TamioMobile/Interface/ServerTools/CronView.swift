//
//  CronView.swift
//  TamioMobile
//
//  The user's crontab and the host's systemd timers. A crontab is written
//  only from the document that was read, with the checksum of that read: if
//  it changed on the server in between, nothing is written and the re-read
//  shows what changed. Next-run times are computed in the server's time zone.
//

import MachineStatusView
import SwiftUI
import TamioModule

private struct CronLoad: Sendable {
    let snapshot: CrontabSnapshot?
    let timeZone: TimeZone?
    let timers: [TimerSummary]?
}

@MainActor
private final class CronModel: ObservableObject {
    enum State: Equatable {
        case loading
        case failed(String)
        case ready
    }

    @Published private(set) var state: State = .loading
    @Published private(set) var snapshot: CrontabSnapshot?
    @Published private(set) var timeZone: TimeZone?
    @Published private(set) var timers: [TimerSummary]?
    @Published private(set) var notice: OpsNotice?
    @Published private(set) var busy = false

    func load(_ session: MonitorSession) async {
        if state != .ready { state = .loading }
        let result = await opsWithShell(session) { shell -> CronLoad in
            let controller = CronController(shell: shell)
            let snapshot = controller.crontab()
            let zone = controller.serverTimeZone()
            let timers: [TimerSummary]? = zone.flatMap { controller.timers(timeZone: $0) }
            return CronLoad(snapshot: snapshot, timeZone: zone, timers: timers)
        }
        guard let result else {
            state = .failed(String(localized: "The server did not answer."))
            return
        }
        guard let snapshot = result.snapshot else {
            state = .failed(String(localized: "crontab could not be read on this server, so it is not shown and cannot be edited here."))
            return
        }
        self.snapshot = snapshot
        timeZone = result.timeZone
        timers = result.timers
        state = .ready
    }

    /// Writes a changed document, comparing against the checksum of the read
    /// it came from, then reloads.
    func write(_ document: CrontabDocument, session: MonitorSession) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let checksum = snapshot?.checksum
        let result = await opsWithShell(session) { shell -> CronWriteResult in
            CronController(shell: shell).write(document, expecting: checksum)
        }
        switch result {
        case .some(.ok):
            notice = OpsNotice(text: String(localized: "Crontab saved."), isError: false)
        case .some(.changed):
            notice = OpsNotice(text: String(localized: "The crontab changed on the server since it was read. Nothing was written; it was reloaded so you can check and try again."), isError: true)
        case let .some(.failed(message)):
            notice = OpsNotice(text: message.isEmpty ? String(localized: "The server did not answer.") : message, isError: true)
        case .some(.unknown), .none:
            notice = OpsNotice(text: String(localized: "The server did not answer."), isError: true)
        }
        await load(session)
    }

    func startTimer(_ unit: String, session: MonitorSession) async {
        let reply = await opsWithShell(session) { shell -> OpsReply in
            OpsReply(output: CronController(shell: shell).startTimer(unit))
        }
        await report(reply, session: session, verb: String(localized: "Start"))
    }

    func stopTimer(_ unit: String, session: MonitorSession) async {
        let reply = await opsWithShell(session) { shell -> OpsReply in
            OpsReply(output: CronController(shell: shell).stopTimer(unit))
        }
        await report(reply, session: session, verb: String(localized: "Stop"))
    }

    private func report(_ reply: OpsReply?, session: MonitorSession, verb: String) async {
        guard let reply, let output = reply.output else {
            notice = OpsNotice(text: String(localized: "The server did not answer."), isError: true)
            return
        }
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        notice = OpsNotice(text: text.isEmpty ? verb : text, isError: false)
        await load(session)
    }

    func nextRunText(for entry: CrontabEntry) -> String? {
        guard let timeZone else { return nil }
        guard let date = entry.expression.nextDate(after: Date(), timeZone: timeZone) else { return nil }
        return OpsFormat.time(date, timeZone: timeZone)
    }
}

struct CronView: View {
    let session: MonitorSession
    @StateObject private var model = CronModel()
    @State private var adding = false
    @State private var pendingDelete: CrontabEntry?

    var body: some View {
        Group {
            switch model.state {
            case .loading:
                ProgressView("Reading the crontab…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .appleGroupedBackground()
            case let .failed(message):
                OpsStateView(
                    systemImage: "clock.badge.exclamationmark",
                    title: "Crontab Unavailable",
                    message: message,
                    retry: { Task { await model.load(session) } }
                )
                .appleGroupedBackground()
            case .ready:
                list
            }
        }
        .navigationTitle("Scheduled Jobs")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    adding = true
                } label: {
                    Label("Add Entry", systemImage: "plus")
                }
                .disabled(model.state != .ready || model.busy)
                Button {
                    Task { await model.load(session) }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
        }
        .sheet(isPresented: $adding) {
            NavigationStack {
                CronEntryEditor(existing: nil, timeZone: model.timeZone) { schedule, command in
                    guard let document = model.snapshot?.document, let updated = document.adding(schedule: schedule, command: command) else { return false }
                    Task { await model.write(updated, session: session) }
                    return true
                }
            }
        }
        .confirmationDialog(
            pendingDelete.map { String(localized: "Delete this scheduled job?") + " " + $0.command } ?? "",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            if let entry = pendingDelete {
                Button("Delete", role: .destructive) {
                    pendingDelete = nil
                    if let document = model.snapshot?.document, let updated = document.removing(at: entry.index) {
                        Task { await model.write(updated, session: session) }
                    }
                }
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        }
        .task { await model.load(session) }
    }

    private var list: some View {
        let entries = model.snapshot?.document.entries ?? []
        return List {
            if let notice = model.notice {
                Section { OpsNoticeBar(notice: notice) }
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
            }
            Section {
                if entries.isEmpty {
                    Text("No scheduled entries in this crontab.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(entries, id: \.index) { entry in
                        entryRow(entry)
                    }
                }
            } header: {
                Text("Crontab")
            } footer: {
                if model.timeZone == nil {
                    Text("The server's time zone could not be read, so next-run times are not shown.")
                } else {
                    Text("Next-run times are in the server's time zone. Editing writes the whole crontab back only if it has not changed since it was read.")
                }
            }

            Section("Systemd Timers") {
                if let timers = model.timers {
                    if timers.isEmpty {
                        Text("No systemd timers on this server.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(timers) { timer in
                            timerRow(timer)
                        }
                    }
                } else {
                    Text(model.timeZone == nil
                        ? String(localized: "Timers could not be read: the server's time zone is unknown.")
                        : String(localized: "The timer list could not be read."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func entryRow(_ entry: CrontabEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(entry.scheduleText)
                    .font(.caption.monospaced().weight(.semibold))
                Spacer(minLength: 4)
                OpsPill(text: entry.enabled ? String(localized: "Enabled") : String(localized: "Disabled"), tint: entry.enabled ? .green : .secondary)
            }
            Text(entry.command)
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .lineLimit(3)
            HStack(spacing: 8) {
                if let next = model.nextRunText(for: entry), entry.enabled {
                    Text(verbatim: "Next: \(next)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button(entry.enabled ? String(localized: "Disable") : String(localized: "Enable")) {
                    guard let document = model.snapshot?.document, let updated = document.settingEnabled(!entry.enabled, at: entry.index) else { return }
                    Task { await model.write(updated, session: session) }
                }
                .font(.caption)
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button(role: .destructive) {
                    pendingDelete = entry
                } label: {
                    Text("Delete")
                }
                .font(.caption)
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 2)
    }

    private func timerRow(_ timer: TimerSummary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(timer.unit)
                .font(.caption.monospaced().weight(.semibold))
            if let next = timer.next {
                Text(verbatim: "Next: \(OpsFormat.time(next, timeZone: model.timeZone))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else {
                Text("Not scheduled")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if let last = timer.last {
                Text(verbatim: "Last: \(OpsFormat.time(last, timeZone: model.timeZone))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .swipeActions(edge: .trailing) {
            Button {
                Task { await model.stopTimer(timer.unit, session: session) }
            } label: {
                Label("Stop", systemImage: "stop.fill")
            }
            .tint(.orange)
            Button {
                Task { await model.startTimer(timer.unit, session: session) }
            } label: {
                Label("Start", systemImage: "play.fill")
            }
            .tint(.green)
        }
    }
}

/// New crontab entry: the schedule text is validated against CronExpression
/// and the next run is previewed in the server's time zone before saving.
private struct CronEntryEditor: View {
    let existing: CrontabEntry?
    let timeZone: TimeZone?
    /// Returns true when the document took the entry.
    let onSave: (String, String) -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var schedule: String = "*/5 * * * *"
    @State private var command: String = ""
    @State private var errorText: String?

    private var preview: String? {
        guard let expression = CronExpression(schedule.trimmingCharacters(in: .whitespaces)) else { return nil }
        return expression.nextDate(after: Date(), timeZone: timeZone ?? .current).map { OpsFormat.time($0, timeZone: timeZone) }
    }

    var body: some View {
        Form {
            Section("Schedule") {
                TextField("*/5 * * * *", text: $schedule)
                    .font(.body.monospaced())
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                if let preview {
                    LabeledContent("Next run", value: preview)
                } else if !schedule.isEmpty {
                    Text("This is not a schedule Cron accepts.")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                } else {
                    Text("Five fields, or a macro such as @daily, @hourly, @weekly.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Command") {
                TextField("/usr/local/bin/backup.sh", text: $command, axis: .vertical)
                    .font(.body.monospaced())
                    .lineLimit(2 ... 6)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }
            if let errorText {
                Section { OpsNoticeBar(notice: OpsNotice(text: errorText, isError: true)) }
            }
        }
        .navigationTitle(existing == nil ? "New Entry" : "Edit Entry")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    let trimmedSchedule = schedule.trimmingCharacters(in: .whitespaces)
                    let trimmedCommand = command.trimmingCharacters(in: .whitespaces)
                    guard !trimmedSchedule.isEmpty, !trimmedCommand.isEmpty else {
                        errorText = String(localized: "A schedule and a command are both required.")
                        return
                    }
                    guard CronExpression(trimmedSchedule) != nil else {
                        errorText = String(localized: "This is not a schedule Cron accepts.")
                        return
                    }
                    if onSave(trimmedSchedule, trimmedCommand) {
                        dismiss()
                    } else {
                        errorText = String(localized: "This entry could not be added to the crontab.")
                    }
                }
            }
        }
    }
}
