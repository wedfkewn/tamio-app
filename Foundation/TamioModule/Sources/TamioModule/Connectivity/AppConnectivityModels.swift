//
//  AppConnectivityModels.swift
//  TamioModule
//
//  Models and default targets for probing external application connectivity
//  and latency from a remote SSH server (agentless, via the existing monitor
//  session). AI service domains in the defaults are plain reachability probes
//  only — Tamio never calls any AI endpoint from this feature.
//

import Foundation

public enum AppConnectivityProbeKind: String, Codable, CaseIterable, Hashable, Sendable {
    case https
    case tcp
}

public enum AppConnectivityCategory: String, Codable, CaseIterable, Hashable, Sendable {
    case general
    case telegram
    case aiServices
    case custom
}

public struct AppConnectivityTarget: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public var name: String
    public var kind: AppConnectivityProbeKind
    /// For `.https`: a validated `http://` or `https://` URL.
    /// For `.tcp`: `host:port` (or `[ipv6]:port`).
    public var target: String
    public var category: AppConnectivityCategory
    public var isEnabled: Bool
    public var isBuiltIn: Bool
    /// Optional explicit HTTP codes considered reachable (defaults to 2xx/3xx).
    public var expectedStatusCodes: [Int]?

    public init(
        id: String,
        name: String,
        kind: AppConnectivityProbeKind,
        target: String,
        category: AppConnectivityCategory = .custom,
        isEnabled: Bool = true,
        isBuiltIn: Bool = false,
        expectedStatusCodes: [Int]? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.target = target
        self.category = category
        self.isEnabled = isEnabled
        self.isBuiltIn = isBuiltIn
        self.expectedStatusCodes = expectedStatusCodes
    }

    /// True when `statusCode` represents normal reachability for this target.
    public func isReachableHTTPStatus(_ statusCode: Int) -> Bool {
        if let expected = expectedStatusCodes, !expected.isEmpty {
            return expected.contains(statusCode)
        }
        return (200 ... 399).contains(statusCode)
    }
}

public enum AppConnectivityDefaults {
    /// Built-in default targets: major external apps, AI web domains (pure
    /// reachability checks, no API calls), and Telegram DC1–DC5 TCP endpoints.
    public static let targets: [AppConnectivityTarget] = [
        // General external applications
        AppConnectivityTarget(
            id: "google",
            name: "Google",
            kind: .https,
            target: "https://www.google.com/generate_204",
            category: .general,
            isEnabled: true,
            isBuiltIn: true
        ),
        AppConnectivityTarget(
            id: "youtube",
            name: "YouTube",
            kind: .https,
            target: "https://www.youtube.com/generate_204",
            category: .general,
            isEnabled: true,
            isBuiltIn: true
        ),
        AppConnectivityTarget(
            id: "github",
            name: "GitHub",
            kind: .https,
            target: "https://github.com/",
            category: .general,
            isEnabled: true,
            isBuiltIn: true
        ),
        AppConnectivityTarget(
            id: "cloudflare",
            name: "Cloudflare",
            kind: .https,
            target: "https://cp.cloudflare.com/generate_204",
            category: .general,
            isEnabled: true,
            isBuiltIn: true
        ),
        AppConnectivityTarget(
            id: "apple",
            name: "Apple",
            kind: .https,
            target: "https://www.apple.com/",
            category: .general,
            isEnabled: true,
            isBuiltIn: true
        ),
        AppConnectivityTarget(
            id: "netflix",
            name: "Netflix",
            kind: .https,
            target: "https://www.netflix.com/",
            category: .general,
            isEnabled: true,
            isBuiltIn: true
        ),
        AppConnectivityTarget(
            id: "discord",
            name: "Discord",
            kind: .https,
            target: "https://discord.com/",
            category: .general,
            isEnabled: true,
            isBuiltIn: true
        ),
        AppConnectivityTarget(
            id: "wikipedia",
            name: "Wikipedia",
            kind: .https,
            target: "https://www.wikipedia.org/",
            category: .general,
            isEnabled: true,
            isBuiltIn: true
        ),
        // AI service web domains (connectivity probe only, never API calls)
        AppConnectivityTarget(
            id: "chatgpt",
            name: "ChatGPT",
            kind: .https,
            target: "https://chatgpt.com/",
            category: .aiServices,
            isEnabled: true,
            isBuiltIn: true
        ),
        AppConnectivityTarget(
            id: "claude",
            name: "Claude",
            kind: .https,
            target: "https://claude.ai/",
            category: .aiServices,
            isEnabled: true,
            isBuiltIn: true
        ),
        AppConnectivityTarget(
            id: "gemini",
            name: "Gemini",
            kind: .https,
            target: "https://gemini.google.com/",
            category: .aiServices,
            isEnabled: true,
            isBuiltIn: true
        ),
        // Telegram DC1–DC5 production endpoints (TCP connect latency)
        AppConnectivityTarget(
            id: "telegram-dc1",
            name: "Telegram DC1",
            kind: .tcp,
            target: "149.154.175.53:443",
            category: .telegram,
            isEnabled: true,
            isBuiltIn: true
        ),
        AppConnectivityTarget(
            id: "telegram-dc2",
            name: "Telegram DC2",
            kind: .tcp,
            target: "149.154.167.51:443",
            category: .telegram,
            isEnabled: true,
            isBuiltIn: true
        ),
        AppConnectivityTarget(
            id: "telegram-dc3",
            name: "Telegram DC3",
            kind: .tcp,
            target: "149.154.175.100:443",
            category: .telegram,
            isEnabled: true,
            isBuiltIn: true
        ),
        AppConnectivityTarget(
            id: "telegram-dc4",
            name: "Telegram DC4",
            kind: .tcp,
            target: "149.154.167.91:443",
            category: .telegram,
            isEnabled: true,
            isBuiltIn: true
        ),
        AppConnectivityTarget(
            id: "telegram-dc5",
            name: "Telegram DC5",
            kind: .tcp,
            target: "91.108.56.130:443",
            category: .telegram,
            isEnabled: true,
            isBuiltIn: true
        ),
    ]
}

public enum AppConnectivityStatus: String, Codable, Equatable, Hashable, Sendable {
    /// Normal reachability (HTTP 2xx/3xx or expected status, or TCP connected).
    case reachable
    /// Server answered over HTTP with a restricted/error status (403, 429, 451, 5xx, etc.).
    case restricted
    /// Network or transport failure (DNS, refused, TLS, timeout, network error).
    case failed
    /// Probe did not run or produced no usable reading (missing remote tool,
    /// disconnected SSH session, empty/malformed output). Never fabricated.
    case unknown
}

public enum AppConnectivityFailureKind: String, Codable, Equatable, Hashable, Sendable {
    case dns
    case refused
    case tls
    case timeout
    case toolMissing
    case disconnected
    case networkError

    /// Short, fixed technical tag for compact badges.
    public var shortTag: String {
        switch self {
        case .dns: "DNS"
        case .refused: "Refused"
        case .tls: "TLS"
        case .timeout: "Timeout"
        case .toolMissing: "No Tool"
        case .disconnected: "Offline"
        case .networkError: "Error"
        }
    }
}

public enum AppConnectivityRemoteToolStatus: String, Codable, Equatable, Hashable, Sendable {
    case available
    case curlMissing
    case noProbeTool
    case sshUnavailable
    case emptyResponse
}

public struct AppConnectivitySample: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String { targetID }

    public let targetID: String
    public let targetName: String
    public let kind: AppConnectivityProbeKind
    public let category: AppConnectivityCategory
    public let endpoint: String
    public let status: AppConnectivityStatus
    /// Actual HTTP status code returned by the remote server, if any.
    public let httpStatusCode: Int?
    /// DNS lookup duration in milliseconds, when reported (> 0).
    public let dnsMs: Double?
    /// TCP handshake duration in milliseconds (`time_connect - time_namelookup`), when measured.
    public let tcpMs: Double?
    /// TLS handshake duration in milliseconds (`time_appconnect - time_connect`), when measured.
    public let tlsMs: Double?
    /// Time to first byte in milliseconds (`time_starttransfer`), when measured.
    public let ttfbMs: Double?
    /// Total probe duration in milliseconds (`time_total`), when measured.
    public let totalMs: Double?
    public let failureKind: AppConnectivityFailureKind?
    /// First sanitized line of stderr or diagnostic detail from the server, if any.
    public let errorDetail: String?
    public let exitCode: Int?
    /// Probe method actually used (`HEAD`, `GET`, `TCP`, etc.).
    public let usedMethod: String?
    public let measuredAt: Date

    public init(
        targetID: String,
        targetName: String,
        kind: AppConnectivityProbeKind,
        category: AppConnectivityCategory = .custom,
        endpoint: String,
        status: AppConnectivityStatus,
        httpStatusCode: Int? = nil,
        dnsMs: Double? = nil,
        tcpMs: Double? = nil,
        tlsMs: Double? = nil,
        ttfbMs: Double? = nil,
        totalMs: Double? = nil,
        failureKind: AppConnectivityFailureKind? = nil,
        errorDetail: String? = nil,
        exitCode: Int? = nil,
        usedMethod: String? = nil,
        measuredAt: Date = Date()
    ) {
        self.targetID = targetID
        self.targetName = targetName
        self.kind = kind
        self.category = category
        self.endpoint = endpoint
        self.status = status
        self.httpStatusCode = httpStatusCode
        self.dnsMs = dnsMs
        self.tcpMs = tcpMs
        self.tlsMs = tlsMs
        self.ttfbMs = ttfbMs
        self.totalMs = totalMs
        self.failureKind = failureKind
        self.errorDetail = errorDetail
        self.exitCode = exitCode
        self.usedMethod = usedMethod
        self.measuredAt = measuredAt
    }

    /// Headline latency shown in compact tiles: TCP handshake ms when available,
    /// falling back to total ms for valid responses. Always nil when unknown.
    public var primaryLatencyMs: Double? {
        guard status != .unknown else { return nil }
        return tcpMs ?? totalMs
    }
}

public struct AppConnectivityReport: Codable, Equatable, Sendable {
    public let machineID: UUID
    public let machineName: String
    public let measuredAt: Date
    public let samples: [AppConnectivitySample]
    public let remoteToolStatus: AppConnectivityRemoteToolStatus
    public let hasCurl: Bool?
    public let tcpTool: String?
    public let rawError: String?

    public init(
        machineID: UUID,
        machineName: String,
        measuredAt: Date = Date(),
        samples: [AppConnectivitySample],
        remoteToolStatus: AppConnectivityRemoteToolStatus,
        hasCurl: Bool? = nil,
        tcpTool: String? = nil,
        rawError: String? = nil
    ) {
        self.machineID = machineID
        self.machineName = machineName
        self.measuredAt = measuredAt
        self.samples = samples
        self.remoteToolStatus = remoteToolStatus
        self.hasCurl = hasCurl
        self.tcpTool = tcpTool
        self.rawError = rawError
    }

    public var totalCount: Int { samples.count }
    public var reachableCount: Int { samples.filter { $0.status == .reachable }.count }
    public var restrictedCount: Int { samples.filter { $0.status == .restricted }.count }
    public var failedCount: Int { samples.filter { $0.status == .failed }.count }
    public var unknownCount: Int { samples.filter { $0.status == .unknown }.count }
}
