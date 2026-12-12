import SwiftUI
import Charts

private struct ResourceLinePoint: Identifiable {
    let id = UUID()
    let time: Date
    let series: String
    let value: Double
}

private final class SystemMonitorViewModel: ObservableObject {
    @Published var selectedBehaviorFilter: BehaviorCategory? = nil
}

struct SystemMonitorView: View {
    @EnvironmentObject var appState: AppState
    @StateObject private var vm = SystemMonitorViewModel()

    private var snap: SystemMetricsSnapshot {
        appState.latestMetrics
    }

    private var cpuPoints: [ResourceLinePoint] {
        var pts: [ResourceLinePoint] = []
        pts.reserveCapacity(appState.metricsHistory.count * 2)
        for item in appState.metricsHistory {
            pts.append(ResourceLinePoint(time: item.timestamp, series: "Total", value: item.cpuTotalPercent))
            pts.append(ResourceLinePoint(time: item.timestamp, series: "System", value: item.cpuSystemPercent))
        }
        return pts
    }

    private var ramPoints: [ResourceLinePoint] {
        appState.metricsHistory.map {
            ResourceLinePoint(time: $0.timestamp, series: "RAM %", value: $0.ramUsedPercent)
        }
    }

    private var filteredBehaviorEvents: [SystemBehaviorEvent] {
        guard let filter = vm.selectedBehaviorFilter else { return appState.behaviorEvents }
        return appState.behaviorEvents.filter { $0.category == filter }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                // Top Hardware KPI Strip
                HStack(spacing: 12) {
                    InfraCard(
                        title: "CPU Usage",
                        value: String(format: "%.1f%%", snap.cpuTotalPercent),
                        subtitle: String(format: "User %.1f%% • Sys %.1f%% • %d cores", snap.cpuUserPercent, snap.cpuSystemPercent, snap.cpuCoreCount),
                        footer: String(format: "Load Avg: %.2f, %.2f, %.2f", snap.loadAvg1m, snap.loadAvg5m, snap.loadAvg15m),
                        progress: snap.cpuTotalPercent / 100.0,
                        color: cpuColor(snap.cpuTotalPercent),
                        icon: "cpu"
                    )

                    InfraCard(
                        title: "Memory (RAM)",
                        value: String(format: "%.1f%%", snap.ramUsedPercent),
                        subtitle: "\(TelemetryFormatter.bytes(snap.ramUsedBytes)) / \(TelemetryFormatter.bytes(snap.ramTotalBytes))",
                        footer: "App \(TelemetryFormatter.bytes(snap.ramAppBytes)) • Wired \(TelemetryFormatter.bytes(snap.ramWiredBytes)) • Swap \(TelemetryFormatter.bytes(snap.swapUsedBytes))",
                        progress: snap.ramUsedPercent / 100.0,
                        color: snap.memoryPressure.color,
                        icon: "memorychip",
                        badgeText: snap.memoryPressure.rawValue,
                        badgeColor: snap.memoryPressure.color
                    )

                    InfraCard(
                        title: "Storage & Disk I/O",
                        value: String(format: "%.1f%%", snap.diskUsedPercent),
                        subtitle: "\(TelemetryFormatter.bytes(snap.diskFreeBytes)) free of \(TelemetryFormatter.bytes(snap.diskTotalBytes))",
                        footer: "R: \(TelemetryFormatter.speed(snap.diskReadBytesPerSec)) • W: \(TelemetryFormatter.speed(snap.diskWriteBytesPerSec))",
                        progress: snap.diskUsedPercent / 100.0,
                        color: snap.diskUsedPercent >= 90 ? .red : (snap.diskUsedPercent >= 80 ? .orange : .blue),
                        icon: "internaldrive"
                    )

                    // Thermal & Power Card
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Thermal & Power")
                                .font(.caption.bold())
                                .foregroundColor(.secondary)
                            Spacer()
                            Image(systemName: snap.thermalState.icon)
                                .foregroundColor(snap.thermalState.color)
                        }

                        HStack(spacing: 6) {
                            Text(snap.thermalState.rawValue)
                                .font(.title3.bold())
                                .foregroundColor(snap.thermalState.color)
                            Spacer()
                            if let pct = snap.batteryPercent {
                                Label("\(pct)%", systemImage: snap.isCharging ? "battery.100.bolt" : "battery.75")
                                    .font(.caption.bold())
                                    .foregroundColor(pct <= 20 && !snap.isCharging ? .red : .primary)
                            } else {
                                Text(snap.powerSource)
                                    .font(.caption.bold())
                                    .foregroundColor(.secondary)
                            }
                        }

                        Text("Source: \(snap.powerSource)\(snap.isCharging ? " (Charging)" : "")")
                            .font(.caption2)
                            .foregroundColor(.secondary)

                        Spacer(minLength: 0)

                        Text("Uptime: \(TelemetryFormatter.duration(snap.uptimeSeconds))")
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
                }

                // Live CPU & RAM Charts
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("Live CPU Behavior (%)", systemImage: "waveform.path.ecg")
                                .font(.headline)
                            Spacer()
                            Text(String(format: "Today Avg: %.1f%% • Peak: %.1f%%", appState.todayTelemetry.avgCPUPercent, appState.todayTelemetry.cpuPeak))
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(.secondary)
                        }

                        Chart(cpuPoints) { pt in
                            AreaMark(
                                x: .value("Time", pt.time),
                                y: .value("CPU %", pt.value)
                            )
                            .foregroundStyle(by: .value("Series", pt.series))
                            .opacity(0.16)

                            LineMark(
                                x: .value("Time", pt.time),
                                y: .value("CPU %", pt.value)
                            )
                            .foregroundStyle(by: .value("Series", pt.series))
                            .lineStyle(StrokeStyle(lineWidth: 2))
                        }
                        .chartForegroundStyleScale(["Total": Color.orange, "System": Color.red])
                        .chartYScale(domain: 0...100)
                        .frame(height: 165)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("Live RAM Behavior (%)", systemImage: "memorychip")
                                .font(.headline)
                            Spacer()
                            Text(String(format: "Today Avg: %.1f%% • Peak: %.1f%%", appState.todayTelemetry.avgRAMPercent, appState.todayTelemetry.ramPercentPeak))
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(.secondary)
                        }

                        Chart(ramPoints) { pt in
                            AreaMark(
                                x: .value("Time", pt.time),
                                y: .value("RAM %", pt.value)
                            )
                            .foregroundStyle(Color.purple.opacity(0.18))

                            LineMark(
                                x: .value("Time", pt.time),
                                y: .value("RAM %", pt.value)
                            )
                            .foregroundStyle(Color.purple)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                        }
                        .chartYScale(domain: 0...100)
                        .frame(height: 165)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
                }

                // Top CPU & Top Memory Processes
                HStack(alignment: .top, spacing: 16) {
                    ProcessTopListCard(
                        title: "Top CPU Processes",
                        icon: "flame",
                        accent: .orange,
                        processes: appState.topCPUProcesses,
                        mode: .cpu
                    )

                    ProcessTopListCard(
                        title: "Top Memory Processes",
                        icon: "memorychip",
                        accent: .purple,
                        processes: appState.topMemoryProcesses,
                        mode: .memory
                    )
                }

                // Behavior & Anomaly Tracker
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("System Behavior & Anomaly Timeline", systemImage: "waveform.badge.exclamationmark")
                            .font(.headline)

                        Text("\(filteredBehaviorEvents.count)")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.18))
                            .clipShape(Capsule())

                        Spacer()

                        Picker("Category", selection: $vm.selectedBehaviorFilter) {
                            Text("All Events").tag(BehaviorCategory?.none)
                            ForEach(BehaviorCategory.allCases, id: \.self) { cat in
                                Text(cat.rawValue).tag(BehaviorCategory?.some(cat))
                            }
                        }
                        .frame(width: 170)

                        if !appState.behaviorEvents.isEmpty {
                            Button("Clear") {
                                appState.clearBehaviorEvents()
                            }
                            .controlSize(.small)
                        }
                    }

                    if filteredBehaviorEvents.isEmpty {
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                                .font(.title3)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("System behavior is nominal")
                                    .fontWeight(.medium)
                                Text("Sustained CPU spikes (>85%), high memory pressure (>88%), swap surges, thermal throttling, network spikes, and low disk warnings are automatically tracked here.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding(.vertical, 10)
                    } else {
                        VStack(spacing: 6) {
                            ForEach(filteredBehaviorEvents.prefix(25)) { event in
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: event.category.icon)
                                        .foregroundColor(event.category.color)
                                        .frame(width: 20)
                                        .padding(.top, 2)

                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(event.title)
                                                .font(.subheadline.bold())
                                            Text(event.category.rawValue)
                                                .font(.caption2.bold())
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1)
                                                .background(event.category.color.opacity(0.16))
                                                .foregroundColor(event.category.color)
                                                .clipShape(Capsule())
                                        }
                                        Text(event.detail)
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }

                                    Spacer()

                                    Text(event.timestamp, format: .dateTime.month().day().hour().minute().second())
                                        .font(.system(.caption2, design: .monospaced))
                                        .foregroundColor(.secondary)
                                }
                                .padding(8)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .windowBackgroundColor).opacity(0.55)))
                            }
                        }
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))

                // Daily Infrastructure Behavior Summary
                VStack(alignment: .leading, spacing: 10) {
                    Label("Daily Infrastructure Behavior Summary", systemImage: "calendar.badge.clock")
                        .font(.headline)

                    HStack {
                        Text("Date").frame(width: 96, alignment: .leading)
                        Text("Avg CPU").frame(width: 80, alignment: .trailing)
                        Text("Peak CPU").frame(width: 80, alignment: .trailing)
                        Text("Avg RAM").frame(width: 80, alignment: .trailing)
                        Text("Peak RAM").frame(width: 80, alignment: .trailing)
                        Text("Disk Read").frame(width: 90, alignment: .trailing)
                        Text("Disk Write").frame(width: 90, alignment: .trailing)
                        Spacer()
                        Text("Anomalies").frame(width: 75, alignment: .trailing)
                    }
                    .font(.caption.bold())
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 6)

                    VStack(spacing: 4) {
                        ForEach(appState.dailyTelemetry.prefix(14)) { rec in
                            HStack {
                                Text(rec.dateKey)
                                    .fontWeight(.semibold)
                                    .frame(width: 96, alignment: .leading)
                                Text(String(format: "%.1f%%", rec.avgCPUPercent))
                                    .frame(width: 80, alignment: .trailing)
                                Text(String(format: "%.1f%%", rec.cpuPeak))
                                    .foregroundColor(rec.cpuPeak >= 85 ? .orange : .primary)
                                    .frame(width: 80, alignment: .trailing)
                                Text(String(format: "%.1f%%", rec.avgRAMPercent))
                                    .frame(width: 80, alignment: .trailing)
                                Text(String(format: "%.1f%%", rec.ramPercentPeak))
                                    .foregroundColor(rec.ramPercentPeak >= 88 ? .red : .primary)
                                    .frame(width: 80, alignment: .trailing)
                                Text(TelemetryFormatter.bytes(rec.diskReadBytes))
                                    .foregroundColor(.secondary)
                                    .frame(width: 90, alignment: .trailing)
                                Text(TelemetryFormatter.bytes(rec.diskWriteBytes))
                                    .foregroundColor(.secondary)
                                    .frame(width: 90, alignment: .trailing)
                                Spacer()
                                Text("\(rec.anomalyCount)")
                                    .fontWeight(.bold)
                                    .foregroundColor(rec.anomalyCount > 0 ? .orange : .green)
                                    .frame(width: 75, alignment: .trailing)
                            }
                            .font(.system(.caption, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                        }
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
            }
            .padding(16)
        }
    }

    private func cpuColor(_ pct: Double) -> Color {
        if pct >= 85 { return .red }
        if pct >= 60 { return .orange }
        return .green
    }
}

private struct InfraCard: View {
    let title: String
    let value: String
    let subtitle: String
    let footer: String
    let progress: Double
    let color: Color
    let icon: String
    var badgeText: String? = nil
    var badgeColor: Color = .secondary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.caption.bold())
                    .foregroundColor(.secondary)
                Spacer()
                if let badge = badgeText {
                    Text(badge)
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(badgeColor.opacity(0.18))
                        .foregroundColor(badgeColor)
                        .clipShape(Capsule())
                }
                Image(systemName: icon)
                    .foregroundColor(color)
            }

            Text(value)
                .font(.system(.title3, design: .monospaced).bold())

            ProgressView(value: min(1.0, max(0.0, progress)))
                .tint(color)

            Text(subtitle)
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(1)

            Text(footer)
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
    }
}

private enum ProcessDisplayMode {
    case cpu
    case memory
}

private struct ProcessTopListCard: View {
    let title: String
    let icon: String
    let accent: Color
    let processes: [ProcessResourceInfo]
    let mode: ProcessDisplayMode

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon)
                .font(.headline)

            if processes.isEmpty {
                Text("Collecting process metrics...")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.vertical, 8)
            } else {
                VStack(spacing: 5) {
                    ForEach(processes) { proc in
                        HStack(spacing: 8) {
                            Text(proc.name)
                                .font(.caption.bold())
                                .lineLimit(1)
                            Text("PID \(proc.pid)")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundColor(.secondary)
                            Spacer()
                            if mode == .cpu {
                                Text(String(format: "%.1f%%", proc.cpuPercent))
                                    .font(.system(.caption, design: .monospaced).bold())
                                    .foregroundColor(proc.cpuPercent >= 50 ? .red : accent)
                                Text(TelemetryFormatter.bytes(proc.residentBytes))
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundColor(.secondary)
                                    .frame(width: 68, alignment: .trailing)
                            } else {
                                Text(TelemetryFormatter.bytes(proc.residentBytes))
                                    .font(.system(.caption, design: .monospaced).bold())
                                    .foregroundColor(accent)
                                Text(String(format: "%.1f%%", proc.memoryPercent))
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundColor(.secondary)
                                    .frame(width: 48, alignment: .trailing)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }
}
