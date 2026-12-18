//
//  TamioServerStatusWidget.swift
//  TamioMobileWidgets
//
//  Home screen and Lock Screen widgets fed by the redacted App Group
//  snapshot: online state, CPU / memory / disk usage and the most recently
//  connected servers. A tap deep-links to the server's detail page.
//

import SwiftUI
import TamioNative
import WidgetKit

struct TamioServerStatusEntry: TimelineEntry {
    let date: Date
    let snapshot: TamioWidgetSnapshot?
}

struct TamioServerStatusProvider: TimelineProvider {
    func placeholder(in context: Context) -> TamioServerStatusEntry {
        TamioServerStatusEntry(date: Date(), snapshot: .widgetPlaceholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (TamioServerStatusEntry) -> Void) {
        let snapshot = TamioWidgetSnapshotStore.load() ?? .widgetPlaceholder
        completion(TamioServerStatusEntry(date: Date(), snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TamioServerStatusEntry>) -> Void) {
        let entry = TamioServerStatusEntry(date: Date(), snapshot: TamioWidgetSnapshotStore.load())
        let refresh = Date().addingTimeInterval(15 * 60)
        completion(Timeline(entries: [entry], policy: .after(refresh)))
    }
}

struct TamioServerStatusWidget: Widget {
    /// Must match WidgetSnapshotPublisher.widgetKind in the app.
    static let kind = "TamioServerStatusWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: TamioServerStatusProvider()) { entry in
            TamioServerStatusWidgetView(entry: entry)
        }
        .configurationDisplayName("Server Status")
        .description("Live CPU, memory and disk usage of your servers, and the ones you connected to recently.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

struct TamioServerStatusWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TamioServerStatusEntry

    private var servers: [TamioWidgetServer] {
        entry.snapshot?.orderedServers ?? []
    }

    private var primary: TamioWidgetServer? {
        servers.first
    }

    var body: some View {
        Group {
            switch family {
            case .systemSmall:
                smallView
            case .systemMedium:
                mediumView
            case .accessoryRectangular:
                accessoryView
            default:
                smallView
            }
        }
        .containerBackground(for: .widget) { WidgetBackdrop() }
        .widgetURL(primary.flatMap { TamioDeepLink.serverDetail($0.id).url })
    }

    // MARK: - Small

    @ViewBuilder private var smallView: some View {
        if let server = primary {
            VStack(alignment: .leading, spacing: 8) {
                header(server)
                Spacer(minLength: 0)
                usageRow(title: "CPU", value: server.cpuPercent)
                usageRow(title: "Memory", value: server.memoryPercent)
                usageRow(title: "Disk", value: server.diskPercent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            emptyView
        }
    }

    // MARK: - Medium

    @ViewBuilder private var mediumView: some View {
        if servers.isEmpty {
            emptyView
        } else {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("Servers")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let snapshot = entry.snapshot {
                        Text("\(snapshot.onlineCount) online")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(servers.prefix(3)) { server in
                    Link(destination: TamioDeepLink.serverDetail(server.id).url ?? fallbackURL) {
                        mediumRow(server)
                    }
                }
                if servers.count > 3 {
                    Text("+\(servers.count - 3)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var fallbackURL: URL {
        URL(string: "tamio://")!
    }

    private func mediumRow(_ server: TamioWidgetServer) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(server.isOnline ? Color.green : Color.secondary.opacity(0.4))
                .frame(width: 8, height: 8)
            Text(server.name)
                .font(.caption.weight(.medium))
                .lineLimit(1)
            Spacer(minLength: 4)
            if server.isOnline {
                HStack(spacing: 4) {
                    metricChip("CPU", server.cpuPercent)
                    metricChip("MEM", server.memoryPercent)
                    metricChip("DISK", server.diskPercent)
                }
            } else {
                Text(server.isOnline ? "" : "Offline")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Lock Screen

    @ViewBuilder private var accessoryView: some View {
        if let server = primary {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: server.isOnline ? "circle.fill" : "circle")
                        .font(.system(size: 7))
                        .foregroundStyle(server.isOnline ? .green : .secondary)
                    Text(server.name)
                        .font(.headline)
                        .lineLimit(1)
                }
                if server.isOnline {
                    Text("CPU \(percentText(server.cpuPercent)) · MEM \(percentText(server.memoryPercent))")
                        .font(.caption2)
                        .lineLimit(1)
                    Text("Disk \(percentText(server.diskPercent))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Offline")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text("No servers yet")
                .font(.caption)
        }
    }

    // MARK: - Pieces

    private func header(_ server: TamioWidgetServer) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle()
                .fill(server.isOnline ? Color.green : Color.secondary.opacity(0.4))
                .frame(width: 9, height: 9)
            Text(server.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }

    private func usageRow(title: LocalizedStringKey, value: Int?) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
            ProgressView(value: Double(value ?? 0), total: 100)
                .tint(tint(for: value))
            Text(value.map { "\($0)%" } ?? "—")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 32, alignment: .trailing)
        }
    }

    private func metricChip(_ title: LocalizedStringKey, _ value: Int?) -> some View {
        HStack(spacing: 2) {
            Text(title).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            Text(value.map { "\($0)%" } ?? "—").font(.system(size: 9).monospacedDigit())
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(Color.primary.opacity(0.06), in: Capsule())
    }

    private func percentText(_ value: Int?) -> String {
        value.map { "\($0)%" } ?? "—"
    }

    private func tint(for value: Int?) -> Color {
        guard let value else { return .secondary }
        if value >= 90 { return .red }
        if value >= 75 { return .orange }
        return .accentColor
    }

    private var emptyView: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: "server.rack")
                .foregroundStyle(.secondary)
            Text("No servers yet")
                .font(.caption.weight(.semibold))
            Text("Open Tamio to add a server.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

private struct WidgetBackdrop: View {
    var body: some View {
        Color(.systemBackground)
    }
}

extension TamioWidgetSnapshot {
    /// Sample content shown while the widget gallery renders a placeholder.
    static let widgetPlaceholder = TamioWidgetSnapshot(
        generatedAt: Date(timeIntervalSince1970: 0),
        servers: [
            TamioWidgetServer(id: UUID(), name: "Prod Web", address: "10.0.0.2:22", isOnline: true,
                              cpuPercent: 12, memoryPercent: 45, diskPercent: 61),
            TamioWidgetServer(id: UUID(), name: "NAS", address: "192.168.1.8:22", isOnline: false),
        ],
        recentServerIDs: []
    )
}
