import SwiftUI

struct SpeedSample: Identifiable, Equatable {
    let id = UUID()
    let timestamp: Date
    let downloadRate: Double // bytes/sec
    let uploadRate: Double   // bytes/sec
}

enum TrafficSortMode: String, CaseIterable, Identifiable {
    case totalBytes
    case downloadSpeed
    case uploadSpeed
    case name

    var id: String { rawValue }

    func title(lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.totalBytes, .persian): return "بیشترین حجم"
        case (.totalBytes, .english): return "Total Data"
        case (.downloadSpeed, .persian): return "سرعت دانلود"
        case (.downloadSpeed, .english): return "Download Speed"
        case (.uploadSpeed, .persian): return "سرعت آپلود"
        case (.uploadSpeed, .english): return "Upload Speed"
        case (.name, .persian): return "نام"
        case (.name, .english): return "Name"
        }
    }
}

final class TrafficViewState: ObservableObject {
    @Published var searchText: String = ""
    @Published var selectedCategory: TrafficCategory = .all
    @Published var sortMode: TrafficSortMode = .totalBytes
}

struct TrafficView: View {
    @ObservedObject var coordinator: AppCoordinator
    @StateObject private var ui = TrafficViewState()

    private var l10n: L10n { coordinator.l10n }
    private var traffic: TrafficSnapshot { coordinator.traffic }

    private var filteredItems: [AppTrafficItem] {
        let base = traffic.items.filter { item in
            if ui.selectedCategory != .all && item.category != ui.selectedCategory {
                return false
            }
            let q = ui.searchText.trimmingCharacters(in: .whitespaces).lowercased()
            if !q.isEmpty && !item.name.lowercased().contains(q) {
                return false
            }
            return true
        }

        switch ui.sortMode {
        case .totalBytes:
            return base.sorted { $0.totalBytes > $1.totalBytes }
        case .downloadSpeed:
            return base.sorted { $0.rateInPerSec > $1.rateInPerSec }
        case .uploadSpeed:
            return base.sorted { $0.rateOutPerSec > $1.rateOutPerSec }
        case .name:
            return base.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    private var maxItemBytes: UInt64 {
        max(1, filteredItems.map(\.totalBytes).max() ?? 1)
    }

    var body: some View {
        VStack(spacing: 14) {
            // Top Summary Cards (Total, Chrome, Telegram, Runners)
            HStack(spacing: 10) {
                summaryCard(
                    title: l10n.t("کل ترافیک", "Total Traffic"),
                    icon: "arrow.up.arrow.down.circle.fill",
                    color: .blue,
                    downTotal: TrafficMonitor.formatBytes(traffic.totalBytesIn),
                    upTotal: TrafficMonitor.formatBytes(traffic.totalBytesOut),
                    subtitle: "↓ \(TrafficMonitor.formatRate(traffic.totalRateIn))  ↑ \(TrafficMonitor.formatRate(traffic.totalRateOut))"
                )
                summaryCard(
                    title: "Google Chrome",
                    icon: "globe",
                    color: .green,
                    downTotal: TrafficMonitor.formatBytes(traffic.chromeBytesIn),
                    upTotal: TrafficMonitor.formatBytes(traffic.chromeBytesOut),
                    subtitle: l10n.t("کل مصرف کروم", "Chrome total")
                )
                summaryCard(
                    title: "Telegram",
                    icon: "paperplane.fill",
                    color: .cyan,
                    downTotal: TrafficMonitor.formatBytes(traffic.telegramBytesIn),
                    upTotal: TrafficMonitor.formatBytes(traffic.telegramBytesOut),
                    subtitle: l10n.t("کل مصرف تلگرام", "Telegram total")
                )
                summaryCard(
                    title: l10n.t("رانرها و Dev", "Runners & Dev"),
                    icon: "terminal.fill",
                    color: .orange,
                    downTotal: TrafficMonitor.formatBytes(traffic.runnersBytesIn),
                    upTotal: TrafficMonitor.formatBytes(traffic.runnersBytesOut),
                    subtitle: "node, bun, docker, python..."
                )
            }

            // Live Upload / Download Speed Trend Chart
            SpeedTrendChartCard(
                samples: coordinator.speedHistory,
                currentDown: traffic.totalRateIn,
                currentUp: traffic.totalRateOut,
                l10n: l10n
            )

            // Search, Category Filter & Sort Toolbar
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(.secondary)
                    TextField(l10n.t("جستجو برنامه یا رانر (Chrome, node, bun...)", "Search app or runner (Chrome, node, bun...)"), text: $ui.searchText)
                        .textFieldStyle(.plain)
                    if !ui.searchText.isEmpty {
                        Button {
                            ui.searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color(nsColor: .controlBackgroundColor))
                .cornerRadius(8)

                Picker("", selection: $ui.selectedCategory) {
                    ForEach(TrafficCategory.allCases) { cat in
                        Text(cat.title(lang: coordinator.settings.language)).tag(cat)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 360)

                Picker("", selection: $ui.sortMode) {
                    ForEach(TrafficSortMode.allCases) { mode in
                        Text(mode.title(lang: coordinator.settings.language)).tag(mode)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 120)

                Button {
                    coordinator.resetTrafficCounters()
                } label: {
                    Label(l10n.t("صفر کردن", "Reset"), systemImage: "arrow.counterclockwise")
                }
                .buttonStyle(.bordered)
                .help(l10n.t("صفر کردن شمارنده حجم این نشست", "Reset session traffic counters"))
            }

            // Error or Process List
            if let err = traffic.errorMessage, !err.isEmpty {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                    Text(err)
                        .font(.caption)
                    Spacer()
                }
                .padding(10)
                .background(Color.orange.opacity(0.14))
                .cornerRadius(8)
            }

            if filteredItems.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 34))
                        .foregroundColor(.secondary)
                    Text(l10n.t("در حال جمع‌آوری ترافیک برنامه‌ها...", "Collecting per-app network traffic..."))
                        .font(.headline)
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(filteredItems) { item in
                            trafficRow(item)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(18)
    }

    @ViewBuilder
    private func summaryCard(title: String, icon: String, color: Color, downTotal: String, upTotal: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .foregroundColor(color)
                    .font(.subheadline)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer()
            }

            HStack(spacing: 10) {
                HStack(spacing: 2) {
                    Text("↓")
                        .foregroundColor(.green)
                        .fontWeight(.bold)
                    Text(downTotal)
                        .font(.caption.monospaced().weight(.semibold))
                }
                HStack(spacing: 2) {
                    Text("↑")
                        .foregroundColor(.orange)
                        .fontWeight(.bold)
                    Text(upTotal)
                        .font(.caption.monospaced().weight(.semibold))
                }
            }
            .environment(\.layoutDirection, .leftToRight)

            Text(subtitle)
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(.secondary)
                .lineLimit(1)
                .environment(\.layoutDirection, .leftToRight)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .cornerRadius(10)
    }

    @ViewBuilder
    private func trafficRow(_ item: AppTrafficItem) -> some View {
        let ratio = min(1.0, Double(item.totalBytes) / Double(maxItemBytes))
        let catColor = categoryColor(item.category)

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: item.category.iconName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(catColor)
                    .frame(width: 28, height: 28)
                    .background(catColor.opacity(0.14))
                    .cornerRadius(7)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .environment(\.layoutDirection, .leftToRight)

                        if item.category == .runners {
                            Text("RUNNER")
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.orange.opacity(0.18))
                                .foregroundColor(.orange)
                                .cornerRadius(4)
                        }

                        if item.processCount > 1 {
                            Text("\(item.processCount) proc")
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                    }

                    // Proportional usage bar
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.secondary.opacity(0.12))
                                .frame(height: 4)
                            Capsule()
                                .fill(catColor.opacity(0.75))
                                .frame(width: max(4, geo.size.width * ratio), height: 4)
                        }
                    }
                    .frame(height: 4)
                }

                Spacer()

                // Live Speeds
                VStack(alignment: .trailing, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("↓ \(TrafficMonitor.formatRate(item.rateInPerSec))")
                            .font(.caption.monospaced().weight(item.rateInPerSec > 1024 ? .semibold : .regular))
                            .foregroundColor(item.rateInPerSec > 1024 ? .green : .secondary)
                        Text("↑ \(TrafficMonitor.formatRate(item.rateOutPerSec))")
                            .font(.caption.monospaced().weight(item.rateOutPerSec > 1024 ? .semibold : .regular))
                            .foregroundColor(item.rateOutPerSec > 1024 ? .orange : .secondary)
                    }
                    .environment(\.layoutDirection, .leftToRight)

                    // Cumulative Totals
                    HStack(spacing: 8) {
                        Text("↓ \(TrafficMonitor.formatBytes(item.totalBytesIn))")
                            .font(.caption2.monospaced())
                            .foregroundColor(.primary)
                        Text("↑ \(TrafficMonitor.formatBytes(item.totalBytesOut))")
                            .font(.caption2.monospaced())
                            .foregroundColor(.primary)
                    }
                    .environment(\.layoutDirection, .leftToRight)
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor))
        .cornerRadius(9)
    }

    private func categoryColor(_ cat: TrafficCategory) -> Color {
        switch cat {
        case .all: return .blue
        case .browsers: return .green
        case .messengers: return .cyan
        case .runners: return .orange
        case .other: return .gray
        }
    }
}

struct SpeedTrendChartCard: View {
    let samples: [SpeedSample]
    let currentDown: Double
    let currentUp: Double
    let l10n: L10n

    private var peakDown: Double {
        samples.map(\.downloadRate).max() ?? 0
    }

    private var peakUp: Double {
        samples.map(\.uploadRate).max() ?? 0
    }

    private var maxY: Double {
        max(10_240, max(peakDown, peakUp) * 1.15) // minimum 10 KB/s scale so chart looks clean
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Label(l10n.t("نمودار زنده سرعت دانلود و آپلود", "Live Download & Upload Speed Trend"), systemImage: "chart.xyaxis.line")
                    .font(.subheadline.weight(.semibold))

                Spacer()

                HStack(spacing: 12) {
                    HStack(spacing: 4) {
                        Circle().fill(Color.green).frame(width: 8, height: 8)
                        Text("↓ \(TrafficMonitor.formatRate(currentDown))")
                            .font(.caption.monospaced().weight(.semibold))
                            .foregroundColor(.green)
                        Text("(\(l10n.t("اوج", "Peak")): \(TrafficMonitor.formatRate(peakDown)))")
                            .font(.caption2.monospaced())
                            .foregroundColor(.secondary)
                    }
                    HStack(spacing: 4) {
                        Circle().fill(Color.orange).frame(width: 8, height: 8)
                        Text("↑ \(TrafficMonitor.formatRate(currentUp))")
                            .font(.caption.monospaced().weight(.semibold))
                            .foregroundColor(.orange)
                        Text("(\(l10n.t("اوج", "Peak")): \(TrafficMonitor.formatRate(peakUp)))")
                            .font(.caption2.monospaced())
                            .foregroundColor(.secondary)
                    }
                }
                .environment(\.layoutDirection, .leftToRight)
            }

            ZStack(alignment: .topLeading) {
                // Y-axis scale labels
                VStack {
                    HStack {
                        Text(TrafficMonitor.formatRate(maxY))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundColor(.secondary)
                        Spacer()
                    }
                    Spacer()
                    HStack {
                        Text(TrafficMonitor.formatRate(maxY / 2))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundColor(.secondary)
                        Spacer()
                    }
                    Spacer()
                    HStack {
                        Text("0 B/s")
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundColor(.secondary)
                        Spacer()
                    }
                }
                .padding(.vertical, 2)
                .environment(\.layoutDirection, .leftToRight)

                // Canvas Line & Area Chart
                Canvas { context, size in
                    let leftPad: CGFloat = 58
                    let chartW = max(10, size.width - leftPad - 4)
                    let chartH = max(10, size.height - 8)
                    let originX = leftPad
                    let originY: CGFloat = 4

                    // Horizontal dashed gridlines
                    for frac in [0.0, 0.5, 1.0] {
                        let y = originY + chartH * CGFloat(frac)
                        var grid = Path()
                        grid.move(to: CGPoint(x: originX, y: y))
                        grid.addLine(to: CGPoint(x: originX + chartW, y: y))
                        context.stroke(
                            grid,
                            with: .color(.secondary.opacity(0.18)),
                            style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                        )
                    }

                    guard samples.count >= 2 else { return }
                    let maxCount = 60
                    let stepX = chartW / CGFloat(max(1, maxCount - 1))
                    let startSlot = max(0, maxCount - samples.count)

                    func buildPoints(for keyPath: KeyPath<SpeedSample, Double>) -> [CGPoint] {
                        samples.enumerated().map { idx, sample in
                            let x = originX + CGFloat(startSlot + idx) * stepX
                            let clamped = min(maxY, max(0, sample[keyPath: keyPath]))
                            let y = originY + chartH - (CGFloat(clamped / maxY) * chartH)
                            return CGPoint(x: x, y: y)
                        }
                    }

                    func drawSeries(points: [CGPoint], color: Color) {
                        guard let first = points.first, let last = points.last else { return }
                        var line = Path()
                        line.move(to: first)
                        for pt in points.dropFirst() {
                            line.addLine(to: pt)
                        }

                        var fill = line
                        fill.addLine(to: CGPoint(x: last.x, y: originY + chartH))
                        fill.addLine(to: CGPoint(x: first.x, y: originY + chartH))
                        fill.closeSubpath()

                        context.fill(
                            fill,
                            with: .linearGradient(
                                Gradient(colors: [color.opacity(0.28), color.opacity(0.02)]),
                                startPoint: CGPoint(x: originX, y: originY),
                                endPoint: CGPoint(x: originX, y: originY + chartH)
                            )
                        )
                        context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    }

                    drawSeries(points: buildPoints(for: \.downloadRate), color: .green)
                    drawSeries(points: buildPoints(for: \.uploadRate), color: .orange)
                }
                .environment(\.layoutDirection, .leftToRight)
            }
            .frame(height: 112)
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor))
        .cornerRadius(12)
    }
}
