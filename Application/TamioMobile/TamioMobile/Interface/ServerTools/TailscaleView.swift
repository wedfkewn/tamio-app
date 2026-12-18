//
//  TailscaleView.swift
//  TamioMobile
//
//  Tailscale devices of a tailnet through its authorized API: the token
//  lives in the Keychain, the device list shows online state, and one tap
//  imports a device as an SSH server with its Tailscale IP and MagicDNS
//  name. Nothing here changes ACLs or bypasses Tailscale's own sign-in.
//

import SwiftUI
import TamioModule

struct TailscaleView: View {
    @EnvironmentObject private var store: TamioStore

    @State private var tokenDraft = ""
    @State private var hasToken = TailscaleTokenStore.hasToken
    @State private var devices: [TailscaleDevice] = []
    @State private var loading = false
    @State private var notice: OpsNotice?
    @State private var importNote: OpsNotice?

    var body: some View {
        List {
            tokenSection
            if hasToken { deviceSection }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Tailscale")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: Token

    @ViewBuilder private var tokenSection: some View {
        Section {
            SecureField("Tailscale API token (tskey-…)", text: $tokenDraft)
                .font(.callout.monospaced())
                .disableAutocorrection(true)
                .textInputAutocapitalization(.never)
            HStack {
                Button("Save Token") { saveToken() }
                    .disabled(tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Spacer()
                if hasToken {
                    Button("Remove Token", role: .destructive) { removeToken() }
                }
            }
            if hasToken {
                Label("A token is stored in the Keychain.", systemImage: "key.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let notice { OpsNoticeBar(notice: notice) }
        } header: {
            Text("API Token")
        } footer: {
            Text("Create a read-only token with the devices scope in the Tailscale admin console. It is kept in the Keychain on this device only and never written to logs or sync.")
        }
    }

    private func saveToken() {
        let token = tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TailscaleTokenStore.save(token) else {
            notice = OpsNotice(text: String(localized: "The token could not be saved to the Keychain."), isError: true)
            return
        }
        tokenDraft = ""
        hasToken = true
        notice = OpsNotice(text: String(localized: "Token saved to the Keychain."), isError: false)
        fetchDevices()
    }

    private func removeToken() {
        TailscaleTokenStore.delete()
        hasToken = false
        devices = []
        notice = OpsNotice(text: String(localized: "Token removed."), isError: false)
    }

    // MARK: Devices

    @ViewBuilder private var deviceSection: some View {
        Section {
            Button {
                fetchDevices()
            } label: {
                HStack {
                    Label("Fetch tailnet devices", systemImage: "arrow.clockwise")
                    Spacer()
                    if loading { ProgressView() }
                }
            }
            .disabled(loading)

            if devices.isEmpty, !loading {
                Text("No devices are loaded yet.").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(devices) { device in
                deviceRow(device)
            }
            if devices.contains(where: { importedMachine(for: $0) == nil }) {
                Button("Import all devices") { importAll() }
            }
            if let importNote { OpsNoticeBar(notice: importNote) }
        } header: {
            Text("Devices")
        } footer: {
            Text("Import adds the device as an SSH server: its Tailscale IP is the main address and its MagicDNS name an alternate address.")
        }
    }

    @ViewBuilder private func deviceRow(_ device: TailscaleDevice) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(device.displayName)
                    .font(.subheadline.weight(.semibold))
                OpsPill(text: device.online ? String(localized: "Online") : String(localized: "Offline"),
                        tint: device.online ? .green : .secondary)
                Spacer(minLength: 0)
                if importedMachine(for: device) != nil {
                    Text("Imported").font(.caption).foregroundStyle(.secondary)
                } else {
                    Button("Import") { importDevice(device) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            if let ipv4 = device.ipv4 {
                Text(ipv4).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            if let dns = device.magicDNSName {
                Text(dns).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            Text([device.os, device.user].compactMap(\.self).joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private func importedMachine(for device: TailscaleDevice) -> RDMachine? {
        store.machineGroup.machines.first { TailscaleImporter.deviceID(of: $0) == device.id }
    }

    private func fetchDevices() {
        guard !loading else { return }
        guard let token = TailscaleTokenStore.read() else {
            notice = OpsNotice(text: String(localized: "Save a Tailscale API token first."), isError: true)
            return
        }
        loading = true
        notice = nil
        Task {
            do {
                let list = try await TailscaleAPIClient(token: token).listDevices()
                devices = list
                notice = OpsNotice(text: String(format: String(localized: "Loaded %lld devices."), Int64(list.count)), isError: false)
            } catch {
                notice = OpsNotice(text: error.localizedDescription, isError: true)
            }
            loading = false
        }
    }

    private func importDevice(_ device: TailscaleDevice) {
        if importedMachine(for: device) != nil {
            importNote = OpsNotice(text: String(format: String(localized: "%@ is already imported."), device.displayName), isError: false)
            return
        }
        guard let machine = TailscaleImporter.machine(from: device) else {
            importNote = OpsNotice(text: String(format: String(localized: "%@ has no usable Tailscale address."), device.displayName), isError: true)
            return
        }
        store.machineGroup.insert(machine)
        importNote = OpsNotice(text: String(format: String(localized: "Imported %@ as a server."), device.displayName), isError: false)
    }

    private func importAll() {
        var count = 0
        for device in devices where importedMachine(for: device) == nil {
            if let machine = TailscaleImporter.machine(from: device) {
                store.machineGroup.insert(machine)
                count += 1
            }
        }
        importNote = OpsNotice(text: String(format: String(localized: "Imported %lld devices."), Int64(count)), isError: count == 0)
    }
}
