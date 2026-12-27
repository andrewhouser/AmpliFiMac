import AmpliFiKit
import Charts
import SwiftUI

struct OverviewView: View {
    @Environment(RouterModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                internet
                throughput
                units
            }
            .padding(20)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(model.router?.name ?? "Overview")
        .navigationSubtitle(model.updated.map { "Updated \($0.formatted(date: .omitted, time: .standard))" } ?? "")
    }

    private var internet: some View {
        let (text, color, icon): (String, Color, String) = switch model.internet?.health {
        case .online: ("Internet is up", .green, "checkmark.circle.fill")
        case .limited: ("Internet has a problem", .orange, "exclamationmark.triangle.fill")
        case .offline: ("Internet is down", .red, "xmark.circle.fill")
        case .unknown: ("Internet status unknown", .secondary, "questionmark.circle")
        case nil: ("Checking the internet…", .secondary, "circle.dotted")
        }
        return HStack(spacing: 12) {
            Image(systemName: icon).font(.title).foregroundStyle(color).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(text).font(.title2.bold())
                let detail = [model.internet?.provider, model.internet?.health == .online ? nil : model.internet?.detail]
                    .compactMap(\.self).joined(separator: " · ")
                if !detail.isEmpty { Text(detail).foregroundStyle(.secondary) }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var throughput: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 28) {
                rate("Download", model.samples.last?.throughput.downKbps, .blue)
                rate("Upload", model.samples.last?.throughput.upKbps, .orange)
            }
            Chart(model.samples) { s in
                line(s.date, s.throughput.downKbps, "Download")
                line(s.date, s.throughput.upKbps, "Upload")
            }
            .chartForegroundStyleScale(["Download": Color.blue, "Upload": Color.orange])
            .chartLegend(.hidden)
            .chartXScale(domain: Date.now.addingTimeInterval(-300)...Date.now)
            .chartYAxisLabel("Mbps")
            .chartPlotStyle { $0.clipped() }
            .frame(height: 150)
        }
    }

    private func line(_ date: Date, _ kbps: Int, _ series: String) -> some ChartContent {
        LineMark(x: .value("Time", date), y: .value("Mbps", Double(kbps) / 1000), series: .value("Direction", series))
            .foregroundStyle(by: .value("Direction", series))
    }

    private func rate(_ label: String, _ kbps: Int?, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(label).foregroundStyle(.secondary)
            }
            Text(kbps.map { (Double($0) / 1000).formatted(.number.precision(.fractionLength(1))) + " Mbps" } ?? "—")
                .font(.title2.monospacedDigit())
        }
        .accessibilityElement(children: .combine)
    }

    private var units: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Router and mesh points").font(.headline).padding(.bottom, 8)
            ForEach(model.units) { unit in
                Divider()
                UnitRow(unit: unit, devices: model.devices.count { $0.unitName == unit.name })
            }
        }
    }
}

private struct UnitRow: View {
    let unit: MeshUnit
    let devices: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Circle().fill(unit.isOnline ? .green : .red).frame(width: 8, height: 8)
                .accessibilityLabel(unit.isOnline ? "Online" : "Offline")
            VStack(alignment: .leading, spacing: 2) {
                Text(unit.name).font(.body.weight(.medium))
                Text(details).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(unit.ip?.description ?? "—").monospacedDigit().textSelection(.enabled)
                Text(unit.isOnline ? "\(devices) \(devices == 1 ? "device" : "devices")" : "Offline").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 10)
    }

    private var details: String {
        var parts = [unit.role == .router ? "Router" : "Mesh point"]
        if let band = unit.backhaulBand {
            parts.append("\(band) link" + (unit.backhaulSignal.map { $0 < 0 ? " at \($0) dBm" : " at \($0)" } ?? ""))
        }
        if let up = unit.uptime {
            parts.append("up " + up.formatted(.units(allowed: [.days, .hours, .minutes], width: .abbreviated, maximumUnitCount: 2)))
        }
        if let firmware = unit.firmware ?? unit.model { parts.append(firmware) }
        return parts.joined(separator: " · ")
    }
}
