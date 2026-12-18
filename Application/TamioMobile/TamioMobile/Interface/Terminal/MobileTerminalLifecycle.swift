//
//  MobileTerminalLifecycle.swift
//  TamioMobile
//
//  Mobile reliability primitives inspired by iGhostVT (MIT):
//  - BackgroundGraceController: requests a standard UIKit background task
//    while sessions are active so brief app switches keep TCP sockets alive.
//  - KeepAwakeController: prevents auto-lock while an active terminal is visible.
//
//  NetworkPathWatcher (Wi-Fi / cellular handover detection) moved to
//  TamioModule so the macOS app can use it too.
//

import Foundation
import TamioAssistant
import UIKit

enum MobileTerminalPreferences {
    static let keepScreenAwakeKey = "sb.moe.tamio.mobile.keepScreenAwake"
    static let autoReconnectKey = "sb.moe.tamio.mobile.autoReconnect"

    static var keepScreenAwake: Bool {
        UserDefaults.standard.object(forKey: keepScreenAwakeKey) as? Bool ?? true
    }

    static var autoReconnect: Bool {
        UserDefaults.standard.object(forKey: autoReconnectKey) as? Bool ?? true
    }
}

@MainActor
enum BackgroundGraceController {
    private static var taskID: UIBackgroundTaskIdentifier = .invalid
    private static var observers: [NSObjectProtocol] = []

    static func install() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { beginIfNeeded() }
            },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { end() }
            },
        ]
    }

    static func noteSessionsChanged() {
        guard taskID != .invalid, !hasLiveSessions else { return }
        end()
    }

    private static var hasLiveSessions: Bool {
        TerminalManager.shared.terminals.contains(where: { !$0.closed })
            || GhostRemoteSessionManager.shared.sessions.contains(where: { $0.state == .connected })
            || !ServerAssistant.shared.executingConversationIDs.isEmpty
    }

    private static func beginIfNeeded() {
        guard taskID == .invalid, hasLiveSessions else { return }
        taskID = UIApplication.shared.beginBackgroundTask(withName: "Active SSH sessions") {
            MainActor.assumeIsolated { end() }
        }
    }

    private static func end() {
        guard taskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(taskID)
        taskID = .invalid
    }
}

@MainActor
enum KeepAwakeController {
    private static var activeTerminalCount = 0

    static func setTerminalVisible(_ visible: Bool) {
        activeTerminalCount = max(0, activeTerminalCount + (visible ? 1 : -1))
        refresh()
    }

    static func refresh() {
        let shouldKeepAwake = activeTerminalCount > 0 && MobileTerminalPreferences.keepScreenAwake
        UIApplication.shared.isIdleTimerDisabled = shouldKeepAwake
    }
}
