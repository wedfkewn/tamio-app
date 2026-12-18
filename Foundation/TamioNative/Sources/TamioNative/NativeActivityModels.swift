//
//  NativeActivityModels.swift
//  TamioNative
//
//  The pure state behind the three new Live Activities — SFTP transfers,
//  batch command runs and long-running ops tasks — so their progress maths
//  and phase mapping are testable without ActivityKit.
//

import Foundation

public enum NativeActivityPhase: String, Codable, Hashable, Sendable {
    case running
    case paused
    case completed
    case failed

    public var isActive: Bool { self == .running || self == .paused }
    public var isFinished: Bool { self == .completed || self == .failed }
}

public struct TransferActivityProgress: Codable, Equatable, Hashable, Sendable {
    public var hostName: String
    public var title: String
    public var currentFile: String
    public var completedFiles: Int
    public var totalFiles: Int
    public var bytesDone: Int64
    public var totalBytes: Int64
    public var phase: NativeActivityPhase

    public init(
        hostName: String,
        title: String,
        currentFile: String = "",
        completedFiles: Int = 0,
        totalFiles: Int = 0,
        bytesDone: Int64 = 0,
        totalBytes: Int64 = 0,
        phase: NativeActivityPhase = .running
    ) {
        self.hostName = hostName
        self.title = title
        self.currentFile = currentFile
        self.completedFiles = completedFiles
        self.totalFiles = totalFiles
        self.bytesDone = bytesDone
        self.totalBytes = totalBytes
        self.phase = phase
    }

    /// Byte-based when the size is known, file-based otherwise; never
    /// outside 0…1, and exactly 1 once the transfer has completed.
    public var fraction: Double {
        if totalBytes > 0 {
            return min(1, max(0, Double(bytesDone) / Double(totalBytes)))
        }
        if totalFiles > 0 {
            return min(1, max(0, Double(completedFiles) / Double(totalFiles)))
        }
        return phase == .completed ? 1 : 0
    }

    public var percent: Int { Int((fraction * 100).rounded()) }
}

public struct BatchActivityProgress: Codable, Equatable, Hashable, Sendable {
    public var title: String
    public var detail: String
    public var completed: Int
    public var total: Int
    public var failed: Int
    public var phase: NativeActivityPhase

    public init(
        title: String,
        detail: String = "",
        completed: Int = 0,
        total: Int = 0,
        failed: Int = 0,
        phase: NativeActivityPhase = .running
    ) {
        self.title = title
        self.detail = detail
        self.completed = completed
        self.total = total
        self.failed = failed
        self.phase = phase
    }

    public var fraction: Double {
        guard total > 0 else { return phase == .completed ? 1 : 0 }
        return min(1, max(0, Double(completed) / Double(total)))
    }

    public var remaining: Int { max(0, total - completed) }
}

public struct OpsActivityProgress: Codable, Equatable, Hashable, Sendable {
    public var title: String
    public var detail: String
    public var step: Int
    public var steps: Int
    public var phase: NativeActivityPhase

    public init(
        title: String,
        detail: String = "",
        step: Int = 0,
        steps: Int = 0,
        phase: NativeActivityPhase = .running
    ) {
        self.title = title
        self.detail = detail
        self.step = step
        self.steps = steps
        self.phase = phase
    }

    /// Zero steps means "no measurable progress": the UI shows a spinner
    /// instead of a fake percentage.
    public var fraction: Double? {
        guard steps > 0 else { return nil }
        return min(1, max(0, Double(step) / Double(steps)))
    }
}
