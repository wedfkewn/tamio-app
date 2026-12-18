//
//  ReconnectPolicyTests.swift
//  TamioModuleTests
//
//  The backoff arithmetic: exponential growth, the cap, and the jitter bounds.
//

import XCTest
@testable import TamioModule

final class ReconnectPolicyTests: XCTestCase {
    func testDelayGrowsExponentiallyAndIsCapped() {
        let policy = ReconnectPolicy(maxAttempts: 5, initialDelay: 3, multiplier: 2, maxDelay: 20, jitterFraction: 0)
        XCTAssertEqual(policy.baseDelay(forAttempt: 0), 0)
        XCTAssertEqual(policy.baseDelay(forAttempt: 1), 3)
        XCTAssertEqual(policy.baseDelay(forAttempt: 2), 6)
        XCTAssertEqual(policy.baseDelay(forAttempt: 3), 12)
        XCTAssertEqual(policy.baseDelay(forAttempt: 4), 20)
        XCTAssertEqual(policy.baseDelay(forAttempt: 5), 20)
        XCTAssertEqual(policy.delay(forAttempt: 2), 6, "without jitter the delay is the base delay")
    }

    func testJitterStaysWithinTheConfiguredFraction() {
        let policy = ReconnectPolicy(maxAttempts: 3, initialDelay: 10, multiplier: 2, maxDelay: 120, jitterFraction: 0.2)
        XCTAssertEqual(policy.delay(forAttempt: 1, random: 0), 8, accuracy: 0.0001)
        XCTAssertEqual(policy.delay(forAttempt: 1, random: 0.5), 10, accuracy: 0.0001)
        XCTAssertEqual(policy.delay(forAttempt: 1, random: 1), 12, accuracy: 0.0001)
        XCTAssertEqual(policy.delay(forAttempt: 2, random: 0), 16, accuracy: 0.0001)
        XCTAssertEqual(policy.delay(forAttempt: 2, random: 1), 24, accuracy: 0.0001)
        // Out of range input is clamped rather than allowed to escape the bounds.
        XCTAssertEqual(policy.delay(forAttempt: 1, random: -5), 8, accuracy: 0.0001)
        XCTAssertEqual(policy.delay(forAttempt: 1, random: 5), 12, accuracy: 0.0001)
    }

    func testJitterNeverExceedsTheCap() {
        let policy = ReconnectPolicy(maxAttempts: 10, initialDelay: 1, multiplier: 2, maxDelay: 60, jitterFraction: 0.2)
        for attempt in 1 ... 10 {
            for random in stride(from: 0.0, through: 1.0, by: 0.25) {
                let delay = policy.delay(forAttempt: attempt, random: random)
                XCTAssertLessThanOrEqual(delay, 60 * 1.2 + 0.000_001)
                XCTAssertGreaterThan(delay, 0)
            }
        }
    }

    func testDefaultsUsedByTerminalsAndForwards() {
        XCTAssertEqual(ReconnectPolicy.terminal.maxAttempts, 3)
        XCTAssertEqual(ReconnectPolicy.terminal.initialDelay, 10)
        XCTAssertEqual(ReconnectPolicy.terminal.maxDelay, 120)
        XCTAssertEqual(ReconnectPolicy.portForward.maxAttempts, .max)
        XCTAssertEqual(ReconnectPolicy.portForward.initialDelay, 3)
        XCTAssertEqual(ReconnectPolicy.portForward.maxDelay, 60)
        // A default-constructed policy falls back to the terminal numbers.
        XCTAssertEqual(ReconnectPolicy(), .terminal)
    }

    func testDegenerateSettingsDoNotProduceNegativeOrInfiniteDelays() {
        let zero = ReconnectPolicy(maxAttempts: 1, initialDelay: 0, multiplier: 2, maxDelay: 10, jitterFraction: 0.2)
        XCTAssertEqual(zero.baseDelay(forAttempt: 1), 0)
        XCTAssertEqual(zero.delay(forAttempt: 1), 0)
        let huge = ReconnectPolicy(maxAttempts: 3, initialDelay: 10, multiplier: 1000, maxDelay: 120, jitterFraction: 0)
        XCTAssertEqual(huge.baseDelay(forAttempt: 2), 120)
        XCTAssertEqual(huge.baseDelay(forAttempt: 50), 120)
    }
}
