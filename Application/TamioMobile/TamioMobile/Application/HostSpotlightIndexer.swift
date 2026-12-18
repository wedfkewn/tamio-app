//
//  HostSpotlightIndexer.swift
//  TamioMobile
//
//  Indexes every named server into CoreSpotlight so it is found from
//  Spotlight search and Siri Suggestions. The record itself (identifier,
//  title, description, keywords) is built by TamioNative's pure
//  SpotlightHostRecord; this class only feeds it to CSSearchableIndex.
//

import Combine
import CoreSpotlight
import Foundation
import TamioModule
import TamioNative
import UniformTypeIdentifiers

@MainActor
final class HostSpotlightIndexer {
    static let shared = HostSpotlightIndexer()
    static let domainIdentifier = "sb.moe.tamio.hosts"

    private var indexed: Set<String> = []
    private var cancellables = Set<AnyCancellable>()
    private var started = false

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        let store = TamioStore.shared
        store.$machineGroup
            .receive(on: RunLoop.main)
            .debounce(for: .milliseconds(500), scheduler: RunLoop.main)
            .sink { [weak self] group in self?.index(group.machines) }
            .store(in: &cancellables)
        index(store.machineGroup.machines)
    }

    /// Builds the Spotlight records for the given servers and hands them to
    /// CoreSpotlight. Anything previously indexed that is gone is removed.
    func index(_ machines: [RDMachine]) {
        let inputs = machines.map {
            SpotlightHostInput(id: $0.id, name: $0.name,
                               address: "\($0.remoteAddress):\($0.remotePort)", group: $0.group)
        }
        let records = SpotlightHostRecord.records(for: inputs)
        let identifiers = Set(records.map(\.uniqueIdentifier))
        let items = records.map { record -> CSSearchableItem in
            let attributes = CSSearchableItemAttributeSet(contentType: .item)
            attributes.title = record.title
            attributes.displayName = record.title
            attributes.contentDescription = record.contentDescription
            attributes.keywords = record.keywords
            return CSSearchableItem(uniqueIdentifier: record.uniqueIdentifier,
                                    domainIdentifier: Self.domainIdentifier,
                                    attributeSet: attributes)
        }
        let index = CSSearchableIndex.default()
        if !items.isEmpty {
            index.indexSearchableItems(items) { error in
                if let error { debugPrint("Spotlight index failed:", error.localizedDescription) }
            }
        }
        let removed = indexed.subtracting(identifiers)
        if !removed.isEmpty {
            index.deleteSearchableItems(withIdentifiers: Array(removed)) { error in
                if let error { debugPrint("Spotlight delete failed:", error.localizedDescription) }
            }
        }
        indexed = identifiers
    }

    /// Drops every host entry (used when the store is cleared).
    func removeAll() {
        CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [Self.domainIdentifier])
        indexed = []
    }
}
