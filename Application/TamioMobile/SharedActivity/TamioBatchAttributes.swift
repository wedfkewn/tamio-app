//
//  TamioBatchAttributes.swift
//  TamioMobile & TamioMobileWidgets
//
//  ActivityKit attributes for a batch command run (one snippet over several
//  servers): how many finished, how many failed and which is running now.
//

import ActivityKit
import Foundation
import TamioNative

struct TamioBatchAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable, Sendable {
        var progress: BatchActivityProgress
        var updatedAt: Date
    }

    var startedAt: Date
}
