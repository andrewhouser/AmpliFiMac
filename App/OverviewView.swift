import AmpliFiKit
import Charts
import SwiftUI

struct OverviewView: View {
    @Environment(RouterModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MeshMap()
                throughput
            }
            .padding(20)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(model.router?.name ?? "Overview")
        .navigationSubtitle(model.updated.map { "Updated \($0.formatted(date: .omitted, time: .standard))" } ?? "")
    }

    private var throughput: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 36) {
                rate("Download", "arrow.down", model.samples.last?.throughput.downKbps, .download)
                rate("Upload", "arrow.up", model.samples.last?.throughput.upKbps, .upload)
                Spacer()
                Text("Last 5 minutes").font(.callout).foregroundStyle(.secondary)
            }
            Chart(model.samples) { s in
                AreaMark(x: .value("Time", s.date), y: .value("Mbps", Double(s.throughput.downKbps) / 1000))
                    .foregroundStyle(.linearGradient(colors: [.download.opacity(0.35), .download.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                    .accessibilityHidden(true)
                line(s.date, s.throughput.downKbps, "Download")
                line(s.date, s.throughput.upKbps, "Upload")
            }
            .chartForegroundStyleScale(["Download": Color.download, "Upload": Color.upload])
            .chartLegend(.hidden)
            .chartXScale(domain: Date.now.addingTimeInterval(-300)...Date.now)
            .chartYAxisLabel("Mbps")
            .chartPlotStyle { $0.clipped() }
            .frame(height: 190)
        }
        .padding(20)
        .card()
    }

    private func line(_ date: Date, _ kbps: Int, _ series: String) -> some ChartContent {
        LineMark(x: .value("Time", date), y: .value("Mbps", Double(kbps) / 1000), series: .value("Direction", series))
            .foregroundStyle(by: .value("Direction", series))
            .interpolationMethod(.monotone)
            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    }

    private func rate(_ label: String, _ icon: String, _ kbps: Int?, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(label, systemImage: icon).font(.callout.weight(.medium)).foregroundStyle(color)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(kbps.map { (Double($0) / 1000).formatted(.number.precision(.fractionLength(1))) } ?? "—")
                    .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText())
                    .animation(.default, value: kbps)
                Text("Mbps").foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
