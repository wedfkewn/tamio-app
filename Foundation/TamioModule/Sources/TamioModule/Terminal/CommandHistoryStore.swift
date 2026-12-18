//
//  CommandHistoryStore.swift
//  TamioModule
//
//  A client-side command history per server: what the user typed in a
//  terminal (or ran from a snippet), searchable and starrable. It never
//  reads the remote shell's history, and it never stores output.
//
//  In memory only by default. What is typed into a terminal can include
//  secrets ("sudo" and the password that follows, passphrases for keys), so
//  `shared` writes nothing to disk; a caller that wants the history to
//  survive a restart passes an explicit file URL.
//

import Foundation

public struct CommandHistoryEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let machineID: RDMachine.ID
    public let command: String
    public var executedAt: Date
    public var isStarred: Bool

    public init(id: UUID = UUID(), machineID: RDMachine.ID, command: String, executedAt: Date = Date(), isStarred: Bool = false) {
        self.id = id
        self.machineID = machineID
        self.command = command
        self.executedAt = executedAt
        self.isStarred = isStarred
    }
}

@MainActor
public final class CommandHistoryStore: ObservableObject {
    /// The app-wide store: memory only. Persisting typed input needs a
    /// deliberate opt-in (`init(file:)`), and a controlled switch in the UI
    /// that reads the history.
    public static let shared = CommandHistoryStore(file: nil)

    /// Everything recorded, oldest first.
    @Published public private(set) var entries: [CommandHistoryEntry] = []

    /// How many commands are kept per server (starred ones are never trimmed).
    public let perMachineLimit: Int

    private let file: URL?

    public init(file: URL? = nil, perMachineLimit: Int = 200) {
        self.file = file
        self.perMachineLimit = max(1, perMachineLimit)
        load()
    }

    /// False for the shared in-memory store.
    public var persistsToDisk: Bool { file != nil }

    /// Where an opt-in store would write. Not used by `shared`.
    public static var defaultFile: URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let folder = support.appendingPathComponent(Bundle.main.bundleIdentifier ?? "sb.moe.tamio", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("command-history.json")
    }

    // MARK: - Recording

    /// Records a command the user ran on the server. Blank input is ignored;
    /// repeating the last command only bumps its time.
    public func record(_ command: String, for machineID: RDMachine.ID, at date: Date = Date()) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let last = entries.lastIndex(where: { $0.machineID == machineID }), entries[last].command == trimmed {
            entries[last].executedAt = date
        } else {
            entries.append(CommandHistoryEntry(machineID: machineID, command: trimmed, executedAt: date))
        }
        trim(machineID)
        save()
    }

    // MARK: - Reading

    /// Newest first, optionally narrowed by a substring of the command.
    public func history(for machineID: RDMachine.ID, matching query: String = "") -> [CommandHistoryEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return entries
            .filter { $0.machineID == machineID }
            .filter { needle.isEmpty || $0.command.lowercased().contains(needle) }
            .sorted { $0.executedAt > $1.executedAt }
    }

    public func starred(for machineID: RDMachine.ID) -> [CommandHistoryEntry] {
        history(for: machineID).filter(\.isStarred)
    }

    // MARK: - Editing

    public func toggleStar(_ id: CommandHistoryEntry.ID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].isStarred.toggle()
        save()
    }

    public func remove(_ id: CommandHistoryEntry.ID) {
        entries.removeAll { $0.id == id }
        save()
    }

    public func clear(for machineID: RDMachine.ID) {
        entries.removeAll { $0.machineID == machineID && !$0.isStarred }
        save()
    }

    // MARK: - Persistence

    private func trim(_ machineID: RDMachine.ID) {
        while entries.filter({ $0.machineID == machineID }).count > perMachineLimit {
            guard let victim = entries.firstIndex(where: { $0.machineID == machineID && !$0.isStarred }) else { break }
            entries.remove(at: victim)
        }
    }

    private func load() {
        guard let file, let data = try? Data(contentsOf: file),
              let decoded = try? JSONDecoder().decode([CommandHistoryEntry].self, from: data)
        else { return }
        entries = decoded
    }

    private func save() {
        guard let file, let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: file, options: .atomic)
    }
}
