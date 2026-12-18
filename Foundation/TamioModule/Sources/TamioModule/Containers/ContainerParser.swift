//
//  ContainerParser.swift
//  TamioModule
//
//  Reads what the docker / podman CLI prints. Pure functions on strings.
//  Volume and memory figures arrive as human strings ("45.6MiB",
//  "1.5GiB") and are turned into bytes; what cannot be parsed is nil, not 0.
//

import Foundation

public enum ContainerParser {
    // MARK: - Detection

    /// The detect command prints `docker<TAB>Docker version …`,
    /// `podman<TAB>podman version …` or `container-missing`.
    public static func parseAvailability(_ output: String) -> ContainerEngineAvailability {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .unknown }
        if trimmed.contains("container-missing") { return .missing }
        let line = trimmed.split(whereSeparator: \.isNewline).first.map(String.init) ?? trimmed
        let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        let head = (parts.first ?? "").lowercased()
        let version = parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil
        if head == "docker" || head.hasPrefix("docker ") { return .available(engine: .docker, version: version) }
        if head == "podman" || head.hasPrefix("podman ") { return .available(engine: .podman, version: version) }
        return .unknown
    }

    // MARK: - Errors

    /// A CLI error printed instead of a table: daemon unreachable, socket
    /// permission denied, CLI missing. The caller turns this into "could not
    /// ask" (nil) instead of an empty list, so "no containers" is never shown
    /// when the engine simply could not be reached.
    public static func engineError(in output: String) -> String? {
        for raw in output.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            // A real table row starts with the container ID; its text is data.
            let first = String(line.prefix(while: { $0 != "\t" && $0 != " " }))
            if isContainerID(first) { continue }
            let lower = line.lowercased()
            if errorMarkers.contains(where: { lower.hasPrefix($0) }) { return line }
            if anywhereMarkers.contains(where: { lower.contains($0) }) { return line }
        }
        return nil
    }

    /// "bash: docker: command not found" and friends: the phrase is not at
    /// the start of the line.
    private static let anywhereMarkers = ["command not found", "permission denied", "operation not permitted"]

    // Note: the podman-docker wrapper prints "Emulate Docker CLI using podman…"
    // before normal output: that is a neutral notice, not an error.
    private static let errorMarkers = [
        "error response from daemon",
        "cannot connect to the docker daemon",
        "is the docker daemon running",
        "permission denied",
        "got permission denied",
        "error:",
        "error: ",
        "unable to connect",
        "connection refused",
        "no such file or directory",
        "command not found",
        "docker: ",
        "podman: ",
        "must be run as root",
        "you are not root",
        "error during connect",
    ]

    // MARK: - Lists

    /// `<engine> ps -a --format '{{.ID}}\t{{.Names}}\t{{.Image}}\t{{.State}}\t{{.Status}}\t{{.Ports}}'`
    public static func parseContainers(_ output: String) -> [ContainerSummary] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(separator: "\t", maxSplits: 5, omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 6, isContainerID(fields[0]) else { return nil }
            return ContainerSummary(
                id: fields[0],
                name: fields[1],
                image: fields[2],
                state: fields[3],
                status: fields[4],
                ports: fields[5]
            )
        }
    }

    private static func isContainerID(_ value: String) -> Bool {
        value.count >= 12 && value.allSatisfy { $0.isHexDigit }
    }

    /// `<engine> stats --no-stream --format '{{.ID}}\t{{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.NetIO}}\t{{.BlockIO}}'`
    public static func parseStats(_ output: String) -> [ContainerStats] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(separator: "\t", maxSplits: 5, omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 6, isContainerID(fields[0]), let cpu = parsePercent(fields[2]) else { return nil }
            let memory = parsePair(fields[3])
            let network = parsePair(fields[4])
            let block = parsePair(fields[5])
            return ContainerStats(
                containerID: fields[0],
                name: fields[1],
                cpuPercent: cpu,
                memoryBytes: memory?.0,
                memoryLimitBytes: memory?.1,
                networkInBytes: network?.0,
                networkOutBytes: network?.1,
                blockReadBytes: block?.0,
                blockWriteBytes: block?.1
            )
        }
    }

    public static func parseImages(_ output: String) -> [ContainerImage] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(separator: "\t", maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 5, !fields[0].isEmpty, !fields[2].isEmpty else { return nil }
            return ContainerImage(repository: fields[0], tag: fields[1], imageID: fields[2], size: fields[3], created: fields[4])
        }
    }

    public static func parseNetworks(_ output: String) -> [ContainerNetwork] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 4, !fields[0].isEmpty, !fields[1].isEmpty else { return nil }
            return ContainerNetwork(id: fields[0], name: fields[1], driver: fields[2], scope: fields[3])
        }
    }

    public static func parseVolumes(_ output: String) -> [ContainerVolume] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 2, !fields[0].isEmpty else { return nil }
            return ContainerVolume(name: fields[0], driver: fields[1])
        }
    }

    // MARK: - Compose

    /// `docker compose ls -a --format json` → [{"Name":"web","Status":"running(2)","ConfigFiles":"/srv/web/compose.yml"}]
    public static func parseComposeProjects(_ output: String) -> [ComposeProject] {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return [] }
        return list.compactMap { object in
            guard let name = object["Name"] as? String, !name.isEmpty else { return nil }
            return ComposeProject(
                name: name,
                status: object["Status"] as? String ?? "",
                configFiles: object["ConfigFiles"] as? String ?? ""
            )
        }
    }

    // MARK: - Inspect

    /// `docker inspect <id>` (a one-element array). Environment values are
    /// counted, never kept.
    public static func parseInspect(_ output: String) -> ContainerDetail? {
        guard let data = output.data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let object = list.first
        else { return nil }
        let config = object["Config"] as? [String: Any] ?? [:]
        let state = object["State"] as? [String: Any] ?? [:]
        let host = object["HostConfig"] as? [String: Any] ?? [:]
        let restart = (host["RestartPolicy"] as? [String: Any])?["Name"] as? String
        let health = (state["Health"] as? [String: Any])?["Status"] as? String
        let mounts = (object["Mounts"] as? [[String: Any]] ?? []).compactMap { mount -> String? in
            let source = (mount["Source"] as? String) ?? (mount["Name"] as? String) ?? ""
            let destination = mount["Destination"] as? String ?? ""
            guard !destination.isEmpty else { return nil }
            return "\(source.isEmpty ? "—" : source) → \(destination)"
        }
        let networkSettings = object["NetworkSettings"] as? [String: Any] ?? [:]
        let networks = (networkSettings["Networks"] as? [String: Any] ?? [:]).keys.sorted()
        let rawName = object["Name"] as? String ?? ""
        return ContainerDetail(
            id: object["Id"] as? String ?? "",
            name: rawName.hasPrefix("/") ? String(rawName.dropFirst()) : rawName,
            image: config["Image"] as? String ?? "",
            command: config["Cmd"] as? [String] ?? [],
            state: state["Status"] as? String ?? "",
            startedAt: state["StartedAt"] as? String,
            finishedAt: state["FinishedAt"] as? String,
            restartPolicy: (restart?.isEmpty ?? true) ? nil : restart,
            health: (health?.isEmpty ?? true) ? nil : health,
            mounts: mounts,
            networks: networks,
            environmentCount: (config["Env"] as? [String])?.count ?? 0,
            created: object["Created"] as? String
        )
    }

    // MARK: - Numbers

    /// "12.34%" → 12.34; anything else nil.
    public static func parsePercent(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasSuffix("%") else { return nil }
        return Double(trimmed.dropLast().trimmingCharacters(in: .whitespaces))
    }

    /// "45.6MiB / 1.5GiB" → (used, limit) in bytes; either half may be nil
    /// when it does not parse.
    public static func parsePair(_ text: String) -> (Double?, Double?)? {
        let parts = text.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else { return nil }
        return (parseQuantity(parts[0]), parseQuantity(parts[1]))
    }

    /// A human size from the CLI, in bytes: "0B", "12.3kB", "45.6MiB",
    /// "1.5GiB". Decimal units are powers of 1000, binary units of 1024.
    public static func parseQuantity(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        var number = ""
        var unit = ""
        for scalar in trimmed.unicodeScalars {
            let isNumberCharacter = (scalar.value >= 48 && scalar.value <= 57) || scalar == "." || scalar == ","
            if !unit.isEmpty { unit.unicodeScalars.append(scalar) } else if isNumberCharacter { number.unicodeScalars.append(scalar) } else { unit.unicodeScalars.append(scalar) }
        }
        // The CLI runs in the C locale (LC_ALL=C), so a comma is a thousands
        // separator at most; a European decimal comma cannot occur.
        let normalized = number.replacingOccurrences(of: ",", with: "")
        guard !normalized.isEmpty, let value = Double(normalized) else { return nil }
        let unitText = unit.trimmingCharacters(in: .whitespaces)
        guard let multiplier = multiplier(for: unitText) else { return nil }
        return value * multiplier
    }

    private static func multiplier(for unit: String) -> Double? {
        switch unit {
        case "", "B": return 1
        case "kB", "KB", "kb": return 1_000
        case "MB": return 1_000_000
        case "GB": return 1_000_000_000
        case "TB": return 1_000_000_000_000
        case "PB": return 1_000_000_000_000_000
        case "KiB": return 1024
        case "MiB": return 1024 * 1024
        case "GiB": return 1024 * 1024 * 1024
        case "TiB": return 1024 * 1024 * 1024 * 1024
        case "PiB": return 1024 * 1024 * 1024 * 1024 * 1024
        default: return nil
        }
    }
}
