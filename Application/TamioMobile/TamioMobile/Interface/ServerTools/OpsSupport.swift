//
//  OpsSupport.swift
//  TamioMobile
//
//  Shared plumbing for the server tools (Services, Processes, Containers,
//  Cron, Firewall, Packages): running the synchronous TamioModule
//  controllers on the monitor session's warm authenticated shell, and the
//  small pieces every tool screen uses to say what the server really
//  answered.
//

import Foundation
import MachineStatusView
import NSRemoteShell
import SwiftUI
import TamioModule

/// Runs `work` with the session's authenticated shell, waiting while the
/// session is still connecting. One overall budget (`timeout`, 25 s): the
/// wait inside `MonitorSession.withShell` is capped by what is left of it,
/// so a session that never gets a warm shell gives up once instead of
/// multiplying 20 s waits. nil means "no shell": the server could not be
/// reached, so nothing was asked.
@MainActor
func opsWithShell<T: Sendable>(
    _ session: MonitorSession,
    timeout: TimeInterval = 25,
    _ work: @escaping @Sendable (NSRemoteShell) -> T
) async -> T? {
    let deadline = ContinuousClock.now.advanced(by: .seconds(timeout))
    while true {
        if Task.isCancelled { return nil }
        let remaining = ContinuousClock.now.duration(to: deadline)
        let secondsLeft = Double(remaining.components.seconds) + Double(remaining.components.attoseconds) / 1e18
        if secondsLeft <= 0 { return nil }
        if let value = await session.withShell(work, wait: min(20, max(0.2, secondsLeft))) { return value }
        if case .failed = session.phase { return nil }
        if ContinuousClock.now >= deadline { return nil }
        try? await Task.sleep(for: .milliseconds(250))
    }
}

/// One command on the connection, for the few commands that have no
/// controller of their own (the process list and renice).
enum OpsRun {
    static func run(_ shell: NSRemoteShell, _ command: String, timeout: TimeInterval = 15) -> String {
        guard shell.isConnected, shell.isAuthenticated else { return "" }
        var output = ""
        shell.beginExecute(
            withCommand: command,
            withTimeout: NSNumber(value: timeout),
            withOnCreate: {},
            withOutput: { output.append($0) },
            withContinuationHandler: nil
        )
        return output
    }

    /// The output trimmed for display; empty → the caller shows a failure.
    static func text(_ output: String?) -> String {
        (output ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A server-side change's answer: what the tool printed. `output == nil`
/// means the controller refused to build the command (bad name, no shell).
struct OpsReply: Equatable, Sendable {
    let output: String?
    var text: String { (output ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// A short line that reports what the server said after an action.
struct OpsNotice: Equatable, Sendable {
    let text: String
    let isError: Bool
}

struct OpsNoticeBar: View {
    let notice: OpsNotice

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: notice.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.footnote)
                .foregroundStyle(notice.isError ? .orange : .green)
            Text(notice.text)
                .font(.footnote.monospaced())
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Unknown / empty / error, said in plain words with a way back.
struct OpsStateView: View {
    let systemImage: String
    let title: LocalizedStringKey
    let message: String
    var retry: (() -> Void)?

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
            if let retry {
                Button("Retry", action: retry)
                    .appleGlassButton()
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A small state pill ("active", "running", "no permission").
struct OpsPill: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(tint.opacity(0.14), in: Capsule())
            .lineLimit(1)
    }
}

/// "14:03:22"-style time for journal and timer rows.
enum OpsFormat {
    static func time(_ date: Date, timeZone: TimeZone? = nil) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MM-dd HH:mm:ss"
        if let timeZone { formatter.timeZone = timeZone }
        return formatter.string(from: date)
    }

    static func bytes(_ value: Double) -> String {
        let pair = RXFormat.bytes(value)
        return "\(pair.value) \(pair.unit)"
    }

    /// A fresh rollback token: 12 alphanumeric characters, the shape
    /// `FirewallCommands.isValidToken` accepts.
    static func token() -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        return String((0 ..< 12).compactMap { _ in alphabet.randomElement() })
    }
}
