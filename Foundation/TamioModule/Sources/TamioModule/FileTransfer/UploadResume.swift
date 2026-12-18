//
//  UploadResume.swift
//  TamioModule
//
//  A large upload is written to a ".tamio-part" sibling of its target and
//  only renamed into place when every byte is there. If the connection
//  drops, the job is paused or cancelled, the next attempt reads the size
//  already on the server and sends only the rest of the file.
//

import Foundation

public struct UploadResumeRecord: Codable, Equatable, Sendable {
    public let machineID: UUID
    public let localPath: String
    public let localSize: Int64
    public let localModificationTime: TimeInterval?
    public let remoteDirectory: String
    public let remoteName: String
    public let partName: String
    public var uploadedBytes: Int64
    public var updatedAt: Date

    public init(
        machineID: UUID,
        localPath: String,
        localSize: Int64,
        localModificationTime: TimeInterval?,
        remoteDirectory: String,
        remoteName: String,
        partName: String,
        uploadedBytes: Int64 = 0,
        updatedAt: Date = Date()
    ) {
        self.machineID = machineID
        self.localPath = localPath
        self.localSize = localSize
        self.localModificationTime = localModificationTime
        self.remoteDirectory = remoteDirectory
        self.remoteName = remoteName
        self.partName = partName
        self.uploadedBytes = uploadedBytes
        self.updatedAt = updatedAt
    }
}

public enum UploadResumeDecision: Equatable, Sendable {
    /// Start from byte 0: delete any stale part and upload the whole file.
    case fresh
    /// The server already holds `offset` bytes of the part; send the rest.
    case resume(offset: Int64)

    public var offset: Int64 {
        switch self {
        case .fresh: return 0
        case let .resume(offset): return offset
        }
    }
}

public enum UploadResume {
    /// The hidden part name a file called `name` is uploaded to.
    public static func partName(for name: String) -> String { ".\(name).tamio-part" }

    /// Where a resumed upload's progress shows on the whole file's bar: the
    /// bytes already on the server (`offset`) plus what the remainder upload
    /// of `completed` bytes has sent so far, capped at `total`.
    public static func resumedProgress(offset: Int64, total: Int64, completed: Int64) -> Int64 {
        guard total > 0 else { return 0 }
        return min(total, max(0, offset) + max(0, completed))
    }

    /// Whether to continue from `remotePartSize` or start again. A record
    /// is only trusted when the local file is still the same size and has
    /// the same modification time — a changed file starts over.
    public static func decide(
        record: UploadResumeRecord?,
        localSize: Int64,
        localModificationTime: TimeInterval?,
        remotePartSize: Int64?
    ) -> UploadResumeDecision {
        guard localSize > 0, let part = remotePartSize, part > 0 else { return .fresh }
        guard part <= localSize else { return .fresh }
        guard let record, record.localSize == localSize, record.localModificationTime == localModificationTime else { return .fresh }
        if part == localSize { return .resume(offset: localSize) }
        return .resume(offset: part)
    }

    /// Copies bytes from `offset` to the end of `source` into a new temporary
    /// file for the "send only the rest" upload. nil on any read error.
    public static func makeRemainder(of source: String, from offset: Int64) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tamio-upload-rest-\(UUID().uuidString)")
        guard let input = FileHandle(forReadingAtPath: source) else { return nil }
        defer { try? input.close() }
        do {
            try input.seek(toOffset: UInt64(max(0, offset)))
            FileManager.default.createFile(atPath: url.path, contents: nil)
            let output = try FileHandle(forWritingTo: url)
            defer { try? output.close() }
            while let chunk = try input.read(upToCount: 1024 * 1024), !chunk.isEmpty {
                try output.write(contentsOf: chunk)
            }
            return url
        } catch {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
    }
}

/// The on-disk ledger of unfinished uploads (Application Support). Thread
/// safe; the transfer queue writes from its worker queues.
public final class UploadResumeStore: @unchecked Sendable {
    public static let shared = UploadResumeStore()

    private let lock = NSLock()
    private let file: URL?
    private var records: [UploadResumeRecord] = []

    public init(file: URL? = UploadResumeStore.defaultFile) {
        self.file = file
        if let file, let data = try? Data(contentsOf: file), let decoded = try? JSONDecoder().decode([UploadResumeRecord].self, from: data) {
            records = decoded
        }
    }

    public static var defaultFile: URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let folder = support.appendingPathComponent(Bundle.main.bundleIdentifier ?? "sb.moe.tamio", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("upload-resume.json")
    }

    public func record(machineID: UUID, localPath: String, remoteDirectory: String, remoteName: String) -> UploadResumeRecord? {
        lock.lock()
        defer { lock.unlock() }
        return records.first { matches($0, machineID: machineID, localPath: localPath, remoteDirectory: remoteDirectory, remoteName: remoteName) }
    }

    public func allRecords() -> [UploadResumeRecord] {
        lock.lock()
        defer { lock.unlock() }
        return records
    }

    public func save(_ record: UploadResumeRecord) {
        lock.lock()
        defer { lock.unlock() }
        records.removeAll { matches($0, machineID: record.machineID, localPath: record.localPath, remoteDirectory: record.remoteDirectory, remoteName: record.remoteName) }
        records.append(record)
        if records.count > 50 {
            records.sort { $0.updatedAt < $1.updatedAt }
            records.removeFirst(records.count - 50)
        }
        persistLocked()
    }

    public func remove(machineID: UUID, localPath: String, remoteDirectory: String, remoteName: String) {
        lock.lock()
        defer { lock.unlock() }
        records.removeAll { matches($0, machineID: machineID, localPath: localPath, remoteDirectory: remoteDirectory, remoteName: remoteName) }
        persistLocked()
    }

    public func prune(olderThan age: TimeInterval = 7 * 86400, now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        records.removeAll { now.timeIntervalSince($0.updatedAt) > age }
        persistLocked()
    }

    private func matches(_ record: UploadResumeRecord, machineID: UUID, localPath: String, remoteDirectory: String, remoteName: String) -> Bool {
        record.machineID == machineID && record.localPath == localPath && record.remoteDirectory == remoteDirectory && record.remoteName == remoteName
    }

    private func persistLocked() {
        guard let file else { return }
        if let data = try? JSONEncoder().encode(records) {
            try? data.write(to: file, options: .atomic)
        }
    }
}
