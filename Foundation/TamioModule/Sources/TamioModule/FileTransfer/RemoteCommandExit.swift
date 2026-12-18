//
//  RemoteCommandExit.swift
//  TamioModule
//
//  Runs one command on an open NSRemoteShell and reports both what it
//  printed and its exit status. `beginExecute` only returns output, so the
//  command is wrapped to print a marker line with `$?` last.
//

import Foundation
import NSRemoteShell

public struct RemoteCommandOutput: Equatable, Sendable {
    public let output: String
    public let exitCode: Int32?

    public init(output: String, exitCode: Int32?) {
        self.output = output
        self.exitCode = exitCode
    }

    /// True when the command reported exit code 0. A missing exit code is
    /// unknown, not a success.
    public var succeeded: Bool { exitCode == 0 }

    /// Output lines, without trailing whitespace.
    public var trimmedOutput: String { output.trimmingCharacters(in: .whitespacesAndNewlines) }
}

public enum RemoteCommandExit {
    public static let marker = "__TAMIO_EXIT__"

    /// Appends `rc=$?` and a marker line so the exit status survives the
    /// plain output-only execute API.
    public static func wrap(_ command: String) -> String {
        "{ \(command); }; rc=$?; printf '\\n\(marker)%d\\n' \"$rc\""
    }

    /// Splits the marker off the end of the output. Without a marker the
    /// exit code is nil (unknown).
    public static func parse(_ raw: String) -> RemoteCommandOutput {
        guard let range = raw.range(of: marker, options: .backwards) else {
            return RemoteCommandOutput(output: raw, exitCode: nil)
        }
        let digits = raw[range.upperBound...].prefix { $0.isNumber }
        var text = String(raw[..<range.lowerBound])
        if text.hasSuffix("\n") { text.removeLast() }
        if text.hasSuffix("\r") { text.removeLast() }
        return RemoteCommandOutput(output: text, exitCode: Int32(digits))
    }
}

public enum RemoteCommandRunner {
    /// Blocking. Call from a background queue.
    @discardableResult
    public static func run(_ shell: NSRemoteShell, command: String, timeout: TimeInterval = 30) -> RemoteCommandOutput {
        var output = ""
        shell.beginExecute(
            withCommand: RemoteCommandExit.wrap(command),
            withTimeout: NSNumber(value: timeout),
            withOnCreate: {},
            withOutput: { output.append($0) },
            withContinuationHandler: nil
        )
        return RemoteCommandExit.parse(output)
    }
}
