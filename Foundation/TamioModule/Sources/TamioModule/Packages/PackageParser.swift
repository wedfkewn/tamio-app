//
//  PackageParser.swift
//  TamioModule
//
//  Reads the compact listings dpkg-query, pacman and rpm / dnf print.
//  Everything is LC_ALL=C so columns and decimal points stay predictable.
//

import Foundation

public enum PackageParser {
    // MARK: - Detection

    /// `package:apt` | `package:pacman` | `package:dnf` | `package:none`.
    public static func parseAvailability(_ output: String) -> PackageManagerAvailability {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .unknown }
        let line = trimmed.split(whereSeparator: \.isNewline).first.map(String.init) ?? trimmed
        switch line.trimmingCharacters(in: .whitespaces).lowercased() {
        case "package:apt": return .available(.apt)
        case "package:pacman": return .available(.pacman)
        case "package:dnf": return .available(.dnf)
        case "package:none": return .missing
        default: return .unknown
        }
    }

    // MARK: - Installed

    /// `dpkg-query -W -f='${Package}\t${Version}\t${Installed-Size}\n'`
    public static func parseDPkgQuery(_ output: String) -> [InstalledPackage] {
        output.split(whereSeparator: \.isNewline).compactMap { raw in
            let fields = raw.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard fields.count >= 2, !fields[0].isEmpty, !fields[1].isEmpty else { return nil }
            return InstalledPackage(name: fields[0], version: fields[1], details: fields.count > 2 && !fields[2].isEmpty ? fields[2] : nil)
        }
    }

    /// `pacman -Q`: one package per line, "name version".
    public static func parsePacmanQuery(_ output: String) -> [InstalledPackage] {
        output.split(whereSeparator: \.isNewline).compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let space = line.firstIndex(of: " ") else { return nil }
            let name = String(line[..<space])
            let version = line[space...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !version.isEmpty else { return nil }
            return InstalledPackage(name: name, version: version)
        }
    }

    /// `rpm -qa --qf '%{NAME}\t%{VERSION}-%{RELEASE}\n'`. A line without
    /// the separator is taken whole as the name (version unknown) only when
    /// it looks like a package name.
    public static func parseRPMQuery(_ output: String) -> [InstalledPackage] {
        output.split(whereSeparator: \.isNewline).compactMap { raw in
            let fields = raw.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard let name = fields.first, !name.isEmpty, !name.contains(" ") else { return nil }
            let version = fields.count > 1 && !fields[1].isEmpty ? fields[1] : nil
            return InstalledPackage(name: name, version: version ?? "")
        }
    }

    // MARK: - Upgradable

    /// `apt list --upgradable`:
    /// `libssl3/jammy-updates 3.0.2-0ubuntu1.10 amd64 [upgradable from: 3.0.2-0ubuntu1.9]`
    public static func parseAPTUpgradable(_ output: String) -> [PackageUpdate] {
        var updates: [PackageUpdate] = []
        for raw in output.split(whereSeparator: \.isNewline).map(String.init) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            // apt/dpkg noise: the "Listing..." header, and E: / W: / N: / WARNING: lines.
            let lower = line.lowercased()
            if lower == "listing..." || lower.hasPrefix("e:") || lower.hasPrefix("w:") || lower.hasPrefix("n:")
                || lower.hasPrefix("warning:") || lower.hasPrefix("note:") { continue }
            let tokens = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard tokens.count >= 2 else { continue }
            var name = tokens[0]
            if let slash = name.firstIndex(of: "/") { name = String(name[..<slash]) }
            guard !name.isEmpty, name.range(of: "^[A-Za-z0-9][A-Za-z0-9+._:@-]*$", options: .regularExpression) != nil else { continue }
            var current: String?
            if let open = line.range(of: "upgradable from: "), let close = line[open.upperBound...].firstIndex(of: "]") {
                current = String(line[open.upperBound..<close]).trimmingCharacters(in: .whitespaces)
            }
            updates.append(PackageUpdate(name: name, currentVersion: current, candidateVersion: tokens[1]))
        }
        return updates
    }

    /// `pacman -Qu`: `linux 6.1.0-1 -> 6.1.1-1` (an `[ignored]` suffix is dropped).
    public static func parsePacmanUpgradable(_ output: String) -> [PackageUpdate] {
        output.split(whereSeparator: \.isNewline).compactMap { raw in
            var line = raw.trimmingCharacters(in: .whitespaces)
            if let ignored = line.range(of: " [ignored]") { line = String(line[..<ignored.lowerBound]) }
            let tokens = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard tokens.count >= 4, tokens[2] == "->" else { return nil }
            return PackageUpdate(name: tokens[0], currentVersion: tokens[1], candidateVersion: tokens[3])
        }
    }

    /// `dnf -q check-update`: `kernel.x86_64   5.14.0-1.el9   baseos`
    /// (an "Obsoleting Packages" footer and empty lines are skipped).
    public static func parseDNFUpdates(_ output: String) -> [PackageUpdate] {
        var updates: [PackageUpdate] = []
        for raw in output.split(whereSeparator: \.isNewline).map(String.init) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            // Everything after "Obsoleting Packages" is a replacement list, not updates.
            if line.lowercased() == "obsoleting packages" { break }
            let tokens = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard tokens.count >= 3 else { continue }
            var name = tokens[0]
            if let dot = name.range(of: ".", options: .backwards),
               ["x86_64", "aarch64", "noarch", "i686", "arm64"].contains(String(name[dot.upperBound...])) {
                name = String(name[..<dot.lowerBound])
            }
            guard !name.isEmpty, tokens[1].first?.isNumber == true else { continue }
            updates.append(PackageUpdate(name: name, currentVersion: nil, candidateVersion: tokens[1]))
        }
        return updates
    }

    public static func parseUpgradable(_ kind: PackageManagerKind, _ output: String) -> [PackageUpdate] {
        switch kind {
        case .apt: return parseAPTUpgradable(output)
        case .pacman: return parsePacmanUpgradable(output)
        case .dnf: return parseDNFUpdates(output)
        }
    }

    public static func parseInstalled(_ kind: PackageManagerKind, _ output: String) -> [InstalledPackage] {
        switch kind {
        case .apt: return parseDPkgQuery(output)
        case .pacman: return parsePacmanQuery(output)
        case .dnf: return parseRPMQuery(output)
        }
    }

    // MARK: - Read probes

    /// What a read command answered: `packages-ok` + output, or
    /// `packages-error` + the tool's own message. A failure is never an
    /// empty list.
    public enum Probe: Equatable, Sendable {
        case ok(String)
        case failed(String)
    }

    public static func parseProbe(_ output: String) -> Probe {
        if output.hasPrefix("packages-ok") {
            let rest = output.dropFirst("packages-ok".count)
            return .ok(rest.hasPrefix("\n") ? String(rest.dropFirst()) : String(rest))
        }
        if output.hasPrefix("packages-error") {
            let rest = output.dropFirst("packages-error".count).trimmingCharacters(in: .whitespacesAndNewlines)
            return .failed(rest.isEmpty ? "package command failed" : rest)
        }
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return .failed(trimmed.isEmpty ? "no answer" : trimmed)
    }

    // MARK: - Interactive prompts

    /// A package tool asked a question (or for a password). The caller then
    /// hands the command to the terminal instead of pretending it succeeded.
    public static func needsTerminal(_ output: String) -> Bool {
        let lower = output.lowercased()
        let markers = [
            "do you want to continue", "[y/n]", "(y/n)", "[y/n]?", "is this ok [y",
            "password:", "password for", "enter password", "a terminal is required to read the password",
            "do you want to remove", "do you want to install", "are you sure", "confirm?",
            "type your password",
        ]
        return markers.contains { lower.contains($0) }
    }
}
