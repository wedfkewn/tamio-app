//
//  NativeActivityCenters.swift
//  TamioMobile
//
//  The three Live Activities added in phase 6 — SFTP transfer progress,
//  batch command execution and a long-running ops task — each kept in step
//  with the state they mirror. They only reflect real state (no timers that
//  invent progress) and obey the ActivityKit rule that a new activity can
//  only be requested while the app is in the foreground.
//

import ActivityKit
import Foundation
import TamioModule
import TamioNative
import UIKit

// MARK: - SFTP transfer progress

@MainActor
final class TransferLiveActivityCenter {
    static let shared = TransferLiveActivityCenter()
    private var activity: Activity<TamioTransferAttributes>?
    private var lastState: TamioTransferAttributes.ContentState?
    private var loop: Task<Void, Never>?

    private init() {}

    /// Starts watching TransferQueue once (called from the app's init).
    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func activeActivity() -> Activity<TamioTransferAttributes>? {
        if let activity, activity.activityState == .active { return activity }
        activity = Activity<TamioTransferAttributes>.activities.first { $0.activityState == .active }
        return activity
    }

    private func refresh() {
        let jobs = TransferQueue.shared.jobs
        let activeJobs = jobs.filter(Self.isActive)
        if activeJobs.isEmpty {
            endIfNeeded(jobs: jobs)
            return
        }
        apply(Self.contentState(for: activeJobs))
    }

    static func isActive(_ job: TransferJob) -> Bool {
        switch job.state {
        case .running, .queued, .paused: return true
        default: return false
        }
    }

    static func contentState(for jobs: [TransferJob]) -> TamioTransferAttributes.ContentState {
        let first = jobs.first
        var progress = TransferActivityProgress(
            hostName: (first?.to ?? first?.from)?.name ?? "",
            title: first?.title ?? "",
            currentFile: jobs.first(where: { $0.state == .running })?.currentFile ?? first?.currentFile ?? "",
            completedFiles: jobs.reduce(0) { $0 + $1.finishedFiles },
            totalFiles: jobs.reduce(0) { $0 + $1.sources.count },
            bytesDone: jobs.reduce(Int64(0)) { $0 + $1.doneBytes },
            totalBytes: jobs.reduce(Int64(0)) { $0 + $1.totalBytes },
            phase: jobs.allSatisfy { $0.state == .paused } ? .paused : .running
        )
        progress.phase = jobs.allSatisfy { $0.state == .paused } ? .paused : .running
        return TamioTransferAttributes.ContentState(progress: progress, updatedAt: Date())
    }

    private func apply(_ state: TamioTransferAttributes.ContentState) {
        if let current = activeActivity() {
            guard lastState?.progress != state.progress else { return }
            lastState = state
            let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(60))
            nonisolated(unsafe) let target = current
            Task { await target.update(content) }
        } else {
            guard UIApplication.shared.applicationState != .background else { return }
            let attributes = TamioTransferAttributes(startedAt: Date())
            let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(60))
            do {
                activity = try Activity.request(attributes: attributes, content: content, pushType: nil)
                lastState = state
            } catch {
                debugPrint("Transfer Live Activity request failed:", error.localizedDescription)
            }
        }
    }

    private func endIfNeeded(jobs: [TransferJob]) {
        guard let current = activeActivity(), var state = lastState else {
            lastState = nil
            return
        }
        let failed = jobs.contains { if case .failed = $0.state { return true } else { return false } }
        state.progress.phase = failed ? .failed : .completed
        state.updatedAt = Date()
        lastState = nil
        activity = nil
        let content = ActivityContent(state: state, staleDate: nil)
        let dismissAt = Date().addingTimeInterval(4)
        nonisolated(unsafe) let target = current
        Task { await target.end(content, dismissalPolicy: .after(dismissAt)) }
    }
}

// MARK: - Batch command execution

@MainActor
final class BatchLiveActivityCenter {
    static let shared = BatchLiveActivityCenter()
    private var activity: Activity<TamioBatchAttributes>?
    private var lastState: TamioBatchAttributes.ContentState?

    private init() {}

    func begin(title: String, total: Int) {
        let progress = BatchActivityProgress(title: title, detail: "", completed: 0, total: max(0, total), failed: 0, phase: .running)
        let state = TamioBatchAttributes.ContentState(progress: progress, updatedAt: Date())
        apply(state)
    }

    func update(completed: Int, total: Int, failed: Int, detail: String) {
        guard var state = lastState else { return }
        state.progress.completed = completed
        state.progress.total = total
        state.progress.failed = failed
        state.progress.detail = detail
        state.progress.phase = completed >= total && total > 0 ? .completed : .running
        state.updatedAt = Date()
        apply(state)
    }

    func finish(completed: Int, total: Int, failed: Int, detail: String) {
        guard let current = activeActivity() else {
            lastState = nil
            return
        }
        var state = lastState ?? TamioBatchAttributes.ContentState(
            progress: BatchActivityProgress(title: "", completed: completed, total: total, failed: failed, phase: .completed),
            updatedAt: Date()
        )
        state.progress.completed = completed
        state.progress.total = total
        state.progress.failed = failed
        state.progress.detail = detail
        state.progress.phase = failed > 0 ? .failed : .completed
        state.updatedAt = Date()
        lastState = nil
        activity = nil
        let content = ActivityContent(state: state, staleDate: nil)
        let dismissAt = Date().addingTimeInterval(4)
        nonisolated(unsafe) let target = current
        Task { await target.end(content, dismissalPolicy: .after(dismissAt)) }
    }

    private func activeActivity() -> Activity<TamioBatchAttributes>? {
        if let activity, activity.activityState == .active { return activity }
        activity = Activity<TamioBatchAttributes>.activities.first { $0.activityState == .active }
        return activity
    }

    private func apply(_ state: TamioBatchAttributes.ContentState) {
        if let current = activeActivity() {
            guard lastState != state else { return }
            lastState = state
            let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(60))
            nonisolated(unsafe) let target = current
            Task { await target.update(content) }
        } else {
            guard UIApplication.shared.applicationState != .background else { return }
            let attributes = TamioBatchAttributes(startedAt: Date())
            let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(60))
            do {
                activity = try Activity.request(attributes: attributes, content: content, pushType: nil)
                lastState = state
            } catch {
                debugPrint("Batch Live Activity request failed:", error.localizedDescription)
            }
        }
    }
}

// MARK: - Long-running ops task

@MainActor
final class OpsLiveActivityCenter {
    static let shared = OpsLiveActivityCenter()
    private var activity: Activity<TamioOpsAttributes>?
    private var lastState: TamioOpsAttributes.ContentState?
    private var currentToken: UUID?

    private init() {}

    /// Starts (or reuses) the ops activity and returns its token.
    @discardableResult
    func begin(title: String, detail: String, step: Int = 0, steps: Int = 0) -> UUID? {
        let token = UUID()
        currentToken = token
        let progress = OpsActivityProgress(title: title, detail: detail, step: step, steps: steps, phase: .running)
        let state = TamioOpsAttributes.ContentState(progress: progress, updatedAt: Date())
        apply(state)
        return token
    }

    func update(token: UUID?, detail: String, step: Int, steps: Int) {
        guard let token, token == currentToken, var state = lastState else { return }
        state.progress.detail = detail
        state.progress.step = step
        state.progress.steps = steps
        state.updatedAt = Date()
        apply(state)
    }

    func finish(token: UUID?, detail: String, phase: NativeActivityPhase = .completed) {
        guard let token, token == currentToken else { return }
        currentToken = nil
        guard let current = activeActivity(), var state = lastState else {
            lastState = nil
            return
        }
        state.progress.detail = detail
        state.progress.phase = phase
        state.updatedAt = Date()
        lastState = nil
        activity = nil
        let content = ActivityContent(state: state, staleDate: nil)
        let dismissAt = Date().addingTimeInterval(4)
        nonisolated(unsafe) let target = current
        Task { await target.end(content, dismissalPolicy: .after(dismissAt)) }
    }

    private func activeActivity() -> Activity<TamioOpsAttributes>? {
        if let activity, activity.activityState == .active { return activity }
        activity = Activity<TamioOpsAttributes>.activities.first { $0.activityState == .active }
        return activity
    }

    private func apply(_ state: TamioOpsAttributes.ContentState) {
        if let current = activeActivity() {
            guard lastState != state else { return }
            lastState = state
            let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(120))
            nonisolated(unsafe) let target = current
            Task { await target.update(content) }
        } else {
            guard UIApplication.shared.applicationState != .background else { return }
            let attributes = TamioOpsAttributes(startedAt: Date())
            let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(120))
            do {
                activity = try Activity.request(attributes: attributes, content: content, pushType: nil)
                lastState = state
            } catch {
                debugPrint("Ops Live Activity request failed:", error.localizedDescription)
            }
        }
    }
}
