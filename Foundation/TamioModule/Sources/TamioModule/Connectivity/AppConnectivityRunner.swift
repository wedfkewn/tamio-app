//
//  AppConnectivityRunner.swift
//  TamioModule
//
//  Executes the single merged remote connectivity probe script over an open,
//  authenticated NSRemoteShell and returns a parsed AppConnectivityReport.
//

import Foundation
import NSRemoteShell

public enum AppConnectivityRunner {
    /// Blocking; invoke inside `MonitorSession.withShell(_:)` or a background queue.
    public static func run(
        on shell: NSRemoteShell,
        targets: [AppConnectivityTarget],
        machineID: UUID,
        machineName: String,
        options: AppConnectivityProbeOptions = .default,
        measuredAt: Date = Date(),
        shouldContinue: (@Sendable () -> Bool)? = nil
    ) -> AppConnectivityReport {
        if let shouldContinue, !shouldContinue() {
            return AppConnectivityParser.unavailableReport(
                targets: targets,
                machineID: machineID,
                machineName: machineName,
                reason: "Probe cancelled",
                measuredAt: measuredAt
            )
        }

        guard shell.isConnected, shell.isAuthenticated else {
            return AppConnectivityParser.unavailableReport(
                targets: targets,
                machineID: machineID,
                machineName: machineName,
                reason: "SSH session is not connected",
                measuredAt: measuredAt
            )
        }

        guard let command = AppConnectivityScriptBuilder.buildCommand(targets: targets, options: options) else {
            return AppConnectivityReport(
                machineID: machineID,
                machineName: machineName,
                measuredAt: measuredAt,
                samples: [],
                remoteToolStatus: .available,
                hasCurl: nil,
                tcpTool: nil,
                rawError: nil
            )
        }

        var output = ""
        shell.beginExecute(
            withCommand: command,
            withTimeout: NSNumber(value: options.overallTimeoutSeconds),
            withOnCreate: {},
            withOutput: { output.append($0) },
            withContinuationHandler: shouldContinue
        )

        return AppConnectivityParser.parse(
            output: output,
            targets: targets,
            machineID: machineID,
            machineName: machineName,
            measuredAt: measuredAt
        )
    }
}
