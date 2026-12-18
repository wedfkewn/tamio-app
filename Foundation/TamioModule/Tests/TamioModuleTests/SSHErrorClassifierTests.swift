//
//  SSHErrorClassifierTests.swift
//  TamioModuleTests
//
//  The error strings NSRemoteShell / libssh2 actually produce, and where
//  the classifier puts them.
//

import XCTest
@testable import TamioModule

final class SSHErrorClassifierTests: XCTestCase {
    func testNameResolutionFailures() {
        XCTAssertEqual(SSHErrorClassifier.categorize("Could not resolve example.invalid."), .hostResolution)
        XCTAssertEqual(SSHErrorClassifier.categorize("getaddrinfo: nodename nor servname provided, or not known"), .hostResolution)
        XCTAssertEqual(SSHErrorClassifier.categorize("Name or service not known"), .hostResolution)
    }

    func testSocketFailuresFromGenericNetworking() {
        XCTAssertEqual(SSHErrorClassifier.categorize("Connection refused by 10.0.0.2:22."), .connectionRefused)
        XCTAssertEqual(SSHErrorClassifier.categorize("Connection to 10.0.0.2:22 timed out."), .timedOut)
        XCTAssertEqual(SSHErrorClassifier.categorize("Could not reach 10.0.0.2:22 (No route to host)."), .unreachable)
        XCTAssertEqual(SSHErrorClassifier.categorize("Network is unreachable"), .unreachable)
    }

    func testHostKeyIsNotSwallowedByHandshake() {
        // NSRemoteShell says "The server's host key was not accepted."
        XCTAssertEqual(SSHErrorClassifier.categorize("The server's host key was not accepted."), .hostKeyRejected)
        XCTAssertEqual(SSHErrorClassifier.categorize("Host key verification failed."), .hostKeyRejected)
        XCTAssertEqual(SSHErrorClassifier.categorize("SSH handshake with 10.0.0.2:22 timed out."), .timedOut)
        XCTAssertEqual(SSHErrorClassifier.categorize("kex error: no match for method"), .handshake)
    }

    func testAuthenticationAndProxyFailures() {
        XCTAssertEqual(SSHErrorClassifier.categorize("The server wants credentials for root: publickey,password."), .authentication)
        XCTAssertEqual(SSHErrorClassifier.categorize("Permission denied (publickey)."), .authentication)
        XCTAssertEqual(SSHErrorClassifier.categorize("No more authentication methods to try"), .authentication)
        XCTAssertEqual(SSHErrorClassifier.categorize("The proxy command stopped (exit 255) before connecting."), .proxyCommand)
        XCTAssertEqual(SSHErrorClassifier.categorize("The proxy command did not start."), .proxyCommand)
    }

    func testConfigurationAndDisconnect() {
        XCTAssertEqual(SSHErrorClassifier.categorize("The server port is not valid."), .invalidConfiguration)
        XCTAssertEqual(SSHErrorClassifier.categorize("The server address is not a valid hostname."), .invalidConfiguration)
        XCTAssertEqual(SSHErrorClassifier.categorize("transport read"), .disconnected)
        XCTAssertEqual(SSHErrorClassifier.categorize("Connection reset by peer"), .disconnected)
    }

    func testEmptyAndUnknownInput() {
        XCTAssertEqual(SSHErrorClassifier.categorize(nil), .unknown)
        XCTAssertEqual(SSHErrorClassifier.categorize(""), .unknown)
        XCTAssertEqual(SSHErrorClassifier.categorize("   \n"), .unknown)
        XCTAssertEqual(SSHErrorClassifier.categorize("something else entirely"), .unknown)
    }

    func testDiagnosisCarriesCategoryAndRawMessage() {
        let diagnosis = SSHErrorClassifier.diagnose("Connection refused by 10.0.0.2:22.")
        XCTAssertEqual(diagnosis.category, .connectionRefused)
        XCTAssertEqual(diagnosis.rawMessage, "Connection refused by 10.0.0.2:22.")
        XCTAssertFalse(diagnosis.summary.isEmpty)
        XCTAssertFalse(diagnosis.suggestion.isEmpty)
        // Every category has its own advice.
        for category in SSHErrorCategory.allCases {
            let sample: SSHErrorDiagnosis = {
                switch category {
                case .hostResolution: return SSHErrorClassifier.diagnose("Could not resolve host.")
                case .timedOut: return SSHErrorClassifier.diagnose("timed out")
                case .connectionRefused: return SSHErrorClassifier.diagnose("Connection refused")
                case .unreachable: return SSHErrorClassifier.diagnose("Network is unreachable")
                case .hostKeyRejected: return SSHErrorClassifier.diagnose("host key was not accepted")
                case .authentication: return SSHErrorClassifier.diagnose("Permission denied (publickey).")
                case .proxyCommand: return SSHErrorClassifier.diagnose("The proxy command did not start.")
                case .handshake: return SSHErrorClassifier.diagnose("kex error")
                case .invalidConfiguration: return SSHErrorClassifier.diagnose("The server port is not valid.")
                case .disconnected: return SSHErrorClassifier.diagnose("transport read")
                case .unknown: return SSHErrorClassifier.diagnose("?")
                }
            }()
            XCTAssertEqual(sample.category, category)
            XCTAssertFalse(sample.suggestion.isEmpty)
        }
    }
}
