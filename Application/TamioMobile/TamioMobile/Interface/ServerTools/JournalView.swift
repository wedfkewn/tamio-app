//
//  JournalView.swift
//  TamioMobile
//
//  One unit's journal (`journalctl -o json`), with a text filter and a
//  minimum severity. Entries are what journalctl printed; an error it
//  printed instead is shown as an error, never as "no entries".
//

import MachineStatusView
import SwiftUI
import TamioModule

private struct JournalSnapshot: Sendable {
    let entries: [JournalEntry]
    let error: String?
}

private enum SeverityFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case error
    case warning
    case info

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: String(localized: "All")
        case .error: String(localized: "Errors")
        case .warning: String(localized: "Warnings")
        case .info: String(localized: "Info")
        }
    }

    var priority: JournalPriority? {
        switch self {
        case .all: nil
        case .error: .error
        case .warning: .warning
        case .info: .info
        }
    }
}

struct JournalView: View {
    let session: MonitorSession
    let unit: String

    @State private var entries: [JournalEntry] = []
    @State private var loaded = false
    @State private var errorText: String?
    @State private var query = ""
    @State private var severity: SeverityFilter = .all
    @State private var loading = false

    var body: some View {
        Group {
            if !loaded {
                ProgressView("Loading journal…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .appleGroupedBackground()
            } else if let errorText {
                OpsStateView(
                    systemImage: "exclamationmark.triangle",
                    title: "Could Not Read the Journal",
                    message: errorText,
                    retry: { Task { await load() } }
                )
                .appleGroupedBackground()
            } else if entries.isEmpty {
                OpsStateView(
                    systemImage: "doc.text",
                    title: "No Journal Entries",
                    message: query.isEmpty
                        ? String(localized: "journalctl printed nothing for this unit.")
                        : String(localized: "No entry contains that text."),
                    retry: { Task { await load() } }
                )
                .appleGroupedBackground()
            } else {
                List {
                    Section {
                        ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                            entryRow(entry)
                        }
                    } header: {
                        Text(String(format: String(localized: "%lld entries"), Int64(entries.count)))
                            .font(.caption.monospacedDigit())
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .navigationTitle(unit)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: Text("Filter journal"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Severity", selection: $severity) {
                        ForEach(SeverityFilter.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                } label: {
                    Label("Severity", systemImage: "line.3.horizontal.decrease.circle")
                }
            }
        }
        .onChange(of: severity) { _, _ in Task { await load() } }
        .onSubmit(of: .search) { Task { await load() } }
        .task { await load() }
    }

    private func entryRow(_ entry: JournalEntry) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(entry.timestamp.map { OpsFormat.time($0) } ?? "—")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                if let identifier = entry.identifier, !identifier.isEmpty {
                    Text(identifier)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if let priority = entry.priority {
                    OpsPill(text: priority.name, tint: tint(priority))
                }
            }
            Text(entry.message.isEmpty ? " " : entry.message)
                .font(.caption.monospaced())
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .lineLimit(4)
        }
        .padding(.vertical, 2)
    }

    private func tint(_ priority: JournalPriority) -> Color {
        switch priority {
        case .emergency, .alert, .critical, .error: .red
        case .warning: .orange
        case .notice, .info: .secondary
        case .debug: .secondary
        }
    }

    private func load() async {
        if !loaded { loading = true }
        let name = unit
        let minimum = severity.priority
        let grep = query.trimmingCharacters(in: .whitespaces)
        let snapshot = await opsWithShell(session) { shell -> JournalSnapshot in
            guard let command = SystemdCommands.journal(unit: name, lines: 250, minimumPriority: minimum, grep: grep.isEmpty ? nil : grep) else {
                return JournalSnapshot(entries: [], error: "journalctl was not asked: the unit name is not valid")
            }
            let output = OpsRun.run(shell, command, timeout: 30)
            let parsed = SystemdParser.parseJournalJSON(output)
            let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
            if parsed.isEmpty, !trimmed.isEmpty {
                // journalctl prints its complaint as plain text, not JSON.
                return JournalSnapshot(entries: [], error: trimmed)
            }
            return JournalSnapshot(entries: parsed, error: nil)
        }
        loading = false
        guard let snapshot else {
            loaded = true
            errorText = String(localized: "The server did not answer.")
            return
        }
        errorText = snapshot.error
        entries = snapshot.entries
        loaded = true
    }
}
