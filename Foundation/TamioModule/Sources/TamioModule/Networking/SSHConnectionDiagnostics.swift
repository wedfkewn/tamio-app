//
//  SSHConnectionDiagnostics.swift
//  TamioModule
//
//  An interactive connection check in four steps — DNS, TCP, host key and
//  sign-in — each reported with what really happened and, when something
//  failed, the SSHErrorClassifier's plain-language diagnosis.
//

import Foundation
import NSRemoteShell

public enum DiagnosticStepState: String, Sendable {
    case passed
    case failed
    case info
    case skipped
}

public struct SSHDiagnosticStep: Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let state: DiagnosticStepState
    public let detail: String

    public init(id: String, title: String, state: DiagnosticStepState, detail: String) {
        self.id = id
        self.title = title
        self.state = state
        self.detail = detail
    }
}

public struct SSHDiagnosticReport: Equatable, Sendable {
    public let steps: [SSHDiagnosticStep]
    public let diagnosis: SSHErrorDiagnosis?

    public var passed: Bool { !steps.contains { $0.state == .failed } }
    public var failedStep: SSHDiagnosticStep? { steps.first { $0.state == .failed } }
}

public enum SSHConnectionDiagnostics {
    private static let skippedDetail = String(localized: "Skipped because the previous step failed.")

    /// Runs the four checks in order. Blocking: call it on a background queue.
    /// A failed step stops the chain and the rest are marked skipped.
    public static func run(machine: RDMachine, identity: RDIdentity? = nil, timeout: TimeInterval = 8) -> SSHDiagnosticReport {
        let host = machine.remoteAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let port = Int(machine.remotePort.trimmingCharacters(in: .whitespaces)) ?? 22

        var steps: [SSHDiagnosticStep] = []
        func skipped(_ id: String, _ title: String) -> SSHDiagnosticStep {
            SSHDiagnosticStep(id: id, title: title, state: .skipped, detail: skippedDetail)
        }

        // 1. DNS
        let lookup = DNSLookup.lookup(host: host)
        if lookup.isEmpty {
            steps.append(SSHDiagnosticStep(id: "dns", title: String(localized: "Name resolution"), state: .failed,
                                           detail: lookup.failure ?? String(localized: "The name could not be resolved.")))
            steps.append(skipped("tcp", String(localized: "TCP connection")))
            steps.append(skipped("hostkey", String(localized: "Host key")))
            steps.append(skipped("auth", String(localized: "Sign-in")))
            return SSHDiagnosticReport(steps: steps, diagnosis: SSHErrorClassifier.diagnose("could not resolve host"))
        }
        var dnsDetail = lookup.addresses.joined(separator: ", ")
        if let canonical = lookup.canonicalName { dnsDetail += " (\(canonical))" }
        steps.append(SSHDiagnosticStep(id: "dns", title: String(localized: "Name resolution"), state: .passed, detail: dnsDetail))

        // 2. TCP
        guard let milliseconds = TCPLatencyProbe.measure(host: host, port: port, timeout: min(timeout, 5)) else {
            let detail = String(format: String(localized: "No TCP answer from %@:%lld within %lld s — the port is closed, filtered, or the host is down."), host, Int64(port), Int64(min(timeout, 5)))
            steps.append(SSHDiagnosticStep(id: "tcp", title: String(localized: "TCP connection"), state: .failed, detail: detail))
            steps.append(skipped("hostkey", String(localized: "Host key")))
            steps.append(skipped("auth", String(localized: "Sign-in")))
            return SSHDiagnosticReport(steps: steps, diagnosis: SSHErrorClassifier.diagnose("connection timed out"))
        }
        steps.append(SSHDiagnosticStep(id: "tcp", title: String(localized: "TCP connection"), state: .passed,
                                       detail: String(format: String(localized: "Connected in %lld ms."), Int64(milliseconds.rounded()))))

        // 3. Host key
        if let refused = KnownHosts.shared.refusedKey(host: host, port: port) {
            steps.append(SSHDiagnosticStep(id: "hostkey", title: String(localized: "Host key"), state: .info,
                                           detail: String(format: String(localized: "A different host key was refused before: %@"), refused.fingerprint)))
        } else if let saved = KnownHosts.shared.savedKey(host: host, port: port) {
            steps.append(SSHDiagnosticStep(id: "hostkey", title: String(localized: "Host key"), state: .passed,
                                           detail: String(format: String(localized: "Trusted key on file: %@"), saved.fingerprint)))
        } else {
            steps.append(SSHDiagnosticStep(id: "hostkey", title: String(localized: "Host key"), state: .info,
                                           detail: String(localized: "No host key is saved yet — it will be recorded on the first connection.")))
        }

        // 4. Sign-in: a real connect + authenticate attempt.
        let resolvedIdentity = identity ?? TamioStore.shared.workerAssociatedIdentity(for: machine)
        let shell = NSRemoteShell.configured(for: machine, timeout: NSNumber(value: timeout))
        let outcome = shell.connectAndAuthenticate(identity: resolvedIdentity, autoIdentities: TamioStore.shared.workerIdentitiesForAutoAuth, for: machine)
        switch outcome {
        case .success:
            let user = machine.loginUsername(with: resolvedIdentity)
            steps.append(SSHDiagnosticStep(id: "auth", title: String(localized: "Sign-in"), state: .passed,
                                           detail: String(format: String(localized: "Signed in as %@."), user)))
            shell.requestDisconnectAndWait()
            shell.destroyPermanently()
            return SSHDiagnosticReport(steps: steps, diagnosis: nil)
        case .connectFailed:
            let reason = shell.hostKeyRefusal ?? shell.getLastError() ?? String(localized: "The connection failed.")
            steps.append(SSHDiagnosticStep(id: "auth", title: String(localized: "Sign-in"), state: .failed, detail: reason))
            shell.destroyPermanently()
            return SSHDiagnosticReport(steps: steps, diagnosis: SSHErrorClassifier.diagnose(reason))
        case .authenticateFailed:
            let reason = shell.getLastError() ?? String(localized: "The server refused the sign-in.")
            steps.append(SSHDiagnosticStep(id: "auth", title: String(localized: "Sign-in"), state: .failed, detail: reason))
            shell.requestDisconnectAndWait()
            shell.destroyPermanently()
            return SSHDiagnosticReport(steps: steps, diagnosis: SSHErrorClassifier.diagnose(reason))
        }
    }
}
