import SwiftUI
import Charts
import AppKit
import UniformTypeIdentifiers

enum SystemSubTab: String, CaseIterable, Identifiable {
    case dailyBandwidth
    case infrastructure

    var id: String { rawValue }
}

enum DailyRangeOption: String, CaseIterable, Identifiable {
    case days7
    case days14
    case days30
    case all

    var id: String { rawValue }

    var maxDays: Int {
        switch self {
        case .days7: return 7
        case .days14: return 14
        case .days30: return 30
        case .all: return 0
        }
    }

    func title(lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.days7, .persian): return "۷ روز"
        case (.days7, .english): return "7 Days"
        case (.days14, .persian): return "۱۴ روز"
        case (.days14, .english): return "14 Days"
        case (.days30, .persian): return "۳۰ روز"
        case (.days30, .english): return "30 Days"
        case (.all, .persian): return "همه"
        case (.all, .english): return "All"
        }
    }
}

final class SystemTelemetryUIState: ObservableObject {
    @Published var subTab: SystemSubTab = .dailyBandwidth
    @Published var rangeOption: DailyRangeOption = .days7
    @Published var selectedDateKey: String? = nil
    @Published var selectedBehaviorFilter: BehaviorCategory? = nil
    @Published var showResetConfirm: Bool = false
}

private struct SpeedSeriesPoint: Identifiable {
    let id = UUID()
    let time: Date
    let direction: String
    let mbPerSec: Double
}

private struct TrafficBarPoint: Identifiable {
    let id: String
    let label: String
    let direction: String
    let megabytes: Double
}

private struct MetricLinePoint: Identifiable {
    let id = UUID()
    let time: Date
    let series: String
    let value: Double
}

struct SystemTelemetryView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var telemetry: SystemTelemetryController
    @StateObject private var ui = SystemTelemetryUIState()

    private var l10n: L10n { coordinator.l10n }
    private var lang: AppLanguage { coordinator.settings.language }
    private var snap: SystemMetricsSnapshot { telemetry.latestMetrics }

    private var filteredRecordsAsc: [DailyTelemetryRecord] {
        let asc = telemetry.dailyTelemetry.sorted { $0.dateKey < $1.dateKey }
        if ui.rangeOption.maxDays > 0 && asc.count > ui.rangeOption.maxDays {
            return Array(asc.suffix(ui.rangeOption.maxDays))
        }
        return asc
    }

    private var filteredRecordsDesc: [DailyTelemetryRecord] {
        filteredRecordsAsc.reversed()
    }

    private var inspectedDay: DailyTelemetryRecord {
        if let key = ui.selectedDateKey, let found = telemetry.dailyTelemetry.first(where: { $0.dateKey == key }) {
            return found
        }
        return telemetry.todayTelemetry
    }

    private var liveSpeedPoints: [SpeedSeriesPoint] {
        var pts: [SpeedSeriesPoint] = []
        pts.reserveCapacity(telemetry.metricsHistory.count * 2)
        for item in telemetry.metricsHistory {
            pts.append(SpeedSeriesPoint(time: item.timestamp, direction: "Download", mbPerSec: item.downloadBytesPerSec / (1024.0 * 1024.0)))
            pts.append(SpeedSeriesPoint(time: item.timestamp, direction: "Upload", mbPerSec: item.uploadBytesPerSec / (1024.0 * 1024.0)))
        }
        return pts
    }

    private var dailyBarPoints: [TrafficBarPoint] {
        var pts: [TrafficBarPoint] = []
        for rec in filteredRecordsAsc {
            pts.append(TrafficBarPoint(id: "\(rec.dateKey)-dl", label: rec.shortDisplayDate, direction: "Download", megabytes: Double(rec.downloadBytes) / (1024.0 * 1024.0)))
            pts.append(TrafficBarPoint(id: "\(rec.dateKey)-ul", label: rec.shortDisplayDate, direction: "Upload", megabytes: Double(rec.uploadBytes) / (1024.0 * 1024.0)))
        }
        return pts
    }

    private var hourlyBarPoints: [TrafficBarPoint] {
        var pts: [TrafficBarPoint] = []
        for h in 0..<24 {
            let b = inspectedDay.hourlyBuckets[h]
            let lbl = String(format: "%02d", h)
            pts.append(TrafficBarPoint(id: "\(h)-dl", label: lbl, direction: "Download", megabytes: Double(b?.downloadBytes ?? 0) / (1024.0 * 1024.0)))
            pts.append(TrafficBarPoint(id: "\(h)-ul", label: lbl, direction: "Upload", megabytes: Double(b?.uploadBytes ?? 0) / (1024.0 * 1024.0)))
        }
        return pts
    }

    private var cpuPoints: [MetricLinePoint] {
        var pts: [MetricLinePoint] = []
        pts.reserveCapacity(telemetry.metricsHistory.count * 2)
        for item in telemetry.metricsHistory {
            pts.append(MetricLinePoint(time: item.timestamp, series: "Total", value: item.cpuTotalPercent))
            pts.append(MetricLinePoint(time: item.timestamp, series: "System", value: item.cpuSystemPercent))
        }
        return pts
    }

    private var ramPoints: [MetricLinePoint] {
        telemetry.metricsHistory.map {
            MetricLinePoint(time: $0.timestamp, series: "RAM", value: $0.ramUsedPercent)
        }
    }

    private var filteredBehaviorEvents: [SystemBehaviorEvent] {
        guard let cat = ui.selectedBehaviorFilter else { return telemetry.behaviorEvents }
        return telemetry.behaviorEvents.filter { $0.category == cat }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Sub-tab switcher bar
            HStack(spacing: 12) {
                Picker("", selection: $ui.subTab) {
                    Label(l10n.t("آمار روزانه دانلود/آپلود و سرعت", "Daily Bandwidth & Speed"), systemImage: "chart.bar.xaxis")
                        .tag(SystemSubTab.dailyBandwidth)
                    Label(l10n.t("زیرساخت سیستم و ترک رفتارها", "System Infrastructure & Behavior"), systemImage: "cpu")
                        .tag(SystemSubTab.infrastructure)
                }
                .pickerStyle(.segmented)
                .frame(width: 460)

                Spacer()

                HStack(spacing: 12) {
                    Label("↓ \(TelemetryFormatter.speed(snap.downloadBytesPerSec))", systemImage: "arrow.down")
                        .foregroundColor(.blue)
                    Label("↑ \(TelemetryFormatter.speed(snap.uploadBytesPerSec))", systemImage: "arrow.up")
                        .foregroundColor(.purple)
                    Text(String(format: "CPU %.0f%%", snap.cpuTotalPercent))
                        .foregroundColor(snap.cpuTotalPercent >= 85 ? .red : .orange)
                    Text(String(format: "RAM %.0f%%", snap.ramUsedPercent))
                        .foregroundColor(snap.memoryPressure.color)
                }
                .font(.caption.monospaced().weight(.semibold))
                .environment(\.layoutDirection, .leftToRight)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))

            Divider()

            ScrollView {
                VStack(spacing: 16) {
                    if ui.subTab == .dailyBandwidth {
                        dailyBandwidthContent
                    } else {
                        infrastructureContent
                    }
                }
                .padding(16)
            }
        }
        .alert(l10n.t("ریست کردن آمار امروز؟", "Reset Today's Counters?"), isPresented: $ui.showResetConfirm) {
            Button(l10n.t("ریست امروز", "Reset Today"), role: .destructive) {
                telemetry.resetToday()
            }
            Button(l10n.t("انصراف", "Cancel"), role: .cancel) {}
        } message: {
            Text(l10n.t("آمار دانلود، آپلود و سرعت امروز صفر می‌شود ولی روزهای قبلی حفظ می‌مانند.", "Today's download, upload, and speed counters will be cleared while previous days remain intact."))
        }
    }

    // MARK: - Sub-tab 1: Daily Bandwidth & Speed

    @ViewBuilder
    private var dailyBandwidthContent: some View {
        let periodDL = filteredRecordsAsc.reduce(UInt64(0)) { $0 &+ $1.downloadBytes }
        let periodUL = filteredRecordsAsc.reduce(UInt64(0)) { $0 &+ $1.uploadBytes }

        // Top 4 KPI Cards
        HStack(spacing: 12) {
            statCard(
                title: l10n.t("دانلود لحظه‌ای", "Live Download"),
                primary: TelemetryFormatter.speed(snap.downloadBytesPerSec),
                secondary: "\(l10n.t("امروز", "Today")): \(TelemetryFormatter.bytes(telemetry.todayTelemetry.downloadBytes))",
                icon: "arrow.down.circle.fill",
                color: .blue
            )
            statCard(
                title: l10n.t("آپلود لحظه‌ای", "Live Upload"),
                primary: TelemetryFormatter.speed(snap.uploadBytesPerSec),
                secondary: "\(l10n.t("امروز", "Today")): \(TelemetryFormatter.bytes(telemetry.todayTelemetry.uploadBytes))",
                icon: "arrow.up.circle.fill",
                color: .purple
            )
            statCard(
                title: l10n.t("میانگین سرعت امروز", "Today Avg Speed"),
                primary: "↓ \(TelemetryFormatter.speed(telemetry.todayTelemetry.avgDownloadSpeed))",
                secondary: "↑ \(TelemetryFormatter.speed(telemetry.todayTelemetry.avgUploadSpeed))  •  \(l10n.t("فعال", "Active")) ↓ \(TelemetryFormatter.speed(telemetry.todayTelemetry.avgActiveDownloadSpeed))",
                icon: "gauge.with.dots.needle.50percent",
                color: .teal
            )
            statCard(
                title: l10n.t("بیشترین سرعت امروز", "Today Peak Speed"),
                primary: "↓ \(TelemetryFormatter.speed(telemetry.todayTelemetry.peakDownloadSpeed))",
                secondary: "↑ \(TelemetryFormatter.speed(telemetry.todayTelemetry.peakUploadSpeed))  •  \(TelemetryFormatter.duration(telemetry.todayTelemetry.monitoredSeconds))",
                icon: "bolt.fill",
                color: .orange
            )
        }

        // Live Speed Chart + Hourly Breakdown
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(l10n.t("سرعت زنده شبکه (MB/s)", "Live Network Speed (MB/s)"), systemImage: "waveform.path.ecg")
                        .font(.headline)
                    Spacer()
                    HStack(spacing: 8) {
                        Label("DL", systemImage: "circle.fill").font(.caption2).foregroundColor(.blue)
                        Label("UL", systemImage: "circle.fill").font(.caption2).foregroundColor(.purple)
                    }
                }
                Chart(liveSpeedPoints) { pt in
                    AreaMark(x: .value("Time", pt.time), y: .value("MB/s", pt.mbPerSec))
                        .foregroundStyle(by: .value("Direction", pt.direction))
                        .opacity(0.18)
                    LineMark(x: .value("Time", pt.time), y: .value("MB/s", pt.mbPerSec))
                        .foregroundStyle(by: .value("Direction", pt.direction))
                        .lineStyle(StrokeStyle(lineWidth: 2))
                }
                .chartForegroundStyleScale(["Download": Color.blue, "Upload": Color.purple])
                .chartLegend(.hidden)
                .frame(height: 165)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("\(l10n.t("مصرف ساعتی", "Hourly Usage")) — \(inspectedDay.dateKey) (MB)", systemImage: "clock")
                        .font(.headline)
                    Spacer()
                    if ui.selectedDateKey != nil && ui.selectedDateKey != telemetry.todayTelemetry.dateKey {
                        Button(l10n.t("امروز", "Today")) {
                            ui.selectedDateKey = telemetry.todayTelemetry.dateKey
                        }
                        .controlSize(.small)
                    }
                }
                Chart(hourlyBarPoints) { pt in
                    BarMark(x: .value("Hour", pt.label), y: .value("MB", pt.megabytes))
                        .foregroundStyle(by: .value("Direction", pt.direction))
                }
                .chartForegroundStyleScale(["Download": Color.blue, "Upload": Color.purple])
                .chartLegend(.hidden)
                .chartXAxis {
                    AxisMarks(values: ["00", "04", "08", "12", "16", "20", "23"])
                }
                .frame(height: 165)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        }

        // Daily History Chart & Table
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Label(l10n.t("تاریخچه روزانه دانلود و آپلود", "Daily Download & Upload History"), systemImage: "calendar")
                    .font(.headline)
                Spacer()
                Text("\(l10n.t("مجموع بازه", "Period Total")): ↓ \(TelemetryFormatter.bytes(periodDL))  ↑ \(TelemetryFormatter.bytes(periodUL))")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)
                    .environment(\.layoutDirection, .leftToRight)

                Picker("", selection: $ui.rangeOption) {
                    ForEach(DailyRangeOption.allCases) { opt in
                        Text(opt.title(lang: lang)).tag(opt)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 220)

                Button {
                    exportCSV()
                } label: {
                    Label(l10n.t("خروجی CSV", "Export CSV"), systemImage: "square.and.arrow.up")
                }
                .controlSize(.small)

                Button {
                    telemetry.revealStorageInFinder()
                } label: {
                    Label(l10n.t("فایل ذخیره", "Data File"), systemImage: "folder")
                }
                .controlSize(.small)

                Button(l10n.t("ریست امروز", "Reset Today")) {
                    ui.showResetConfirm = true
                }
                .controlSize(.small)
                .foregroundColor(.orange)
            }

            if !dailyBarPoints.isEmpty {
                Chart(dailyBarPoints) { pt in
                    BarMark(x: .value("Day", pt.label), y: .value("MB", pt.megabytes))
                        .foregroundStyle(by: .value("Direction", pt.direction))
                        .position(by: .value("Direction", pt.direction))
                }
                .chartForegroundStyleScale(["Download": Color.blue, "Upload": Color.purple])
                .frame(height: 180)
            }

            Divider()

            HStack {
                Text(l10n.t("تاریخ", "Date")).frame(width: 95, alignment: .leading)
                Text(l10n.t("دانلود", "Download")).frame(width: 88, alignment: .trailing)
                Text(l10n.t("آپلود", "Upload")).frame(width: 88, alignment: .trailing)
                Text(l10n.t("مجموع", "Total")).frame(width: 88, alignment: .trailing)
                Text(l10n.t("میانگین DL", "Avg DL")).frame(width: 88, alignment: .trailing)
                Text(l10n.t("میانگین UL", "Avg UL")).frame(width: 88, alignment: .trailing)
                Text(l10n.t("پیک DL", "Peak DL")).frame(width: 88, alignment: .trailing)
                Text(l10n.t("پیک UL", "Peak UL")).frame(width: 88, alignment: .trailing)
                Spacer()
                Text(l10n.t("مدت", "Tracked")).frame(width: 72, alignment: .trailing)
            }
            .font(.caption.bold())
            .foregroundColor(.secondary)
            .padding(.horizontal, 6)

            VStack(spacing: 4) {
                ForEach(filteredRecordsDesc) { rec in
                    let isSelected = (ui.selectedDateKey ?? telemetry.todayTelemetry.dateKey) == rec.dateKey
                    HStack {
                        Text(rec.dateKey)
                            .fontWeight(.semibold)
                            .frame(width: 95, alignment: .leading)
                        Text(TelemetryFormatter.bytes(rec.downloadBytes))
                            .foregroundColor(.blue)
                            .frame(width: 88, alignment: .trailing)
                        Text(TelemetryFormatter.bytes(rec.uploadBytes))
                            .foregroundColor(.purple)
                            .frame(width: 88, alignment: .trailing)
                        Text(TelemetryFormatter.bytes(rec.totalNetworkBytes))
                            .fontWeight(.semibold)
                            .frame(width: 88, alignment: .trailing)
                        Text(TelemetryFormatter.speed(rec.avgDownloadSpeed))
                            .foregroundColor(.secondary)
                            .frame(width: 88, alignment: .trailing)
                        Text(TelemetryFormatter.speed(rec.avgUploadSpeed))
                            .foregroundColor(.secondary)
                            .frame(width: 88, alignment: .trailing)
                        Text(TelemetryFormatter.speed(rec.peakDownloadSpeed))
                            .foregroundColor(.secondary)
                            .frame(width: 88, alignment: .trailing)
                        Text(TelemetryFormatter.speed(rec.peakUploadSpeed))
                            .foregroundColor(.secondary)
                            .frame(width: 88, alignment: .trailing)
                        Spacer()
                        Text(TelemetryFormatter.duration(rec.monitoredSeconds))
                            .foregroundColor(.secondary)
                            .frame(width: 72, alignment: .trailing)
                    }
                    .font(.system(.caption, design: .monospaced))
                    .environment(\.layoutDirection, .leftToRight)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 6).fill(isSelected ? Color.accentColor.opacity(0.12) : Color.clear))
                    .contentShape(Rectangle())
                    .onTapGesture { ui.selectedDateKey = rec.dateKey }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }

    // MARK: - Sub-tab 2: System Infrastructure & Behavior

    @ViewBuilder
    private var infrastructureContent: some View {
        // Hardware KPI Cards
        HStack(spacing: 12) {
            infraCard(
                title: l10n.t("پردازنده (CPU)", "CPU Usage"),
                value: String(format: "%.1f%%", snap.cpuTotalPercent),
                subtitle: String(format: "User %.1f%% • Sys %.1f%% • %d Cores", snap.cpuUserPercent, snap.cpuSystemPercent, snap.cpuCoreCount),
                footer: String(format: "Load: %.2f, %.2f, %.2f", snap.loadAvg1m, snap.loadAvg5m, snap.loadAvg15m),
                progress: snap.cpuTotalPercent / 100.0,
                color: snap.cpuTotalPercent >= 85 ? .red : (snap.cpuTotalPercent >= 60 ? .orange : .green),
                icon: "cpu"
            )
            infraCard(
                title: l10n.t("حافظه رم (RAM)", "Memory (RAM)"),
                value: String(format: "%.1f%%", snap.ramUsedPercent),
                subtitle: "\(TelemetryFormatter.bytes(snap.ramUsedBytes)) / \(TelemetryFormatter.bytes(snap.ramTotalBytes))",
                footer: "App \(TelemetryFormatter.bytes(snap.ramAppBytes)) • Wired \(TelemetryFormatter.bytes(snap.ramWiredBytes)) • Swap \(TelemetryFormatter.bytes(snap.swapUsedBytes))",
                progress: snap.ramUsedPercent / 100.0,
                color: snap.memoryPressure.color,
                icon: "memorychip",
                badgeText: snap.memoryPressure.title(lang: lang),
                badgeColor: snap.memoryPressure.color
            )
            infraCard(
                title: l10n.t("دیسک و I/O", "Storage & Disk I/O"),
                value: String(format: "%.1f%%", snap.diskUsedPercent),
                subtitle: "\(TelemetryFormatter.bytes(snap.diskFreeBytes)) \(l10n.t("آزاد از", "free of")) \(TelemetryFormatter.bytes(snap.diskTotalBytes))",
                footer: "R: \(TelemetryFormatter.speed(snap.diskReadBytesPerSec)) • W: \(TelemetryFormatter.speed(snap.diskWriteBytesPerSec))",
                progress: snap.diskUsedPercent / 100.0,
                color: snap.diskUsedPercent >= 90 ? .red : (snap.diskUsedPercent >= 80 ? .orange : .blue),
                icon: "internaldrive"
            )

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(l10n.t("دما و انرژی", "Thermal & Power"))
                        .font(.caption.bold())
                        .foregroundColor(.secondary)
                    Spacer()
                    Image(systemName: snap.thermalState.icon)
                        .foregroundColor(snap.thermalState.color)
                }
                HStack {
                    Text(snap.thermalState.title(lang: lang))
                        .font(.title3.bold())
                        .foregroundColor(snap.thermalState.color)
                    Spacer()
                    if let pct = snap.batteryPercent {
                        Label("\(pct)%", systemImage: snap.isCharging ? "battery.100.bolt" : "battery.75")
                            .font(.caption.bold())
                    } else {
                        Text(snap.powerSource)
                            .font(.caption.bold())
                            .foregroundColor(.secondary)
                    }
                }
                Text("\(l10n.t("منبع تغذیه", "Power")): \(snap.powerSource)\(snap.isCharging ? " ⚡️" : "")")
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
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(l10n.t("رفتار زنده CPU (%)", "Live CPU Behavior (%)"), systemImage: "waveform.path.ecg")
                        .font(.headline)
                    Spacer()
                    Text(String(format: "Avg %.1f%% • Peak %.1f%%", telemetry.todayTelemetry.avgCPUPercent, telemetry.todayTelemetry.cpuPeak))
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(.secondary)
                }
                Chart(cpuPoints) { pt in
                    AreaMark(x: .value("Time", pt.time), y: .value("CPU %", pt.value))
                        .foregroundStyle(by: .value("Series", pt.series))
                        .opacity(0.16)
                    LineMark(x: .value("Time", pt.time), y: .value("CPU %", pt.value))
                        .foregroundStyle(by: .value("Series", pt.series))
                        .lineStyle(StrokeStyle(lineWidth: 2))
                }
                .chartForegroundStyleScale(["Total": Color.orange, "System": Color.red])
                .chartYScale(domain: 0...100)
                .frame(height: 155)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(l10n.t("رفتار زنده RAM (%)", "Live RAM Behavior (%)"), systemImage: "memorychip")
                        .font(.headline)
                    Spacer()
                    Text(String(format: "Avg %.1f%% • Peak %.1f%%", telemetry.todayTelemetry.avgRAMPercent, telemetry.todayTelemetry.ramPercentPeak))
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(.secondary)
                }
                Chart(ramPoints) { pt in
                    AreaMark(x: .value("Time", pt.time), y: .value("RAM %", pt.value))
                        .foregroundStyle(Color.purple.opacity(0.18))
                    LineMark(x: .value("Time", pt.time), y: .value("RAM %", pt.value))
                        .foregroundStyle(Color.purple)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                }
                .chartYScale(domain: 0...100)
                .frame(height: 155)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        }

        // Top CPU & Top Memory Processes
        HStack(alignment: .top, spacing: 14) {
            processListCard(
                title: l10n.t("پرمصرف‌ترین پردازش‌های CPU", "Top CPU Processes"),
                icon: "flame",
                accent: .orange,
                processes: telemetry.topCPUProcesses,
                isCPU: true
            )
            processListCard(
                title: l10n.t("پرمصرف‌ترین پردازش‌های RAM", "Top Memory Processes"),
                icon: "memorychip",
                accent: .purple,
                processes: telemetry.topMemoryProcesses,
                isCPU: false
            )
        }

        // Behavior & Anomaly Timeline
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(l10n.t("تایم‌لاین رفتارها و ناهنجاری‌های سیستم", "System Behavior & Anomaly Timeline"), systemImage: "waveform.badge.exclamationmark")
                    .font(.headline)
                Text("\(filteredBehaviorEvents.count)")
                    .font(.caption2.bold())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.18))
                    .clipShape(Capsule())
                Spacer()
                Picker("", selection: $ui.selectedBehaviorFilter) {
                    Text(l10n.t("همه رویدادها", "All Events")).tag(BehaviorCategory?.none)
                    ForEach(BehaviorCategory.allCases, id: \.self) { cat in
                        Text(cat.title(lang: lang)).tag(BehaviorCategory?.some(cat))
                    }
                }
                .frame(width: 170)

                if !telemetry.behaviorEvents.isEmpty {
                    Button(l10n.t("پاک کردن", "Clear")) {
                        telemetry.clearBehaviorEvents()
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
                        Text(l10n.t("رفتار سیستم پایدار و نرمال است", "System behavior is nominal"))
                            .fontWeight(.medium)
                        Text(l10n.t("جهش‌های CPU (>85%)، فشار رم (>88%)، جهش Swap، هشدار حرارتی، جهش شبکه و پر شدن دیسک به‌صورت خودکار اینجا ثبت می‌شوند.", "Sustained CPU spikes (>85%), high RAM pressure (>88%), swap surges, thermal throttling, network spikes, and low disk alerts are tracked here automatically."))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .padding(.vertical, 8)
            } else {
                VStack(spacing: 6) {
                    ForEach(filteredBehaviorEvents.prefix(25)) { ev in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: ev.category.icon)
                                .foregroundColor(ev.category.color)
                                .frame(width: 20)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(ev.title).font(.subheadline.bold())
                                    Text(ev.category.title(lang: lang))
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(ev.category.color.opacity(0.16))
                                        .foregroundColor(ev.category.color)
                                        .clipShape(Capsule())
                                }
                                Text(ev.detail)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Text(ev.timestamp, format: .dateTime.month().day().hour().minute().second())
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

        // Daily Infrastructure Summary Table
        VStack(alignment: .leading, spacing: 10) {
            Label(l10n.t("خلاصه روزانه رفتار زیرساخت", "Daily Infrastructure Behavior Summary"), systemImage: "calendar.badge.clock")
                .font(.headline)

            HStack {
                Text(l10n.t("تاریخ", "Date")).frame(width: 95, alignment: .leading)
                Text("Avg CPU").frame(width: 78, alignment: .trailing)
                Text("Peak CPU").frame(width: 78, alignment: .trailing)
                Text("Avg RAM").frame(width: 78, alignment: .trailing)
                Text("Peak RAM").frame(width: 78, alignment: .trailing)
                Text("Disk Read").frame(width: 88, alignment: .trailing)
                Text("Disk Write").frame(width: 88, alignment: .trailing)
                Spacer()
                Text(l10n.t("ناهنجاری", "Anomalies")).frame(width: 75, alignment: .trailing)
            }
            .font(.caption.bold())
            .foregroundColor(.secondary)
            .padding(.horizontal, 6)

            VStack(spacing: 4) {
                ForEach(telemetry.dailyTelemetry.prefix(14)) { rec in
                    HStack {
                        Text(rec.dateKey).fontWeight(.semibold).frame(width: 95, alignment: .leading)
                        Text(String(format: "%.1f%%", rec.avgCPUPercent)).frame(width: 78, alignment: .trailing)
                        Text(String(format: "%.1f%%", rec.cpuPeak))
                            .foregroundColor(rec.cpuPeak >= 85 ? .orange : .primary)
                            .frame(width: 78, alignment: .trailing)
                        Text(String(format: "%.1f%%", rec.avgRAMPercent)).frame(width: 78, alignment: .trailing)
                        Text(String(format: "%.1f%%", rec.ramPercentPeak))
                            .foregroundColor(rec.ramPercentPeak >= 88 ? .red : .primary)
                            .frame(width: 78, alignment: .trailing)
                        Text(TelemetryFormatter.bytes(rec.diskReadBytes)).foregroundColor(.secondary).frame(width: 88, alignment: .trailing)
                        Text(TelemetryFormatter.bytes(rec.diskWriteBytes)).foregroundColor(.secondary).frame(width: 88, alignment: .trailing)
                        Spacer()
                        Text("\(rec.anomalyCount)")
                            .fontWeight(.bold)
                            .foregroundColor(rec.anomalyCount > 0 ? .orange : .green)
                            .frame(width: 75, alignment: .trailing)
                    }
                    .font(.system(.caption, design: .monospaced))
                    .environment(\.layoutDirection, .leftToRight)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }

    // MARK: - Helper Subviews

    private func statCard(title: String, primary: String, secondary: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.caption.bold()).foregroundColor(.secondary)
                Spacer()
                Image(systemName: icon).foregroundColor(color)
            }
            Text(primary)
                .font(.system(.title3, design: .monospaced).bold())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .environment(\.layoutDirection, .leftToRight)
            Text(secondary)
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(1)
                .environment(\.layoutDirection, .leftToRight)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private func infraCard(
        title: String,
        value: String,
        subtitle: String,
        footer: String,
        progress: Double,
        color: Color,
        icon: String,
        badgeText: String? = nil,
        badgeColor: Color = .secondary
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.caption.bold()).foregroundColor(.secondary)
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
                Image(systemName: icon).foregroundColor(color)
            }
            Text(value)
                .font(.system(.title3, design: .monospaced).bold())
                .environment(\.layoutDirection, .leftToRight)
            ProgressView(value: min(1.0, max(0.0, progress))).tint(color)
            Text(subtitle).font(.caption2).foregroundColor(.secondary).lineLimit(1).environment(\.layoutDirection, .leftToRight)
            Text(footer).font(.caption2).foregroundColor(.secondary).lineLimit(1).environment(\.layoutDirection, .leftToRight)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private func processListCard(title: String, icon: String, accent: Color, processes: [ProcessResourceInfo], isCPU: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon).font(.headline)
            if processes.isEmpty {
                Text(l10n.t("در حال جمع‌آوری اطلاعات...", "Collecting process metrics..."))
                    .font(.caption).foregroundColor(.secondary).padding(.vertical, 6)
            } else {
                VStack(spacing: 5) {
                    ForEach(processes) { proc in
                        HStack(spacing: 8) {
                            Text(proc.name).font(.caption.bold()).lineLimit(1)
                            Text("PID \(proc.pid)").font(.system(.caption2, design: .monospaced)).foregroundColor(.secondary)
                            Spacer()
                            if isCPU {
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
                        .environment(\.layoutDirection, .leftToRight)
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private func exportCSV() {
        let panel = NSSavePanel()
        panel.title = l10n.t("ذخیره گزارش روزانه ترافیک و سیستم", "Export Daily Bandwidth & System Telemetry")
        panel.nameFieldStringValue = "ipkillswitch-daily-telemetry.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        if panel.runModal() == .OK, let url = panel.url {
            try? telemetry.exportDailyCSV().write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
