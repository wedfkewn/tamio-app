//
//  NativeNotificationCenter.swift
//  TamioMobile
//
//  Local notifications for the two things a user away from the app should
//  hear about: an SFTP transfer that finished (or failed) in the background,
//  and a monitor reading that crossed a threshold set for that server.
//  UNUserNotificationCenter only — no remote push, no background tricks.
//

import Foundation
import MachineStatusView
import TamioModule
import UIKit
import UserNotifications

@MainActor
final class NativeNotificationCenter {
    static let shared = NativeNotificationCenter()
    private var started = false
    private var alertedKeys: Set<String> = []
    private var pollTask: Task<Void, Never>?

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        TransferQueue.shared.onJobEnded = { job in
            NativeNotificationCenter.shared.transferEnded(job)
        }
        // Ask at launch rather than when the first notification is due:
        // a transfer that ends while the app is in the background cannot
        // show the permission prompt, and the notification would be lost.
        Task { await requestAuthorizationIfNeeded() }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                self?.evaluateThresholds()
            }
        }
    }

    /// A transfer that ends while the app is not in front says so in a
    /// notification; one in front of the user already shows in the bar.
    func transferEnded(_ job: TransferJob) {
        guard UIApplication.shared.applicationState != .active else { return }
        switch job.state {
        case .done:
            let title = job.direction == .download
                ? String(localized: "Download finished")
                : String(localized: "Upload finished")
            post(title: title, body: job.title, identifier: "transfer.\(job.id.uuidString)")
        case .failed:
            let body = [job.title, job.error].compactMap { $0 }.joined(separator: "\n")
            post(title: String(localized: "Transfer failed"), body: body, identifier: "transfer.\(job.id.uuidString)")
        default:
            break
        }
    }

    /// Checks every connected live-status session against the server's
    /// thresholds. A metric that was not over its threshold before (the
    /// key is absent from `alertedKeys`) produces one notification.
    func evaluateThresholds() {
        let live = LiveStatusCenter.shared
        var present: Set<String> = []
        for (id, session) in live.sessions {
            guard session.phase == .connected else { continue }
            let thresholds = MonitorThresholdStore.load(for: id)
            guard thresholds.isEnabled else { continue }
            for alert in MonitorAlertEvaluator.evaluate(status: session.status, thresholds: thresholds) {
                let key = "\(id.uuidString).\(alert.metric.rawValue)"
                present.insert(key)
                guard !alertedKeys.contains(key) else { continue }
                let name = TamioStore.shared.machineGroup[id].name
                let title = name.isEmpty ? String(localized: "Threshold alert") : "\(String(localized: "Threshold alert")) · \(name)"
                post(title: title, body: monitorAlertText(alert), identifier: "threshold.\(key)")
            }
        }
        alertedKeys = present
    }

    private func requestAuthorizationIfNeeded() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    private func post(title: String, body: String, identifier: String) {
        let center = UNUserNotificationCenter.current()
        Task {
            let settings = await center.notificationSettings()
            var authorized = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
            if !authorized, settings.authorizationStatus == .notDetermined {
                authorized = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            }
            guard authorized else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
            try? await center.add(request)
        }
    }
}
