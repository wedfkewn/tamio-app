//
//  TamioOpsAttributes.swift
//  TamioMobile & TamioMobileWidgets
//
//  ActivityKit attributes for a long-running ops task — a firewall change
//  in its 60-second rollback window, a package operation — shown in the
//  Dynamic Island and on the Lock Screen.
//

import ActivityKit
import Foundation
import TamioNative

struct TamioOpsAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable, Sendable {
        var progress: OpsActivityProgress
        var updatedAt: Date
    }

    var startedAt: Date
}
