//
//  MonitorAlertsView.swift
//  TamioMobile
//
//  Threshold alerts for one server: CPU, memory, disk and CPU temperature,
//  plus the cadence of the slow probes. Alerts highlight the monitor page
//  and appear in the fleet overview; everything is stored per server.
//

import MachineStatus
import MachineStatusView
import SwiftUI
import TamioDesign
import TamioModule

// MARK: - Banner

/// Shown at the top of the monitor when a reading is above its threshold.
struct MonitorAlertBanner: View {
    let alerts: [MonitorAlert]

    var body: some View {
        if !alerts.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(alerts) { alert in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Text(monitorAlertText(alert))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.red.opacity(0.3), lineWidth: 1))
            .accessibilityElement(children: .combine)
        }
    }
}

func monitorAlertText(_ alert: MonitorAlert) -> String {
    switch alert.metric {
    case .cpu:
        return String(format: String(localized: "CPU usage %.0f%% is above the %.0f%% threshold."), alert.value, alert.threshold)
    case .memory:
        return String(format: String(localized: "Memory usage %.0f%% is above the %.0f%% threshold."), alert.value, alert.threshold)
    case .disk:
        return String(format: String(localized: "Disk usage %.0f%% is above the %.0f%% threshold."), alert.value, alert.threshold)
    case .temperature:
        return String(format: String(localized: "CPU temperature %.0f°C is above the %.0f°C threshold."), alert.value, alert.threshold)
    }
}

func monitorAlertShortText(_ alert: MonitorAlert) -> String {
    switch alert.metric {
    case .cpu: return String(format: String(localized: "CPU %.0f%%"), alert.value)
    case .memory: return String(format: String(localized: "Memory %.0f%%"), alert.value)
    case .disk: return String(format: String(localized: "Disk %.0f%%"), alert.value)
    case .temperature: return String(format: String(localized: "%.0f°C"), alert.value)
    }
}

// MARK: - Settings sheet

struct MonitorAlertsView: View {
    @ObservedObject var session: MonitorSession
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var center = MonitorThresholdCenter.shared

    @State private var thresholds = MonitorThresholds()
    @State private var extendedInterval: Double = MonitorCadence.defaultExtendedInterval
    @State private var smartInterval: Double = MonitorCadence.defaultSmartInterval
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                thresholdRow("CPU Usage", keyPath: \.cpuPercent, defaultValue: 80, range: 1 ... 100, unit: "%")
                thresholdRow("Memory Usage", keyPath: \.memoryPercent, defaultValue: 80, range: 1 ... 100, unit: "%")
                thresholdRow("Disk Usage", keyPath: \.diskPercent, defaultValue: 90, range: 1 ... 100, unit: "%")
                thresholdRow("CPU Temperature", keyPath: \.cpuTemperatureCelsius, defaultValue: 80, range: 20 ... 120, unit: "°C")
            } header: {
                Text("Thresholds")
            } footer: {
                Text("The monitor page highlights a reading above its threshold and the home overview lists the server. A metric the server does not report raises no alert.")
            }

            Section {
                Stepper(value: $extendedInterval, in: MonitorCadence.extendedRange, step: 5) {
                    Text(String(format: String(localized: "Extended readings every %lld s"), Int64(extendedInterval)))
                }
                Stepper(value: $smartInterval, in: MonitorCadence.smartRange, step: 30) {
                    Text(String(format: String(localized: "SMART health every %lld s"), Int64(smartInterval)))
                }
            } header: {
                Text("Sampling")
            } footer: {
                Text("Temperatures, frequency, users and hardware are read on this slower clock; SMART on a slower one still, because smartctl can wake a sleeping disk. Both only run while a monitor page is open.")
            }
        }
        .navigationTitle("Monitor Alerts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    center.save(thresholds, for: session.machine.id)
                    MonitorCadence.setExtendedInterval(extendedInterval)
                    MonitorCadence.setSmartInterval(smartInterval)
                    session.reevaluateRefreshDelay()
                    dismiss()
                }
            }
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            thresholds = center.thresholds(for: session.machine.id)
            extendedInterval = MonitorCadence.extendedInterval()
            smartInterval = MonitorCadence.smartInterval()
        }
    }

    @ViewBuilder
    private func thresholdRow(_ title: LocalizedStringKey, keyPath: WritableKeyPath<MonitorThresholds, Double?>,
                              defaultValue: Double, range: ClosedRange<Double>, unit: String) -> some View {
        let value = thresholds[keyPath: keyPath]
        let enabled = Binding<Bool>(
            get: { thresholds[keyPath: keyPath] != nil },
            set: { on in thresholds[keyPath: keyPath] = on ? defaultValue : nil }
        )
        Toggle(isOn: enabled) {
            HStack {
                Text(title)
                Spacer()
                if let value {
                    Text(String(format: "%.0f %@", value, unit))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        if value != nil {
            Slider(
                value: Binding(
                    get: { thresholds[keyPath: keyPath] ?? defaultValue },
                    set: { thresholds[keyPath: keyPath] = $0 }
                ),
                in: range,
                step: 1
            )
        }
    }
}

// MARK: - Fleet overview

/// Lists the servers whose latest reading crossed a threshold. Empty when
/// no server has thresholds set or none is over them.
struct MonitorFleetAlertsCard: View {
    let sessions: [MonitorSession]
    @ObservedObject private var center = MonitorThresholdCenter.shared

    private struct Row: Identifiable {
        let id: UUID
        let name: String
        let alerts: [MonitorAlert]
    }

    private var rows: [Row] {
        _ = center.revision
        return sessions.compactMap { session in
            let thresholds = center.thresholds(for: session.machine.id)
            guard thresholds.isEnabled else { return nil }
            let alerts = MonitorAlertEvaluator.evaluate(status: session.status, thresholds: thresholds)
            guard !alerts.isEmpty else { return nil }
            return Row(id: session.id, name: session.machine.name, alerts: alerts)
        }
    }

    var body: some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Label("Threshold Alerts", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.red)
                ForEach(rows) { row in
                    HStack(alignment: .firstTextBaseline) {
                        Text(row.name)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(row.alerts.map(monitorAlertShortText).joined(separator: " · "))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.red.opacity(0.25), lineWidth: 1))
        }
    }
}
