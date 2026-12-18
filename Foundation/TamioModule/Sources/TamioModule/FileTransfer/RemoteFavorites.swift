//
//  RemoteFavorites.swift
//  TamioModule
//
//  Per-server bookmarks for remote folders: a small JSON file in
//  Application Support. Paths are stored as normalised absolute paths and
//  a path is listed once per server.
//

import Foundation

public struct RemoteFavorite: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let path: String
    public var label: String
    public let addedAt: Date

    public init(id: UUID = UUID(), path: String, label: String, addedAt: Date = Date()) {
        self.id = id
        self.path = path
        self.label = label
        self.addedAt = addedAt
    }
}

struct RemoteFavoriteEntry: Codable, Equatable {
    let machineID: UUID
    var favorite: RemoteFavorite
}

public final class RemoteFavoritesStore: @unchecked Sendable {
    public static let shared = RemoteFavoritesStore()

    private let lock = NSLock()
    private let file: URL?
    private var entries: [RemoteFavoriteEntry] = []

    public init(file: URL? = RemoteFavoritesStore.defaultFile) {
        self.file = file
        if let file, let data = try? Data(contentsOf: file), let decoded = try? JSONDecoder().decode([RemoteFavoriteEntry].self, from: data) {
            entries = decoded
        }
    }

    public static var defaultFile: URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let folder = support.appendingPathComponent(Bundle.main.bundleIdentifier ?? "sb.moe.tamio", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("remote-favorites.json")
    }

    /// "/a/b/" → "/a/b"; "/" stays "/".
    public static func normalize(_ path: String) -> String {
        var result = path.trimmingCharacters(in: .whitespacesAndNewlines)
        while result.count > 1, result.hasSuffix("/") { result.removeLast() }
        return result.isEmpty ? "/" : result
    }

    public func favorites(for machineID: UUID) -> [RemoteFavorite] {
        lock.lock()
        defer { lock.unlock() }
        return entries.filter { $0.machineID == machineID }.map(\.favorite).sorted { $0.addedAt < $1.addedAt }
    }

    public func isFavorite(path: String, for machineID: UUID) -> Bool {
        let target = Self.normalize(path)
        lock.lock()
        defer { lock.unlock() }
        return entries.contains { $0.machineID == machineID && $0.favorite.path == target }
    }

    /// Adds a bookmark; an existing bookmark for the same path keeps its id
    /// and date and takes the new label. A blank path is ignored.
    @discardableResult
    public func add(path: String, label: String? = nil, for machineID: UUID, at date: Date = Date()) -> RemoteFavorite? {
        let target = Self.normalize(path)
        guard target.hasPrefix("/") else { return nil }
        let name = label?.trimmingCharacters(in: .whitespacesAndNewlines)
        let display = (name?.isEmpty == false) ? name! : (target == "/" ? "/" : (target as NSString).lastPathComponent)
        lock.lock()
        defer { lock.unlock() }
        if let index = entries.firstIndex(where: { $0.machineID == machineID && $0.favorite.path == target }) {
            entries[index].favorite.label = display
            persistLocked()
            return entries[index].favorite
        }
        let favorite = RemoteFavorite(path: target, label: display, addedAt: date)
        entries.append(RemoteFavoriteEntry(machineID: machineID, favorite: favorite))
        persistLocked()
        return favorite
    }

    public func remove(id: UUID, for machineID: UUID) {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll { $0.machineID == machineID && $0.favorite.id == id }
        persistLocked()
    }

    public func remove(path: String, for machineID: UUID) {
        let target = Self.normalize(path)
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll { $0.machineID == machineID && $0.favorite.path == target }
        persistLocked()
    }

    /// Returns true when the path is now a bookmark.
    @discardableResult
    public func toggle(path: String, for machineID: UUID) -> Bool {
        if isFavorite(path: path, for: machineID) {
            remove(path: path, for: machineID)
            return false
        }
        return add(path: path, for: machineID) != nil
    }

    private func persistLocked() {
        guard let file else { return }
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: file, options: .atomic)
        }
    }
}
