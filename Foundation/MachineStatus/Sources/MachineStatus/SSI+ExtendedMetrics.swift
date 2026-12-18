//
//  SSI+ExtendedMetrics.swift
//  MachineStatus
//
//  The slow-moving readings a Linux host prints outside the one-second
//  /proc sample: CPU temperature and frequency, GPU temperature from DRM
//  sysfs, who is logged in, and the hardware it runs on. Every value is
//  optional: a server that does not answer stays "unknown", never zero.
//

import Foundation
import NSRemoteShell

public extension ServerStatus {
    /// One temperature sensor read from Linux sysfs.
    struct TemperatureSensor: Codable, Equatable, Sendable, Identifiable {
        public let id: String
        public let name: String
        public let celsius: Double
        public init(id: String, name: String, celsius: Double) {
            self.id = id
            self.name = name
            self.celsius = celsius
        }
    }

    /// One entry of `who`.
    struct OnlineUser: Codable, Equatable, Sendable, Identifiable {
        public let id: String
        public let name: String
        public let terminal: String
        public let host: String?
        public let since: String
        public init(id: String, name: String, terminal: String, host: String?, since: String) {
            self.id = id
            self.name = name
            self.terminal = terminal
            self.host = host
            self.since = since
        }
    }

    /// CPU model, kernel, architecture and DMI identifiers.
    struct HardwareInfo: Codable, Equatable, Sendable {
        public let cpuModel: String?
        public let kernelRelease: String?
        public let architecture: String?
        public let vendor: String?
        public let product: String?
        public let board: String?
        public init(cpuModel: String? = nil, kernelRelease: String? = nil, architecture: String? = nil,
                    vendor: String? = nil, product: String? = nil, board: String? = nil) {
            self.cpuModel = cpuModel
            self.kernelRelease = kernelRelease
            self.architecture = architecture
            self.vendor = vendor
            self.product = product
            self.board = board
        }
    }

    /// The low-frequency readings. nil on `ServerStatus.extended` means the
    /// server has not answered the extended probe yet (unknown); an empty
    /// sensor list means it answered and has none.
    struct ExtendedMetrics: Codable, Equatable, Sendable {
        public var sensors: [TemperatureSensor]
        public var cpuTemperatureCelsius: Double?
        public var cpuFrequencyMHz: Double?
        public var cpuFrequencyMaxMHz: Double?
        public var gpuTemperatureCelsius: Double?
        public var onlineUsers: [OnlineUser]
        public var hardware: HardwareInfo?

        public init(sensors: [TemperatureSensor] = [], cpuTemperatureCelsius: Double? = nil,
                    cpuFrequencyMHz: Double? = nil, cpuFrequencyMaxMHz: Double? = nil,
                    gpuTemperatureCelsius: Double? = nil, onlineUsers: [OnlineUser] = [],
                    hardware: HardwareInfo? = nil) {
            self.sensors = sensors
            self.cpuTemperatureCelsius = cpuTemperatureCelsius
            self.cpuFrequencyMHz = cpuFrequencyMHz
            self.cpuFrequencyMaxMHz = cpuFrequencyMaxMHz
            self.gpuTemperatureCelsius = gpuTemperatureCelsius
            self.onlineUsers = onlineUsers
            self.hardware = hardware
        }
    }

    /// One disk's SMART overall-health answer.
    struct SmartDisk: Codable, Equatable, Sendable, Identifiable {
        public var id: String { device }
        public let device: String
        public let healthy: Bool
        public let detail: String?
        public init(device: String, healthy: Bool, detail: String? = nil) {
            self.device = device
            self.healthy = healthy
            self.detail = detail
        }
    }

    /// SMART is its own slow probe: `smartctl` may spin up a sleeping disk,
    /// so it is run far less often than the other readings.
    enum SmartHealth: Codable, Equatable, Sendable {
        /// The probe produced no usable answer.
        case unknown
        /// `smartctl` is not installed on the server.
        case missing
        /// `smartctl` exists but the current user cannot read the disks.
        case noPermission
        /// The server answered: one entry per disk that reported health.
        case answered([SmartDisk])
    }
}

/// Parsers for the extended (slow) monitor probe. Every function takes the
/// raw text of one section and never invents a value it did not read.
public enum ExtendedMetricsParser {
    // MARK: - Temperature

    /// Parses the thermal-zone section: `thermal<TAB>thermal_zone0<TAB>x86_pkg_temp<TAB>53000`
    /// (millidegrees Celsius). Lines with a missing or absurd value are skipped.
    public static func parseThermalZones(_ text: String) -> [ServerStatus.TemperatureSensor] {
        parseTemperatureLines(text, source: "thermal")
    }

    /// Parses the hwmon section: `hwmon<TAB>coretemp<TAB>temp1_input<TAB>45000`.
    public static func parseHwmon(_ text: String) -> [ServerStatus.TemperatureSensor] {
        parseTemperatureLines(text, source: "hwmon")
    }

    private static func parseTemperatureLines(_ text: String, source: String) -> [ServerStatus.TemperatureSensor] {
        var seen = Set<String>()
        var result: [ServerStatus.TemperatureSensor] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let fields = raw.split(separator: "\t", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count >= 4, fields[0] == source else { continue }
            let chip = fields[1]
            var label = fields[2]
            if source == "hwmon" { label = label.replacingOccurrences(of: "_input", with: "") }
            guard let milli = Double(fields[3]) else { continue }
            let celsius = milli / 1000
            // Reject a sensor the kernel reports as 0 or as a wild placeholder.
            guard celsius.isFinite, celsius > -40, celsius < 200 else { continue }
            var name: String
            if source == "thermal" {
                name = label.isEmpty ? chip : label
            } else {
                name = label.isEmpty ? chip : "\(chip) \(label)"
            }
            let id = source == "thermal" ? "thermal:\(chip)" : "hwmon:\(chip):\(label)"
            guard seen.insert(id).inserted else { continue }
            result.append(ServerStatus.TemperatureSensor(id: id, name: name, celsius: celsius))
        }
        return result
    }

    /// Picks the sensor that most likely reports the CPU package temperature:
    /// x86 `coretemp`/`k10temp`/`x86_pkg_temp`, ARM `cpu_thermal`/`soc_thermal`.
    public static func primaryCPUTemperature(from sensors: [ServerStatus.TemperatureSensor]) -> Double? {
        let keywords = ["x86_pkg_temp", "coretemp", "k10temp", "cpu_thermal", "soc_thermal", "cpu", "package"]
        func rank(_ name: String) -> Int? {
            let lowered = name.lowercased()
            for (index, keyword) in keywords.enumerated() where lowered.contains(keyword) { return index }
            return nil
        }
        return sensors
            .compactMap { sensor -> (Int, Double)? in
                guard let index = rank(sensor.name) else { return nil }
                return (index, sensor.celsius)
            }
            .min(by: { $0.0 < $1.0 })?.1
    }

    // MARK: - Frequency

    /// Parses the cpufreq section: one `cur <kHz>` line per online CPU and an
    /// optional `max <kHz>` line. Falls back to the `cpu MHz` lines of
    /// /proc/cpuinfo when cpufreq is not present (VMs, containers).
    public static func parseCPUFrequency(cpufreq: String, cpuinfo: String) -> (currentMHz: Double?, maxMHz: Double?) {
        var currents: [Double] = []
        var maxKHz: Double?
        for raw in cpufreq.split(whereSeparator: \.isNewline) {
            let parts = raw.split(whereSeparator: \.isWhitespace)
            guard parts.count >= 2, let value = Double(parts[1]) else { continue }
            if parts[0] == "cur", value > 0 { currents.append(value / 1000) }
            if parts[0] == "max", value > 0 { maxKHz = value / 1000 }
        }
        if !currents.isEmpty {
            let average = currents.reduce(0, +) / Double(currents.count)
            return (average, maxKHz)
        }
        // /proc/cpuinfo: "cpu MHz		: 2399.998"
        var mhz: [Double] = []
        for line in cpuinfo.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "cpu mhz" else { continue }
            if let value = Double(parts[1].trimmingCharacters(in: .whitespaces)), value > 0 { mhz.append(value) }
        }
        guard !mhz.isEmpty else { return (nil, maxKHz) }
        return (mhz.reduce(0, +) / Double(mhz.count), maxKHz)
    }

    // MARK: - Online users

    /// Parses `who` output:
    /// `alice    pts/0        2026-12-18 09:30 (10.0.0.5)`
    public static func parseWho(_ text: String) -> [ServerStatus.OnlineUser] {
        var users: [ServerStatus.OnlineUser] = []
        var seen = Set<String>()
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let parts = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard parts.count >= 3 else { continue }
            let name = parts[0]
            let terminal = parts[1]
            var rest = Array(parts[2...])
            var host: String?
            if let last = rest.last, last.hasPrefix("("), last.hasSuffix(")") {
                host = String(last.dropFirst().dropLast())
                rest.removeLast()
            }
            let since = rest.joined(separator: " ")
            guard !name.isEmpty, !terminal.isEmpty else { continue }
            let id = "\(name)|\(terminal)|\(since)"
            guard seen.insert(id).inserted else { continue }
            users.append(ServerStatus.OnlineUser(id: id, name: name, terminal: terminal, host: host, since: since))
        }
        return users
    }

    // MARK: - Hardware

    /// Parses `uname -rm`: "6.8.0-45-generic x86_64" → (release, machine).
    public static func parseUname(_ text: String) -> (release: String?, machine: String?) {
        let parts = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !parts.isEmpty else { return (nil, nil) }
        if parts.count == 1 { return (parts[0], nil) }
        return (parts.dropLast().joined(separator: " "), parts.last)
    }

    /// First `model name` / `Hardware` / `Processor` line of /proc/cpuinfo.
    /// The lowercase per-core `processor : 0` line is a core number, not a
    /// model; only the ARM-style capitalised `Processor` key is a model.
    public static func parseCPUModel(_ text: String) -> String? {
        for raw in text.split(whereSeparator: \.isNewline) {
            let parts = raw.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            let rawKey = parts[0].trimmingCharacters(in: .whitespaces)
            let key = rawKey.lowercased()
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            if (key == "model name" || key == "hardware" || rawKey == "Processor"), !value.isEmpty { return value }
        }
        return nil
    }

    /// Parses the DMI section: one `key<TAB>value` line per identifier.
    public static func parseDMI(_ text: String) -> (vendor: String?, product: String?, board: String?) {
        var vendor: String?
        var product: String?
        var board: String?
        for raw in text.split(whereSeparator: \.isNewline) {
            let parts = raw.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, !parts[1].isEmpty else { continue }
            switch parts[0] {
            case "sys_vendor": vendor = parts[1]
            case "product_name": product = parts[1]
            case "board_name": board = parts[1]
            default: break
            }
        }
        return (vendor, product, board)
    }

    // MARK: - GPU temperature (DRM sysfs)

    /// Parses the gputemp section: `<path><TAB><millidegrees>` lines.
    public static func parseDRMTemperatures(_ text: String) -> Double? {
        var values: [Double] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let parts = raw.split(separator: "\t", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 2, let milli = Double(parts[1]) else { continue }
            let celsius = milli / 1000
            if celsius.isFinite, celsius > -40, celsius < 200 { values.append(celsius) }
        }
        guard !values.isEmpty else { return nil }
        return values.max()
    }

    // MARK: - SMART

    /// Parses the SMART probe. The shell prints `smart-missing` when
    /// `smartctl` is absent, otherwise one line per disk:
    /// `smart<TAB>/dev/sda<TAB>passed<TAB>detail`.
    public static func parseSmartHealth(_ text: String) -> ServerStatus.SmartHealth {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if lines.contains("smart-missing") { return .missing }
        var disks: [ServerStatus.SmartDisk] = []
        var denied = 0
        var other = 0
        for line in lines {
            let parts = line.split(separator: "\t", maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 3, parts[0] == "smart" else { continue }
            let device = parts[1]
            let state = parts[2]
            let detail = parts.count >= 4 && !parts[3].isEmpty ? parts[3] : nil
            switch state {
            case "passed": disks.append(.init(device: device, healthy: true, detail: detail))
            case "failed": disks.append(.init(device: device, healthy: false, detail: detail))
            case "noPermission": denied += 1
            default: other += 1
            }
        }
        if !disks.isEmpty { return .answered(disks) }
        if denied > 0, other == 0 { return .noPermission }
        return .unknown
    }

    /// Builds the extended reading out of the probe's sections.
    public static func assemble(_ sections: [String: String]) -> ServerStatus.ExtendedMetrics {
        let thermal = parseThermalZones(sections["thermal"] ?? "")
        let hwmon = parseHwmon(sections["hwmon"] ?? "")
        let sensors = thermal + hwmon
        let frequency = parseCPUFrequency(cpufreq: sections["cpufreq"] ?? "", cpuinfo: sections["cpuinfo"] ?? "")
        let uname = parseUname(sections["uname"] ?? "")
        let dmi = parseDMI(sections["dmi"] ?? "")
        let hardware = ServerStatus.HardwareInfo(
            cpuModel: parseCPUModel(sections["cpuinfo"] ?? ""),
            kernelRelease: uname.release,
            architecture: uname.machine,
            vendor: dmi.vendor,
            product: dmi.product,
            board: dmi.board
        )
        let hasHardware = hardware.cpuModel != nil || hardware.kernelRelease != nil || hardware.architecture != nil
            || hardware.vendor != nil || hardware.product != nil || hardware.board != nil
        return ServerStatus.ExtendedMetrics(
            sensors: sensors,
            cpuTemperatureCelsius: primaryCPUTemperature(from: sensors),
            cpuFrequencyMHz: frequency.currentMHz,
            cpuFrequencyMaxMHz: frequency.maxMHz,
            gpuTemperatureCelsius: parseDRMTemperatures(sections["gputemp"] ?? ""),
            onlineUsers: parseWho(sections["who"] ?? ""),
            hardware: hasHardware ? hardware : nil
        )
    }
}

// MARK: - Probe scripts

public extension ServerStatus {
    /// One merged command for the fast part of the slow readings (thermal
    /// zones, hwmon, cpufreq, who, uname, DMI, DRM GPU temperatures). Uses
    /// the same section markers as `monitorScript`.
    static let extendedScript = """
    echo '<<<TAMIO-SECTION:uname>>>'
    /usr/bin/uname -rm 2>/dev/null || uname -rm 2>/dev/null
    echo '<<<TAMIO-SECTION:cpuinfo>>>'
    if [ -r /proc/cpuinfo ]; then grep -m1 -E '^(model name|Hardware|Processor)[[:space:]]*:' /proc/cpuinfo 2>/dev/null; fi
    echo '<<<TAMIO-SECTION:dmi>>>'
    for f in sys_vendor product_name board_name; do v=$(/bin/cat "/sys/class/dmi/id/$f" 2>/dev/null); printf '%s\t%s\n' "$f" "$v"; done
    echo '<<<TAMIO-SECTION:thermal>>>'
    for z in /sys/class/thermal/thermal_zone*; do [ -r "$z/temp" ] || continue; printf 'thermal\t%s\t%s\t%s\n' "${z##*/}" "$(cat "$z/type" 2>/dev/null)" "$(cat "$z/temp" 2>/dev/null)"; done
    echo '<<<TAMIO-SECTION:hwmon>>>'
    for h in /sys/class/hwmon/hwmon*; do [ -d "$h" ] || continue; n=$(cat "$h/name" 2>/dev/null); for f in "$h"/temp*_input; do [ -r "$f" ] || continue; printf 'hwmon\t%s\t%s\t%s\n' "$n" "${f##*/}" "$(cat "$f" 2>/dev/null)"; done; done
    echo '<<<TAMIO-SECTION:cpufreq>>>'
    for f in /sys/devices/system/cpu/cpu*/cpufreq/scaling_cur_freq; do [ -r "$f" ] && printf 'cur %s\n' "$(cat "$f" 2>/dev/null)"; done
    for f in /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq; do [ -r "$f" ] && printf 'max %s\n' "$(cat "$f" 2>/dev/null)"; done
    echo '<<<TAMIO-SECTION:who>>>'
    who 2>/dev/null || true
    echo '<<<TAMIO-SECTION:gputemp>>>'
    for f in /sys/class/drm/card*/device/hwmon/hwmon*/temp1_input; do [ -r "$f" ] && printf '%s\t%s\n' "$f" "$(cat "$f" 2>/dev/null)"; done
    """

    /// The SMART probe. `smartctl` can spin a sleeping disk up, so the
    /// session runs this far less often than the other readings. A host
    /// without smartctl says so in one line; otherwise each disk prints its
    /// own `pretty` health verdict and only `-H` is read (no attributes).
    static let smartScript = """
    command -v smartctl >/dev/null 2>&1 || { echo 'smart-missing'; exit 0; }
    for d in $(smartctl --scan 2>/dev/null | cut -d' ' -f1); do
        [ -n "$d" ] || continue
        out=$(smartctl -H "$d" 2>&1)
        case "$out" in
            *"SMART overall-health self-assessment test result: PASSED"*) printf 'smart\t%s\tpassed\t%s\n' "$d" "SMART overall-health self-assessment test result: PASSED" ;;
            *"SMART overall-health self-assessment test result: FAILED"*) printf 'smart\t%s\tfailed\t%s\n' "$d" "SMART overall-health self-assessment test result: FAILED" ;;
            *"Permission denied"*|*"permission denied"*|*"Permission to access"*|*"you must be root"*) printf 'smart\t%s\tnoPermission\t\n' "$d" ;;
            *) printf 'smart\t%s\tunknown\t%s\n' "$d" "$(printf '%s' "$out" | head -n 1 | cut -c1-120)" ;;
        esac
    done
    """

    /// Runs the extended probe on an open shell and stores the parsed
    /// readings. True whenever the probe ran and the server printed
    /// something — even an answer with no sensors or no hardware is a real
    /// answer ("none"), stored so the caller advances its slow clock. False
    /// only when nothing came back at all (the connection likely dropped):
    /// the caller then keeps the old reading and backs off.
    @discardableResult
    func requestExtendedInfo(with remote: NSRemoteShell, timeout: Double) -> Bool {
        nonisolated(unsafe) let remote = remote
        let raw = ServerStatus.downloadResultFrom(shell: remote, command: ServerStatus.extendedScript, timeout: timeout)
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let extended = ExtendedMetricsParser.assemble(ProcParsers.splitMonitorSections(raw))
        onMainThread { [weak self] in
            guard let self else { return }
            objectWillChange.send()
            self.extended = extended
        }
        return true
    }

    /// Runs the SMART probe and stores its answer. True whenever the probe
    /// printed something — a disk list, `smart-missing`, no permission, and
    /// also an answer this parser cannot classify (stored as `.unknown`) all
    /// count as "ran"; otherwise the session would re-run smartctl on every
    /// 3-second tick. False only when nothing came back at all.
    @discardableResult
    func requestSmartInfo(with remote: NSRemoteShell, timeout: Double) -> Bool {
        nonisolated(unsafe) let remote = remote
        let raw = ServerStatus.downloadResultFrom(shell: remote, command: ServerStatus.smartScript, timeout: timeout)
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let health = ExtendedMetricsParser.parseSmartHealth(raw)
        onMainThread { [weak self] in
            guard let self else { return }
            objectWillChange.send()
            self.smartHealth = health
        }
        return true
    }
}
