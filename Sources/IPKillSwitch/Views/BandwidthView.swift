import SwiftUI
import Charts
import AppKit
import UniformTypeIdentifiers

enum DailyRangeFilter: String, CaseIterable, Identifiable {
    case days7 = "7 Days"
    case days14 = "14 Days"
    case days30 = "30 Days"
    case all = "All"

    var id: String { rawValue }

    var maxDays: Int {
        switch self {
        case .days7: return 7
        case .days14: return 14
        case .days30: return 30
        case .all: return 0
        }
    }
}

private struct SpeedChartPoint: Identifiable {
    let id = UUID()
    let time: Date
    let direction: String
    let megabytesPerSec: Double
}

private struct DailyBarPoint: Identifiable {
    let id: String
    let dateLabel: String
    let direction: String
    let megabytes: Double
}

private struct HourlyBarPoint: Identifiable {
    let id: String
    let hourLabel: String
    let direction: String
    let megabytes: Double
}

private final class BandwidthViewModel: ObservableObject {
    @Published var rangeFilter: DailyRangeFilter = .days7
    @Published var selectedDateKey: String? = nil
    @Published var showResetConfirm = false
}

struct BandwidthView: View {
    @EnvironmentObject var appState: AppState
    @StateObject private var vm = BandwidthViewModel()

    private var filteredRecordsAscending: [DailyTelemetryRecord] {
        let asc = appState.dailyTelemetry.sorted { $0.dateKey < $1.dateKey }
        if vm.rangeFilter.maxDays > 0 && asc.count > vm.rangeFilter.maxDays {
            return Array(asc.suffix(vm.rangeFilter.maxDays))
        }
        return asc
    }

    private var filteredRecordsDescending: [DailyTelemetryRecord] {
        filteredRecordsAscending.reversed()
    }

    private var inspectedDay: DailyTelemetryRecord {
        if let key = vm.selectedDateKey, let found = appState.dailyTelemetry.first(where: { $0.dateKey == key }) {
            return found
        }
        return appState.todayTelemetry
    }

    private var liveSpeedPoints: [SpeedChartPoint] {
        var pts: [SpeedChartPoint] = []
        pts.reserveCapacity(appState.metricsHistory.count * 2)
        for snap in appState.metricsHistory {
            pts.append(SpeedChartPoint(
                time: snap.timestamp,
                direction: "Download",
                megabytesPerSec: snap.downloadBytesPerSec / (1024.0 * 1024.0)
            ))
            pts.append(SpeedChartPoint(
                time: snap.timestamp,
                direction: "Upload",
                megabytesPerSec: snap.uploadBytesPerSec / (1024.0 * 1024.0)
            ))
        }
        return pts
    }

    private var dailyBarPoints: [DailyBarPoint] {
        var pts: [DailyBarPoint] = []
        for rec in filteredRecordsAscending {
            pts.append(DailyBarPoint(
                id: "\(rec.dateKey)-dl",
                dateLabel: rec.shortDisplayDate,
                direction: "Download",
                megabytes: Double(rec.downloadBytes) / (1024.0 * 1024.0)
            ))
            pts.append(DailyBarPoint(
                id: "\(rec.dateKey)-ul",
                dateLabel: rec.shortDisplayDate,
                direction: "Upload",
                megabytes: Double(rec.uploadBytes) / (1024.0 * 1024.0)
            ))
        }
        return pts
    }

    private var hourlyBarPoints: [HourlyBarPoint] {
        var pts: [HourlyBarPoint] = []
        for h in 0..<24 {
            let bucket = inspectedDay.hourlyBuckets[h]
            let dlMB = Double(bucket?.downloadBytes ?? 0) / (1024.0 * 1024.0)
            let ulMB = Double(bucket?.uploadBytes ?? 0) / (1024.0 * 1024.0)
            let label = String(format: "%02d", h)
            pts.append(HourlyBarPoint(id: "\(h)-dl", hourLabel: label, direction: "Download", megabytes: dlMB))
            pts.append(HourlyBarPoint(id: "\(h)-ul", hourLabel: label, direction: "Upload", megabytes: ulMB))
        }
        return pts
    }

    private var periodTotalDownload: UInt64 {
        filteredRecordsAscending.reduce(0) { $0 &+ $1.downloadBytes }
    }

    private var periodTotalUpload: UInt64 {
        filteredRecordsAscending.reduce(0) { $0 &+ $1.uploadBytes }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                // Top Live & Today KPI Strip
                HStack(spacing: 12) {
                    BandwidthKPICard(
                        title: "Download",
                        primaryValue: TelemetryFormatter.speed(appState.latestMetrics.downloadBytesPerSec),
                        secondaryLabel: "Today: \(TelemetryFormatter.bytes(appState.todayTelemetry.downloadBytes))",
                        icon: "arrow.down.circle.fill",
                        color: .blue
                    )
                    BandwidthKPICard(
                        title: "Upload",
                        primaryValue: TelemetryFormatter.speed(appState.latestMetrics.uploadBytesPerSec),
                        secondaryLabel: "Today: \(TelemetryFormatter.bytes(appState.todayTelemetry.uploadBytes))",
                        icon: "arrow.up.circle.fill",
                        color: .purple
                    )
                    BandwidthKPICard(
                        title: "Today Avg Speed",
                        primaryValue: "↓ \(TelemetryFormatter.speed(appState.todayTelemetry.avgDownloadSpeed))",
                        secondaryLabel: "↑ \(TelemetryFormatter.speed(appState.todayTelemetry.avgUploadSpeed))  •  Active ↓ \(TelemetryFormatter.speed(appState.todayTelemetry.avgActiveDownloadSpeed))",
                        icon: "gauge.with.dots.needle.50percent",
                        color: .teal
                    )
                    BandwidthKPICard(
                        title: "Today Peak Speed",
                        primaryValue: "↓ \(TelemetryFormatter.speed(appState.todayTelemetry.peakDownloadSpeed))",
                        secondaryLabel: "↑ \(TelemetryFormatter.speed(appState.todayTelemetry.peakUploadSpeed))  •  \(TelemetryFormatter.duration(appState.todayTelemetry.monitoredSeconds))",
                        icon: "bolt.fill",
                        color: .orange
                    )
                }

                // Live Throughput & Hourly Breakdown side-by-side
                HStack(spacing: 16) {
                    // Live Speed Chart
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("Live Network Throughput (MB/s)", systemImage: "waveform.path.ecg")
                                .font(.headline)
                            Spacer()
                            HStack(spacing: 10) {
                                Label("DL", systemImage: "circle.fill")
                                    .font(.caption2)
                                    .foregroundColor(.blue)
                                Label("UL", systemImage: "circle.fill")
                                    .font(.caption2)
                                    .foregroundColor(.purple)
                            }
                        }

                        Chart(liveSpeedPoints) { pt in
                            AreaMark(
                                x: .value("Time", pt.time),
                                y: .value("MB/s", pt.megabytesPerSec)
                            )
                            .foregroundStyle(by: .value("Direction", pt.direction))
                            .opacity(0.18)

                            LineMark(
                                x: .value("Time", pt.time),
                                y: .value("MB/s", pt.megabytesPerSec)
                            )
                            .foregroundStyle(by: .value("Direction", pt.direction))
                            .lineStyle(StrokeStyle(lineWidth: 2))
                        }
                        .chartForegroundStyleScale(["Download": Color.blue, "Upload": Color.purple])
                        .chartLegend(.hidden)
                        .chartYAxis {
                            AxisMarks(position: .leading)
                        }
                        .frame(height: 175)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))

                    // Hourly Breakdown Chart
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("Hourly Usage — \(inspectedDay.dateKey) (MB)", systemImage: "clock")
                                .font(.headline)
                            Spacer()
                            if vm.selectedDateKey != nil && vm.selectedDateKey != appState.todayTelemetry.dateKey {
                                Button("Today") {
                                    vm.selectedDateKey = appState.todayTelemetry.dateKey
                                }
                                .controlSize(.small)
                            }
                        }

                        Chart(hourlyBarPoints) { pt in
                            BarMark(
                                x: .value("Hour", pt.hourLabel),
                                y: .value("MB", pt.megabytes)
                            )
                            .foregroundStyle(by: .value("Direction", pt.direction))
                        }
                        .chartForegroundStyleScale(["Download": Color.blue, "Upload": Color.purple])
                        .chartLegend(.hidden)
                        .chartXAxis {
                            AxisMarks(values: ["00", "04", "08", "12", "16", "20", "23"])
                        }
                        .frame(height: 175)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
                }

                // Daily History Chart & Controls
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        Label("Daily Download & Upload History", systemImage: "calendar")
                            .font(.headline)

                        Spacer()

                        Text("Period Total: ↓ \(TelemetryFormatter.bytes(periodTotalDownload))  ↑ \(TelemetryFormatter.bytes(periodTotalUpload))")
                            .font(.caption.monospacedDigit())
                            .foregroundColor(.secondary)

                        Picker("Range", selection: $vm.rangeFilter) {
                            ForEach(DailyRangeFilter.allCases) { r in
                                Text(r.rawValue).tag(r)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 240)

                        Button {
                            exportCSV()
                        } label: {
                            Label("Export CSV", systemImage: "square.and.arrow.up")
                        }
                        .controlSize(.small)

                        Button {
                            appState.revealTelemetryFileInFinder()
                        } label: {
                            Label("Data File", systemImage: "folder")
                        }
                        .controlSize(.small)
                        .help(appState.telemetryStoragePath)

                        Button("Reset Today") {
                            vm.showResetConfirm = true
                        }
                        .controlSize(.small)
                        .foregroundColor(.orange)
                    }

                    if !dailyBarPoints.isEmpty {
                        Chart(dailyBarPoints) { pt in
                            BarMark(
                                x: .value("Day", pt.dateLabel),
                                y: .value("MB", pt.megabytes)
                            )
                            .foregroundStyle(by: .value("Direction", pt.direction))
                            .position(by: .value("Direction", pt.direction))
                        }
                        .chartForegroundStyleScale(["Download": Color.blue, "Upload": Color.purple])
                        .chartYAxisLabel("MB")
                        .frame(height: 185)
                    }

                    Divider()

                    // Daily Table Header
                    HStack {
                        Text("Date").frame(width: 96, alignment: .leading)
                        Text("Download").frame(width: 90, alignment: .trailing)
                        Text("Upload").frame(width: 90, alignment: .trailing)
                        Text("Total").frame(width: 90, alignment: .trailing)
                        Text("Avg DL").frame(width: 90, alignment: .trailing)
                        Text("Avg UL").frame(width: 90, alignment: .trailing)
                        Text("Peak DL").frame(width: 90, alignment: .trailing)
                        Text("Peak UL").frame(width: 90, alignment: .trailing)
                        Spacer()
                        Text("Tracked").frame(width: 72, alignment: .trailing)
                    }
                    .font(.caption.bold())
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 8)

                    VStack(spacing: 4) {
                        ForEach(filteredRecordsDescending) { rec in
                            let isSelected = (vm.selectedDateKey ?? appState.todayTelemetry.dateKey) == rec.dateKey
                            HStack {
                                HStack(spacing: 4) {
                                    Text(rec.dateKey)
                                        .font(.system(.caption, design: .monospaced).bold())
                                    if rec.dateKey == appState.todayTelemetry.dateKey {
                                        Text("Today")
                                            .font(.system(size: 9, weight: .bold))
                                            .padding(.horizontal, 4)
                                            .padding(.vertical, 1)
                                            .background(Color.blue.opacity(0.18))
                                            .foregroundColor(.blue)
                                            .clipShape(Capsule())
                                    }
                                }
                                .frame(width: 96, alignment: .leading)

                                Text(TelemetryFormatter.bytes(rec.downloadBytes))
                                    .foregroundColor(.blue)
                                    .frame(width: 90, alignment: .trailing)
                                Text(TelemetryFormatter.bytes(rec.uploadBytes))
                                    .foregroundColor(.purple)
                                    .frame(width: 90, alignment: .trailing)
                                Text(TelemetryFormatter.bytes(rec.totalNetworkBytes))
                                    .fontWeight(.semibold)
                                    .frame(width: 90, alignment: .trailing)
                                Text(TelemetryFormatter.speed(rec.avgDownloadSpeed))
                                    .foregroundColor(.secondary)
                                    .frame(width: 90, alignment: .trailing)
                                Text(TelemetryFormatter.speed(rec.avgUploadSpeed))
                                    .foregroundColor(.secondary)
                                    .frame(width: 90, alignment: .trailing)
                                Text(TelemetryFormatter.speed(rec.peakDownloadSpeed))
                                    .foregroundColor(.secondary)
                                    .frame(width: 90, alignment: .trailing)
                                Text(TelemetryFormatter.speed(rec.peakUploadSpeed))
                                    .foregroundColor(.secondary)
                                    .frame(width: 90, alignment: .trailing)
                                Spacer()
                                Text(TelemetryFormatter.duration(rec.monitoredSeconds))
                                    .foregroundColor(.secondary)
                                    .frame(width: 72, alignment: .trailing)
                            }
                            .font(.system(.caption, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
                            )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                vm.selectedDateKey = rec.dateKey
                            }
                        }
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
            }
            .padding(16)
        }
        .alert("Reset Today's Counters?", isPresented: $vm.showResetConfirm) {
            Button("Reset Today", role: .destructive) {
                appState.resetTodayTelemetry()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This clears today's recorded download, upload, and speed counters while keeping previous days intact.")
        }
    }

    private func exportCSV() {
        let panel = NSSavePanel()
        panel.title = "Export Daily Bandwidth & System Telemetry"
        panel.nameFieldStringValue = "ipkillswitch-daily-telemetry.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        if panel.runModal() == .OK, let url = panel.url {
            let csv = appState.exportDailyTelemetryCSV()
            try? csv.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

private struct BandwidthKPICard: View {
    let title: String
    let primaryValue: String
    let secondaryLabel: String
    let icon: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.caption.bold())
                    .foregroundColor(.secondary)
                Spacer()
                Image(systemName: icon)
                    .foregroundColor(color)
            }
            Text(primaryValue)
                .font(.system(.title3, design: .monospaced).bold())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(secondaryLabel)
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
    }
}
