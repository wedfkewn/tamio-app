//
//  TamioTransferAttributes.swift
//  TamioMobile & TamioMobileWidgets
//
//  ActivityKit attributes for an SFTP transfer shown in the Dynamic Island
//  and on the Lock Screen: overall byte progress, the current file and the
//  running / paused / finished state.
//

import ActivityKit
import Foundation
import TamioNative

struct TamioTransferAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable, Sendable {
        var progress: TransferActivityProgress
        var updatedAt: Date
    }

    var startedAt: Date
}
