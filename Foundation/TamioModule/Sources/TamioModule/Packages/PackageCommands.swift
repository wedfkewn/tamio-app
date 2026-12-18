//
//  PackageCommands.swift
//  TamioModule
//
//  Commands for apt (dpkg), pacman and dnf (rpm). Package names come from
//  the host's own listing or from what the user typed; every name is
//  checked against the package-name alphabet first (never empty, never
//  starting with "-") and quoted, so a name can never become an option or a
//  shell word. Installs run non-interactively; when a tool still stops to
//  ask, PackageParser.needsTerminal spots it and the caller hands over to
//  the terminal.
//

import Foundation

public enum PackageCommands {
    public static let detect =
        "if command -v apt-get >/dev/null 2>&1 && command -v dpkg-query >/dev/null 2>&1; then echo package:apt; "
        + "elif command -v pacman >/dev/null 2>&1; then echo package:pacman; "
        + "elif command -v dnf >/dev/null 2>&1 && command -v rpm >/dev/null 2>&1; then echo package:dnf; "
        + "else echo package:none; fi"

    /// Debian / Ubuntu package names (also covers `libfoo2.0`, `g++`, `foo:amd64`).
    public static func isValidPackageName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 200 else { return false }
        guard let first = name.first, first.isASCII, first.isLetter || first.isNumber else { return false }
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789+._-:@")
        return name.allSatisfy { allowed.contains($0) }
    }

    private static func arguments(_ names: [String]) -> String? {
        guard !names.isEmpty, names.allSatisfy(isValidPackageName) else { return nil }
        return names.map(ShellQuote.single).joined(separator: " ")
    }

    /// Wraps a read-only command so a failure stays visible: prints
    /// `packages-ok` then the output, or `packages-error` then the tool's
    /// message. No `2>/dev/null` — the error text travels back for the view.
    private static func probe(_ command: String, okStatuses: [Int], emptyOutputIsOK: Bool = false) -> String {
        let checks = okStatuses.map { "[ $rc -eq \($0) ]" }.joined(separator: " || ")
        let empty = emptyOutputIsOK ? " || [ -z \"$out\" ]" : ""
        return "out=$(\(command)); rc=$?; if \(checks)\(empty); then printf 'packages-ok\\n%s' \"$out\"; else printf 'packages-error\\n%s' \"$out\"; fi"
    }

    public static func list(_ kind: PackageManagerKind) -> String {
        switch kind {
        case .apt: return probe("LC_ALL=C dpkg-query -W -f='${Package}\t${Version}\t${Installed-Size}\\n' 2>&1", okStatuses: [0])
        case .pacman: return probe("LC_ALL=C pacman -Q 2>&1", okStatuses: [0])
        case .dnf: return probe("LC_ALL=C rpm -qa --qf '%{NAME}\t%{VERSION}-%{RELEASE}\\n' 2>&1", okStatuses: [0])
        }
    }

    public static func upgradable(_ kind: PackageManagerKind) -> String {
        switch kind {
        case .apt: return probe("LC_ALL=C apt list --upgradable 2>&1", okStatuses: [0])
        // pacman -Qu exits 1 with no output when everything is up to date.
        case .pacman: return probe("LC_ALL=C pacman -Qu 2>&1", okStatuses: [0], emptyOutputIsOK: true)
        // dnf check-update exits 100 when there are updates to announce.
        case .dnf: return probe("LC_ALL=C dnf -q check-update 2>&1", okStatuses: [0, 100])
        }
    }

    /// Refresh the local index so "upgradable" is current. pacman has no
    /// safe index-only refresh (a partial -Sy is discouraged), so nil.
    public static func refreshIndex(_ kind: PackageManagerKind) -> String? {
        switch kind {
        case .apt: return "LC_ALL=C apt-get update 2>&1"
        case .pacman: return nil
        case .dnf: return "LC_ALL=C dnf -q makecache 2>&1"
        }
    }

    public static func install(_ kind: PackageManagerKind, _ names: [String]) -> String? {
        guard let arguments = arguments(names) else { return nil }
        switch kind {
        case .apt: return "LC_ALL=C DEBIAN_FRONTEND=noninteractive apt-get install -y \(arguments) 2>&1"
        case .pacman: return "LC_ALL=C pacman -S --noconfirm \(arguments) 2>&1"
        case .dnf: return "LC_ALL=C dnf -y install \(arguments) 2>&1"
        }
    }

    public static func remove(_ kind: PackageManagerKind, _ names: [String]) -> String? {
        guard let arguments = arguments(names) else { return nil }
        switch kind {
        case .apt: return "LC_ALL=C DEBIAN_FRONTEND=noninteractive apt-get remove -y \(arguments) 2>&1"
        case .pacman: return "LC_ALL=C pacman -R --noconfirm \(arguments) 2>&1"
        case .dnf: return "LC_ALL=C dnf -y remove \(arguments) 2>&1"
        }
    }

    /// Full upgrade of every installed package: shown with the package list
    /// preview and confirmed before it runs.
    public static func upgradeAll(_ kind: PackageManagerKind) -> String {
        switch kind {
        case .apt: return "LC_ALL=C DEBIAN_FRONTEND=noninteractive apt-get upgrade -y 2>&1"
        case .pacman: return "LC_ALL=C pacman -Syu --noconfirm 2>&1"
        case .dnf: return "LC_ALL=C dnf -y upgrade 2>&1"
        }
    }
}
