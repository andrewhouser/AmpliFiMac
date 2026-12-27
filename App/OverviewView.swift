import AmpliFiKit
import SwiftUI

struct OverviewView: View {
    @Environment(RouterModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MeshMap()
                throughput
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 16) { breakdown }
                    VStack(spacing: 16) { breakdown }
                }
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
            TrafficChart(samples: model.samples, height: 190)
        }
        .padding(20)
        .card()
    }

    private var breakdown: some View {
        let wifi = model.devices.filter(\.connection.isWiFi)
        let signals = wifi.compactMap(\.signal).filter { $0 >= 0 }
        let total = Double(max(model.devices.count, 1))
        return Group {
            group("How devices connect") {
                count("wifi", "5 GHz Wi-Fi", model.devices.count { $0.connection == .wifi(.ghz5) }, total)
                count("wifi", "2.4 GHz Wi-Fi", model.devices.count { $0.connection == .wifi(.ghz2) }, total)
                count("cable.connector.horizontal", "Ethernet", model.devices.count { $0.connection == .wired }, total)
            }
            group("Wi-Fi signal") {
                let all = Double(max(signals.count, 1))
                count("wifi", "Strong, 60% or more", signals.count { $0 >= 60 }, all, .green)
                count("wifi", "Fair, 35–59%", signals.count { (35..<60).contains($0) }, all, .yellow)
                count("wifi.exclamationmark", "Weak, under 35%", signals.count { $0 < 35 }, all, .orange)
            }
        }
    }

    private func group(_ title: String, @ViewBuilder _ rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            rows()
        }
        .padding(16)
        .frame(minWidth: 350, maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func count(_ icon: String, _ name: String, _ n: Int, _ total: Double, _ color: Color = .download) -> some View {
        BarRow(icon: icon, name: name, parts: [(Double(n) / total, color)], value: "\(n)", iconColor: color)
    }

    private func rate(_ label: String, _ icon: String, _ kbps: Int?, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label { Text("Internet \(label.lowercased())") } icon: { Image(systemName: icon).foregroundStyle(color) }
                .font(.callout.weight(.medium)).foregroundStyle(.secondary)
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
