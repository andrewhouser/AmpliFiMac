import AmpliFiKit
import Charts
import SwiftUI

/// Download and upload over the last 5 minutes. Point at it to read a moment.
struct TrafficChart: View {
    let samples: [RouterModel.Sample]
    var height: CGFloat = 150
    /// Shared by charts that are meant to be compared.
    var topMbps: Double?
    @State private var pointed: Date?

    var body: some View {
        let top = topMbps ?? max(1, (samples.map { Double(max($0.throughput.downKbps, $0.throughput.upKbps)) / 1000 }.max() ?? 1) * 1.1)
        let near = pointed.flatMap { p in samples.min { abs($0.date.timeIntervalSince(p)) < abs($1.date.timeIntervalSince(p)) } }
        Chart {
            ForEach(samples) { s in
                AreaMark(x: .value("Time", s.date), y: .value("Mbps", Double(s.throughput.downKbps) / 1000))
                    .foregroundStyle(.linearGradient(colors: [.download.opacity(0.3), .download.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                    .accessibilityHidden(true)
                line(s.date, s.throughput.downKbps, "Download", .download)
                line(s.date, s.throughput.upKbps, "Upload", .upload)
            }
            if let near {
                RuleMark(x: .value("Time", near.date))
                    .foregroundStyle(.secondary.opacity(0.6))
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .plot))) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(near.date.formatted(date: .omitted, time: .standard)).foregroundStyle(.secondary)
                            SpeedLabels(speed: near.throughput)
                        }
                        .font(.caption)
                        .padding(8)
                        .background(.regularMaterial, in: .rect(cornerRadius: 8))
                    }
            }
        }
        .chartXSelection(value: $pointed)
        .chartXScale(domain: Date.now.addingTimeInterval(-300)...Date.now)
        .chartYScale(domain: 0...top)
        .chartXAxis { AxisMarks(values: .stride(by: .minute, count: height < 145 ? 2 : 1)) }
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
        .chartYAxisLabel("Mbps")
        .chartPlotStyle { $0.clipped() }
        .frame(height: height)
    }

    private func line(_ date: Date, _ kbps: Int, _ series: String, _ color: Color) -> some ChartContent {
        LineMark(x: .value("Time", date), y: .value("Mbps", Double(kbps) / 1000), series: .value("Direction", series))
            .foregroundStyle(color)
            .interpolationMethod(.monotone)
            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    }
}

struct SpeedLabels: View {
    let speed: Throughput?

    var body: some View {
        HStack(spacing: 12) {
            item("arrow.down", speed?.downKbps, .download, "Download")
            item("arrow.up", speed?.upKbps, .upload, "Upload")
        }
        .fixedSize()
    }

    private func item(_ icon: String, _ kbps: Int?, _ color: Color, _ name: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).foregroundStyle(color).fontWeight(.semibold)
            Text(kbps?.speedText ?? "—").monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) \(kbps?.speedText ?? "unknown")")
    }
}

/// A tiny download trend, drawn without axes.
struct Sparkline: View {
    let samples: [RouterModel.Sample]

    var body: some View {
        Chart(samples) { s in
            LineMark(x: .value("Time", s.date), y: .value("Total", s.throughput.downKbps + s.throughput.upKbps))
                .foregroundStyle(Color.download)
                .interpolationMethod(.monotone)
                .lineStyle(StrokeStyle(lineWidth: 1.5))
        }
        .chartXScale(domain: Date.now.addingTimeInterval(-300)...Date.now)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .accessibilityHidden(true)
    }
}

/// One labelled bar; `parts` are fractions of the full width.
struct BarRow: View {
    let icon: String
    let name: String
    let parts: [(fraction: Double, color: Color)]
    let value: String
    var iconColor: Color = .secondary

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(iconColor).frame(width: 20).accessibilityHidden(true)
            Text(name).lineLimit(1).frame(width: 130, alignment: .leading).help(name)
            GeometryReader { g in
                HStack(spacing: 2) {
                    ForEach(parts.indices, id: \.self) { i in
                        UnevenRoundedRectangle(bottomTrailingRadius: i == parts.count - 1 ? 4 : 0, topTrailingRadius: i == parts.count - 1 ? 4 : 0)
                            .fill(parts[i].color)
                            .frame(width: max(parts[i].fraction > 0 ? 2 : 0, (g.size.width - 2) * parts[i].fraction))
                    }
                }
            }
            .frame(height: 10)
            .accessibilityHidden(true)
            Text(value).monospacedDigit().foregroundStyle(.secondary).fixedSize()
        }
        .accessibilityElement(children: .combine)
    }
}
