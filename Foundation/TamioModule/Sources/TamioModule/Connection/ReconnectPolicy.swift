//
//  ReconnectPolicy.swift
//  TamioModule
//
//  Exponential backoff with jitter for reconnecting a dropped session.
//  Used by TerminalContext (dropped terminals) and PortForwardContext
//  (port forward rounds that ended on their own).
//

import Foundation

/// How often, and how long, a dropped session is tried again.
///
/// The delay before attempt `n` (1-based) is
/// `min(maxDelay, initialDelay * multiplier^(n-1))`, scaled by a jitter in
/// `[1 - jitterFraction, 1 + jitterFraction]` so sessions that dropped
/// together do not retry in lockstep.
public struct ReconnectPolicy: Sendable, Equatable {
    /// How many attempts are made before giving up; `.max` keeps trying.
    public var maxAttempts: Int
    /// Delay before the first attempt, before scaling.
    public var initialDelay: TimeInterval
    /// Factor applied to the delay after every attempt.
    public var multiplier: Double
    /// Upper bound for a delay, before jitter.
    public var maxDelay: TimeInterval
    /// Fractional spread of the jitter: `0.2` means ±20 %; `0` disables it.
    public var jitterFraction: Double

    public init(
        maxAttempts: Int = 3,
        initialDelay: TimeInterval = 10,
        multiplier: Double = 2,
        maxDelay: TimeInterval = 120,
        jitterFraction: Double = 0.2
    ) {
        self.maxAttempts = maxAttempts
        self.initialDelay = initialDelay
        self.multiplier = multiplier
        self.maxDelay = maxDelay
        self.jitterFraction = jitterFraction
    }

    /// Delay before `attempt` (1-based) without jitter.
    public func baseDelay(forAttempt attempt: Int) -> TimeInterval {
        guard attempt >= 1, initialDelay > 0 else { return 0 }
        let scaled = initialDelay * pow(max(1, multiplier), Double(attempt - 1))
        guard scaled.isFinite else { return max(0, maxDelay) }
        return min(max(0, maxDelay), scaled)
    }

    /// Delay before `attempt` (1-based) with jitter applied.
    /// - Parameter random: a uniform value in `0 ..< 1`; `0.5` applies no
    ///   jitter, which is what makes a test deterministic.
    public func delay(forAttempt attempt: Int, random: Double = Double.random(in: 0 ..< 1)) -> TimeInterval {
        let base = baseDelay(forAttempt: attempt)
        guard base > 0, jitterFraction > 0 else { return base }
        let spread = min(1, max(0, jitterFraction))
        let clamped = min(max(random, 0), 1)
        return base * (1 - spread + 2 * spread * clamped)
    }
}

public extension ReconnectPolicy {
    /// Terminal sessions: 3 attempts, 10 s doubling to 2 minutes.
    static let terminal = ReconnectPolicy(
        maxAttempts: 3,
        initialDelay: 10,
        multiplier: 2,
        maxDelay: 120,
        jitterFraction: 0.2
    )

    /// Port forwards: keep trying, 3 s doubling to 1 minute.
    static let portForward = ReconnectPolicy(
        maxAttempts: .max,
        initialDelay: 3,
        multiplier: 2,
        maxDelay: 60,
        jitterFraction: 0.2
    )
}
