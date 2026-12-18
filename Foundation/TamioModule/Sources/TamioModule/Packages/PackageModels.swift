//
//  PackageModels.swift
//  TamioModule
//
//  Software packages as plain values: which manager the host has (apt,
//  pacman, dnf), what is installed, what can be updated.
//

import Foundation

public enum PackageManagerKind: String, CaseIterable, Sendable, Codable {
    case apt
    case pacman
    case dnf
}

public enum PackageManagerAvailability: Equatable, Sendable {
    case available(PackageManagerKind)
    case missing
    case unknown

    public var kind: PackageManagerKind? {
        if case let .available(kind) = self { return kind }
        return nil
    }
}

/// One installed package. `details` is the third column the manager prints:
/// installed size in KiB for dpkg, the architecture for pacman, empty for rpm.
public struct InstalledPackage: Identifiable, Equatable, Sendable {
    public let name: String
    public let version: String
    public let details: String?

    public var id: String { name }

    public init(name: String, version: String, details: String? = nil) {
        self.name = name
        self.version = version
        self.details = details
    }
}

/// One package with a newer version available. `currentVersion` is nil when
/// the manager does not say (dnf check-update only prints the candidate).
public struct PackageUpdate: Identifiable, Equatable, Sendable {
    public let name: String
    public let currentVersion: String?
    public let candidateVersion: String

    public var id: String { name }

    public init(name: String, currentVersion: String? = nil, candidateVersion: String) {
        self.name = name
        self.currentVersion = currentVersion
        self.candidateVersion = candidateVersion
    }
}
