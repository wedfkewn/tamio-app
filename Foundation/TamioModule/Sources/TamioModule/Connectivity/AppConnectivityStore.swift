//
//  AppConnectivityStore.swift
//  TamioModule
//
//  Persists the user's external application connectivity targets in UserDefaults
//  as versioned JSON, tracks the preferred probe server, and caches the latest
//  probe report per server in memory.
//

import Combine
import Foundation

private struct AppConnectivityTargetsPayload: Codable, Equatable {
    static let currentVersion = 1

    let version: Int
    let targets: [AppConnectivityTarget]
}

@MainActor
public final class AppConnectivityStore: ObservableObject {
    public static let shared = AppConnectivityStore()

    public static let defaultStorageKey = "sb.moe.tamio.appConnectivityTargets.v1"
    public static let defaultSelectedMachineKey = "sb.moe.tamio.appConnectivitySelectedMachine"

    @Published public private(set) var targets: [AppConnectivityTarget]
    @Published public var selectedMachineID: UUID? {
        didSet {
            if let selectedMachineID {
                defaults.set(selectedMachineID.uuidString, forKey: selectedMachineKey)
            } else {
                defaults.removeObject(forKey: selectedMachineKey)
            }
        }
    }

    /// Latest probe report per SSH server, kept in memory only.
    @Published public private(set) var reports: [UUID: AppConnectivityReport] = [:]

    private let defaults: UserDefaults
    private let storageKey: String
    private let selectedMachineKey: String

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = AppConnectivityStore.defaultStorageKey,
        selectedMachineKey: String = AppConnectivityStore.defaultSelectedMachineKey
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.selectedMachineKey = selectedMachineKey

        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(AppConnectivityTargetsPayload.self, from: data),
           decoded.version <= AppConnectivityTargetsPayload.currentVersion
        {
            var seenIDs = Set<String>()
            let sanitized = decoded.targets.compactMap { target -> AppConnectivityTarget? in
                guard case let .success(valid) = AppConnectivityValidator.validate(target) else {
                    return nil
                }
                guard seenIDs.insert(valid.id).inserted else {
                    return nil
                }
                return valid
            }
            targets = sanitized.isEmpty && !decoded.targets.isEmpty ? AppConnectivityDefaults.targets : sanitized
        } else {
            targets = AppConnectivityDefaults.targets
        }

        if let rawID = defaults.string(forKey: selectedMachineKey), let uuid = UUID(uuidString: rawID) {
            selectedMachineID = uuid
        } else {
            selectedMachineID = nil
        }
    }

    public var enabledTargets: [AppConnectivityTarget] {
        targets.filter(\.isEnabled)
    }

    @discardableResult
    public func addTarget(
        name: String,
        kind: AppConnectivityProbeKind,
        target: String,
        category: AppConnectivityCategory = .custom,
        isEnabled: Bool = true,
        expectedStatusCodes: [Int]? = nil
    ) -> Result<AppConnectivityTarget, AppConnectivityValidationError> {
        let candidate = AppConnectivityTarget(
            id: "custom-\(UUID().uuidString.lowercased())",
            name: name,
            kind: kind,
            target: target,
            category: category,
            isEnabled: isEnabled,
            isBuiltIn: false,
            expectedStatusCodes: expectedStatusCodes
        )
        switch AppConnectivityValidator.validate(candidate) {
        case let .success(valid):
            targets.append(valid)
            persist()
            return .success(valid)
        case let .failure(error):
            return .failure(error)
        }
    }

    @discardableResult
    public func updateTarget(_ target: AppConnectivityTarget) -> Result<AppConnectivityTarget, AppConnectivityValidationError> {
        switch AppConnectivityValidator.validate(target) {
        case let .success(valid):
            guard let index = targets.firstIndex(where: { $0.id == valid.id }) else {
                targets.append(valid)
                persist()
                return .success(valid)
            }
            targets[index] = valid
            persist()
            return .success(valid)
        case let .failure(error):
            return .failure(error)
        }
    }

    public func setEnabled(_ enabled: Bool, for id: String) {
        guard let index = targets.firstIndex(where: { $0.id == id }) else { return }
        guard targets[index].isEnabled != enabled else { return }
        targets[index].isEnabled = enabled
        persist()
    }

    public func removeTarget(id: String) {
        let before = targets.count
        targets.removeAll { $0.id == id }
        if targets.count != before {
            persist()
        }
    }

    public func resetToDefaults() {
        targets = AppConnectivityDefaults.targets
        persist()
    }

    public func recordReport(_ report: AppConnectivityReport) {
        reports[report.machineID] = report
    }

    public func report(for machineID: UUID) -> AppConnectivityReport? {
        reports[machineID]
    }

    public func clearReport(for machineID: UUID) {
        reports.removeValue(forKey: machineID)
    }

    private func persist() {
        let payload = AppConnectivityTargetsPayload(
            version: AppConnectivityTargetsPayload.currentVersion,
            targets: targets
        )
        if let data = try? JSONEncoder().encode(payload) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
