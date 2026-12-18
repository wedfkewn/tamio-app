//
//  RemoteFileToolsView.swift
//  TamioMobile
//
//  Phase 4 SFTP tools: the permission / owner editor and the compress sheet,
//  plus the results list of a recursive remote search.
//

import SwiftUI
import TamioModule

// MARK: - Permissions & owner

struct RemoteFileAttributesSheet: View {
    @ObservedObject var browser: RemoteBrowser
    let entry: FileEntry
    @Environment(\.dismiss) private var dismiss

    @State private var octal: String
    @State private var mode: UInt16
    @State private var owner = ""
    @State private var group = ""
    @State private var busy = false
    @State private var message: String?
    @State private var isError = false

    init(browser: RemoteBrowser, entry: FileEntry) {
        self.browser = browser
        self.entry = entry
        let initial = RemoteFilePermissions.parseSymbolic(entry.permissions) ?? 0o644
        _mode = State(initialValue: initial)
        _octal = State(initialValue: RemoteFilePermissions.octal(initial))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Permissions") {
                    HStack {
                        Text("Octal")
                        Spacer()
                        TextField("0644", text: $octal)
                            .multilineTextAlignment(.trailing)
                            .font(.system(.body, design: .monospaced))
                            .keyboardType(.asciiCapable)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onChange(of: octal) { _, value in
                                if let parsed = RemoteFilePermissions.parse(value) { mode = parsed }
                            }
                    }
                    bitRow("Owner", bits: [.ownerRead, .ownerWrite, .ownerExecute])
                    bitRow("Group", bits: [.groupRead, .groupWrite, .groupExecute])
                    bitRow("Other", bits: [.otherRead, .otherWrite, .otherExecute])
                    HStack {
                        Text("Symbolic")
                        Spacer()
                        Text(RemoteFilePermissions.symbolic(mode))
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        applyPermissions()
                    } label: {
                        Label("Apply Permissions", systemImage: "checkmark.shield")
                    }
                    .disabled(busy || RemoteFilePermissions.parse(octal) == nil)
                }

                Section("Owner & Group") {
                    TextField("User", text: $owner)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Group (optional)", text: $group)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        applyOwner()
                    } label: {
                        Label("Change Owner", systemImage: "person.crop.circle")
                    }
                    .disabled(busy || owner.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                if let message {
                    Section {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(isError ? Color.red : Color.green)
                    }
                }

                Section {
                    Text(entry.path)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            .navigationTitle(entry.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func bitRow(_ title: LocalizedStringKey, bits: [RemotePermissionBit]) -> some View {
        HStack(spacing: 8) {
            Text(title).frame(width: 58, alignment: .leading)
            ForEach(bits, id: \.rawValue) { bit in
                Toggle(bit.title, isOn: binding(for: bit))
                    .toggleStyle(.button)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }

    private func binding(for bit: RemotePermissionBit) -> Binding<Bool> {
        Binding(
            get: { RemoteFilePermissions.contains(mode, bit) },
            set: { on in
                mode = RemoteFilePermissions.set(mode, bit: bit, on: on)
                octal = RemoteFilePermissions.octal(mode)
            }
        )
    }

    private func applyPermissions() {
        guard let value = RemoteFilePermissions.parse(octal) else {
            show(String(localized: "Enter a permission value from 0 to 7777."), error: true)
            return
        }
        busy = true
        Task {
            let error = await browser.setPermissions(value, atPath: entry.path)
            busy = false
            if let error {
                show(error.message, error: true)
            } else {
                mode = value
                octal = RemoteFilePermissions.octal(value)
                show(String(localized: "Permissions set to \(RemoteFilePermissions.octal(value))."), error: false)
            }
        }
    }

    private func applyOwner() {
        let user = owner.trimmingCharacters(in: .whitespacesAndNewlines)
        let role = group.trimmingCharacters(in: .whitespacesAndNewlines)
        guard RemoteFileAttributeCommands.isValidAccount(user) else {
            show(String(localized: "Invalid user name."), error: true)
            return
        }
        if !role.isEmpty, !RemoteFileAttributeCommands.isValidAccount(role) {
            show(String(localized: "Invalid group name."), error: true)
            return
        }
        busy = true
        Task {
            let error = await browser.changeOwner(path: entry.path, owner: user, group: role.isEmpty ? nil : role)
            busy = false
            if let error {
                show(error.message, error: true)
            } else {
                show(String(localized: "Owner changed to \(user)."), error: false)
            }
        }
    }

    private func show(_ text: String, error: Bool) {
        message = text
        isError = error
    }
}

private extension RemotePermissionBit {
    var title: String {
        switch self {
        case .ownerRead, .groupRead, .otherRead: return "R"
        case .ownerWrite, .groupWrite, .otherWrite: return "W"
        default: return "X"
        }
    }
}

// MARK: - Compress

struct RemoteArchiveSheet: View {
    @ObservedObject var browser: RemoteBrowser
    let directory: String
    let names: [String]
    @Environment(\.dismiss) private var dismiss

    @State private var format: RemoteArchiveFormat = .zip
    @State private var archiveName: String
    @State private var busy = false
    @State private var message: String?
    @State private var isError = false

    init(browser: RemoteBrowser, directory: String, names: [String]) {
        self.browser = browser
        self.directory = directory
        self.names = names
        _archiveName = State(initialValue: RemoteArchiveCommands.defaultArchiveName(for: names, format: .zip))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Archive Format") {
                    Picker("Format", selection: $format) {
                        ForEach(RemoteArchiveFormat.allCases, id: \.self) { item in
                            Text(item.displayName).tag(item)
                        }
                    }
                    .onChange(of: format) { _, newFormat in
                        archiveName = RemoteArchiveCommands.defaultArchiveName(for: names, format: newFormat)
                    }
                }
                Section("Archive Name") {
                    TextField("Name", text: $archiveName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.body, design: .monospaced))
                }
                Section {
                    Button {
                        compress()
                    } label: {
                        Label("Compress", systemImage: "doc.zipper")
                    }
                    .disabled(busy || archiveName.trimmingCharacters(in: .whitespaces).isEmpty)
                    if let message {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(isError ? Color.red : Color.green)
                    }
                } footer: {
                    Text("Compressed into \(directory).")
                }
            }
            .navigationTitle("Compress")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func compress() {
        guard let command = RemoteArchiveCommands.compress(directory: directory, names: names, archiveName: archiveName, format: format) else {
            message = String(localized: "Invalid archive name.")
            isError = true
            return
        }
        busy = true
        Task {
            let result = await browser.runCommand(command)
            busy = false
            switch result {
            case let .success(output):
                if output.succeeded {
                    message = String(localized: "Created \(archiveName).")
                    isError = false
                    browser.reload()
                } else {
                    message = output.trimmedOutput.isEmpty ? String(localized: "Compression failed.") : output.trimmedOutput
                    isError = true
                }
            case let .failure(error):
                message = error.message
                isError = true
            }
        }
    }
}

// MARK: - Recursive search results

struct RemoteSearchResultsView: View {
    let root: String
    let query: String
    let hits: [String]
    let onOpen: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if hits.isEmpty {
                    EmptyStateView("No matches", systemImage: "magnifyingglass", message: String(localized: "No file under \(root) matches “\(query)”."))
                } else {
                    List(hits, id: \.self) { path in
                        Button {
                            onOpen(path)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text((path as NSString).lastPathComponent)
                                    .font(.body)
                                    .foregroundStyle(.primary)
                                Text(RemoteFileSearch.parent(of: path))
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Search Results")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Share sheet

@MainActor
enum RemoteFileShare {
    static func present(_ url: URL) {
        guard let presenter = UIWindow.shutUpKeyWindow?.topMostViewController else {
            FileTransferContext.cleanupPreview(at: url)
            return
        }
        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        // The share sheet reads the downloaded copy; once it is gone (or the
        // sheet was dismissed) the scratch folder can go too.
        activity.completionWithItemsHandler = { _, _, _, _ in
            FileTransferContext.cleanupPreview(at: url)
        }
        if let popover = activity.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.maxY - 80, width: 1, height: 1)
        }
        presenter.present(activity, animated: true)
    }
}
