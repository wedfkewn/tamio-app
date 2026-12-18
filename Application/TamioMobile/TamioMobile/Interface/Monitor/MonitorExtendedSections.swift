//
//  MonitorExtendedSections.swift
//  TamioMobile
//
//  The slow readings under the monitor dashboard: CPU temperature and
//  frequency with their trend, GPU temperature, who is logged in, disk
//  SMART health and the hardware the server runs on. Unknown is shown as
//  unknown, an answer of "none" as none.
//

import Charts
import MachineStatus
import MachineStatusView
import SwiftUI
import TamioDesign
import TamioModule

struct MonitorExtendedSections: View {
    @ObservedObject var session: MonitorSession

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            TemperatureCard(session: session)
            OnlineUsersCard(session: session)
            SmartHealthCard(session: session)
            HardwareCard(session: session)
        }
    }
}

// MARK: - Shared pieces

private struct ExtendedCard<Content: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tint)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct ExtendedRow: View {
    let label: LocalizedStringKey
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .font(.subheadline.weight(.medium))
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}

private struct TrendPoint: Identifiable {
    let id: Int
    let date: Date
    let value: Double
}

private func trendPoints(timestamps: [Date], series: [Double?]) -> [TrendPoint] {
    zip(timestamps, series).enumerated().compactMap { index, pair in
        guard let value = pair.1, value.isFinite else { return nil }
        return TrendPoint(id: index, date: pair.0, value: value)
    }
}

// MARK: - Temperature & frequency

private struct TemperatureCard: View {
    @ObservedObject var session: MonitorSession

    private var extended: ServerStatus.ExtendedMetrics? { session.status.extended }
    private var temperaturePoints: [TrendPoint] {
        trendPoints(timestamps: session.history.timestamps, series: session.history.cpuTemperature)
    }
    private var frequencyPoints: [TrendPoint] {
        trendPoints(timestamps: session.history.timestamps, series: session.history.cpuFrequencyMHz)
    }
    private var gpuTemperature: Double? {
        extended?.gpuTemperatureCelsius ?? session.status.graphics?.units.compactMap(\.temperature).max().map { Double($0) }
    }

    var body: some View {
        ExtendedCard(title: "Temperature & Frequency", systemImage: "thermometer.medium") {
            if let extended {
                HStack(alignment: .top, spacing: 12) {
                    metric("CPU Temperature", value: formattedTemperature(extended.cpuTemperatureCelsius), systemImage: "cpu")
                    Divider()
                    metric("CPU Frequency", value: formattedFrequency(extended.cpuFrequencyMHz), systemImage: "speedometer")
                    Divider()
                    metric("GPU Temperature", value: formattedTemperature(gpuTemperature), systemImage: "computermouse")
                }

                if temperaturePoints.count > 1 {
                    temperatureChart
                } else if extended.cpuTemperatureCelsius == nil {
                    Text("This server does not report a CPU temperature.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if frequencyPoints.count > 1 {
                    frequencyChart
                }

                let sensors = extended.sensors.sorted { $0.celsius > $1.celsius }
                if !sensors.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Sensors")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(sensors.prefix(8)) { sensor in
                            ExtendedRow(label: LocalizedStringKey(sensor.name),
                                        value: String(format: "%.1f °C", sensor.celsius))
                        }
                        if sensors.count > 8 {
                            Text(String(format: String(localized: "+%lld more sensors"), Int64(sensors.count - 8)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                Text("Waiting for the extended reading…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func metric(_ title: LocalizedStringKey, value: String, systemImage: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: systemImage)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var temperatureChart: some View {
        Chart(temperaturePoints) { point in
            AreaMark(x: .value("Time", point.date), y: .value("Temperature", point.value))
                .interpolationMethod(.catmullRom)
                .foregroundStyle(LinearGradient(colors: [.orange.opacity(0.28), .orange.opacity(0.02)],
                                                startPoint: .top, endPoint: .bottom))
            LineMark(x: .value("Time", point.date), y: .value("Temperature", point.value))
                .interpolationMethod(.catmullRom)
                .foregroundStyle(.orange)
        }
        .chartYAxisLabel("°C")
        .frame(height: 120)
        .accessibilityLabel("CPU temperature history")
    }

    private var frequencyChart: some View {
        Chart(frequencyPoints) { point in
            LineMark(x: .value("Time", point.date), y: .value("Frequency", point.value))
                .interpolationMethod(.catmullRom)
                .foregroundStyle(.blue)
        }
        .chartYAxisLabel("MHz")
        .frame(height: 100)
        .accessibilityLabel("CPU frequency history")
    }
}

private func formattedTemperature(_ value: Double?) -> String {
    guard let value else { return "—" }
    return String(format: "%.1f °C", value)
}

private func formattedFrequency(_ mhz: Double?) -> String {
    guard let mhz else { return "—" }
    return mhz >= 1000 ? String(format: "%.2f GHz", mhz / 1000) : String(format: "%.0f MHz", mhz)
}

// MARK: - Online users

private struct OnlineUsersCard: View {
    @ObservedObject var session: MonitorSession

    var body: some View {
        let users = session.status.extended?.onlineUsers
        ExtendedCard(title: "Online Users", systemImage: "person.2") {
            if let users {
                if users.isEmpty {
                    Text("who reported no logged-in users.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(users) { user in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: "person.fill")
                                .font(.caption)
                                .foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(user.name)
                                    .font(.subheadline.weight(.semibold))
                                Text(verbatim: user.host == nil ? user.terminal : "\(user.terminal) · \(user.host ?? "")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Text(user.since)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }
            } else {
                Text("Waiting for the extended reading…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - SMART

private struct SmartHealthCard: View {
    @ObservedObject var session: MonitorSession

    var body: some View {
        ExtendedCard(title: "Disk Health (SMART)", systemImage: "externaldrive.badge.checkmark") {
            switch session.status.smartHealth {
            case .none:
                Text("SMART has not been sampled yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .some(.unknown):
                Text("The server did not answer the SMART probe.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .some(.missing):
                Text("smartctl is not installed on this server.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .some(.noPermission):
                Text("This user cannot read the disks' SMART data.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case let .some(.answered(disks)):
                if disks.isEmpty {
                    Text("No disk reported a SMART health verdict.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(disks) { disk in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: disk.healthy ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(disk.healthy ? Color.green : Color.red)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(disk.device)
                                    .font(.subheadline.weight(.medium).monospaced())
                                if let detail = disk.detail, !detail.isEmpty {
                                    Text(detail)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 8)
                            Text(disk.healthy ? LocalizedStringKey("Healthy") : LocalizedStringKey("Failing"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(disk.healthy ? Color.green : Color.red)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Hardware

private struct HardwareCard: View {
    @ObservedObject var session: MonitorSession

    var body: some View {
        ExtendedCard(title: "Hardware", systemImage: "server.rack") {
            if let hardware = session.status.extended?.hardware {
                VStack(alignment: .leading, spacing: 8) {
                    ExtendedRow(label: "CPU Model", value: value(hardware.cpuModel))
                    ExtendedRow(label: "Kernel", value: value(hardware.kernelRelease))
                    ExtendedRow(label: "Architecture", value: value(hardware.architecture))
                    ExtendedRow(label: "Vendor", value: value(hardware.vendor))
                    ExtendedRow(label: "Product", value: value(hardware.product))
                    ExtendedRow(label: "Board", value: value(hardware.board))
                }
            } else if session.status.extended != nil {
                Text("This server did not report its hardware details.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Waiting for the extended reading…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func value(_ text: String?) -> String {
        guard let text, !text.isEmpty else { return "—" }
        return text
    }
}
