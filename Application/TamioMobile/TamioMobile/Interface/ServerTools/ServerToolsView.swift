//
//  ServerToolsView.swift
//  TamioMobile
//
//  The way into the server tools: one list, six tools, each talking to the
//  server over the monitor session's warm shell.
//

import MachineStatusView
import SwiftUI
import TamioModule

struct ServerToolsView: View {
    let machineID: RDMachine.ID
    var onClose: (() -> Void)?

    @EnvironmentObject private var store: TamioStore
    @ObservedObject private var live = LiveStatusCenter.shared

    private var machine: RDMachine { store.machineGroup[machineID] }

    var body: some View {
        Group {
            if let session = live.session(for: machineID) {
                List {
                    Section {
                        NavigationLink {
                            ServicesView(session: session)
                        } label: {
                            toolRow("Services", systemImage: "gearshape.2", detail: "systemd units, start, stop, journal")
                        }
                        NavigationLink {
                            ProcessesView(session: session)
                        } label: {
                            toolRow("Processes", systemImage: "waveform.path.ecg", detail: "Process list, tree, signals, nice")
                        }
                        NavigationLink {
                            ContainersView(session: session)
                        } label: {
                            toolRow("Containers", systemImage: "shippingbox", detail: "Docker / Podman containers, images, networks, volumes")
                        }
                        NavigationLink {
                            CronView(session: session)
                        } label: {
                            toolRow("Scheduled Jobs", systemImage: "clock.arrow.circlepath", detail: "Crontab and systemd timers, next run")
                        }
                        NavigationLink {
                            FirewallView(session: session)
                        } label: {
                            toolRow("Firewall", systemImage: "shield.lefthalf.filled", detail: "ufw, firewalld and nftables rules")
                        }
                        NavigationLink {
                            PackagesView(session: session)
                        } label: {
                            toolRow("Packages", systemImage: "shippingbox.and.arrow.backward", detail: "apt, pacman and dnf packages")
                        }
                    } header: {
                        Text("Server Tools")
                    } footer: {
                        Text("Every tool talks to the server over SSH and shows what the server really answered.")
                    }
                    Section {
                        NavigationLink {
                            NetworkToolsView(machineID: machineID)
                        } label: {
                            toolRow("Network Tools", systemImage: "network", detail: "DNS, port test, latency, SSH diagnosis, ping and traceroute")
                        }
                        NavigationLink {
                            TailscaleView()
                        } label: {
                            toolRow("Tailscale", systemImage: "point.3.connected.trianglepath.dotted", detail: "Import tailnet devices as SSH servers")
                        }
                    } header: {
                        Text("Network")
                    } footer: {
                        Text("Network tools work on this device; ping, traceroute and remote interfaces run over the monitor session's SSH connection.")
                    }
                }
                .listStyle(.insetGrouped)
                .navigationTitle(store.machineRedacted == .all ? String(localized: "Server") : machine.name)
                .navigationBarTitleDisplayMode(.inline)
            } else {
                ContentUnavailableView {
                    Label("No Live Status", systemImage: "waveform.path.ecg")
                } description: {
                    Text("Enable Live Server Status in Settings and assign credentials to inspect real-time metrics.")
                }
                .appleGroupedBackground()
            }
        }
        .toolbar {
            if let onClose {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close", action: onClose)
                }
            }
        }
    }

    private func toolRow(_ title: LocalizedStringKey, systemImage: String, detail: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.body)
                .foregroundStyle(.tint)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }
}
