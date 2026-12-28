//
//  AppConnectivityTests.swift
//  TamioModuleTests
//
//  Unit tests for the external application connectivity & latency probe module:
//  target validation & anti-injection, default catalog (including Telegram DC1–DC5),
//  single-script command construction with ShellQuote, structured output parsing
//  across HTTP statuses, transport failures, missing tools and malformed lines,
//  and UserDefaults target persistence.
//

import Foundation
import XCTest
@testable import TamioModule

final class AppConnectivityTests: XCTestCase {
    // MARK: - Default Catalog

    func testDefaultTargetsCoverMajorAppsAIServicesAndTelegramDC1To5() {
        let defaults = AppConnectivityDefaults.targets
        let ids = Set(defaults.map(\.id))

        for required in [
            "google", "youtube", "github", "cloudflare",
            "apple", "netflix", "discord", "wikipedia",
            "chatgpt", "claude", "gemini",
            "telegram-dc1", "telegram-dc2", "telegram-dc3", "telegram-dc4", "telegram-dc5",
        ] {
            XCTAssertTrue(ids.contains(required), "Missing default target: \(required)")
        }

        // Every default target must pass strict validation.
        for target in defaults {
            let result = AppConnectivityValidator.validate(target)
            XCTAssertNoThrow(try result.get(), "Built-in target failed validation: \(target.id)")
            XCTAssertTrue(target.isBuiltIn)
            XCTAssertTrue(target.isEnabled)
        }

        // Telegram DC1–DC5 must be TCP probes on port 443.
        let telegramTargets = defaults.filter { $0.category == .telegram }
        XCTAssertEqual(telegramTargets.count, 5)
        for dc in telegramTargets {
            XCTAssertEqual(dc.kind, .tcp)
            XCTAssertTrue(dc.target.hasSuffix(":443"))
        }

        // AI service defaults are plain HTTPS web domain checks (no API keys or API paths).
        let aiTargets = defaults.filter { $0.category == .aiServices }
        XCTAssertEqual(aiTargets.count, 3)
        for ai in aiTargets {
            XCTAssertEqual(ai.kind, .https)
            XCTAssertFalse(ai.target.contains("/v1/"))
            XCTAssertFalse(ai.target.contains("api."))
        }
    }

    // MARK: - Validation & Anti-Injection

    func testHTTPURLValidationAcceptsValidURLs() {
        let valid = [
            "https://www.google.com/generate_204",
            "https://github.com/",
            "http://example.com:8080/health",
            "https://1.1.1.1/cdn-cgi/trace",
            "https://[2606:4700:4700::1111]/",
            "https://example.com/status?check=1",
        ]
        for url in valid {
            switch AppConnectivityValidator.validateHTTPURL(url) {
            case let .success(normalized):
                XCTAssertEqual(normalized, url)
            case let .failure(error):
                XCTFail("Expected valid URL \(url), got \(error)")
            }
        }
    }

    func testHTTPURLValidationRejectsNonHTTPSchemesAndInjection() {
        let invalid: [(String, AppConnectivityValidationError?)] = [
            ("", .emptyTarget),
            ("file:///etc/passwd", .unsupportedScheme),
            ("ftp://example.com/file", .unsupportedScheme),
            ("gopher://127.0.0.1:70/", .unsupportedScheme),
            ("dict://127.0.0.1:11211/stat", .unsupportedScheme),
            ("ssh://example.com/", .unsupportedScheme),
            ("javascript:alert(1)", .containsUnsafeCharacters),
            ("https://user:pass@example.com/", .userinfoNotAllowed),
            ("https://example.com/a;rm -rf /", .containsUnsafeCharacters),
            ("https://example.com/`id`", .containsUnsafeCharacters),
            ("https://example.com/$(whoami)", .containsUnsafeCharacters),
            ("https://example.com/a\necho pwn", .containsUnsafeCharacters),
            ("https://example.com/a\recho pwn", .containsUnsafeCharacters),
            ("https://example.com/a | cat /etc/passwd", .containsUnsafeCharacters),
            ("https://example.com/a&b=1", .containsUnsafeCharacters),
            ("https://example.com/'quote'", .containsUnsafeCharacters),
            ("https://example.com/\"quote\"", .containsUnsafeCharacters),
            ("https://example.com/[1-10]", .containsUnsafeCharacters),
            ("https://example.com/status?range=[1-5]", .containsUnsafeCharacters),
            ("https://example.com/#frag", .containsUnsafeCharacters),
            ("https://example.com/#", .containsUnsafeCharacters),
            ("https://example.com/#[1-10]", .containsUnsafeCharacters),
            ("https://example[1-2].com/", .containsUnsafeCharacters),
            ("https://[2606:4700:4700::1111]/[1-10]", .containsUnsafeCharacters),
            ("https://example.com:0/", .invalidPort),
            ("https://example.com:65536/", .invalidPort),
            ("https://-badhost.com/", .invalidHost),
            ("https://", .missingHost),
        ]

        for (raw, expected) in invalid {
            let result = AppConnectivityValidator.validateHTTPURL(raw)
            switch result {
            case .success:
                XCTFail("Should have rejected unsafe/invalid URL: \(raw)")
            case let .failure(error):
                if let expected {
                    XCTAssertEqual(error, expected, "Unexpected error for \(raw)")
                }
            }
        }
    }

    func testTCPTargetValidation() {
        // Valid IPv4, hostname, and bracketed IPv6 with port
        if case let .success(v4) = AppConnectivityValidator.validateTCPTarget("149.154.175.53:443") {
            XCTAssertEqual(v4.host, "149.154.175.53")
            XCTAssertEqual(v4.port, 443)
            XCTAssertFalse(v4.isIPv6)
            XCTAssertEqual(v4.canonicalString, "149.154.175.53:443")
        } else {
            XCTFail("Expected valid IPv4 TCP target")
        }

        if case let .success(host) = AppConnectivityValidator.validateTCPTarget("dc1.example.com:8443") {
            XCTAssertEqual(host.host, "dc1.example.com")
            XCTAssertEqual(host.port, 8443)
            XCTAssertFalse(host.isIPv6)
        } else {
            XCTFail("Expected valid hostname TCP target")
        }

        if case let .success(v6) = AppConnectivityValidator.validateTCPTarget("[2001:b28:f23d:f001::a]:443") {
            XCTAssertEqual(v6.host, "2001:b28:f23d:f001::a")
            XCTAssertEqual(v6.port, 443)
            XCTAssertTrue(v6.isIPv6)
            XCTAssertEqual(v6.canonicalString, "[2001:b28:f23d:f001::a]:443")
        } else {
            XCTFail("Expected valid IPv6 TCP target")
        }

        let invalid = [
            "",
            "149.154.175.53", // missing port
            "149.154.175.53:0", // port 0
            "149.154.175.53:65536", // port > 65535
            "149.154.175.53:0443", // leading zero
            "149.154.175.53:-1",
            "https://149.154.175.53:443",
            "149.154.175.53:443;id",
            "149.154.175.53:443\nid",
            "`whoami`:443",
            "$(id):443",
            "host name:443",
            "2001:b28:f23d:f001::a:443", // unbracketed IPv6
        ]
        for raw in invalid {
            if case .success = AppConnectivityValidator.validateTCPTarget(raw) {
                XCTFail("Should have rejected invalid TCP target: \(raw)")
            }
        }
    }

    func testNameAndTargetIDValidation() {
        XCTAssertEqual(try? AppConnectivityValidator.validateName("  My API  ").get(), "My API")
        XCTAssertEqual(AppConnectivityValidator.validateName("   "), .failure(.emptyName))
        XCTAssertEqual(AppConnectivityValidator.validateName("bad\nname"), .failure(.invalidNameCharacters))
        XCTAssertEqual(
            AppConnectivityValidator.validateName(String(repeating: "a", count: 49)),
            .failure(.nameTooLong)
        )

        XCTAssertTrue(AppConnectivityValidator.isValidTargetID("telegram-dc1"))
        XCTAssertFalse(AppConnectivityValidator.isValidTargetID(""))
        XCTAssertFalse(AppConnectivityValidator.isValidTargetID("bad;id"))
        XCTAssertFalse(AppConnectivityValidator.isValidTargetID("bad id"))
        XCTAssertFalse(AppConnectivityValidator.isValidTargetID("bad/id"))
    }

    // MARK: - Script Construction & ShellQuote

    func testScriptBuilderQuotesArgumentsAvoidsSudoAnd2DevNullAndSkipsDisabledOrInvalid() {
        let validHTTPS = AppConnectivityTarget(
            id: "google",
            name: "Google",
            kind: .https,
            target: "https://www.google.com/generate_204",
            category: .general,
            isEnabled: true
        )
        let validTCP = AppConnectivityTarget(
            id: "telegram-dc5",
            name: "Telegram DC5",
            kind: .tcp,
            target: "91.108.56.130:443",
            category: .telegram,
            isEnabled: true
        )
        let disabledTarget = AppConnectivityTarget(
            id: "disabled-one",
            name: "Disabled",
            kind: .https,
            target: "https://example.org/",
            category: .custom,
            isEnabled: false
        )
        let injectedTarget = AppConnectivityTarget(
            id: "evil;id",
            name: "Evil",
            kind: .https,
            target: "https://example.com/$(whoami)",
            category: .custom,
            isEnabled: true
        )

        let script = AppConnectivityScriptBuilder.buildCommand(
            targets: [validHTTPS, validTCP, disabledTarget, injectedTarget],
            options: AppConnectivityProbeOptions(connectTimeoutSeconds: 3, maxTimeSeconds: 5, maxConcurrency: 2)
        )

        XCTAssertNotNil(script)
        let cmd = script!

        // Must single-quote all target parameters via ShellQuote.single
        XCTAssertTrue(cmd.contains("probe_http \(ShellQuote.single("google")) \(ShellQuote.single("https://www.google.com/generate_204")) &"))
        XCTAssertTrue(cmd.contains("probe_tcp \(ShellQuote.single("telegram-dc5")) \(ShellQuote.single("91.108.56.130")) \(ShellQuote.single("443")) \(ShellQuote.single("91.108.56.130")) &"))

        // Disabled and invalid targets must never appear in the script
        XCTAssertFalse(cmd.contains("disabled-one"))
        XCTAssertFalse(cmd.contains("example.org"))
        XCTAssertFalse(cmd.contains("whoami"))
        XCTAssertFalse(cmd.contains("evil;id"))

        // Security & honesty constraints
        XCTAssertFalse(cmd.contains("sudo"))
        XCTAssertFalse(cmd.contains("2>/dev/null"))
        XCTAssertTrue(cmd.contains("--connect-timeout 3"))
        XCTAssertTrue(cmd.contains("--max-time 5"))
        XCTAssertTrue(cmd.contains("LC_ALL=C"))
        XCTAssertTrue(cmd.contains("wait $_pids"))

        // P1-2: both HEAD and GET curl calls disable globbing and lock protocols to http/https
        let hardenedCurlFlags = "-g --proto =http,https --proto-redir =http,https -- \"$_url\""
        XCTAssertEqual(cmd.components(separatedBy: hardenedCurlFlags).count - 1, 2)

        // P1-3: trap covers EXIT, HUP, INT, PIPE and TERM with PID cleanup
        XCTAssertTrue(cmd.contains("cleanup() {"))
        XCTAssertTrue(cmd.contains("trap - EXIT HUP INT TERM PIPE"))
        XCTAssertTrue(cmd.contains("HUP"))
        XCTAssertTrue(cmd.contains("PIPE"))
        XCTAssertTrue(cmd.contains("_pids=\"$_pids $!\""))

        // P2-2: python3 TCP probe shares a single deadline and records winning connect time
        XCTAssertTrue(cmd.contains("deadline = t0 + t"))
        XCTAssertTrue(cmd.contains("remaining = deadline - time.monotonic()"))
        XCTAssertTrue(cmd.contains("tcp_dt = c1 - c0"))
    }

    func testGeneratedScriptPassesPOSIXSyntaxCheck() throws {
        guard FileManager.default.isExecutableFile(atPath: "/bin/sh") else {
            throw XCTSkip("/bin/sh is not available")
        }
        let script = try XCTUnwrap(AppConnectivityScriptBuilder.buildCommand(targets: AppConnectivityDefaults.targets))
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("tamio-app-conn-syntax-\(UUID().uuidString).sh")
        try script.write(to: tempURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-n", tempURL.path]
        let errPipe = Pipe()
        process.standardError = errPipe
        try process.run()
        process.waitUntilExit()
        let stderr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertEqual(process.terminationStatus, 0, "sh -n failed: \(stderr)")
    }

    func testScriptBuilderReturnsNilWhenNoEnabledValidTargets() {
        let disabled = AppConnectivityTarget(
            id: "a",
            name: "A",
            kind: .https,
            target: "https://example.com/",
            isEnabled: false
        )
        XCTAssertNil(AppConnectivityScriptBuilder.buildCommand(targets: [disabled]))
        XCTAssertNil(AppConnectivityScriptBuilder.buildCommand(targets: []))
    }

    // MARK: - Output Parsing

    func testParserClassifiesHTTPStatusesAndTimingStages() {
        let targets = [
            AppConnectivityTarget(id: "t200", name: "GitHub", kind: .https, target: "https://github.com/"),
            AppConnectivityTarget(id: "t204", name: "Google", kind: .https, target: "https://www.google.com/generate_204"),
            AppConnectivityTarget(id: "t301", name: "Redirect", kind: .https, target: "https://example.com/"),
            AppConnectivityTarget(id: "t403", name: "ChatGPT", kind: .https, target: "https://chatgpt.com/"),
            AppConnectivityTarget(id: "t429", name: "RateLimited", kind: .https, target: "https://discord.com/"),
            AppConnectivityTarget(id: "t500", name: "Broken", kind: .https, target: "https://broken.example/"),
        ]

        let output = [
            "@@TAMIO-APP-META@@\t1\tpython3",
            "@@TAMIO-APP-PROBE@@\tt200\thttps\tHEAD\t0\t200\t0.005\t0.025\t0.065\t0.095\t0.098\t",
            "@@TAMIO-APP-PROBE@@\tt204\thttps\tHEAD\t0\t204\t0.002\t0.014\t0.044\t0.055\t0.056\t",
            "@@TAMIO-APP-PROBE@@\tt301\thttps\tHEAD\t0\t301\t0.003\t0.018\t0.050\t0.060\t0.062\t",
            "@@TAMIO-APP-PROBE@@\tt403\thttps\tHEAD\t0\t403\t0.004\t0.024\t0.064\t0.080\t0.082\t",
            "@@TAMIO-APP-PROBE@@\tt429\thttps\tGET\t0\t429\t0.005\t0.030\t0.070\t0.090\t0.092\t",
            "@@TAMIO-APP-PROBE@@\tt500\thttps\tHEAD\t0\t500\t0.005\t0.020\t0.060\t0.110\t0.112\t",
            "@@TAMIO-APP-DONE@@",
        ].joined(separator: "\n")

        let report = AppConnectivityParser.parse(
            output: output,
            targets: targets,
            machineID: UUID(),
            machineName: "Tokyo"
        )

        XCTAssertEqual(report.remoteToolStatus, .available)
        XCTAssertEqual(report.hasCurl, true)
        XCTAssertEqual(report.tcpTool, "python3")
        XCTAssertEqual(report.reachableCount, 3)
        XCTAssertEqual(report.restrictedCount, 3)
        XCTAssertEqual(report.failedCount, 0)
        XCTAssertEqual(report.unknownCount, 0)

        let s200 = report.samples[0]
        XCTAssertEqual(s200.status, .reachable)
        XCTAssertEqual(s200.httpStatusCode, 200)
        XCTAssertEqual(s200.dnsMs ?? -1, 5.0, accuracy: 0.01)
        XCTAssertEqual(s200.tcpMs ?? -1, 20.0, accuracy: 0.01)
        XCTAssertEqual(s200.tlsMs ?? -1, 40.0, accuracy: 0.01)
        XCTAssertEqual(s200.ttfbMs ?? -1, 95.0, accuracy: 0.01)
        XCTAssertEqual(s200.totalMs ?? -1, 98.0, accuracy: 0.01)

        XCTAssertEqual(report.samples[1].status, .reachable)
        XCTAssertEqual(report.samples[1].httpStatusCode, 204)

        XCTAssertEqual(report.samples[2].status, .reachable)
        XCTAssertEqual(report.samples[2].httpStatusCode, 301)

        XCTAssertEqual(report.samples[3].status, .restricted)
        XCTAssertEqual(report.samples[3].httpStatusCode, 403)
        XCTAssertNil(report.samples[3].failureKind)

        XCTAssertEqual(report.samples[4].status, .restricted)
        XCTAssertEqual(report.samples[4].httpStatusCode, 429)
        XCTAssertEqual(report.samples[4].usedMethod, "GET")

        XCTAssertEqual(report.samples[5].status, .restricted)
        XCTAssertEqual(report.samples[5].httpStatusCode, 500)
    }

    func testParserClassifiesTransportFailuresAndTCPProbes() {
        let targets = [
            AppConnectivityTarget(id: "dns", name: "DNS", kind: .https, target: "https://nxdomain.invalid/"),
            AppConnectivityTarget(id: "refused", name: "Refused", kind: .https, target: "https://127.0.0.1:9/"),
            AppConnectivityTarget(id: "tls", name: "TLS", kind: .https, target: "https://expired.badssl.com/"),
            AppConnectivityTarget(id: "timeout", name: "Timeout", kind: .https, target: "https://192.0.2.1/"),
            AppConnectivityTarget(id: "err", name: "Error", kind: .https, target: "https://reset.example/"),
            AppConnectivityTarget(id: "dc5", name: "Telegram DC5", kind: .tcp, target: "91.108.56.130:443", category: .telegram),
            AppConnectivityTarget(id: "dc1-curl", name: "Telegram DC1", kind: .tcp, target: "149.154.175.53:443", category: .telegram),
            AppConnectivityTarget(id: "dc2-fail", name: "Telegram DC2", kind: .tcp, target: "149.154.167.51:443", category: .telegram),
        ]

        let output = [
            "@@TAMIO-APP-META@@\t1\tpython3",
            "@@TAMIO-APP-PROBE@@\tdns\thttps\tHEAD\t6\t000\t0.000\t0.000\t0.000\t0.000\t0.012\tcurl: (6) Could not resolve host",
            "@@TAMIO-APP-PROBE@@\trefused\thttps\tHEAD\t7\t000\t0.001\t0.000\t0.000\t0.000\t0.003\tcurl: (7) Failed to connect",
            "@@TAMIO-APP-PROBE@@\ttls\thttps\tHEAD\t60\t000\t0.002\t0.022\t0.000\t0.000\t0.055\tcurl: (60) SSL certificate problem",
            "@@TAMIO-APP-PROBE@@\ttimeout\thttps\tHEAD\t28\t000\t0.001\t0.000\t0.000\t0.000\t3.001\tcurl: (28) Connection timed out",
            "@@TAMIO-APP-PROBE@@\terr\thttps\tHEAD\t56\t000\t0.001\t0.015\t0.040\t0.000\t0.050\tcurl: (56) Recv failure",
            "@@TAMIO-APP-PROBE@@\tdc5\ttcp\tTCP\t0\t000\t0.0001\t0.0185\t-\t-\t0.0185\t",
            "@@TAMIO-APP-PROBE@@\tdc1-curl\ttcp\tTCP_CURL\t28\t000\t0.0001\t0.0421\t-\t-\t4.001\tcurl: (28) Operation timed out",
            "@@TAMIO-APP-PROBE@@\tdc2-fail\ttcp\tTCP\t7\t000\t-\t-\t-\t-\t-\t[Errno 111] Connection refused",
            "@@TAMIO-APP-DONE@@",
        ].joined(separator: "\n")

        let report = AppConnectivityParser.parse(
            output: output,
            targets: targets,
            machineID: UUID(),
            machineName: "SG"
        )

        XCTAssertEqual(report.samples[0].status, .failed)
        XCTAssertEqual(report.samples[0].failureKind, .dns)
        XCTAssertNil(report.samples[0].tcpMs)

        XCTAssertEqual(report.samples[1].status, .failed)
        XCTAssertEqual(report.samples[1].failureKind, .refused)

        XCTAssertEqual(report.samples[2].status, .failed)
        XCTAssertEqual(report.samples[2].failureKind, .tls)
        XCTAssertEqual(report.samples[2].tcpMs ?? -1, 20.0, accuracy: 0.01)

        XCTAssertEqual(report.samples[3].status, .failed)
        XCTAssertEqual(report.samples[3].failureKind, .timeout)

        XCTAssertEqual(report.samples[4].status, .failed)
        XCTAssertEqual(report.samples[4].failureKind, .networkError)

        // Pure TCP success via python3
        XCTAssertEqual(report.samples[5].status, .reachable)
        XCTAssertNil(report.samples[5].httpStatusCode)
        XCTAssertEqual(report.samples[5].tcpMs ?? -1, 18.4, accuracy: 0.1)

        // curl telnet fallback connected (connectSec > 0) despite exit 28
        XCTAssertEqual(report.samples[6].status, .reachable)
        XCTAssertEqual(report.samples[6].tcpMs ?? -1, 42.0, accuracy: 0.1)

        // TCP refused
        XCTAssertEqual(report.samples[7].status, .failed)
        XCTAssertEqual(report.samples[7].failureKind, .refused)
        XCTAssertNil(report.samples[7].tcpMs)
    }

    func testParserHandlesMissingCurlMalformedLinesAndEmptyOutputHonestly() {
        let targets = [
            AppConnectivityTarget(id: "google", name: "Google", kind: .https, target: "https://www.google.com/generate_204"),
            AppConnectivityTarget(id: "dc5", name: "Telegram DC5", kind: .tcp, target: "91.108.56.130:443", category: .telegram),
        ]

        // Missing curl on server, but python3 available for TCP
        let noCurlOutput = [
            "@@TAMIO-APP-META@@\t0\tpython3",
            "@@TAMIO-APP-PROBE@@\tgoogle\thttps\tNO_CURL\t127\t000\t-\t-\t-\t-\t-\tcurl not found",
            "@@TAMIO-APP-PROBE@@\tdc5\ttcp\tTCP\t0\t000\t0.0001\t0.0121\t-\t-\t0.0121\t",
            "@@TAMIO-APP-DONE@@",
        ].joined(separator: "\n")

        let noCurlReport = AppConnectivityParser.parse(
            output: noCurlOutput,
            targets: targets,
            machineID: UUID(),
            machineName: "Minimal"
        )
        XCTAssertEqual(noCurlReport.remoteToolStatus, .curlMissing)
        XCTAssertEqual(noCurlReport.samples[0].status, .unknown)
        XCTAssertEqual(noCurlReport.samples[0].failureKind, .toolMissing)
        XCTAssertNil(noCurlReport.samples[0].primaryLatencyMs)
        XCTAssertEqual(noCurlReport.samples[1].status, .reachable)

        // Empty output -> every target stays .unknown with no fabricated latency
        let emptyReport = AppConnectivityParser.parse(
            output: "",
            targets: targets,
            machineID: UUID(),
            machineName: "Silent"
        )
        XCTAssertEqual(emptyReport.remoteToolStatus, .emptyResponse)
        XCTAssertEqual(emptyReport.unknownCount, 2)
        XCTAssertTrue(emptyReport.samples.allSatisfy { $0.status == .unknown && $0.primaryLatencyMs == nil })

        // Malformed lines ignored; missing target stays .unknown
        let malformedOutput = [
            "@@TAMIO-APP-META@@\t1\tnc",
            "garbage line without marker",
            "@@TAMIO-APP-PROBE@@\tgoogle\ttoo\tfew",
            "@@TAMIO-APP-PROBE@@\tgoogle\thttps\tHEAD\tnotanint\t200\t0\t0\t0\t0\t0\t",
            "@@TAMIO-APP-PROBE@@\tunknown-id\thttps\tHEAD\t0\t200\t0.001\t0.002\t0.003\t0.004\t0.005\t",
            "@@TAMIO-APP-PROBE@@\tdc5\ttcp\tTCP\t0\t000\t-\t0.025\t-\t-\t0.025\t",
        ].joined(separator: "\n")

        let partialReport = AppConnectivityParser.parse(
            output: malformedOutput,
            targets: targets,
            machineID: UUID(),
            machineName: "Partial"
        )
        XCTAssertEqual(partialReport.samples[0].status, .unknown)
        XCTAssertNil(partialReport.samples[0].primaryLatencyMs)
        XCTAssertEqual(partialReport.samples[1].status, .reachable)
        XCTAssertEqual(partialReport.samples[1].tcpMs ?? -1, 25.0, accuracy: 0.01)
    }

    func testParserHandlesDuplicateIDsExit63Status451NoProbeToolAndUnavailableReport() {
        // P2-1: duplicate target IDs must never trap and should deduplicate keeping the first entry
        let dupFirst = AppConnectivityTarget(id: "dup", name: "First", kind: .https, target: "https://first.example/")
        let dupSecond = AppConnectivityTarget(id: "dup", name: "Second", kind: .https, target: "https://second.example/")
        let getFallbackTarget = AppConnectivityTarget(id: "get63", name: "LargePage", kind: .https, target: "https://large.example/")
        let legalBlockTarget = AppConnectivityTarget(id: "geo451", name: "Blocked", kind: .https, target: "https://geo.example/")

        let output = [
            "@@TAMIO-APP-META@@\t1\tpython3",
            "@@TAMIO-APP-PROBE@@\tdup\thttps\tHEAD\t0\t200\t0.002\t0.012\t0.042\t0.060\t0.062\t",
            "@@TAMIO-APP-PROBE@@\tget63\thttps\tGET\t63\t200\t0.003\t0.018\t0.058\t0.080\t0.085\tcurl: (63) Maximum file size exceeded",
            "@@TAMIO-APP-PROBE@@\tgeo451\thttps\tHEAD\t0\t451\t0.004\t0.024\t0.064\t0.090\t0.092\t",
            "@@TAMIO-APP-DONE@@",
        ].joined(separator: "\n")

        let report = AppConnectivityParser.parse(
            output: output,
            targets: [dupFirst, dupSecond, getFallbackTarget, legalBlockTarget],
            machineID: UUID(),
            machineName: "Edge"
        )
        XCTAssertEqual(report.samples.count, 3)
        XCTAssertEqual(report.samples[0].targetName, "First")
        XCTAssertEqual(report.samples[0].status, .reachable)

        // curl GET fallback exit 63 (CURLE_FILESIZE_EXCEEDED) with HTTP 200 is reachable
        XCTAssertEqual(report.samples[1].status, .reachable)
        XCTAssertEqual(report.samples[1].httpStatusCode, 200)
        XCTAssertEqual(report.samples[1].exitCode, 63)
        XCTAssertEqual(report.samples[1].usedMethod, "GET")

        // HTTP 451 is honestly reported as restricted with real code
        XCTAssertEqual(report.samples[2].status, .restricted)
        XCTAssertEqual(report.samples[2].httpStatusCode, 451)

        // No probe tools available on remote host -> .noProbeTool
        let noToolTargets = [
            AppConnectivityTarget(id: "google", name: "Google", kind: .https, target: "https://www.google.com/generate_204"),
            AppConnectivityTarget(id: "dc1", name: "Telegram DC1", kind: .tcp, target: "149.154.175.53:443", category: .telegram),
        ]
        let noToolOutput = [
            "@@TAMIO-APP-META@@\t0\tnone",
            "@@TAMIO-APP-PROBE@@\tgoogle\thttps\tNO_CURL\t127\t000\t-\t-\t-\t-\t-\tcurl not found",
            "@@TAMIO-APP-PROBE@@\tdc1\ttcp\tNO_TOOL\t127\t000\t-\t-\t-\t-\t-\tno tcp probe tool found",
            "@@TAMIO-APP-DONE@@",
        ].joined(separator: "\n")
        let noToolReport = AppConnectivityParser.parse(
            output: noToolOutput,
            targets: noToolTargets,
            machineID: UUID(),
            machineName: "Bare"
        )
        XCTAssertEqual(noToolReport.remoteToolStatus, .noProbeTool)
        XCTAssertEqual(noToolReport.unknownCount, 2)
        XCTAssertTrue(noToolReport.samples.allSatisfy { $0.status == .unknown && $0.failureKind == .toolMissing && $0.primaryLatencyMs == nil })

        // unavailableReport marks duplicate-deduped enabled targets as unknown/disconnected
        let unavailable = AppConnectivityParser.unavailableReport(
            targets: [dupFirst, dupSecond, legalBlockTarget],
            machineID: UUID(),
            machineName: "Down",
            reason: "Probe cancelled"
        )
        XCTAssertEqual(unavailable.remoteToolStatus, .sshUnavailable)
        XCTAssertEqual(unavailable.rawError, "Probe cancelled")
        XCTAssertEqual(unavailable.samples.count, 2)
        XCTAssertTrue(unavailable.samples.allSatisfy { $0.status == .unknown && $0.failureKind == .disconnected && $0.primaryLatencyMs == nil })
    }

    // MARK: - Persistence Store

    @MainActor
    func testStoreDeduplicatesTargetsLoadedFromUserDefaults() throws {
        let suiteName = "sb.moe.tamio.tests.appConnectivity.dedup.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let payload: [String: Any] = [
            "version": 1,
            "targets": [
                ["id": "dup", "name": "First", "kind": "https", "target": "https://first.example/", "category": "custom", "isEnabled": true, "isBuiltIn": false],
                ["id": "dup", "name": "Second", "kind": "https", "target": "https://second.example/", "category": "custom", "isEnabled": false, "isBuiltIn": false],
                ["id": "unique", "name": "TCP", "kind": "tcp", "target": "1.1.1.1:443", "category": "custom", "isEnabled": true, "isBuiltIn": false],
            ],
        ]
        defaults.set(try JSONSerialization.data(withJSONObject: payload), forKey: AppConnectivityStore.defaultStorageKey)

        let store = AppConnectivityStore(defaults: defaults)
        XCTAssertEqual(store.targets.count, 2)
        XCTAssertEqual(store.targets[0].id, "dup")
        XCTAssertEqual(store.targets[0].name, "First")
        XCTAssertEqual(store.targets[1].id, "unique")
    }

    @MainActor
    func testStoreAddUpdateToggleRemoveResetAndPersist() {
        let suiteName = "sb.moe.tamio.tests.appConnectivity.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppConnectivityStore(defaults: defaults)
        XCTAssertEqual(store.targets.count, AppConnectivityDefaults.targets.count)

        // Reject invalid custom target
        let badResult = store.addTarget(name: "Bad", kind: .https, target: "file:///etc/passwd")
        if case .success = badResult {
            XCTFail("Store must not persist invalid URL")
        }
        XCTAssertEqual(store.targets.count, AppConnectivityDefaults.targets.count)

        // Add valid custom target
        let addedResult = store.addTarget(name: "My Service", kind: .https, target: "https://status.example.com/")
        guard case let .success(added) = addedResult else {
            return XCTFail("Expected valid target to be added")
        }
        XCTAssertEqual(store.targets.count, AppConnectivityDefaults.targets.count + 1)

        // Update target
        var edited = added
        edited.name = "My Updated Service"
        edited.target = "https://health.example.com/ok"
        XCTAssertNoThrow(try store.updateTarget(edited).get())

        // Toggle built-in target off
        store.setEnabled(false, for: "netflix")
        XCTAssertEqual(store.targets.first(where: { $0.id == "netflix" })?.isEnabled, false)

        // Selected machine persistence
        let machineID = UUID()
        store.selectedMachineID = machineID

        // Reload in a fresh store instance from same UserDefaults
        let reloaded = AppConnectivityStore(defaults: defaults)
        XCTAssertEqual(reloaded.selectedMachineID, machineID)
        XCTAssertEqual(reloaded.targets.first(where: { $0.id == added.id })?.name, "My Updated Service")
        XCTAssertEqual(reloaded.targets.first(where: { $0.id == added.id })?.target, "https://health.example.com/ok")
        XCTAssertEqual(reloaded.targets.first(where: { $0.id == "netflix" })?.isEnabled, false)

        // Remove custom target
        reloaded.removeTarget(id: added.id)
        XCTAssertNil(reloaded.targets.first(where: { $0.id == added.id }))

        // Reset to defaults restores enabled flags and removes customizations
        reloaded.resetToDefaults()
        XCTAssertEqual(reloaded.targets, AppConnectivityDefaults.targets)
        XCTAssertEqual(reloaded.targets.first(where: { $0.id == "netflix" })?.isEnabled, true)
    }
}
