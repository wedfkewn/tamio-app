//
//  AppConnectivityScript.swift
//  TamioModule
//
//  Builds a single self-contained POSIX shell script that probes all enabled
//  targets in bounded parallel waves over one SSH execution, and parses its
//  structured tab-delimited output into honest status/latency readings.
//
//  Security & honesty invariants:
//  - Every target is re-validated before script generation; invalid targets
//    are rejected rather than interpolated.
//  - Every target argument is quoted with `ShellQuote.single`.
//  - Never uses `sudo` and never swallows probe stderr with `2>/dev/null`.
//  - Missing remote tools, SSH disconnects and empty/unparseable output stay
//    explicitly `.unknown` — never fabricated as 0 ms or reachable.
//

import Foundation

public struct AppConnectivityProbeOptions: Equatable, Sendable {
    public let connectTimeoutSeconds: Int
    public let maxTimeSeconds: Int
    public let maxConcurrency: Int
    /// Maximum overall SSH command execution budget in seconds.
    public let overallTimeoutSeconds: TimeInterval

    public static let `default` = AppConnectivityProbeOptions(
        connectTimeoutSeconds: 3,
        maxTimeSeconds: 5,
        maxConcurrency: 6,
        overallTimeoutSeconds: 25
    )

    public init(
        connectTimeoutSeconds: Int = 3,
        maxTimeSeconds: Int = 5,
        maxConcurrency: Int = 6,
        overallTimeoutSeconds: TimeInterval = 25
    ) {
        self.connectTimeoutSeconds = min(max(connectTimeoutSeconds, 1), 15)
        self.maxTimeSeconds = min(max(maxTimeSeconds, self.connectTimeoutSeconds), 20)
        self.maxConcurrency = min(max(maxConcurrency, 1), 12)
        self.overallTimeoutSeconds = min(max(overallTimeoutSeconds, 5), 60)
    }
}

public enum AppConnectivityScriptBuilder {
    public static let metaMarker = "@@TAMIO-APP-META@@"
    public static let probeMarker = "@@TAMIO-APP-PROBE@@"
    public static let doneMarker = "@@TAMIO-APP-DONE@@"

    /// Builds a single POSIX `sh` command that probes every validated enabled
    /// target in bounded waves. Returns `nil` when there are no valid targets.
    public static func buildCommand(
        targets: [AppConnectivityTarget],
        options: AppConnectivityProbeOptions = .default
    ) -> String? {
        let validTargets: [AppConnectivityTarget] = targets.compactMap { target in
            guard target.isEnabled else { return nil }
            if case let .success(sanitized) = AppConnectivityValidator.validate(target) {
                return sanitized
            }
            return nil
        }
        guard !validTargets.isEmpty else { return nil }

        let ct = options.connectTimeoutSeconds
        let mt = options.maxTimeSeconds
        let concurrency = options.maxConcurrency

        var lines: [String] = []
        lines.append("LC_ALL=C sh -s <<'__TAMIO_APP_CONN_EOF__'")
        lines.append("set -u")
        lines.append("_tab=$(printf '\\t')")
        lines.append("_tmp=$(mktemp -d \"${TMPDIR:-/tmp}/tamio-probe.XXXXXX\") || exit 99")
        lines.append("_pids=''")
        lines.append("cleanup() {")
        lines.append("  _rc=${1:-$?}")
        lines.append("  trap - EXIT HUP INT TERM PIPE")
        lines.append("  if [ -n \"${_pids:-}\" ]; then")
        lines.append("    for _p in $_pids; do")
        lines.append("      kill -TERM \"$_p\" 2>\"$_tmp/cleanup.err\" || :")
        lines.append("    done")
        lines.append("    sleep 1")
        lines.append("    for _p in $_pids; do")
        lines.append("      kill -KILL \"$_p\" 2>\"$_tmp/cleanup.err\" || :")
        lines.append("    done")
        lines.append("    wait $_pids 2>\"$_tmp/cleanup.err\" || :")
        lines.append("    _pids=''")
        lines.append("  fi")
        lines.append("  rm -rf \"$_tmp\"")
        lines.append("  exit \"$_rc\"")
        lines.append("}")
        lines.append("trap 'cleanup \"$?\"' EXIT")
        lines.append("trap 'cleanup 129' HUP")
        lines.append("trap 'cleanup 130' INT")
        lines.append("trap 'cleanup 141' PIPE")
        lines.append("trap 'cleanup 143' TERM")

        // Detect available tools without swallowing stderr via 2>/dev/null.
        lines.append("_have_curl=0; if command -v curl >/dev/null; then _have_curl=1; fi")
        lines.append("_tcp_tool='none'")
        lines.append("if command -v python3 >/dev/null; then _tcp_tool='python3'")
        lines.append("elif command -v timeout >/dev/null && command -v bash >/dev/null; then _tcp_tool='bash'")
        lines.append("elif command -v nc >/dev/null; then _tcp_tool='nc'")
        lines.append("elif [ \"$_have_curl\" -eq 1 ]; then _tcp_tool='curl'")
        lines.append("fi")
        lines.append("printf '%s\\t%s\\t%s\\n' '\(metaMarker)' \"$_have_curl\" \"$_tcp_tool\"")

        // Helper: sanitize first stderr line (strip CR/LF/TAB) so tab protocol stays intact.
        lines.append("read_err() {")
        lines.append("  if [ -s \"$1\" ]; then tr '\\r\\n\\t' '   ' < \"$1\" | cut -c1-180; fi")
        lines.append("}")

        // Helper: HTTPS HEAD probe with lightweight GET fallback on 405 / 501 / 000.
        lines.append("probe_http() {")
        lines.append("  _id=\"$1\"; _url=\"$2\"")
        lines.append("  if [ \"$_have_curl\" -ne 1 ]; then")
        lines.append("    printf '%s\\t%s\\thttps\\tNO_CURL\\t127\\t000\\t-\\t-\\t-\\t-\\t-\\tcurl not found\\n' '\(probeMarker)' \"$_id\"")
        lines.append("    return 0")
        lines.append("  fi")
        lines.append("  _fmt=\"%{http_code}${_tab}%{time_namelookup}${_tab}%{time_connect}${_tab}%{time_appconnect}${_tab}%{time_starttransfer}${_tab}%{time_total}\"")
        lines.append("  _ef=\"$_tmp/${_id}.err\"")
        lines.append("  _out=$(curl -I -L --max-redirs 3 --connect-timeout \(ct) --max-time \(mt) -o /dev/null -sS -w \"$_fmt\" -g --proto =http,https --proto-redir =http,https -- \"$_url\" 2>\"$_ef\")")
        lines.append("  _rc=$?")
        lines.append("  _method='HEAD'")
        lines.append("  _code=$(printf '%s' \"$_out\" | cut -f1)")
        lines.append("  if [ \"$_rc\" -eq 0 ] && { [ \"$_code\" = '405' ] || [ \"$_code\" = '501' ] || [ \"$_code\" = '000' ]; }; then")
        lines.append("    _out=$(curl -L --max-redirs 3 --max-filesize 262144 --connect-timeout \(ct) --max-time \(mt) -o /dev/null -sS -w \"$_fmt\" -g --proto =http,https --proto-redir =http,https -- \"$_url\" 2>\"$_ef\")")
        lines.append("    _rc=$?")
        lines.append("    _method='GET'")
        lines.append("  fi")
        lines.append("  _err=$(read_err \"$_ef\")")
        lines.append("  rm -f \"$_ef\"")
        lines.append("  if [ -z \"$_out\" ]; then _out=\"000${_tab}-${_tab}-${_tab}-${_tab}-${_tab}-\"; fi")
        lines.append("  printf '%s\\t%s\\thttps\\t%s\\t%s\\t%s\\t%s\\n' '\(probeMarker)' \"$_id\" \"$_method\" \"$_rc\" \"$_out\" \"$_err\"")
        lines.append("}")

        // Helper: pure TCP connect probe (python3 -> bash /dev/tcp -> nc -> curl telnet fallback).
        lines.append("probe_tcp() {")
        lines.append("  _id=\"$1\"; _host=\"$2\"; _port=\"$3\"; _curl_host=\"$4\"")
        lines.append("  _ef=\"$_tmp/${_id}.err\"")
        lines.append("  if [ \"$_tcp_tool\" = 'python3' ]; then")
        lines.append("    _out=$(python3 -c '")
        lines.append("import socket, sys, time")
        lines.append("h, p, t = sys.argv[1], int(sys.argv[2]), float(sys.argv[3])")
        lines.append("t0 = time.monotonic()")
        lines.append("deadline = t0 + t")
        lines.append("try:")
        lines.append("    infos = socket.getaddrinfo(h, p, 0, socket.SOCK_STREAM)")
        lines.append("except socket.gaierror as e:")
        lines.append("    sys.stderr.write(str(e)); sys.exit(6)")
        lines.append("t1 = time.monotonic()")
        lines.append("dns_dt = t1 - t0")
        lines.append("last_err = None")
        lines.append("for fam, stype, proto, _, sa in infos:")
        lines.append("    remaining = deadline - time.monotonic()")
        lines.append("    if remaining <= 0:")
        lines.append("        if last_err is None:")
        lines.append("            last_err = TimeoutError(\"timed out\")")
        lines.append("        break")
        lines.append("    s = socket.socket(fam, stype, proto)")
        lines.append("    s.settimeout(remaining)")
        lines.append("    c0 = time.monotonic()")
        lines.append("    try:")
        lines.append("        s.connect(sa)")
        lines.append("        c1 = time.monotonic()")
        lines.append("        s.close()")
        lines.append("        tcp_dt = c1 - c0")
        lines.append("        print(f\"000\\t{dns_dt:.6f}\\t{dns_dt + tcp_dt:.6f}\\t-\\t-\\t{c1 - t0:.6f}\")")
        lines.append("        sys.exit(0)")
        lines.append("    except Exception as e:")
        lines.append("        last_err = e")
        lines.append("        s.close()")
        lines.append("if isinstance(last_err, (TimeoutError, socket.timeout)):")
        lines.append("    sys.stderr.write(str(last_err)); sys.exit(28)")
        lines.append("if isinstance(last_err, ConnectionRefusedError):")
        lines.append("    sys.stderr.write(str(last_err)); sys.exit(7)")
        lines.append("sys.stderr.write(str(last_err or \"connect failed\")); sys.exit(56)")
        lines.append("' \"$_host\" \"$_port\" \"\(ct)\" 2>\"$_ef\")")
        lines.append("    _rc=$?")
        lines.append("    _err=$(read_err \"$_ef\"); rm -f \"$_ef\"")
        lines.append("    if [ -z \"$_out\" ]; then _out=\"000${_tab}-${_tab}-${_tab}-${_tab}-${_tab}-\"; fi")
        lines.append("    printf '%s\\t%s\\ttcp\\tTCP\\t%s\\t%s\\t%s\\n' '\(probeMarker)' \"$_id\" \"$_rc\" \"$_out\" \"$_err\"")
        lines.append("  elif [ \"$_tcp_tool\" = 'bash' ]; then")
        lines.append("    _s0=$(date +%s%3N); case \"$_s0\" in *[!0-9]*|'') _ms=0; _s0=$(date +%s) ;; *) _ms=1 ;; esac")
        lines.append("    timeout \(ct) bash -c 'exec 3<>\"/dev/tcp/$1/$2\" && exec 3>&-' _ \"$_host\" \"$_port\" 2>\"$_ef\"")
        lines.append("    _rc=$?")
        lines.append("    if [ \"$_ms\" -eq 1 ]; then _s1=$(date +%s%3N); _d=$((_s1 - _s0)); if [ \"$_d\" -gt 0 ]; then _dt=$(printf '%d.%03d' \"$((_d / 1000))\" \"$((_d % 1000))\"); else _dt='-'; fi; else _s1=$(date +%s); _d=$((_s1 - _s0)); if [ \"$_d\" -gt 0 ]; then _dt=\"${_d}.000\"; else _dt='-'; fi; fi")
        lines.append("    _err=$(read_err \"$_ef\"); rm -f \"$_ef\"")
        lines.append("    if [ \"$_rc\" -eq 0 ]; then _out=\"000${_tab}-${_tab}${_dt}${_tab}-${_tab}-${_tab}${_dt}\"; else _out=\"000${_tab}-${_tab}-${_tab}-${_tab}-${_tab}-\"; fi")
        lines.append("    printf '%s\\t%s\\ttcp\\tTCP\\t%s\\t%s\\t%s\\n' '\(probeMarker)' \"$_id\" \"$_rc\" \"$_out\" \"$_err\"")
        lines.append("  elif [ \"$_tcp_tool\" = 'nc' ]; then")
        lines.append("    _s0=$(date +%s%3N); case \"$_s0\" in *[!0-9]*|'') _ms=0; _s0=$(date +%s) ;; *) _ms=1 ;; esac")
        lines.append("    nc -z -w \(ct) \"$_host\" \"$_port\" 2>\"$_ef\"")
        lines.append("    _rc=$?")
        lines.append("    if [ \"$_ms\" -eq 1 ]; then _s1=$(date +%s%3N); _d=$((_s1 - _s0)); if [ \"$_d\" -gt 0 ]; then _dt=$(printf '%d.%03d' \"$((_d / 1000))\" \"$((_d % 1000))\"); else _dt='-'; fi; else _s1=$(date +%s); _d=$((_s1 - _s0)); if [ \"$_d\" -gt 0 ]; then _dt=\"${_d}.000\"; else _dt='-'; fi; fi")
        lines.append("    _err=$(read_err \"$_ef\"); rm -f \"$_ef\"")
        lines.append("    if [ \"$_rc\" -eq 0 ]; then _out=\"000${_tab}-${_tab}${_dt}${_tab}-${_tab}-${_tab}${_dt}\"; else _out=\"000${_tab}-${_tab}-${_tab}-${_tab}-${_tab}-\"; fi")
        lines.append("    printf '%s\\t%s\\ttcp\\tTCP\\t%s\\t%s\\t%s\\n' '\(probeMarker)' \"$_id\" \"$_rc\" \"$_out\" \"$_err\"")
        lines.append("  elif [ \"$_tcp_tool\" = 'curl' ]; then")
        lines.append("    _fmt=\"%{http_code}${_tab}%{time_namelookup}${_tab}%{time_connect}${_tab}-${_tab}-${_tab}%{time_total}\"")
        lines.append("    _out=$(curl -g --connect-timeout \(ct) --max-time \(min(ct + 1, mt)) -o /dev/null -sS -w \"$_fmt\" -- \"telnet://${_curl_host}:${_port}\" </dev/null 2>\"$_ef\")")
        lines.append("    _rc=$?")
        lines.append("    _err=$(read_err \"$_ef\"); rm -f \"$_ef\"")
        lines.append("    if [ -z \"$_out\" ]; then _out=\"000${_tab}-${_tab}-${_tab}-${_tab}-${_tab}-\"; fi")
        lines.append("    printf '%s\\t%s\\ttcp\\tTCP_CURL\\t%s\\t%s\\t%s\\n' '\(probeMarker)' \"$_id\" \"$_rc\" \"$_out\" \"$_err\"")
        lines.append("  else")
        lines.append("    printf '%s\\t%s\\ttcp\\tNO_TOOL\\t127\\t000\\t-\\t-\\t-\\t-\\t-\\tno tcp probe tool found\\n' '\(probeMarker)' \"$_id\"")
        lines.append("  fi")
        lines.append("}")

        // Emit wave-throttled background jobs for every validated target.
        var inWave = 0
        for target in validTargets {
            let quotedID = ShellQuote.single(target.id)
            switch target.kind {
            case .https:
                let quotedURL = ShellQuote.single(target.target)
                lines.append("probe_http \(quotedID) \(quotedURL) &")
            case .tcp:
                guard case let .success(tcp) = AppConnectivityValidator.validateTCPTarget(target.target) else {
                    continue
                }
                let quotedHost = ShellQuote.single(tcp.host)
                let quotedPort = ShellQuote.single(String(tcp.port))
                let curlHost = tcp.isIPv6 ? "[\(tcp.host)]" : tcp.host
                let quotedCurlHost = ShellQuote.single(curlHost)
                lines.append("probe_tcp \(quotedID) \(quotedHost) \(quotedPort) \(quotedCurlHost) &")
            }
            lines.append("_pids=\"$_pids $!\"")
            inWave += 1
            if inWave >= concurrency {
                lines.append("wait $_pids")
                lines.append("_pids=''")
                inWave = 0
            }
        }
        if inWave > 0 {
            lines.append("wait $_pids")
            lines.append("_pids=''")
        }

        lines.append("printf '%s\\n' '\(doneMarker)'")
        lines.append("__TAMIO_APP_CONN_EOF__")
        return lines.joined(separator: "\n")
    }
}

public enum AppConnectivityParser {
    /// Parses the remote script's stdout into an `AppConnectivityReport`.
    /// Preserves requested target order; any requested target missing from
    /// output is recorded explicitly as `.unknown` rather than fabricated.
    public static func parse(
        output: String,
        targets: [AppConnectivityTarget],
        machineID: UUID,
        machineName: String,
        measuredAt: Date = Date()
    ) -> AppConnectivityReport {
        let enabledTargets = uniqueEnabledTargets(targets)
        let targetByID = Dictionary(
            enabledTargets.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var hasCurl: Bool?
        var tcpTool: String?
        var sawMeta = false
        var parsedSamples: [String: AppConnectivitySample] = [:]

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            if line.isEmpty { continue }

            if line.hasPrefix(AppConnectivityScriptBuilder.metaMarker + "\t") {
                let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                if fields.count >= 3 {
                    sawMeta = true
                    hasCurl = (fields[1] == "1")
                    tcpTool = fields[2]
                }
                continue
            }

            guard line.hasPrefix(AppConnectivityScriptBuilder.probeMarker + "\t") else {
                continue
            }

            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            // Expected 12 fields:
            // [0]marker [1]id [2]kind [3]method [4]exitCode [5]httpCode
            // [6]namelookup [7]connect [8]appconnect [9]starttransfer [10]total [11]errorDetail
            guard fields.count >= 11 else { continue }
            let targetID = fields[1]
            guard let target = targetByID[targetID] else { continue }
            guard let exitCode = Int(fields[4]) else { continue }

            let method = fields[3]
            let httpCodeRaw = Int(fields[5]) ?? 0
            let nameLookupSec = parsePositiveSeconds(fields[6])
            let connectSec = parsePositiveSeconds(fields[7])
            let appConnectSec = parsePositiveSeconds(fields[8])
            let startTransferSec = parsePositiveSeconds(fields[9])
            let totalSec = parsePositiveSeconds(fields[10])
            let rawErrorDetail = fields.count >= 12 ? fields[11].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let errorDetail: String? = rawErrorDetail.isEmpty ? nil : rawErrorDetail

            let sample = classifySample(
                target: target,
                method: method,
                exitCode: exitCode,
                httpCodeRaw: httpCodeRaw,
                nameLookupSec: nameLookupSec,
                connectSec: connectSec,
                appConnectSec: appConnectSec,
                startTransferSec: startTransferSec,
                totalSec: totalSec,
                errorDetail: errorDetail,
                measuredAt: measuredAt
            )
            parsedSamples[targetID] = sample
        }

        let trimmedOutput = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if !sawMeta && parsedSamples.isEmpty {
            let unknownSamples = enabledTargets.map { target in
                AppConnectivitySample(
                    targetID: target.id,
                    targetName: target.name,
                    kind: target.kind,
                    category: target.category,
                    endpoint: target.target,
                    status: .unknown,
                    failureKind: nil,
                    errorDetail: trimmedOutput.isEmpty ? nil : String(trimmedOutput.prefix(180)),
                    measuredAt: measuredAt
                )
            }
            return AppConnectivityReport(
                machineID: machineID,
                machineName: machineName,
                measuredAt: measuredAt,
                samples: unknownSamples,
                remoteToolStatus: .emptyResponse,
                hasCurl: nil,
                tcpTool: nil,
                rawError: trimmedOutput.isEmpty ? nil : String(trimmedOutput.prefix(240))
            )
        }

        let orderedSamples: [AppConnectivitySample] = enabledTargets.map { target in
            if let sample = parsedSamples[target.id] {
                return sample
            }
            return AppConnectivitySample(
                targetID: target.id,
                targetName: target.name,
                kind: target.kind,
                category: target.category,
                endpoint: target.target,
                status: .unknown,
                failureKind: nil,
                errorDetail: "No probe output returned",
                measuredAt: measuredAt
            )
        }

        let toolStatus: AppConnectivityRemoteToolStatus
        if hasCurl == false && (tcpTool == nil || tcpTool == "none") {
            toolStatus = .noProbeTool
        } else if hasCurl == false {
            toolStatus = .curlMissing
        } else {
            toolStatus = .available
        }

        return AppConnectivityReport(
            machineID: machineID,
            machineName: machineName,
            measuredAt: measuredAt,
            samples: orderedSamples,
            remoteToolStatus: toolStatus,
            hasCurl: hasCurl,
            tcpTool: tcpTool,
            rawError: nil
        )
    }

    /// Builds an honest report when the SSH session is disconnected or unavailable.
    public static func unavailableReport(
        targets: [AppConnectivityTarget],
        machineID: UUID,
        machineName: String,
        reason: String? = nil,
        measuredAt: Date = Date()
    ) -> AppConnectivityReport {
        let enabledTargets = uniqueEnabledTargets(targets)
        let samples = enabledTargets.map { target in
            AppConnectivitySample(
                targetID: target.id,
                targetName: target.name,
                kind: target.kind,
                category: target.category,
                endpoint: target.target,
                status: .unknown,
                failureKind: .disconnected,
                errorDetail: reason,
                measuredAt: measuredAt
            )
        }
        return AppConnectivityReport(
            machineID: machineID,
            machineName: machineName,
            measuredAt: measuredAt,
            samples: samples,
            remoteToolStatus: .sshUnavailable,
            hasCurl: nil,
            tcpTool: nil,
            rawError: reason
        )
    }

    private static func classifySample(
        target: AppConnectivityTarget,
        method: String,
        exitCode: Int,
        httpCodeRaw: Int,
        nameLookupSec: Double?,
        connectSec: Double?,
        appConnectSec: Double?,
        startTransferSec: Double?,
        totalSec: Double?,
        errorDetail: String?,
        measuredAt: Date
    ) -> AppConnectivitySample {
        // Explicit missing remote probe tool
        if method == "NO_CURL" || method == "NO_TOOL" || exitCode == 127 {
            return AppConnectivitySample(
                targetID: target.id,
                targetName: target.name,
                kind: target.kind,
                category: target.category,
                endpoint: target.target,
                status: .unknown,
                failureKind: .toolMissing,
                errorDetail: errorDetail ?? (target.kind == .https ? "curl not found" : "no TCP probe tool found"),
                exitCode: exitCode,
                usedMethod: method,
                measuredAt: measuredAt
            )
        }

        let dnsMs = nameLookupSec.map { $0 * 1000 }
        let tcpMs: Double? = {
            guard let connectSec else { return nil }
            if let nameLookupSec, connectSec >= nameLookupSec {
                return max(0, (connectSec - nameLookupSec) * 1000)
            }
            return connectSec * 1000
        }()
        let tlsMs: Double? = {
            guard let appConnectSec, let connectSec, appConnectSec >= connectSec else { return nil }
            return max(0, (appConnectSec - connectSec) * 1000)
        }()
        let ttfbMs = startTransferSec.map { $0 * 1000 }
        let totalMs = totalSec.map { $0 * 1000 }

        switch target.kind {
        case .https:
            let httpStatus: Int? = (100 ... 599).contains(httpCodeRaw) ? httpCodeRaw : nil
            // Exit 63 (CURLE_FILESIZE_EXCEEDED) on lightweight GET fallback still
            // received a complete HTTP status header from the server.
            let gotValidHTTP = (exitCode == 0 || exitCode == 63) && httpStatus != nil
            if gotValidHTTP, let code = httpStatus {
                let status: AppConnectivityStatus = target.isReachableHTTPStatus(code) ? .reachable : .restricted
                return AppConnectivitySample(
                    targetID: target.id,
                    targetName: target.name,
                    kind: .https,
                    category: target.category,
                    endpoint: target.target,
                    status: status,
                    httpStatusCode: code,
                    dnsMs: dnsMs,
                    tcpMs: tcpMs,
                    tlsMs: tlsMs,
                    ttfbMs: ttfbMs,
                    totalMs: totalMs,
                    failureKind: nil,
                    errorDetail: status == .restricted ? errorDetail : nil,
                    exitCode: exitCode,
                    usedMethod: method,
                    measuredAt: measuredAt
                )
            }

            let failure = classifyCurlFailure(exitCode: exitCode, errorDetail: errorDetail)
            return AppConnectivitySample(
                targetID: target.id,
                targetName: target.name,
                kind: .https,
                category: target.category,
                endpoint: target.target,
                status: failure == .toolMissing ? .unknown : .failed,
                httpStatusCode: httpStatus,
                dnsMs: dnsMs,
                tcpMs: tcpMs,
                tlsMs: tlsMs,
                ttfbMs: ttfbMs,
                totalMs: totalMs,
                failureKind: failure,
                errorDetail: errorDetail,
                exitCode: exitCode,
                usedMethod: method,
                measuredAt: measuredAt
            )

        case .tcp:
            // When falling back to `curl telnet://`, curl times out (rc=28) waiting
            // on telnet session EOF even after the TCP handshake succeeded.
            let curlTelnetConnected = (method == "TCP_CURL" && exitCode == 28 && connectSec != nil)
            if exitCode == 0 || curlTelnetConnected {
                return AppConnectivitySample(
                    targetID: target.id,
                    targetName: target.name,
                    kind: .tcp,
                    category: target.category,
                    endpoint: target.target,
                    status: .reachable,
                    httpStatusCode: nil,
                    dnsMs: dnsMs,
                    tcpMs: tcpMs,
                    tlsMs: nil,
                    ttfbMs: nil,
                    totalMs: curlTelnetConnected ? tcpMs : totalMs,
                    failureKind: nil,
                    errorDetail: nil,
                    exitCode: 0,
                    usedMethod: "TCP",
                    measuredAt: measuredAt
                )
            }

            let failure = classifyTCPFailure(exitCode: exitCode, errorDetail: errorDetail)
            return AppConnectivitySample(
                targetID: target.id,
                targetName: target.name,
                kind: .tcp,
                category: target.category,
                endpoint: target.target,
                status: failure == .toolMissing ? .unknown : .failed,
                httpStatusCode: nil,
                dnsMs: dnsMs,
                tcpMs: nil,
                tlsMs: nil,
                ttfbMs: nil,
                totalMs: nil,
                failureKind: failure,
                errorDetail: errorDetail,
                exitCode: exitCode,
                usedMethod: "TCP",
                measuredAt: measuredAt
            )
        }
    }

    private static func classifyCurlFailure(exitCode: Int, errorDetail: String?) -> AppConnectivityFailureKind {
        switch exitCode {
        case 5, 6:
            return .dns
        case 7:
            return .refused
        case 28, 124:
            return .timeout
        case 35, 51, 53, 54, 58, 59, 60, 66, 77, 80, 83, 90, 91:
            return .tls
        case 127:
            return .toolMissing
        default:
            return classifyFromErrorDetail(errorDetail) ?? .networkError
        }
    }

    private static func classifyTCPFailure(exitCode: Int, errorDetail: String?) -> AppConnectivityFailureKind {
        switch exitCode {
        case 6:
            return .dns
        case 7:
            return .refused
        case 28, 124:
            return .timeout
        case 127:
            return .toolMissing
        default:
            return classifyFromErrorDetail(errorDetail) ?? .networkError
        }
    }

    private static func classifyFromErrorDetail(_ detail: String?) -> AppConnectivityFailureKind? {
        guard let lower = detail?.lowercased(), !lower.isEmpty else { return nil }
        if lower.contains("name or service not known")
            || lower.contains("temporary failure in name resolution")
            || lower.contains("nodename nor servname")
            || lower.contains("could not resolve")
            || lower.contains("gaierror")
        {
            return .dns
        }
        if lower.contains("connection refused") || lower.contains("refused") {
            return .refused
        }
        if lower.contains("timed out") || lower.contains("timeout") {
            return .timeout
        }
        if lower.contains("ssl") || lower.contains("tls") || lower.contains("certificate") || lower.contains("handshake") {
            return .tls
        }
        return nil
    }

    private static func uniqueEnabledTargets(_ targets: [AppConnectivityTarget]) -> [AppConnectivityTarget] {
        var seen = Set<String>()
        var result: [AppConnectivityTarget] = []
        for target in targets where target.isEnabled {
            if seen.insert(target.id).inserted {
                result.append(target)
            }
        }
        return result
    }

    /// Parses a curl/python timing field in seconds; returns nil for `-`, empty,
    /// non-finite, or `<= 0` so unmeasured stages stay nil instead of fake `0 ms`.
    private static func parsePositiveSeconds(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "-" else { return nil }
        guard let value = Double(trimmed), value.isFinite, value > 0 else { return nil }
        return value
    }
}
