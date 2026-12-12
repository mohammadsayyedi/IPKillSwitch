import SwiftUI

struct BandwidthChartView: View {
    let samples: [BandwidthSample]
    let currentUpload: Double
    let currentDownload: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Live Network Throughput", systemImage: "waveform.path.ecg")
                    .font(.headline)
                Spacer()
                HStack(spacing: 14) {
                    HStack(spacing: 4) {
                        Circle().fill(Color.orange).frame(width: 7, height: 7)
                        Text("↑ \(ByteRateFormatter.format(currentUpload))")
                            .font(.system(.caption, design: .monospaced).bold())
                            .foregroundColor(.orange)
                    }
                    HStack(spacing: 4) {
                        Circle().fill(Color.blue).frame(width: 7, height: 7)
                        Text("↓ \(ByteRateFormatter.format(currentDownload))")
                            .font(.system(.caption, design: .monospaced).bold())
                            .foregroundColor(.blue)
                    }
                }
            }

            GeometryReader { geo in
                let width = geo.size.width
                let height = geo.size.height
                let maxVal = max(
                    1024.0,
                    samples.map { max($0.uploadBytesPerSec, $0.downloadBytesPerSec) }.max() ?? 1024.0
                )

                ZStack {
                    // Subtle grid lines
                    Path { p in
                        for i in 1...2 {
                            let y = height * CGFloat(i) / 3.0
                            p.move(to: CGPoint(x: 0, y: y))
                            p.addLine(to: CGPoint(x: width, y: y))
                        }
                    }
                    .stroke(Color.secondary.opacity(0.15), style: StrokeStyle(lineWidth: 1, dash: [4]))

                    if samples.count >= 2 {
                        // Download Area + Line
                        sparklineArea(values: samples.map(\.downloadBytesPerSec), maxVal: maxVal, width: width, height: height)
                            .fill(Color.blue.opacity(0.14))
                        sparklinePath(values: samples.map(\.downloadBytesPerSec), maxVal: maxVal, width: width, height: height)
                            .stroke(Color.blue, lineWidth: 1.8)

                        // Upload Area + Line
                        sparklineArea(values: samples.map(\.uploadBytesPerSec), maxVal: maxVal, width: width, height: height)
                            .fill(Color.orange.opacity(0.16))
                        sparklinePath(values: samples.map(\.uploadBytesPerSec), maxVal: maxVal, width: width, height: height)
                            .stroke(Color.orange, lineWidth: 1.8)
                    } else {
                        Text("Sampling interface throughput...")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .frame(height: 68)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private func sparklinePath(values: [Double], maxVal: Double, width: CGFloat, height: CGFloat) -> Path {
        Path { path in
            guard values.count >= 2 else { return }
            let stepX = width / CGFloat(values.count - 1)
            for (idx, val) in values.enumerated() {
                let x = CGFloat(idx) * stepX
                let ratio = min(1.0, max(0.0, val / maxVal))
                let y = height - (CGFloat(ratio) * (height - 6)) - 3
                if idx == 0 {
                    path.move(to: CGPoint(x: x, y: y))
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            }
        }
    }

    private func sparklineArea(values: [Double], maxVal: Double, width: CGFloat, height: CGFloat) -> Path {
        var path = sparklinePath(values: values, maxVal: maxVal, width: width, height: height)
        guard values.count >= 2 else { return path }
        path.addLine(to: CGPoint(x: width, y: height))
        path.addLine(to: CGPoint(x: 0, y: height))
        path.closeSubpath()
        return path
    }
}
