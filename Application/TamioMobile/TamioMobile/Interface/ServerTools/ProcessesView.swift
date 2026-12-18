//
//  ProcessesView.swift
//  TamioMobile
//
//  Every process on the server from ps: sortable list or parent/child tree,
//  one process's details, any signal (re-checking the process's start time
//  first, so a reused PID is never signalled), and renice.
//

import MachineStatusView
import SwiftUI
import TamioModule

@MainActor
private final class ProcessesModel: ObservableObject {
    enum Display: String, CaseIterable, Identifiable {
        case list
        case tree

        var id: String { rawValue }
        var title: String { self == .list ? String(localized: "List") : String(localized: "Tree") }
    }

    enum SortKey: String, CaseIterable, Identifiable {
        case cpu
        case memory
        case pid

        var id: String { rawValue }
        var title: String {
            switch self {
            case .cpu: String(localized: "CPU")
            case .memory: String(localized: "Memory")
            case .pid: "PID"
            }
        }
    }

    @Published private(set) var processes: [ServerProcess] = []
    @Published private(set) var loaded = false
    @Published private(set) var errorText: String?
    @Published var query = ""
    @Published var display: Display = .list
    @Published var sort: SortKey = .cpu

    func load(_ session: MonitorSession) async {
        let listed = await opsWithShell(session) { shell -> String in
            OpsRun.run(shell, ProcessListParser.listCommand, timeout: 25)
        }
        guard let listed else {
            errorText = String(localized: "The server did not answer.")
            loaded = true
            return
        }
        let parsed = ProcessListParser.parse(listed)
        if parsed.isEmpty {
            let trimmed = listed.trimmingCharacters(in: .whitespacesAndNewlines)
            errorText = trimmed.isEmpty ? String(localized: "The server printed no process list.") : trimmed
        } else {
            errorText = nil
        }
        processes = parsed
        loaded = true
    }

    /// Rows for the current display mode: flat sorted list, or the tree
    /// (filtered so a match keeps its ancestors).
    func rows() -> [ProcessRow] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        switch display {
        case .tree:
            return ProcessTree.rows(for: processes, matching: needle).map { ProcessRow(process: $0.process, depth: $0.depth) }
        case .list:
            let matching = needle.isEmpty ? processes : processes.filter {
                $0.command.lowercased().contains(needle) || $0.user.lowercased().contains(needle) || String($0.pid).contains(needle)
            }
            let sorted: [ServerProcess]
            switch sort {
            case .cpu: sorted = matching.sorted { $0.cpuPercent > $1.cpuPercent }
            case .memory: sorted = matching.sorted { $0.residentKB > $1.residentKB }
            case .pid: sorted = matching.sorted { $0.pid < $1.pid }
            }
            return sorted.map { ProcessRow(process: $0, depth: 0) }
        }
    }
}

struct ProcessRow: Identifiable, Equatable {
    let process: ServerProcess
    let depth: Int
    var id: Int { process.pid }
}

struct ProcessesView: View {
    let session: MonitorSession
    @StateObject private var model = ProcessesModel()

    var body: some View {
        Group {
            if !model.loaded {
                ProgressView("Loading processes…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .appleGroupedBackground()
            } else if let errorText = model.errorText {
                OpsStateView(
                    systemImage: "exclamationmark.triangle",
                    title: "Could Not Read Processes",
                    message: errorText,
                    retry: { Task { await model.load(session) } }
                )
                .appleGroupedBackground()
            } else if model.processes.isEmpty {
                OpsStateView(
                    systemImage: "waveform.path.ecg",
                    title: "No Processes",
                    message: String(localized: "The server listed no processes.")
                )
                .appleGroupedBackground()
            } else {
                list
            }
        }
        .navigationTitle("Processes")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $model.query, prompt: Text("Search processes"))
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Picker("Display", selection: $model.display) {
                    ForEach(ProcessesModel.Display.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.menu)
                if model.display == .list {
                    Picker("Sort", selection: $model.sort) {
                        ForEach(ProcessesModel.SortKey.allCases) { key in
                            Text(key.title).tag(key)
                        }
                    }
                    .pickerStyle(.menu)
                }
                Button {
                    Task { await model.load(session) }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
        }
        .task { await model.load(session) }
    }

    private var list: some View {
        let rows = model.rows()
        return List {
            if rows.isEmpty {
                Section {
                    Text("No results")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    ForEach(rows) { row in
                        NavigationLink {
                            ProcessDetailView(session: session, process: row.process)
                        } label: {
                            rowView(row)
                        }
                    }
                } header: {
                    Text(String(format: String(localized: "%lld of %lld"), Int64(rows.count), Int64(model.processes.count)))
                        .font(.caption.monospacedDigit())
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func rowView(_ row: ProcessRow) -> some View {
        let process = row.process
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(process.command)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .padding(.leading, CGFloat(row.depth) * 12)
                HStack(spacing: 6) {
                    Text(verbatim: "PID \(process.pid)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text(process.user)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(ProcessFormat.uptime(process.elapsedSeconds))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                Text(String(format: "%.1f%%", process.cpuPercent))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(process.cpuPercent >= 50 ? .orange : .primary)
                Text(OpsFormat.bytes(Double(process.residentKB) * 1024))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct ProcessDetailView: View {
    let session: MonitorSession
    let process: ServerProcess

    @State private var chosenSignal: ProcessSignal = .term
    @State private var confirmedSignal: ProcessSignal?
    @State private var niceValue = 0
    @State private var notice: OpsNotice?
    @State private var busy = false

    var body: some View {
        List {
            Section("Process") {
                LabeledContent("PID", value: "\(process.pid)")
                LabeledContent("Parent PID", value: "\(process.ppid)")
                LabeledContent("User", value: process.user)
                LabeledContent("State", value: process.state)
                LabeledContent("CPU", value: String(format: "%.1f%%", process.cpuPercent))
                LabeledContent("Memory", value: String(format: "%.1f%%", process.memoryPercent))
                LabeledContent("Resident", value: OpsFormat.bytes(Double(process.residentKB) * 1024))
                LabeledContent("Started", value: process.startTag)
                LabeledContent("Uptime", value: ProcessFormat.uptime(process.elapsedSeconds))
                Text(process.command)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
            }

            if let notice {
                Section { OpsNoticeBar(notice: notice) }
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
            }

            Section {
                Picker("Signal", selection: $chosenSignal) {
                    ForEach(ProcessSignal.allCases, id: \.self) { signal in
                        Text(signal.displayName).tag(signal)
                    }
                }
                Button(role: chosenSignal.cannotBeCaught ? .destructive : nil) {
                    confirmedSignal = chosenSignal
                } label: {
                    HStack {
                        Label(String(format: String(localized: "Send %@"), chosenSignal.displayName), systemImage: "bolt.fill")
                        Spacer()
                        if busy { ProgressView().controlSize(.small) }
                    }
                }
                .disabled(busy)
            } header: {
                Text("Signal")
            } footer: {
                Text("The PID's start time is checked again right before the signal, so a PID that was reused by another process is left alone.")
            }

            Section {
                Stepper(value: $niceValue, in: ProcessCommands.niceRange) {
                    LabeledContent("Nice", value: "\(niceValue)")
                }
                Button {
                    Task { await applyNice() }
                } label: {
                    Label("Apply nice", systemImage: "slider.horizontal.3")
                }
                .disabled(busy)
            } header: {
                Text("Priority")
            } footer: {
                Text("Range −20 (most favourable) to 19 (least favourable). A lower value needs root.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("PID \(process.pid)")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { niceValue = 0 }
        .confirmationDialog(
            confirmedSignal.map { "\(String(localized: "Send")) \($0.displayName) → PID \(process.pid)?" } ?? "",
            isPresented: Binding(get: { confirmedSignal != nil }, set: { if !$0 { confirmedSignal = nil } }),
            titleVisibility: .visible
        ) {
            if let signal = confirmedSignal {
                Button(signal.displayName, role: signal.cannotBeCaught ? .destructive : nil) {
                    confirmedSignal = nil
                    Task { await send(signal) }
                }
            }
            Button("Cancel", role: .cancel) { confirmedSignal = nil }
        } message: {
            if let signal = confirmedSignal {
                Text(signal.cannotBeCaught
                    ? String(localized: "This signal cannot be caught or ignored: the process ends at once.")
                    : String(localized: "The process receives this signal and decides what to do with it."))
            }
        }
    }

    private func send(_ signal: ProcessSignal) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let pid = process.pid
        let start = process.startTag
        let outcome = await opsWithShell(session) { shell -> ProcessCommandOutcome in
            guard let command = ProcessCommands.kill(pid: pid, signal: signal, expectingStart: start) else {
                return .failed("refused")
            }
            let output = OpsRun.run(shell, command, timeout: 15)
            return ProcessCommands.parseKillOutcome(output)
        }
        guard let outcome else {
            notice = OpsNotice(text: String(localized: "The server did not answer."), isError: true)
            return
        }
        switch outcome {
        case .killed:
            notice = OpsNotice(text: String(format: String(localized: "Sent %@ to PID %lld"), signal.displayName, pid), isError: false)
        case .gone:
            notice = OpsNotice(text: String(format: String(localized: "PID %lld is no longer running"), Int64(pid)), isError: false)
        case .changed:
            notice = OpsNotice(text: String(format: String(localized: "PID %lld now belongs to another process; nothing was sent"), Int64(pid)), isError: true)
        case let .failed(text):
            notice = OpsNotice(text: text.isEmpty ? String(format: String(localized: "Could not signal PID %lld"), Int64(pid)) : text, isError: true)
        }
    }

    private func applyNice() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let pid = process.pid
        let nice = niceValue
        let output = await opsWithShell(session) { shell -> String in
            guard let command = ProcessCommands.renice(pid: pid, nice: nice) else { return "" }
            return OpsRun.run(shell, command, timeout: 15)
        }
        let text = (output ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        notice = OpsNotice(text: text.isEmpty ? String(localized: "The server did not answer.") : text, isError: text.isEmpty)
    }
}
