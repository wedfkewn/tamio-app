//
//  TamioActivityWidgets.swift
//  TamioMobileWidgets
//
//  Lock Screen + Dynamic Island Live Activities for the three ops flows
//  added in phase 6: SFTP transfer progress, batch command execution and a
//  long-running ops task (firewall rollback countdown, package operation).
//

import ActivityKit
import SwiftUI
import TamioNative
import WidgetKit

// MARK: - SFTP transfer

struct TamioTransferLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TamioTransferAttributes.self) { context in
            TransferLockScreenView(state: context.state)
                .activityBackgroundTint(Color.black.opacity(0.72))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("SFTP", systemImage: "arrow.up.arrow.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.blue)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(context.state.progress.percent)%")
                        .font(.caption.monospacedDigit().weight(.semibold))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.state.progress.title)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        ProgressView(value: context.state.progress.fraction)
                            .tint(.blue)
                        Text(transferPhaseText(context.state.progress.phase))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            } compactLeading: {
                Image(systemName: "arrow.up.arrow.down")
                    .foregroundStyle(.blue)
            } compactTrailing: {
                Text("\(context.state.progress.percent)%")
                    .font(.caption2.monospacedDigit())
            } minimal: {
                Image(systemName: "arrow.up.arrow.down")
                    .foregroundStyle(.blue)
            }
        }
    }
}

private struct TransferLockScreenView: View {
    let state: TamioTransferAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.arrow.down")
                    .foregroundStyle(.blue)
                Text("SFTP")
                    .font(.caption.weight(.semibold))
                Text(state.progress.hostName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(state.progress.percent)%")
                    .font(.caption.monospacedDigit().weight(.semibold))
            }
            Text(state.progress.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
            ProgressView(value: state.progress.fraction)
                .tint(.blue)
            HStack {
                Text(state.progress.currentFile.isEmpty ? transferPhaseText(state.progress.phase) : state.progress.currentFile)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(state.progress.completedFiles)/\(state.progress.totalFiles) files")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
    }
}

private func transferPhaseText(_ phase: NativeActivityPhase) -> String {
    switch phase {
    case .running: return String(localized: "Transferring")
    case .paused: return String(localized: "Paused")
    case .completed: return String(localized: "Transfer complete")
    case .failed: return String(localized: "Transfer failed")
    }
}

// MARK: - Batch command run

struct TamioBatchLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TamioBatchAttributes.self) { context in
            BatchLockScreenView(state: context.state)
                .activityBackgroundTint(Color.black.opacity(0.72))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Batch", systemImage: "chevron.left.forwardslash.chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.green)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(context.state.progress.completed)/\(context.state.progress.total)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.state.progress.title)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        ProgressView(value: context.state.progress.fraction)
                            .tint(.green)
                        Text(context.state.progress.detail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            } compactLeading: {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .foregroundStyle(.green)
            } compactTrailing: {
                Text("\(context.state.progress.completed)/\(context.state.progress.total)")
                    .font(.caption2.monospacedDigit())
            } minimal: {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .foregroundStyle(.green)
            }
        }
    }
}

private struct BatchLockScreenView: View {
    let state: TamioBatchAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .foregroundStyle(.green)
                Text(state.progress.title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(state.progress.completed)/\(state.progress.total)")
                    .font(.caption.monospacedDigit().weight(.semibold))
            }
            ProgressView(value: state.progress.fraction)
                .tint(.green)
            HStack {
                Text(state.progress.detail.isEmpty ? transferPhaseText(state.progress.phase) : state.progress.detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if state.progress.failed > 0 {
                    Text("\(state.progress.failed) failed")
                        .font(.caption2)
                        .foregroundStyle(.red)
                }
            }
        }
        .padding(12)
    }
}

// MARK: - Long-running ops task

struct TamioOpsLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TamioOpsAttributes.self) { context in
            OpsLockScreenView(state: context.state)
                .activityBackgroundTint(Color.black.opacity(0.72))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Ops", systemImage: "wrench.and.screwdriver")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let fraction = context.state.progress.fraction {
                        Text("\(Int((fraction * 100).rounded()))%")
                            .font(.caption.monospacedDigit().weight(.semibold))
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.state.progress.title)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        if let fraction = context.state.progress.fraction {
                            ProgressView(value: fraction)
                                .tint(.orange)
                        }
                        Text(context.state.progress.detail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            } compactLeading: {
                Image(systemName: "wrench.and.screwdriver")
                    .foregroundStyle(.orange)
            } compactTrailing: {
                if let fraction = context.state.progress.fraction {
                    Text("\(Int((fraction * 100).rounded()))%")
                        .font(.caption2.monospacedDigit())
                } else {
                    ProgressView()
                        .controlSize(.mini)
                }
            } minimal: {
                Image(systemName: "wrench.and.screwdriver")
                    .foregroundStyle(.orange)
            }
        }
    }
}

private struct OpsLockScreenView: View {
    let state: TamioOpsAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "wrench.and.screwdriver")
                    .foregroundStyle(.orange)
                Text(state.progress.title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let fraction = state.progress.fraction {
                    Text("\(Int((fraction * 100).rounded()))%")
                        .font(.caption.monospacedDigit().weight(.semibold))
                }
            }
            if let fraction = state.progress.fraction {
                ProgressView(value: fraction)
                    .tint(.orange)
            }
            Text(state.progress.detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            if state.progress.steps > 0 {
                Text("\(state.progress.step)/\(state.progress.steps)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
    }
}
